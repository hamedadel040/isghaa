#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# OPTIONAL integration checks against real services.
#
# *** Nothing here runs by default. *** Every target needs its own
# explicit env var; unset = SKIP, no connection is attempted.
# Credentials are read from the environment only and are never
# printed (URLs are reported as host:port only).
#
#   ISGHAA_IT_BACKEND_URL   e.g. http://127.0.0.1:8000
#                           -> GET /health must return 200 {"status":"ok"}
#   ISGHAA_IT_API_TOKEN     optional bearer token for the analyze smoke
#   ISGHAA_IT_ANALYZE=1     additionally POST a generated 2s silent WAV
#                           to /v1/analyze and poll the job to completion
#                           (uploads synthetic audio to YOUR backend;
#                           only enable against a backend you control)
#   ISGHAA_IT_REDIS_URL     redis://...  -> PING (needs redis-py)
#   ISGHAA_IT_POSTGRES_DSN  postgresql://... -> SELECT 1 (needs psycopg)
#   ISGHAA_IT_MODEL_PATH    local model dir -> config.json present
#                           (does NOT load the model / use GPU)
#   CI_INTEGRATION=1        master switch used by check.sh; running
#                           this script directly with target vars set
#                           is itself the opt-in. CI_INTEGRATION=1 with
#                           NO target vars is a config error (exit 2),
#                           so a misconfigured run fails loudly instead
#                           of silently testing nothing.
#   ISGHAA_IT_TIMEOUT       per-request timeout seconds (default 10)
#
# Exit: 0 pass/skip, 1 a configured check failed, 2 bad config.
set -u
# shellcheck source=lib.sh
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

ci_init_report "integration"
failures=0
configured=0
note_fail() { failures=$((failures+1)); }
finish() {
  if [ -z "${CI_ORCHESTRATED:-}" ]; then
    ci_finalize "Integration CI" || exit 1
    exit 0
  fi
  [ "$failures" -eq 0 ] && exit 0 || exit 1
}

PYTHON="$(ci_find_python)" || {
  echo "FAIL [it-tooling] python3 not found (set PYTHON_BIN)." >&2
  _ci_record "it-tooling" "python discovery" "FAIL" "2" "0" "python not found"
  [ -z "${CI_ORCHESTRATED:-}" ] && ci_finalize "Integration CI"
  exit 2
}
export ISGHAA_IT_TIMEOUT="${ISGHAA_IT_TIMEOUT:-10}"

# --- backend /health (+ optional analyze smoke) ---------------------------
if [ -n "${ISGHAA_IT_BACKEND_URL:-}" ]; then
  configured=$((configured+1))
  backend_check() {
    "$PYTHON" - <<'PYEOF'
import io, json, os, sys, time, urllib.error, urllib.parse
import urllib.request, uuid, wave

base = os.environ["ISGHAA_IT_BACKEND_URL"].rstrip("/")
timeout = float(os.environ.get("ISGHAA_IT_TIMEOUT", "10"))
host = urllib.parse.urlparse(base).netloc or "(no host)"
print(f"backend target: {host} (full URL not printed)")

def request(method, path, body=None, headers=None):
    req = urllib.request.Request(base + path, data=body, method=method,
                                 headers=headers or {})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))

try:
    status, health = request("GET", "/health")
except Exception as e:  # noqa: BLE001
    print(f"FAIL: GET /health error: {type(e).__name__}: {e}")
    sys.exit(1)
print(f"GET /health -> {status} status={health.get('status')!r} "
      f"model_backend={health.get('model_backend')!r} "
      f"is_fake_model={health.get('is_fake_model')!r} "
      f"store_backend={health.get('store_backend')!r} "
      f"store_ok={health.get('store_ok')!r}")
if status != 200 or health.get("status") != "ok":
    print("FAIL: /health did not report ok")
    sys.exit(1)
if health.get("store_ok") is False:
    print("FAIL: backend store is unreachable (store_ok=false)")
    sys.exit(1)

if os.environ.get("ISGHAA_IT_ANALYZE", "").lower() not in ("1", "true", "yes"):
    print("analyze smoke skipped (set ISGHAA_IT_ANALYZE=1 to enable)")
    sys.exit(0)

# Synthetic 2s silent WAV; no real recitation is ever uploaded by CI.
buf = io.BytesIO()
with wave.open(buf, "wb") as wav:
    wav.setnchannels(1); wav.setsampwidth(2); wav.setframerate(16000)
    wav.writeframes(b"\x00\x00" * 2 * 16000)
boundary = "----isghaa-ci-" + uuid.uuid4().hex
parts = []
for name, value in [("surah", "1"), ("ayah_start", "1"),
                    ("ayah_end", "7"), ("riwaya", "hafs")]:
    parts.append(f"--{boundary}\r\nContent-Disposition: form-data; "
                 f'name="{name}"\r\n\r\n{value}\r\n'.encode())
parts.append(f"--{boundary}\r\nContent-Disposition: form-data; "
             'name="file"; filename="ci-silence.wav"\r\n'
             "Content-Type: audio/wav\r\n\r\n".encode()
             + buf.getvalue() + b"\r\n")
parts.append(f"--{boundary}--\r\n".encode())
headers = {"Content-Type": f"multipart/form-data; boundary={boundary}",
           "X-Client-Id": "ci-integration"}
token = os.environ.get("ISGHAA_IT_API_TOKEN")
if token:
    headers["Authorization"] = "Bearer " + token  # never printed
try:
    status, job = request("POST", "/v1/analyze", b"".join(parts), headers)
except urllib.error.HTTPError as e:
    print(f"FAIL: POST /v1/analyze -> HTTP {e.code} "
          "(auth? set ISGHAA_IT_API_TOKEN or register a device)")
    sys.exit(1)
job_id = job.get("job_id") or job.get("id")
print(f"POST /v1/analyze -> {status} job_id={job_id!r}")
if status not in (200, 202) or not job_id:
    print("FAIL: analyze did not return a job")
    sys.exit(1)
deadline = time.time() + max(timeout, 30)
while time.time() < deadline:
    _, body = request("GET", f"/v1/jobs/{job_id}",
                      headers={"X-Client-Id": "ci-integration",
                               **({"Authorization": "Bearer " + token}
                                  if token else {})})
    if body.get("status") in ("succeeded", "failed"):
        print(f"job finished: status={body['status']}")
        sys.exit(0 if body["status"] == "succeeded" else 1)
    time.sleep(0.5)
print("FAIL: job did not finish in time")
sys.exit(1)
PYEOF
  }
  ci_step it-backend "backend /health (+optional analyze smoke)" \
    backend_check || note_fail
else
  ci_skip it-backend "backend /health" "ISGHAA_IT_BACKEND_URL unset (default)"
fi

# --- redis ------------------------------------------------------------------
if [ -n "${ISGHAA_IT_REDIS_URL:-}" ]; then
  configured=$((configured+1))
  redis_check() {
    "$PYTHON" - <<'PYEOF'
import os, sys, urllib.parse
url = os.environ["ISGHAA_IT_REDIS_URL"]
print("redis target:", urllib.parse.urlparse(url).netloc.rsplit("@", 1)[-1])
try:
    import redis
except ImportError:
    print("FAIL: redis-py not installed "
          "(pip install -r backend/requirements-store.txt)")
    sys.exit(1)
client = redis.Redis.from_url(
    url, socket_connect_timeout=float(os.environ["ISGHAA_IT_TIMEOUT"]))
print("PING ->", client.ping())
PYEOF
  }
  ci_step it-redis "redis PING" redis_check || note_fail
else
  ci_skip it-redis "redis PING" "ISGHAA_IT_REDIS_URL unset (default)"
fi

# --- postgres ---------------------------------------------------------------
if [ -n "${ISGHAA_IT_POSTGRES_DSN:-}" ]; then
  configured=$((configured+1))
  postgres_check() {
    "$PYTHON" - <<'PYEOF'
import os, sys, urllib.parse
dsn = os.environ["ISGHAA_IT_POSTGRES_DSN"]
print("postgres target:", urllib.parse.urlparse(dsn).netloc.rsplit("@", 1)[-1])
try:
    import psycopg
except ImportError:
    print("FAIL: psycopg not installed "
          "(pip install -r backend/requirements-store.txt)")
    sys.exit(1)
with psycopg.connect(dsn, connect_timeout=int(float(
        os.environ["ISGHAA_IT_TIMEOUT"]))) as conn:
    row = conn.execute("SELECT 1").fetchone()
print("SELECT 1 ->", row)
sys.exit(0 if row and row[0] == 1 else 1)
PYEOF
  }
  ci_step it-postgres "postgres SELECT 1" postgres_check || note_fail
else
  ci_skip it-postgres "postgres SELECT 1" "ISGHAA_IT_POSTGRES_DSN unset (default)"
fi

# --- local model directory (no load, no GPU) --------------------------------
if [ -n "${ISGHAA_IT_MODEL_PATH:-}" ]; then
  configured=$((configured+1))
  model_check() {
    local p="$ISGHAA_IT_MODEL_PATH"
    if [ ! -d "$p" ]; then echo "FAIL: model dir not found: $p"; return 1; fi
    if [ ! -f "$p/config.json" ]; then
      echo "FAIL: $p/config.json missing — not a model directory?"; return 1
    fi
    echo "model dir ok: $p (config.json present; model NOT loaded)"
    ls "$p" | head -n 20
  }
  ci_step it-model "local model dir present (no load)" model_check || note_fail
else
  ci_skip it-model "local model dir" "ISGHAA_IT_MODEL_PATH unset (default)"
fi

# --- misconfiguration guard ---------------------------------------------------
if ci_is_true "${CI_INTEGRATION:-}" && [ "$configured" -eq 0 ]; then
  echo "FAIL: CI_INTEGRATION=1 but no ISGHAA_IT_* target is set." >&2
  echo "  Set at least one of ISGHAA_IT_BACKEND_URL / ISGHAA_IT_REDIS_URL /" >&2
  echo "  ISGHAA_IT_POSTGRES_DSN / ISGHAA_IT_MODEL_PATH, or unset CI_INTEGRATION." >&2
  _ci_record "it-config" "integration targets configured" "FAIL" "2" "0" \
    "CI_INTEGRATION=1 with no targets"
  [ -z "${CI_ORCHESTRATED:-}" ] && ci_finalize "Integration CI"
  exit 2
fi

finish
