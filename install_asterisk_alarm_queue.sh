#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

if [[ "${EUID}" -ne 0 ]]; then
  echo "Uruchom ten skrypt jako root: sudo bash install_asterisk_alarm_queue.sh"
  exit 1
fi

AST_USER="asterisk"
AST_GROUP="asterisk"

SIP_PORT="5060"   # port SIP lokalny
LOCK_DIR="/var/lock/asterisk-alarm"
STATE_DIR="/var/lib/asterisk-alarm"
LOG_DIR="/var/log/asterisk-alarm"
QUEUE_FILE="${STATE_DIR}/queue.json"
PY="/usr/local/bin/alarm-queue-manager.py"
SERVICE="/etc/systemd/system/alarm-queue.service"

echo "[1/10] Instalacja zależności..."
apt-get update -y
apt-get install -y asterisk python3 python3-venv python3-pip

# Dźwięki (opcjonalnie)
apt-get install -y asterisk-core-sounds-en asterisk-extra-sounds-en || true

echo "[2/10] Uruchomienie i autostart Asteriska..."
systemctl enable --now asterisk

echo "[3/10] Tworzenie katalogów i uprawnień..."
mkdir -p "${LOCK_DIR}" "${STATE_DIR}" "${LOG_DIR}" /media/wav
touch "${QUEUE_FILE}"
chown -R "${AST_USER}:${AST_GROUP}" "${LOCK_DIR}" "${STATE_DIR}" "${LOG_DIR}" /media/wav "${QUEUE_FILE}"
chmod 775 "${LOCK_DIR}" "${STATE_DIR}" "${LOG_DIR}"
chmod 664 "${QUEUE_FILE}"

echo "[4/10] Backup i zapis /etc/asterisk/pjsip.conf (port ${SIP_PORT})..."
ts="$(date +%Y%m%d%H%M%S)"
[[ -f /etc/asterisk/pjsip.conf ]] && cp -a /etc/asterisk/pjsip.conf "/etc/asterisk/pjsip.conf.bak.${ts}"

cat > /etc/asterisk/pjsip.conf << 'EOF'
[transport-udp]
type=transport
protocol=udp
bind=0.0.0.0:5060

; ============================================
; NAVIGRIPBX-202
; ============================================
[navigripbx-202-auth]
type=auth
auth_type=userpass
username=navigripbx-202
password=S5FWSaij37
realm=navigripbx.ipbx.halonet.pl

[navigripbx-202-aor]
type=aor
contact=sip:navigripbx.ipbx.halonet.pl:5060
qualify_frequency=60

[navigripbx-202-reg]
type=registration
outbound_auth=navigripbx-202-auth
server_uri=sip:navigripbx.ipbx.halonet.pl:5060
client_uri=sip:navigripbx-202@navigripbx.ipbx.halonet.pl
retry_interval=60
transport=transport-udp

[navigripbx-202]
type=endpoint
context=from-external
disallow=all
allow=ulaw
allow=alaw
allow=gsm
auth=navigripbx-202-auth
outbound_auth=navigripbx-202-auth
aors=navigripbx-202-aor
from_user=navigripbx-202
from_domain=navigripbx.ipbx.halonet.pl
direct_media=no
rtp_symmetric=yes
force_rport=yes
rewrite_contact=yes
transport=transport-udp

; ============================================
; NAVIGRIPBX-203
; ============================================
[navigripbx-203-auth]
type=auth
auth_type=userpass
username=navigripbx-203
password=DfcKhMF6LM
realm=navigripbx.ipbx.halonet.pl

[navigripbx-203-aor]
type=aor
contact=sip:navigripbx.ipbx.halonet.pl:5060
qualify_frequency=60

[navigripbx-203-reg]
type=registration
outbound_auth=navigripbx-203-auth
server_uri=sip:navigripbx.ipbx.halonet.pl:5060
client_uri=sip:navigripbx-203@navigripbx.ipbx.halonet.pl
retry_interval=60
transport=transport-udp

[navigripbx-203]
type=endpoint
context=from-external
disallow=all
allow=ulaw
allow=alaw
allow=gsm
auth=navigripbx-203-auth
outbound_auth=navigripbx-203-auth
aors=navigripbx-203-aor
from_user=navigripbx-203
from_domain=navigripbx.ipbx.halonet.pl
direct_media=no
rtp_symmetric=yes
force_rport=yes
rewrite_contact=yes
transport=transport-udp

; ============================================
; NAVIGRIPBX-204
; ============================================
[navigripbx-204-auth]
type=auth
auth_type=userpass
username=navigripbx-204
password=kbLg8itAYd
realm=navigripbx.ipbx.halonet.pl

[navigripbx-204-aor]
type=aor
contact=sip:navigripbx.ipbx.halonet.pl:5060
qualify_frequency=60

[navigripbx-204-reg]
type=registration
outbound_auth=navigripbx-204-auth
server_uri=sip:navigripbx.ipbx.halonet.pl:5060
client_uri=sip:navigripbx-204@navigripbx.ipbx.halonet.pl
retry_interval=60
transport=transport-udp

[navigripbx-204]
type=endpoint
context=from-external
disallow=all
allow=ulaw
allow=alaw
allow=gsm
auth=navigripbx-204-auth
outbound_auth=navigripbx-204-auth
aors=navigripbx-204-aor
from_user=navigripbx-204
from_domain=navigripbx.ipbx.halonet.pl
direct_media=no
rtp_symmetric=yes
force_rport=yes
rewrite_contact=yes
transport=transport-udp

; ============================================
; NAVIGRIPBX-205
; ============================================
[navigripbx-205-auth]
type=auth
auth_type=userpass
username=navigripbx-205
password=SaxqgfDG24
realm=navigripbx.ipbx.halonet.pl

[navigripbx-205-aor]
type=aor
contact=sip:navigripbx.ipbx.halonet.pl:5060
qualify_frequency=60

[navigripbx-205-reg]
type=registration
outbound_auth=navigripbx-205-auth
server_uri=sip:navigripbx.ipbx.halonet.pl:5060
client_uri=sip:navigripbx-205@navigripbx.ipbx.halonet.pl
retry_interval=60
transport=transport-udp

[navigripbx-205]
type=endpoint
context=from-external
disallow=all
allow=ulaw
allow=alaw
allow=gsm
auth=navigripbx-205-auth
outbound_auth=navigripbx-205-auth
aors=navigripbx-205-aor
from_user=navigripbx-205
from_domain=navigripbx.ipbx.halonet.pl
direct_media=no
rtp_symmetric=yes
force_rport=yes
rewrite_contact=yes
transport=transport-udp

; ============================================
; NAVIGRIPBX-206
; ============================================
[navigripbx-206-auth]
type=auth
auth_type=userpass
username=navigripbx-206
password=G5k6yzceFN
realm=navigripbx.ipbx.halonet.pl

[navigripbx-206-aor]
type=aor
contact=sip:navigripbx.ipbx.halonet.pl:5060
qualify_frequency=60

[navigripbx-206-reg]
type=registration
outbound_auth=navigripbx-206-auth
server_uri=sip:navigripbx.ipbx.halonet.pl:5060
client_uri=sip:navigripbx-206@navigripbx.ipbx.halonet.pl
retry_interval=60
transport=transport-udp

[navigripbx-206]
type=endpoint
context=from-external
disallow=all
allow=ulaw
allow=alaw
allow=gsm
auth=navigripbx-206-auth
outbound_auth=navigripbx-206-auth
aors=navigripbx-206-aor
from_user=navigripbx-206
from_domain=navigripbx.ipbx.halonet.pl
direct_media=no
rtp_symmetric=yes
force_rport=yes
rewrite_contact=yes
transport=transport-udp

; ============================================
; NAVIGRIPBX-207
; ============================================
[navigripbx-207-auth]
type=auth
auth_type=userpass
username=navigripbx-207
password=GwpmwL88qH
realm=navigripbx.ipbx.halonet.pl

[navigripbx-207-aor]
type=aor
contact=sip:navigripbx.ipbx.halonet.pl:5060
qualify_frequency=60

[navigripbx-207-reg]
type=registration
outbound_auth=navigripbx-207-auth
server_uri=sip:navigripbx.ipbx.halonet.pl:5060
client_uri=sip:navigripbx-207@navigripbx.ipbx.halonet.pl
retry_interval=60
transport=transport-udp

[navigripbx-207]
type=endpoint
context=from-external
disallow=all
allow=ulaw
allow=alaw
allow=gsm
auth=navigripbx-207-auth
outbound_auth=navigripbx-207-auth
aors=navigripbx-207-aor
from_user=navigripbx-207
from_domain=navigripbx.ipbx.halonet.pl
direct_media=no
rtp_symmetric=yes
force_rport=yes
rewrite_contact=yes
transport=transport-udp

; ============================================
; NAVIGRIPBX-208
; ============================================
[navigripbx-208-auth]
type=auth
auth_type=userpass
username=navigripbx-208
password=LgxMi85cpt
realm=navigripbx.ipbx.halonet.pl

[navigripbx-208-aor]
type=aor
contact=sip:navigripbx.ipbx.halonet.pl:5060
qualify_frequency=60

[navigripbx-208-reg]
type=registration
outbound_auth=navigripbx-208-auth
server_uri=sip:navigripbx.ipbx.halonet.pl:5060
client_uri=sip:navigripbx-208@navigripbx.ipbx.halonet.pl
retry_interval=60
transport=transport-udp

[navigripbx-208]
type=endpoint
context=from-external
disallow=all
allow=ulaw
allow=alaw
allow=gsm
auth=navigripbx-208-auth
outbound_auth=navigripbx-208-auth
aors=navigripbx-208-aor
from_user=navigripbx-208
from_domain=navigripbx.ipbx.halonet.pl
direct_media=no
rtp_symmetric=yes
force_rport=yes
rewrite_contact=yes
transport=transport-udp
EOF

echo "[5/10] Backup i zapis /etc/asterisk/extensions.conf..."
[[ -f /etc/asterisk/extensions.conf ]] && cp -a /etc/asterisk/extensions.conf "/etc/asterisk/extensions.conf.bak.${ts}"

cat > /etc/asterisk/extensions.conf << 'EOF'
[default]
exten => autocall,1,NoOp(Automatic call with message)
same => n,Answer()
same => n,Wait(2)
same => n,Playback(/media/wav/test)
same => n,Hangup()

exten => echo,1,Answer()
same => n,Echo()
same => n,Hangup()

[from-external]
exten => _X.,1,Answer()
same => n,Echo()
same => n,Hangup()

[autocall-queue]
; Wrzuca żądanie do kolejki (daemon przetwarza równolegle do 7 na raz)
exten => alarm,1,NoOp(=== ALARM QUEUE ENQUEUE ===)
same => n,NoOp(Phone: ${ARG1}, AudioFile: ${ARG2})
same => n,System(/usr/local/bin/alarm-queue-manager.py enqueue ${ARG1} ${ARG2})
same => n,Hangup()

[autocall-direct]
exten => _X.,1,NoOp(Alarm: ${EXTEN})
same => n,Answer()
same => n,Wait(1)
same => n,Playback(/media/wav/test)
same => n,Wait(1)
same => n,Hangup()

[alarm-originate]
exten => _X.,1,NoOp(=== ALARM ORIGINATE WITH FAILOVER ===)
same => n,NoOp(Target: ${EXTEN}, AudioFile: ${ARG1})
same => n,Set(ALARM_NUMBER=${EXTEN})
same => n,Set(ALARM_FILE=${ARG1})
same => n,Answer()
same => n,Wait(1)
same => n,Playback(${ALARM_FILE})
same => n,Wait(1)
same => n,Hangup()
EOF

echo "[6/10] Przygotowanie pliku audio testowego..."
if [[ -f /usr/share/asterisk/sounds/en/demo-congrats.gsm ]]; then
  ln -sf /usr/share/asterisk/sounds/en/demo-congrats.gsm /media/wav/test.gsm
elif [[ -f /usr/share/asterisk/sounds/en/tt-monkeys.gsm ]]; then
  ln -sf /usr/share/asterisk/sounds/en/tt-monkeys.gsm /media/wav/test.gsm
elif [[ -f /usr/share/asterisk/sounds/en/beep.gsm ]]; then
  ln -sf /usr/share/asterisk/sounds/en/beep.gsm /media/wav/test.gsm
fi
chown -h "${AST_USER}:${AST_GROUP}" /media/wav/test.gsm || true

echo "[7/10] Zapis równoległego demona /usr/local/bin/alarm-queue-manager.py..."
cat > "${PY}" << 'PYEOF'
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Asterisk Alarm Queue Manager (daemon + CLI)
Wersja równoległa: 1 worker per endpoint (202–208)
- Trwała kolejka: /var/lib/asterisk-alarm/queue.json
- Locki EP: /var/lock/asterisk-alarm/navigripbx-<ep>.lock
- Logi: /var/log/asterisk-alarm/asterisk-alarm-queue.log
Komendy: enqueue, call, status, release, daemon
"""

import os
import sys
import time
import json
import fcntl
import threading
import subprocess
from pathlib import Path
from datetime import datetime
from typing import Optional, Tuple

AST_BIN = "/usr/sbin/asterisk"

LOCK_DIR = "/var/lock/asterisk-alarm"
STATE_DIR = "/var/lib/asterisk-alarm"
LOG_DIR = "/var/log/asterisk-alarm"
QUEUE_FILE = os.path.join(STATE_DIR, "queue.json")
QUEUE_LOCK = os.path.join(STATE_DIR, "queue.lock")
LOG_FILE = os.path.join(LOG_DIR, "asterisk-alarm-queue.log")

ENDPOINTS = ["202", "203", "204", "205", "206", "207", "208"]
MAX_HOLD_SECS = 180
TIMEOUT_LOCK = 600
IDLE_SLEEP = 0.5
CHAN_POLL = 2.0


def log(msg: str, level: str = "INFO"):
    ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    line = f"[{ts}] {level}: {msg}"
    print(line, flush=True)
    try:
        Path(LOG_DIR).mkdir(parents=True, exist_ok=True)
        with open(LOG_FILE, "a") as f:
            f.write(line + "\n")
    except Exception:
        pass


def ensure_dirs():
    for d in (LOCK_DIR, STATE_DIR, LOG_DIR):
        Path(d).mkdir(parents=True, exist_ok=True)
    if not Path(QUEUE_FILE).exists():
        with open(QUEUE_FILE, "w") as f:
            json.dump({"queue": []}, f)


def _flock(path: str):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    f = open(path, "a+")
    fcntl.flock(f, fcntl.LOCK_EX)
    return f


def load_queue() -> dict:
    ensure_dirs()
    try:
        with open(QUEUE_FILE, "r") as f:
            data = json.load(f)
            if not isinstance(data, dict) or "queue" not in data:
                return {"queue": []}
            return data
    except Exception:
        return {"queue": []}


def save_queue(data: dict):
    ensure_dirs()
    tmp = QUEUE_FILE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f, indent=2)
    os.replace(tmp, QUEUE_FILE)


def queue_push(phone: str, audio: str) -> str:
    ensure_dirs()
    lockf = _flock(QUEUE_LOCK)
    try:
        data = load_queue()
        item = {
            "id": f"{int(time.time()*1000)}-{os.getpid()}",
            "phone": phone,
            "audio": audio,
            "enqueued_at": time.time(),
        }
        data["queue"].append(item)
        save_queue(data)
        log(f"Enqueued: {phone} ({audio}) id={item['id']}")
        return item["id"]
    finally:
        fcntl.flock(lockf, fcntl.LOCK_UN)
        lockf.close()


def queue_pop() -> Optional[dict]:
    ensure_dirs()
    lockf = _flock(QUEUE_LOCK)
    try:
        data = load_queue()
        if not data["queue"]:
            return None
        item = data["queue"].pop(0)
        save_queue(data)
        return item
    finally:
        fcntl.flock(lockf, fcntl.LOCK_UN)
        lockf.close()


def get_lock_file(ep: str) -> str:
    return os.path.join(LOCK_DIR, f"navigripbx-${ep}.lock".replace("${ep}", ep))


def is_endpoint_free(ep: str) -> bool:
    lf = get_lock_file(ep)
    if not os.path.exists(lf):
        return True
    try:
        with open(lf, "r") as f:
            info = json.load(f)
        ts = float(info.get("timestamp", 0))
        if (time.time() - ts) > TIMEOUT_LOCK:
            os.remove(lf)
            log(f"Expired EP lock removed: {ep}", "DEBUG")
            return True
        return False
    except Exception:
        try:
            os.remove(lf)
        except Exception:
            pass
        return True


def acquire_lock(ep: str, phone: str, audio: str):
    lf = get_lock_file(ep)
    data = {
        "endpoint": ep,
        "phone": phone,
        "audio": audio,
        "timestamp": time.time(),
        "pid": os.getpid(),
        "thread": threading.current_thread().name,
    }
    with open(lf, "w") as f:
        json.dump(data, f, indent=2)
    log(f"LOCK ACQUIRED: navigripbx-{ep} for {phone}", "DEBUG")


def release_lock(ep: str):
    lf = get_lock_file(ep)
    if os.path.exists(lf):
        try:
            os.remove(lf)
            log(f"LOCK RELEASED: navigripbx-{ep}", "DEBUG")
        except Exception as e:
            log(f"Failed to release {ep}: {e}", "ERROR")


def ast_cli(cmd: str) -> Tuple[int, str, str]:
    p = subprocess.run([AST_BIN, "-rx", cmd], capture_output=True, text=True)
    return p.returncode, p.stdout or "", p.stderr or ""


def originate_call(phone: str, audio: str, ep: str) -> bool:
    cmd = f'originate PJSIP/{phone}@navigripbx-{ep} application playback {audio}'
    log(f"Originate => EP {ep} num={phone} audio={audio}", "INFO")
    rc, out, err = ast_cli(cmd)
    if rc == 0:
        log(f"Originate OK EP {ep}: {out.strip()}", "DEBUG")
        return True
    log(f"Originate FAIL EP {ep}: {(err or out).strip()}", "ERROR")
    return False


def channel_using_ep_exists(ep: str) -> bool:
    rc, out, _ = ast_cli("pjsip show channels")
    if rc == 0 and out and f"navigripbx-{ep}" in out:
        return True
    rc2, out2, _ = ast_cli("core show channels concise")
    return (rc2 == 0) and ("PJSIP/" in (out2 or ""))


def worker(ep: str):
    threading.current_thread().name = f"worker-{ep}"
    log(f"Worker start for EP {ep}")
    while True:
        try:
            if not is_endpoint_free(ep):
                time.sleep(IDLE_SLEEP)
                continue

            job = queue_pop()
            if not job:
                time.sleep(IDLE_SLEEP)
                continue

            phone = job["phone"]
            audio = job["audio"]

            acquire_lock(ep, phone, audio)
            _ = originate_call(phone, audio, ep)

            start = time.time()
            try:
                while True:
                    time.sleep(CHAN_POLL)
                    busy = channel_using_ep_exists(ep)
                    if not busy:
                        time.sleep(1.0)
                        if not channel_using_ep_exists(ep):
                            break
                    if (time.time() - start) > MAX_HOLD_SECS:
                        log(f"EP {ep} hold timeout ({int(time.time()-start)}s). Releasing.", "WARN")
                        break
            finally:
                release_lock(ep)

            log(f"Completed: num={phone} via EP {ep}")

        except Exception as e:
            log(f"Worker {ep} error: {e}", "ERROR")
            time.sleep(1.0)


def cmd_status():
    ensure_dirs()
    data = load_queue()
    status = {
        "queue_size": len(data.get("queue", [])),
        "queue": data.get("queue", []),
        "endpoints": {},
    }
    for ep in ENDPOINTS:
        lf = get_lock_file(ep)
        if os.path.exists(lf):
            try:
                with open(lf, "r") as f:
                    status["endpoints"][f"navigripbx-{ep}"] = {
                        "status": "BUSY",
                        "data": json.load(f),
                    }
            except Exception:
                status["endpoints"][f"navigripbx-{ep}"] = {"status": "BUSY", "data": None}
        else:
            status["endpoints"][f"navigripbx-{ep}"] = {"status": "FREE"}
    print(json.dumps(status, indent=2))


def cmd_enqueue(phone: str, audio: str):
    queue_push(phone, audio)


def cmd_call(phone: str, audio: str):
    cmd_enqueue(phone, audio)


def cmd_release(ep: str):
    ep = str(ep).replace("navigripbx-", "")
    release_lock(ep)


def cmd_daemon():
    log("Alarm Queue Daemon starting (parallel workers)...")
    ensure_dirs()
    threads = []
    for ep in ENDPOINTS:
        t = threading.Thread(target=worker, args=(ep,), daemon=True)
        t.start()
        threads.append(t)
    while True:
        time.sleep(5.0)


def main():
    ensure_dirs()
    if len(sys.argv) < 2:
        print("Usage:")
        print("  alarm-queue-manager.py enqueue <phone> <audio_file>")
        print("  alarm-queue-manager.py call <phone> <audio_file>")
        print("  alarm-queue-manager.py status")
        print("  alarm-queue-manager.py release <endpoint>")
        print("  alarm-queue-manager.py daemon")
        sys.exit(1)

    cmd = sys.argv[1]
    if cmd in ("enqueue", "call"):
        if len(sys.argv) < 4:
            print(f"Usage: {cmd} <phone> <audio_file>")
            sys.exit(1)
        phone = sys.argv[2]
        audio = sys.argv[3]
        if cmd == "enqueue":
            cmd_enqueue(phone, audio)
        else:
            cmd_call(phone, audio)
    elif cmd == "status":
        cmd_status()
    elif cmd == "release":
        if len(sys.argv) < 3:
            print("Usage: release <endpoint>")
            sys.exit(1)
        cmd_release(sys.argv[2])
    elif cmd == "daemon":
        cmd_daemon()
    else:
        print("Unknown command:", cmd)
        sys.exit(1)


if __name__ == "__main__":
    main()
PYEOF

chmod +x "${PY}"
chown "${AST_USER}:${AST_GROUP}" "${PY}"

echo "[8/10] Jednostka systemd dla demona kolejki (autostart, Restart=always, naprawa praw/locków)..."
cat > "${SERVICE}" << EOF
[Unit]
Description=Asterisk Alarm Queue Daemon
After=network-online.target asterisk.service
Wants=network-online.target

[Service]
Type=simple
User=${AST_USER}
Group=${AST_GROUP}

# Przygotowanie środowiska na każdym starcie
ExecStartPre=/bin/mkdir -p ${LOCK_DIR} ${STATE_DIR} ${LOG_DIR}
ExecStartPre=/bin/chown -R ${AST_USER}:${AST_GROUP} ${LOCK_DIR} ${STATE_DIR} ${LOG_DIR}
# Usuń przeterminowane locki (>10 min), ignoruj błędy
ExecStartPre=/bin/bash -c 'find ${LOCK_DIR} -maxdepth 1 -type f -name "*.lock" -mmin +10 -delete || true'

# Jawne uruchomienie przez systemowego Pythona (stabilniej po restarcie)
ExecStart=/usr/bin/python3 ${PY} daemon

Restart=always
RestartSec=2
Environment=PYTHONUNBUFFERED=1
ReadWritePaths=${LOCK_DIR} ${STATE_DIR} ${LOG_DIR}
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

echo "[8.5/10] Utrwalenie praw po restarcie (tmpfiles)..."
cat > /etc/tmpfiles.d/asterisk-alarm.conf << EOF
d ${LOCK_DIR} 0775 ${AST_USER} ${AST_GROUP} -
d ${STATE_DIR} 0775 ${AST_USER} ${AST_GROUP} -
d ${LOG_DIR}  0775 ${AST_USER} ${AST_GROUP} -
EOF
systemd-tmpfiles --create /etc/tmpfiles.d/asterisk-alarm.conf || true

systemctl daemon-reload
systemctl enable --now alarm-queue.service

echo "[9/10] Przeładowanie Asterisk (dialplan + PJSIP)..."
asterisk -rx "dialplan reload" || true
asterisk -rx "module reload res_pjsip" || true
asterisk -rx "pjsip reload" || true
asterisk -rx "core reload" || true
systemctl restart asterisk || true
sleep 1
systemctl restart alarm-queue.service || true

echo "[10/10] Podsumowanie i szybkie testy:"
echo " - Rejestracje:           asterisk -rx 'pjsip show registrations'"
echo " - Transport:             asterisk -rx 'pjsip show transports'"
echo " - Status kolejki:        ${PY} status"
echo " - Dodaj 1 zadanie:       ${PY} enqueue +48720449853 /media/wav/test"
echo " - Dodaj 12 zadań:        seq 1 12 | xargs -n1 -P12 -I{} ${PY} enqueue +48720449853 /media/wav/test"
echo " - Obserwuj kanały/EP:    watch -n1 \"asterisk -rx 'pjsip show channels' | grep -o 'navigripbx-[0-9]\\+' | sort -u | wc -l\""
echo "Gotowe."