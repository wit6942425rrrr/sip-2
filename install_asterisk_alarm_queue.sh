#!/usr/bin/env bash
set -euo pipefail

# ============================================================================== 
# STABILNA WERSJA SKRYPTU INSTALACYJNEGO (v5 - STABLE) 
# Instalator Asteriska z ustabilizowaną wersją demona kolejki. 
# Poprawki: dodano import re, lepsze zarządzanie blokadami, retry logic 
# ============================================================================== 

export DEBIAN_FRONTEND=noninteractive

if [[ "${EUID}" -ne 0 ]]; then
  echo "Uruchom ten skrypt jako root: sudo bash $0"
  exit 1
fi

AST_USER="asterisk"
AST_GROUP="asterisk"
PY="/usr/local/bin/alarm-queue-manager.py"
SERVICE="/etc/systemd/system/alarm-queue.service"
LOCK_DIR="/var/lock/asterisk-alarm"
STATE_DIR="/var/lib/asterisk-alarm"
LOG_DIR="/var/log/asterisk-alarm"

echo "[1/9] Instalacja/weryfikacja zależności..."
apt-get update -y && apt-get install -y asterisk python3 coreutils jq sudo

echo "[2/9] Dodanie użytkownika asterisk do sudoers (bez hasła dla zarządzania)..."
if ! grep -q "asterisk ALL=(ALL) NOPASSWD: /usr/sbin/asterisk" /etc/sudoers 2>/dev/null; then
    echo "asterisk ALL=(ALL) NOPASSWD: /usr/sbin/asterisk" >> /etc/sudoers
fi

echo "[3/9] Uruchomienie i autostart Asteriska..."
systemctl enable asterisk
systemctl restart asterisk
sleep 3

echo "[4/9] Tworzenie katalogów i uprawnień..."
mkdir -p "${LOCK_DIR}" "${STATE_DIR}" "${LOG_DIR}" /media/wav
touch "${STATE_DIR}/queue.json"
chown -R "${AST_USER}:${AST_GROUP}" "${LOCK_DIR}" "${STATE_DIR}" "${LOG_DIR}" /media/wav
chmod -R 775 "${LOCK_DIR}" "${STATE_DIR}" "${LOG_DIR}"
chmod 664 "${STATE_DIR}/queue.json"

echo "[5/9] Zapis ustabilizowanego demona kolejki..."
cat > "${PY}" << 'PYEOF'
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
import os, sys, time, json, fcntl, threading, subprocess, re
from pathlib import Path
from datetime import datetime, timezone
from typing import Optional, Tuple

AST_BIN = "/usr/sbin/asterisk"
LOCK_DIR = Path("/var/lock/asterisk-alarm")
STATE_DIR = Path("/var/lib/asterisk-alarm")
LOG_DIR = Path("/var/log/asterisk-alarm")
QUEUE_FILE = STATE_DIR / "queue.json"
QUEUE_LOCK = STATE_DIR / "queue.lock"
LOG_FILE = LOG_DIR / "asterisk-alarm-queue.log"

ENDPOINTS = [f"navigripbx-{i}" for i in range(202, 209)]
MAX_CALL_DURATION_SECS = 180
STALE_LOCK_SECS = 300
IDLE_SLEEP = 0.5
CHANNEL_POLL_INTERVAL = 2.0
MAX_RETRY_ATTEMPTS = 3
RETRY_DELAY = 5

def log(msg: str, level: str = "INFO"):
    ts = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S %Z")
    line = f"[{ts}] [{os.getpid()}] [{threading.current_thread().name}] {level}: {msg}"
    print(line, flush=True)
    try:
        LOG_DIR.mkdir(parents=True, exist_ok=True)
        with open(LOG_FILE, "a") as f: f.write(line + "\n")
    except Exception: pass

def ensure_dirs_and_owner():
    try:
        import pwd
        ast_uid = pwd.getpwnam("asterisk").pw_uid
        ast_gid = pwd.getpwnam("asterisk").pw_gid
    except KeyError: ast_uid, ast_gid = -1, -1

    for d in (LOCK_DIR, STATE_DIR, LOG_DIR):
        d.mkdir(parents=True, exist_ok=True)
        if ast_uid != -1: os.chown(str(d), ast_uid, ast_gid)
    if not QUEUE_FILE.exists():
        with open(QUEUE_FILE, "w") as f: json.dump({"queue": []}, f)
    if ast_uid != -1: os.chown(str(QUEUE_FILE), ast_uid, ast_gid)

def _flock(path):
    f = open(path, "a+")
    fcntl.flock(f, fcntl.LOCK_EX)
    return f

def load_queue() -> dict:
    try:
        with open(QUEUE_FILE, "r") as f: return json.load(f)
    except: return {"queue": []}

def save_queue(data: dict):
    tmp_path = QUEUE_FILE.with_suffix(".tmp")
    with open(tmp_path, "w") as f: json.dump(data, f, indent=2)
    os.replace(tmp_path, QUEUE_FILE)

def queue_push(phone: str, audio: str, retry_count: int = 0) -> str:
    lockf = _flock(QUEUE_LOCK)
    try:
        data = load_queue()
        job_id = f"{int(time.time()*1000)}-{os.getpid()}"
        item = {
            "id": job_id, 
            "phone": phone, 
            "audio": audio, 
            "enqueued_at": datetime.now(timezone.utc).isoformat(),
            "retry_count": retry_count
        }
        data.setdefault("queue", []).append(item)
        save_queue(data)
        log(f"Enqueued: phone={{phone}} id={{job_id}} retry={{retry_count}}")
        return job_id
    finally:
        fcntl.flock(lockf, fcntl.LOCK_UN)
        lockf.close()

def queue_pop() -> Optional[dict]:
    lockf = _flock(QUEUE_LOCK)
    try:
        data = load_queue()
        if not data.get("queue"): return None
        item = data["queue"].pop(0)
        save_queue(data)
        return item
    finally:
        fcntl.flock(lockf, fcntl.LOCK_UN)
        lockf.close()

def get_lock_file(ep: str) -> Path:
    return LOCK_DIR / f"{{ep}}.lock"

def is_endpoint_free(ep: str) -> bool:
    lf = get_lock_file(ep)
    if not lf.exists(): return True
    try:
        info = json.loads(lf.read_text())
        if (time.time() - float(info.get("timestamp", 0))) > STALE_LOCK_SECS:
            log(f"Stale lock for EP {{ep}} found, removing.", "WARN")
            release_lock(ep)
            return True
        return False
    except Exception:
        log(f"Corrupt lock file for EP {{ep}}, removing.", "WARN")
        release_lock(ep)
        return True

def acquire_lock(ep: str, job: dict, uniqueid: str):
    lf = get_lock_file(ep)
    data = {
        "endpoint": ep, 
        "job_id": job.get("id"), 
        "phone": job.get("phone"), 
        "timestamp": time.time(), 
        "uniqueid": uniqueid
    }
    lf.write_text(json.dumps(data, indent=2))
    log(f"LOCK ACQUIRED: EP {{ep}} for phone {{job.get('phone')}} with UniqueID {{uniqueid}}", "INFO")

def release_lock(ep: str):
    lf = get_lock_file(ep)
    if lf.exists(): 
        try:
            lf.unlink()
            log(f"LOCK RELEASED: EP {{ep}}", "INFO")
        except Exception as e:
            log(f"Failed to release lock for {{ep}}: {{e}}", "ERROR")

def ast_cli(cmd: str, timeout: int = 5) -> Tuple[int, str, str]:
    try:
        p = subprocess.run([AST_BIN, "-rx", cmd], capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout.strip(), p.stderr.strip()
    except Exception as e: return -1, "", str(e)

def check_asterisk_running() -> bool:
    rc, out, err = ast_cli("core show version", timeout=3)
    return rc == 0 and "Asterisk" in out

def originate_call(phone: str, trunk: str) -> Optional[str]:
    if not check_asterisk_running():
        log("Asterisk is not responding!", "ERROR")
        return None
    
    cmd = f'channel originate PJSIP/{{trunk}}/{{phone}} extension {{phone}}@outgoing-calls variable TRUNK={{trunk}} async=yes'
    log(f"ORIGINATE: {{cmd}}", "INFO")
    rc, out, err = ast_cli(cmd, timeout=10)
    
    if rc != 0:
        log(f"Originate FAILED for Trunk {{trunk}}: rc={{rc}} out='{{out}}' err='{{err}}'", "ERROR")
        return None
    
    match = re.search(r"unique\s*ID\s*([\d\.]+)", out, re.IGNORECASE)
    if match:
        uniqueid = match.group(1)
        log(f"Originate SUCCESS, got UniqueID: {{uniqueid}}", "INFO")
        return uniqueid
    
    log(f"Originate sent but no UniqueID parsed from: {{out}}", "WARN")
    return "unknown"

def is_call_active(uniqueid: str) -> bool:
    if not uniqueid or uniqueid == "unknown":
        return False
    rc, out, err = ast_cli(f'core show channel {{uniqueid}}', timeout=3)
    is_active = rc == 0 and "No such channel" not in out
    return is_active

def worker(ep: str):
    threading.current_thread().name = f"worker-{{ep.split('-')[-1]}}"
    log(f"Worker started for EP {{ep}}")
    
    while True:
        try:
            if not is_endpoint_free(ep):
                time.sleep(IDLE_SLEEP)
                continue
            
            job = queue_pop()
            if not job:
                time.sleep(IDLE_SLEEP)
                continue
            
            retry_count = job.get("retry_count", 0)
            log(f"EP {{ep}} picked up job {{job['id']}} for phone {{job['phone']}} (attempt {{retry_count + 1}})", "INFO")
            
            uniqueid = originate_call(job["phone"], ep)
            
            if not uniqueid:
                if retry_count < MAX_RETRY_ATTEMPTS:
                    log(f"Originate failed, re-queuing job {{job['id']}} (retry {{retry_count + 1}}/{{MAX_RETRY_ATTEMPTS}}).", "WARN")
                    time.sleep(RETRY_DELAY)
                    queue_push(job["phone"], job["audio"], retry_count + 1)
                else:
                    log(f"Job {{job['id']}} failed after {{MAX_RETRY_ATTEMPTS}} attempts. Dropping.", "ERROR")
                continue

            acquire_lock(ep, job, uniqueid)
            start_time = time.monotonic()
            
            try:
                if uniqueid == "unknown":
                    time.sleep(20)
                    log("Cannot track call by UniqueID. Releasing lock after 20s.", "WARN")
                else:
                    while (time.monotonic() - start_time) < MAX_CALL_DURATION_SECS:
                        time.sleep(CHANNEL_POLL_INTERVAL)
                        if not is_call_active(uniqueid):
                            elapsed = time.monotonic() - start_time
                            log(f"Call {{uniqueid}} ended after {{elapsed:.1f}}s. Releasing lock.", "INFO")
                            break
                    else:
                        log(f"Call on EP {{ep}} (ID: {{uniqueid}}) timed out after {{MAX_CALL_DURATION_SECS}}s.", "WARN")
            finally:
                release_lock(ep)
                log(f"EP {{ep}} job cycle completed for {{job.get('id')}}", "INFO")

        except Exception as e:
            log(f"Worker {{ep}} caught exception: {{e!r}}", "ERROR")
            if 'ep' in locals(): release_lock(ep)
            time.sleep(5)

def cmd_status():
    ensure_dirs_and_owner()
    data = load_queue()
    status = {
        "queue_size": len(data.get("queue", [])), 
        "queue": data.get("queue", []), 
        "endpoints": {},
        "asterisk_running": check_asterisk_running()
    }
    for ep in ENDPOINTS:
        lf = get_lock_file(ep)
        if lf.exists():
            try:
                status["endpoints"][ep] = {"status": "BUSY", "data": json.loads(lf.read_text())}
            except:
                status["endpoints"][ep] = {"status": "ERROR", "data": None}
        else:
            status["endpoints"][ep] = {"status": "FREE"}
    print(json.dumps(status, indent=2))

def main():
    if len(sys.argv) < 2: sys.exit(f"Usage: {{sys.argv[0]}} [enqueue|status|daemon]")
    
    cmd = sys.argv[1]
    if cmd != "daemon": ensure_dirs_and_owner()

    if cmd == "enqueue":
        if len(sys.argv) < 4: sys.exit(f"Usage: {{cmd}} <phone> <audio_file>")
        job_id = queue_push(sys.argv[2], sys.argv[3])
        print(job_id)
    elif cmd == "status": cmd_status()
    elif cmd == "daemon":
        ensure_dirs_and_owner()
        log("Alarm Queue Daemon starting (v5 - stable)...")
        if not check_asterisk_running():
            log("ERROR: Asterisk is not running! Waiting 10s and retrying...", "ERROR")
            time.sleep(10)
            if not check_asterisk_running():
                log("FATAL: Asterisk still not responding. Exiting.", "ERROR")
                sys.exit(1)
        threads = [threading.Thread(target=worker, args=(ep,), daemon=True) for ep in ENDPOINTS]
        for t in threads: t.start()
        log(f"Started {{len(threads)}} worker threads.")
        for t in threads: t.join()
    else: sys.exit("Unknown command")

if __name__ == "__main__":
    main()
PYEOF

chmod +x "${PY}"
chown "${AST_USER}:${AST_GROUP}" "${PY}"

echo "[6/9] Jednostka systemd dla demona kolejki..."
cat > "${SERVICE}" << EOF
[Unit]
Description=Asterisk Alarm Queue Daemon (v5-stable)
After=network-online.target asterisk.service
Wants=network-online.target
Requires=asterisk.service
[Service]
Type=simple
User=${AST_USER}
Group=${AST_GROUP}
ExecStart=/usr/bin/python3 ${PY} daemon
Restart=always
RestartSec=10
StartLimitInterval=300
StartLimitBurst=5
Environment=PYTHONUNBUFFERED=1
ReadWritePaths=${LOCK_DIR} ${STATE_DIR} ${LOG_DIR}
StandardOutput=journal
StandardError=journal
[Install]
WantedBy=multi-user.target
EOF

echo "[7/9] Weryfikacja konfiguracji Asteriska..."
if ! grep -q "outgoing-calls" /etc/asterisk/extensions.conf 2>/dev/null; then
    echo "Tworzenie dialplanu w extensions.conf..."
    cat > /etc/asterisk/extensions.conf << 'EOF'
[globals]

[outgoing-calls]
exten => _+X.,1,NoOp(== ALARM na ${EXTEN} przez ${TRUNK} ==)
 same => n,Set(TIMEOUT(absolute)=180)
 same => n,Dial(PJSIP/${EXTEN}@${TRUNK},60,g)
 same => n,Hangup()

[from-external]
exten => _X.,1,NoOp(== Połączenie przychodzące od ${CALLERID(all)} ==)
 same => n,Hangup()
EOF
fi

if [ ! -f /etc/asterisk/pjsip.conf ]; then
    echo "UWAGA: Brak pliku /etc/asterisk/pjsip.conf - utworzę podstawowy szablon."
    cat > /etc/asterisk/pjsip.conf << 'EOF'
[transport-udp]
type=transport
protocol=udp
bind=0.0.0.0
EOF
fi

echo "[8/9] Przeładowanie i restart usług..."
systemctl daemon-reload
systemctl restart asterisk
sleep 3
systemctl enable alarm-queue.service
systemctl restart alarm-queue.service
sleep 2

echo "[9/9] Podsumowanie:"
echo "-----------------------------------------------------"
echo "Status Asteriska:"
systemctl status asterisk --no-pager -l || echo "Błąd sprawdzania statusu Asteriska"
echo "-----------------------------------------------------"
echo "Status demona kolejki:"
systemctl status alarm-queue.service --no-pager -l || echo "Błąd sprawdzania statusu demona"
echo "-----------------------------------------------------"
echo "Status rejestracji PJSIP:"
asterisk -rx "pjsip show registrations" 2>&1 || echo "Błąd przy sprawdzaniu rejestracji."
echo "-----------------------------------------------------"
echo ""
echo "✓ Instalacja zakończona!"
echo "✓ Demon kolejki: systemctl status alarm-queue"
echo "✓ Logi: tail -f /var/log/asterisk-alarm/asterisk-alarm-queue.log"
echo "✓ Status kolejki: sudo -u asterisk /usr/local/bin/alarm-queue-manager.py status"