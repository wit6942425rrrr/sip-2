#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# FINALNA WERSJA SKRYPTU INSTALACYJNEGO (v3 - DEBUG)
# Mostek Traccar -> SIP z PEŁNYM LOGOWANIEM otrzymywanych danych.
# ==============================================================================

export DEBIAN_FRONTEND=noninteractive

if [[ "${EUID}" -ne 0 ]]; then
  echo "Uruchom jako root: sudo bash $0"
  exit 1
fi

systemctl stop traccar-bridge.service 2>/dev/null || true
systemctl disable traccar-bridge.service 2>/dev/null || true

APP_DIR="/opt/traccar-bridge"
APP_MOD="traccar_bridge"
APP_FILE="${APP_DIR}/app/${APP_MOD}.py"
PORT="8765"
BIND="0.0.0.0"
LOG_FILE="/var/log/traccar-bridge.log"
SERVICE="/etc/systemd/system/traccar-bridge.service"

echo "[1/4] Zależności i środowisko..."
apt-get update -y
apt-get install -y python3-venv python3 curl jq

mkdir -p "${APP_DIR}/app"
[ -f "${LOG_FILE}" ] && rm -f "${LOG_FILE}"

python3 -m venv "${APP_DIR}"
"${APP_DIR}/bin/pip" install --upgrade pip
"${APP_DIR}/bin/pip" install Flask gunicorn

echo "[2/4] Aplikacja Flask z logowaniem pełnego ładunku JSON -> ${APP_FILE}"
cat > "${APP_FILE}" << 'EOF'
# -*- coding: utf-8 -*-
from flask import Flask, request
from pathlib import Path
from datetime import datetime
import subprocess, json, re, os, time

LOG_FILE = "/var/log/traccar-bridge.log"
QUEUE_BIN = "/usr/local/bin/alarm-queue-manager.py"
AUDIO_FILE = "/media/wav/test"
MAX_BODY = 1024 * 1024
VERIFY_TIMEOUT = 5
PHONE_REGEX = re.compile(r"(?:\+?\d{9,15})")

app = Flask(__name__)
Path(LOG_FILE).parent.mkdir(parents=True, exist_ok=True)

def log(msg, level="INFO"):
    ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    line = f"[{ts}] [{os.getpid()}] {level}: {msg}"
    print(line, flush=True)
    try:
        with open(LOG_FILE, "a") as f: f.write(line + "\n")
    except Exception as e:
        print(f"Failed to write to log file: {e}")

def normalize_phone(raw: str) -> str:
    if not raw: return ""
    d = re.sub(r"[^\d+]", "", raw.strip())
    if d.startswith("48") and len(d) > 9 and not d.startswith("+"): d = "+" + d
    if not d.startswith("+") and re.fullmatch(r"\d{9,15}", d): d = "+" + d
    return d

def deep_find_phone(obj):
    try:
        device = obj.get("device")
        if isinstance(device, dict): return device.get("phone")
    except Exception: pass
    return None

def run_cmd(args, timeout=5):
    try:
        p = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
        return {"ok": p.returncode==0, "rc": p.returncode, "stdout": (p.stdout or "").strip(), "stderr": (p.stderr or "").strip()}
    except Exception as e: return {"ok": False, "error": repr(e)}

def verify_job_pickup(job_id: str, timeout: int) -> bool:
    end_time = time.monotonic() + timeout
    log(f"Verifying pickup for job_id={job_id}...", "DEBUG")
    while time.monotonic() < end_time:
        res = run_cmd(["sudo", "-u", "asterisk", QUEUE_BIN, "status"], timeout=3)
        if res.get("ok"):
            try:
                status_data = json.loads(res["stdout"])
                if not any(item.get("id") == job_id for item in status_data.get("queue", [])):
                    return True
            except: pass
        time.sleep(0.5)
    return False

def try_call(phone: str, audio: str):
    log(f"Attempting to enqueue call to {phone}...", "INFO")
    r1 = run_cmd(["sudo", "-u", "asterisk", QUEUE_BIN, "enqueue", phone, audio], timeout=3)
    if r1.get("ok") and r1["stdout"]:
        job_id = r1["stdout"].strip()
        verified = verify_job_pickup(job_id, VERIFY_TIMEOUT)
        return {"mode":"queue-enqueue", "job_id": job_id, "verified": verified, **r1}
    return {"mode":"queue-fail", **r1}

def detect_event_type(payload: dict) -> str:
    try: return (payload.get("event") or {}).get("type", "")
    except: return ""

def is_sip_alarm_enabled(payload: dict) -> bool:
    try:
        attributes = (payload.get("device") or {}).get("attributes", {})
        value = attributes.get("sipAlarmEnabled")
        return str(value).lower() == 'true'
    except Exception: return False

@app.route("/health", methods=['GET'])
def health(): return {"ok": True}, 200

@app.route("/status", methods=['GET'])
def status(): return {"ok": True, "service":"traccar-bridge", "ts": datetime.now().isoformat()}, 200

@app.route("/alarm", methods=['POST'])
def alarm():
    try:
        try: payload = request.get_json(force=True, silent=False)
        except Exception: return {"ok": False, "error": "invalid_json"}, 400

        # === NOWA, KLUCZOWA LINIA LOGOWANIA ===
        log(f"--- RAW PAYLOAD RECEIVED ---\n{json.dumps(payload, indent=2)}\n--------------------------", "INFO")

        evtype = detect_event_type(payload)
        if evtype != "deviceOnline":
            return {"ok": True, "skipped": True, "reason": "not_deviceOnline"}, 200

        if not is_sip_alarm_enabled(payload):
            log(f"Alarm ignored: attribute 'sipAlarmEnabled' is not 'true'.", "INFO")
            return {"ok": True, "skipped": True, "reason": "sipAlarmDisabled_attribute"}, 200
        
        raw_phone = deep_find_phone(payload) or ""
        phone = normalize_phone(raw_phone)
        if not phone:
            log(f"No valid phone number found.", "WARN")
            return {"ok": True, "queued": False, "reason": "no_phone"}, 200

        res = try_call(phone, AUDIO_FILE)
        log(f"Call attempt for phone={phone} | Event: {evtype} | Result: {res}", "INFO")
        final_ok = res.get("ok", False) and res.get("verified", True)
        return {"ok": final_ok, "event": evtype, "phone": phone, "result": res}, 200 if final_ok else 502

    except Exception as e:
        log(f"Unhandled error in /alarm handler: {e!r}", "ERROR")
        return {"ok": False, "error": "server_error"}, 500
EOF

echo "[3/4] Jednostka systemd -> ${SERVICE}"
cat > "${SERVICE}" << EOF
[Unit]
Description=Traccar -> SIP Bridge (v3, full payload logging)
After=network-online.target alarm-queue.service
Wants=network-online.target alarm-queue.service
[Service]
Type=simple
User=root
Group=root
WorkingDirectory=${APP_DIR}/app
ExecStart=${APP_DIR}/bin/gunicorn -b ${BIND}:${PORT} -w 2 --threads 4 ${APP_MOD}:app
Environment=PYTHONUNBUFFERED=1
Restart=always
RestartSec=5
StandardOutput=journal
StandardError=journal
[Install]
WantedBy=multi-user.target
EOF

echo "[4/4] Reload + start..."
systemctl daemon-reload
systemctl enable --now traccar-bridge.service

echo ""
echo "== Gotowe! =="
echo "Mostek Traccar został zaktualizowany i będzie teraz logował pełny obiekt JSON otrzymany od Traccara."
echo "Wykonaj następne kroki, aby zdiagnozować problem."