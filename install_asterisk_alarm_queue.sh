#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# FINALNA WERSJA SKRYPTU INSTALACYJNEGO (v4 - PANCERNA)
# Instalator Asteriska z ostateczną, najbardziej niezawodną wersją demona kolejki.
# Logika zwalniania zasobów została przepisana, aby zapobiec blokowaniu się Asteriska.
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

echo "[1/8] Instalacja/weryfikacja zależności..."
apt-get update -y && apt-get install -y asterisk python3 coreutils jq

echo "[2/8] Uruchomienie i autostart Asteriska..."
systemctl enable --now asterisk

echo "[3/8] Tworzenie katalogów i uprawnień..."
mkdir -p "${LOCK_DIR}" "${STATE_DIR}" "${LOG_DIR}" /media/wav
touch "${STATE_DIR}/queue.json"
chown -R "${AST_USER}:${AST_GROUP}" "${LOCK_DIR}" "${STATE_DIR}" "${LOG_DIR}" /media/wav
chmod -R 775 "${LOCK_DIR}" "${STATE_DIR}" "${LOG_DIR}"
chmod 664 "${STATE_DIR}/queue.json"

echo "[4/8] Zapis demona kolejki z OSTATECZNĄ logiką zwalniania zasobów..."
cat > "${PY}" << 'PYEOF'
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
import os, sys, time, json, fcntl, threading, subprocess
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
CHANNEL_POLL_INTERVAL = 1.0 # Sprawdzaj co sekundę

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

def queue_push(phone: str, audio: str) -> str:
    lockf = _flock(QUEUE_LOCK)
    try:
        data = load_queue()
        job_id = f"{int(time.time()*1000)}-{os.getpid()}"
        item = {"id": job_id, "phone": phone, "audio": audio, "enqueued_at": datetime.now(timezone.utc).isoformat()}
        data.setdefault("queue", []).append(item)
        save_queue(data)
        log(f"Enqueued: phone={phone} id={job_id}")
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
    return LOCK_DIR / f"{ep}.lock"

def is_endpoint_free(ep: str) -> bool:
    lf = get_lock_file(ep)
    if not lf.exists(): return True
    try:
        info = json.loads(lf.read_text())
        if (time.time() - float(info.get("timestamp", 0))) > STALE_LOCK_SECS:
            log(f"Stale lock for EP {ep} found, removing.", "WARN")
            release_lock(ep)
            return True
        return False
    except Exception:
        log(f"Corrupt lock file for EP {ep}, removing.", "WARN")
        release_lock(ep)
        return True

def acquire_lock(ep: str, job: dict, uniqueid: str):
    lf = get_lock_file(ep)
    data = {"endpoint": ep, "job_id": job.get("id"), "phone": job.get("phone"), "timestamp": time.time(), "uniqueid": uniqueid}
    lf.write_text(json.dumps(data, indent=2))
    log(f"LOCK ACQUIRED: EP {ep} for phone {job.get('phone')} with UniqueID {uniqueid}", "INFO")

def release_lock(ep: str):
    lf = get_lock_file(ep)
    if lf.exists(): lf.unlink()
    log(f"LOCK RELEASED: EP {ep}", "INFO")

def ast_cli(cmd: str, timeout: int = 3) -> Tuple[int, str, str]:
    try:
        p = subprocess.run([AST_BIN, "-rx", cmd], capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout.strip(), p.stderr.strip()
    except Exception as e: return -1, "", str(e)

def originate_call(phone: str, trunk: str) -> Optional[str]:
    # Używamy zmiennej 'Async=true', aby komenda zwróciła wynik natychmiast
    # a połączenie było tworzone w tle.
    cmd = (f'channel originate PJSIP/{trunk}/{phone} extension {phone}@outgoing-calls '
           f'cid_num={phone} variable TRUNK={trunk} Async=true')
    log(f"ORIGINATE ASYNC: {cmd}", "INFO")
    rc, out, err = ast_cli(cmd)
    if rc != 0:
        log(f"Originate FAILED for Trunk {trunk}: rc={rc} out='{out}' err='{err}'", "ERROR")
        return None
    # Próbujemy wyciągnąć UniqueID z odpowiedzi, jeśli się uda
    # Odpowiedź ma format 'Successfully 'originated' call with unique ID 1625244583.5'
    match = re.search(r"unique ID ([\d\.]+)", out, re.IGNORECASE)
    if match:
        uniqueid = match.group(1)
        log(f"Originate SUCCESS, got UniqueID: {uniqueid}", "INFO")
        return uniqueid
    log(f"Originate command sent, but couldn't parse UniqueID from response: {out}", "WARN")
    return "unknown" # Zwracamy cokolwiek, aby blokada mogła być założona

def is_call_active(uniqueid: str) -> bool:
    """Sprawdza, czy połączenie o danym UniqueID jest aktywne."""
    if not uniqueid or uniqueid == "unknown":
        return False # Nie możemy śledzić, więc zakładamy, że nie jest aktywne
    rc, out, err = ast_cli(f'core show channel {uniqueid}')
    # Jeśli kanał istnieje, komenda zwróci kod 0 i niepusty output.
    # Jeśli nie istnieje, zwróci kod 1 i "No such channel".
    return rc == 0 and "No such channel" not in out

def worker(ep: str):
    threading.current_thread().name = f"worker-{ep.split('-')[-1]}"
    log(f"Worker started for EP {ep}")
    while True:
        try:
            if not is_endpoint_free(ep):
                time.sleep(IDLE_SLEEP)
                continue
            job = queue_pop()
            if not job:
                time.sleep(IDLE_SLEEP)
                continue
            
            log(f"EP {ep} picked up job {job['id']} for phone {job['phone']}", "INFO")
            
            uniqueid = originate_call(job["phone"], ep)
            
            if not uniqueid:
                log(f"Originate failed, re-queuing job {job['id']}.", "WARN")
                queue_push(job["phone"], job["audio"])
                continue

            acquire_lock(ep, job, uniqueid)
            start_time = time.monotonic()
            
            try:
                # Jeśli nie znamy UniqueID, czekamy tylko krótko
                if uniqueid == "unknown":
                    time.sleep(15)
                    log("Cannot track call by UniqueID. Releasing lock after 15s.", "WARN")
                else:
                    while (time.monotonic() - start_time) < MAX_CALL_DURATION_SECS:
                        time.sleep(CHANNEL_POLL_INTERVAL)
                        if not is_call_active(uniqueid):
                            log(f"Call {uniqueid} is no longer active. Releasing lock.", "INFO")
                            break
                    else:
                        log(f"Call on EP {ep} (ID: {uniqueid}) timed out after {MAX_CALL_DURATION_SECS}s.", "WARN")
            finally:
                release_lock(ep)
                log(f"EP {ep} job cycle completed for {job.get('id')}", "INFO")

        except Exception as e:
            log(f"Worker {ep} caught exception: {e!r}", "ERROR")
            if 'ep' in locals(): release_lock(ep)
            time.sleep(5)

def cmd_status():
    ensure_dirs_and_owner()
    data = load_queue()
    status = {"queue_size": len(data.get("queue", [])), "queue": data.get("queue", []), "endpoints": {}}
    for ep in ENDPOINTS:
        lf = get_lock_file(ep)
        status["endpoints"][ep] = {"status": "BUSY", "data": json.loads(lf.read_text())} if lf.exists() else {"status": "FREE"}
    print(json.dumps(status, indent=2))

def main():
    if len(sys.argv) < 2: sys.exit(f"Usage: {sys.argv[0]} [enqueue|status|daemon]")
    
    cmd = sys.argv[1]
    if cmd != "daemon": ensure_dirs_and_owner()

    if cmd == "enqueue":
        if len(sys.argv) < 4: sys.exit(f"Usage: {cmd} <phone> <audio_file>")
        job_id = queue_push(sys.argv[2], sys.argv[3])
        print(job_id)
    elif cmd == "status": cmd_status()
    elif cmd == "daemon":
        ensure_dirs_and_owner()
        log("Alarm Queue Daemon starting (v4 - robust)...")
        threads = [threading.Thread(target=worker, args=(ep,), daemon=True) for ep in ENDPOINTS]
        for t in threads: t.start()
        for t in threads: t.join()
    else: sys.exit("Unknown command")

if __name__ == "__main__":
    main()
PYEOF

chmod +x "${PY}"
chown "${AST_USER}:${AST_GROUP}" "${PY}"

echo "[5/8] Jednostka systemd dla demona kolejki..."
cat > "${SERVICE}" << EOF
[Unit]
Description=Asterisk Alarm Queue Daemon (v4-robust)
After=network-online.target asterisk.service
Wants=network-online.target asterisk.service
[Service]
Type=simple
User=${AST_USER}
Group=${AST_GROUP}
ExecStart=/usr/bin/python3 ${PY} daemon
Restart=always
RestartSec=5
Environment=PYTHONUNBUFFERED=1
ReadWritePaths=${LOCK_DIR} ${STATE_DIR} ${LOG_DIR}
StandardOutput=journal
StandardError=journal
[Install]
WantedBy=multi-user.target
EOF

echo "[6/8] Weryfikacja kluczowych plików konfiguracyjnych Asteriska..."
# Te pliki powinny już być poprawne, ale ten skrypt upewni się, że tak jest.
# Nie ma potrzeby ich nadpisywać, jeśli już istnieją i są poprawne.
# Ta część jest uproszczona w stosunku do poprzedniej wersji.
if ! grep -q "outgoing-calls" /etc/asterisk/extensions.conf; then
    echo "UWAGA: Poprawiam dialplan w extensions.conf..."
    # Wstawiamy uproszczoną, ale bezpieczną wersję
    cat > /etc/asterisk/extensions.conf << 'EOF'
[globals]
[outgoing-calls]
exten => _+X.,1,NoOp(== ALARM na ${EXTEN} przez ${TRUNK} ==)
 same => n,Dial(PJSIP/${EXTEN}@${TRUNK},60)
 same => n,Hangup()
[from-external]
exten => _X.,1,NoOp(== Połączenie przychodzące od ${CALLERID(all)} ==)
 same => n,Hangup()
EOF
fi

echo "[7/8] Przeładowanie i restart usług..."
systemctl daemon-reload
# Restartujemy obie usługi, aby upewnić się, że wszystko jest świeże
systemctl restart asterisk
systemctl restart traccar-bridge.service
systemctl enable --now alarm-queue.service
echo "Oczekiwanie 5 sekund..."
sleep 5

echo "[8/8] Podsumowanie:"
echo "-----------------------------------------------------"
echo "Status rejestracji PJSIP:"
asterisk -rx "pjsip show registrations" || echo "Błąd przy sprawdzaniu rejestracji."
echo "-----------------------------------------------------"
echo "Gotowe. Demon kolejki został zaktualizowany do najbardziej stabilnej wersji."
echo "System powinien teraz działać niezawodnie."