#!/usr/bin/env bash
# key-sync-state.sh — Is the OLS corp secret the same key as goose's keyring?
#
# Read-only. Compares the goose GNOME Keyring value (CUSTOM_CORP_API_KEY)
# with the data key of an OLS credentials secret, in constant time.
# Never prints key material and never triggers a keyring unlock prompt
# (the lock state is checked over D-Bus first).
#
# Usage:
#   key-sync-state.sh [--secret NAME] [--key DATAKEY] [--field KEYRING_FIELD]
#                     [--context CONTEXT]
#   Defaults: --secret corp-models-llmcreds --key apitoken
#             --field CUSTOM_CORP_API_KEY  --context $CRC_OC_CONTEXT or current
#
# Prints exactly one word on stdout:
#   same       keyring key == secret key
#   different  both exist and differ        -> rotate-key.sh corp-models --from-keyring
#   locked     keyring locked/unavailable   -> not checked
#   no-key     keyring has no such field
#   no-secret  secret (or its data key) not found
#   error      cluster unreachable or tool missing
# Exit: 0 whenever a word was printed; 2 usage error.
set -uo pipefail

SECRET="corp-models-llmcreds"
CKEY="apitoken"
FIELD="CUSTOM_CORP_API_KEY"
NS="openshift-lightspeed"
CTX="${CRC_OC_CONTEXT:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --secret)  SECRET="${2:?}"; shift 2 ;;
    --key)     CKEY="${2:?}"; shift 2 ;;
    --field)   FIELD="${2:?}"; shift 2 ;;
    --context) CTX="${2:?}"; shift 2 ;;
    -h|--help) sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Usage: key-sync-state.sh [--secret NAME] [--key K] [--field F] [--context C]" >&2; exit 2 ;;
  esac
done

for t in gdbus secret-tool oc python3; do
  command -v "$t" >/dev/null 2>&1 || { echo error; exit 0; }
done

# Lock check over D-Bus: secret-tool on a locked keyring pops a GUI prompt.
LOCKED=$(gdbus call --session --dest org.freedesktop.secrets \
  --object-path /org/freedesktop/secrets/aliases/default \
  --method org.freedesktop.DBus.Properties.Get \
  org.freedesktop.Secret.Collection Locked 2>/dev/null || echo unavailable)
[[ "$LOCKED" == *false* ]] || { echo locked; exit 0; }

python3 - "$FIELD" "$SECRET" "$CKEY" "$NS" "$CTX" <<'PY'
import base64, hmac, json, subprocess, sys
field, secret, ckey, ns, ctx = sys.argv[1:6]

def out(word):
    print(word); sys.exit(0)

try:
    kr = subprocess.run(["secret-tool", "lookup", "application", "rust-keyring",
                         "service", "goose", "target", "default", "username", "secrets"],
                        capture_output=True, text=True, timeout=15)
    m = json.loads(kr.stdout or "{}")
    key = (m.get(field) or "") if isinstance(m, dict) else ""
except Exception:
    out("error")
if not key:
    out("no-key")

cmd = ["oc"] + (["--context", ctx] if ctx else []) + \
      ["get", "secret", secret, "-n", ns, "-o", "json", "--request-timeout=15s"]
try:
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
except Exception:
    out("error")
if r.returncode != 0:
    out("no-secret" if "NotFound" in r.stderr or "not found" in r.stderr else "error")
try:
    raw = (json.loads(r.stdout).get("data") or {}).get(ckey)
except Exception:
    out("error")
if not raw:
    out("no-secret")
val = base64.b64decode(raw)
out("same" if hmac.compare_digest(val, key.encode()) else "different")
PY
