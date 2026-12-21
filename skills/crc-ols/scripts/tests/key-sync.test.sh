#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2001  # chk expressions are single-quoted on purpose (eval'd later)
# key-sync.test.sh — offline regression for goose-keyring -> OLS corp key sync
#
# Covers key-sync-state.sh, rotate-key.sh (--from-keyring / --expires-at /
# --stamp-only) and goose-corp-provider store-key.sh (OLS sync). Fake oc,
# secret-tool, gdbus and curl on PATH: no real cluster, keyring or network.
# Usage: bash key-sync.test.sh      Exit: 0 all pass, 1 any failure
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SYNC="$HERE/key-sync-state.sh"
ROT="$HERE/rotate-key.sh"
STORE="$HOME/.agents/skills/goose-corp-provider/scripts/store-key.sh"
T=$(mktemp -d /tmp/key-sync-test.XXXXXX); trap 'rm -rf "$T"' EXIT
export STATE="$T/state"; mkdir -p "$STATE" "$T/bin"
unset CRC_OC_CONTEXT

# ── fakes ───────────────────────────────────────────────────────────
cat > "$T/bin/gdbus" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *SearchItems*) [[ -f "$STATE/keyring.json" ]] && echo "([objectpath '/i/1'], @ao [])" || echo "(@ao [], @ao [])" ;;
  *Locked*)      [[ -f "$STATE/locked" ]] && echo "(<true>,)" || echo "(<false>,)" ;;
esac
EOF
cat > "$T/bin/secret-tool" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  lookup) cat "$STATE/keyring.json" 2>/dev/null ;;
  store)  cat > "$STATE/keyring.json" ;;
esac
EOF
cat > "$T/bin/curl" <<'EOF'
#!/usr/bin/env bash
echo "${FAKE_HTTP:-200}"
EOF
cat > "$T/bin/oc" <<'EOF'
#!/usr/bin/env python3
import base64, json, os, sys
st = os.environ["STATE"]; a = sys.argv[1:]
def log(x): open(f"{st}/oc.log", "a").write(x + "\n")
clean, i = [], 0
while i < len(a):
    if a[i] in ("--context", "-n"): i += 2; continue
    if a[i].startswith("--request-timeout"): i += 1; continue
    clean.append(a[i]); i += 1
a = clean
up = os.path.exists(f"{st}/ols_up")
spath = f"{st}/secret.json"
OLS = {"spec": {"llm": {"providers": [
    {"name": "corp-models", "type": "openai", "url": "https://corp.example/oai/v1",
     "credentialsSecretRef": {"name": "corp-models-llmcreds"}, "credentialKey": "apitoken",
     "models": [{"name": "m1"}]},
    {"name": "google-anthropic", "type": "google_vertex_anthropic",
     "credentialsSecretRef": {"name": "llmcreds"}, "models": [{"name": "c"}]}]}}}
def opt(flag):
    for x in a:
        if x.startswith(flag + "="): return x.split("=", 1)[1]
    return a[a.index(flag) + 1] if flag in a else None
if a[:2] == ["config", "get-contexts"]: sys.exit(0)
if not up:
    sys.stderr.write("Unable to connect to the server\n"); sys.exit(1)
if a[:3] == ["get", "olsconfig", "cluster"]:
    o = opt("-o")
    if o is None: sys.exit(0)
    if o == "json": print(json.dumps(OLS)); sys.exit(0)
    if "credentialsSecretRef" in o: print("corp-models-llmcreds"); sys.exit(0)
    print("corp-models google-anthropic"); sys.exit(0)
if a[:2] == ["get", "secret"]:
    if a[2] != "corp-models-llmcreds" or not os.path.exists(spath):
        sys.stderr.write('Error from server (NotFound): secrets "%s" not found\n' % a[2]); sys.exit(1)
    if opt("-o"): print(open(spath).read())
    sys.exit(0)
s = json.load(open(spath)) if os.path.exists(spath) else None
if a[:2] == ["set", "data"]:
    k, f = opt("--from-file").split("=", 1)
    s["data"][k] = base64.b64encode(open(f, "rb").read()).decode()
    json.dump(s, open(spath, "w")); log("SETDATA"); sys.exit(0)
if a[0] == "annotate":
    ann = s["metadata"].setdefault("annotations", {})
    for x in a[3:]:
        if x.startswith("--"): continue
        if x.endswith("-") and "=" not in x: ann.pop(x[:-1], None)
        else: k, v = x.split("=", 1); ann[k] = v
    json.dump(s, open(spath, "w")); log("ANNOTATE " + " ".join(x for x in a[3:] if not x.startswith("--")))
    sys.exit(0)
if a[0] == "patch": log("PATCH"); sys.exit(0)
if a[:2] == ["rollout", "status"]: sys.exit(0)
if a[0] == "exec": print("200", end=""); sys.exit(0)
sys.stderr.write("fake oc: unhandled " + " ".join(a) + "\n"); sys.exit(1)
EOF
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH"

# ── state helpers ───────────────────────────────────────────────────
keyring() { printf '{"CUSTOM_CORP_API_KEY":"%s","CUSTOM_MAAS_API_KEY":"maas"}' "$1" > "$STATE/keyring.json"; }
DEF_ANN='{"crc-ols/rotated-at": "2026-11-23T22:04:09Z", "crc-ols/rotation-days": "30"}'
secret() {  # secret KEY [ANNOTATIONS_JSON]
  python3 -c "import base64,json,sys
print(json.dumps({'metadata':{'name':'corp-models-llmcreds','creationTimestamp':'2026-11-20T00:00:00Z',
 'annotations':json.loads(sys.argv[2])},'data':{'apitoken':base64.b64encode(sys.argv[1].encode()).decode()}}))" \
    "$1" "${2:-$DEF_ANN}" > "$STATE/secret.json"
}
ann() { python3 -c "import json;print(json.load(open('$STATE/secret.json'))['metadata']['annotations'].get('$1','-'))"; }
data() { python3 -c "import base64,json;print(base64.b64decode(json.load(open('$STATE/secret.json'))['data']['apitoken']).decode())"; }
reset() { rm -f "$STATE"/*; touch "$STATE/ols_up"; keyring KEYA; secret KEYA; }

PASS=0; FAIL=0
chk() {  # chk NAME EXPR
  if eval "$2"; then PASS=$((PASS+1)); echo "  ✅ $1"; else FAIL=$((FAIL+1)); echo "  ❌ $1"; echo "$OUT" | sed 's/^/     | /'; fi
}
# shellcheck disable=SC2034  # rc is read inside the eval'd chk expressions
run() { OUT=$("$@" 2>&1); rc=$?; }

echo "K1 key-sync-state.sh words"
reset;                              run bash "$SYNC"; chk "same"      '[[ "$OUT" == same ]]'
secret KEYB;                        run bash "$SYNC"; chk "different" '[[ "$OUT" == different ]]'
touch "$STATE/locked";              run bash "$SYNC"; chk "locked"    '[[ "$OUT" == locked ]]'
reset; echo '{}' > "$STATE/keyring.json"; run bash "$SYNC"; chk "no-key" '[[ "$OUT" == no-key ]]'
reset; rm "$STATE/secret.json";     run bash "$SYNC"; chk "no-secret" '[[ "$OUT" == no-secret ]]'
reset; rm "$STATE/ols_up";          run bash "$SYNC"; chk "error (cluster down)" '[[ "$OUT" == error ]]'

echo "R1 in sync, no flags -> CONVERGED"
reset; run bash "$ROT" corp-models --from-keyring --dry-run
chk "CONVERGED"  '[[ $rc -eq 0 && "$OUT" == *"already holds the goose keyring key"* && "$OUT" == *DRY_RUN_RESULT=CONVERGED* ]]'

echo "R2 in sync + --expires-at -> labels only"
reset; run bash "$ROT" corp-models --from-keyring --expires-at 2027-02-17 --dry-run
chk "dry-run PENDING metadata only" '[[ "$OUT" == *"metadata only"* && "$OUT" == *DRY_RUN_RESULT=PENDING* && "$OUT" != *"<rotated>"* ]]'
run bash "$ROT" corp-models --from-keyring --expires-at 2027-02-17
chk "apply: annotate only, no SETDATA/PATCH" '[[ $rc -eq 0 && "$(cat "$STATE/oc.log")" == "ANNOTATE crc-ols/expires-at=2027-02-17" ]]'
chk "rotated-at untouched" '[[ "$(ann crc-ols/rotated-at)" == 2026-11-23T22:04:09Z ]]'
run bash "$ROT" corp-models --from-keyring --expires-at 2027-02-17 --dry-run
chk "re-run CONVERGED" '[[ "$OUT" == *DRY_RUN_RESULT=CONVERGED* ]]'

echo "R3 keyring differs -> rotate even inside the window"
reset; keyring KEYNEW
run bash "$ROT" corp-models --from-keyring --dry-run
chk "dry-run PENDING with <rotated>" '[[ "$OUT" == *"different key"* && "$OUT" == *"<rotated>"* && "$OUT" == *DRY_RUN_RESULT=PENDING* ]]'
run bash "$ROT" corp-models --from-keyring --expires-at 2027-05-01
chk "apply: SETDATA + PATCH" 'grep -q SETDATA "$STATE/oc.log" && grep -q PATCH "$STATE/oc.log"'
chk "secret now KEYNEW, expires-at set" '[[ "$(data)" == KEYNEW && "$(ann crc-ols/expires-at)" == 2027-05-01 ]]'
rm -f /tmp/corp-models-llmcreds.bak.*.yaml

echo "R4 rotation without --expires-at removes the old date"
reset; secret KEYA '{"crc-ols/rotated-at": "2026-11-23T22:04:09Z", "crc-ols/rotation-days": "30", "crc-ols/expires-at": "2027-02-17"}'
keyring KEYNEW; run bash "$ROT" corp-models --from-keyring
chk "expires-at removed + hint" '[[ "$(ann crc-ols/expires-at)" == - && "$OUT" == *"belonged to the previous key"* ]]'
rm -f /tmp/corp-models-llmcreds.bak.*.yaml

echo "R5 expires-at wins over rotation-days in the dry-run window"
reset; secret KEYA '{"crc-ols/rotated-at": "2026-01-01T00:00:00Z", "crc-ols/rotation-days": "30", "crc-ols/expires-at": "2099-01-01"}'
run bash "$ROT" corp-models --dry-run
chk "CONVERGED before expiry" '[[ "$OUT" == *"before it expires (2099-01-01)"* && "$OUT" == *CONVERGED* ]]'

echo "R6 usage guards"
run bash "$ROT" corp-models --expires-at 2027-02-30 --dry-run; chk "bad date exit 2" '[[ $rc -eq 2 ]]'
run bash "$ROT" corp-models --stamp-only --dry-run;            chk "stamp-only w/o labels exit 2" '[[ $rc -eq 2 ]]'
reset; run bash "$ROT" corp-models --stamp-only --expires-at 2027-02-17
chk "stamp-only --expires-at: annotate only" '[[ $rc -eq 0 && "$(cat "$STATE/oc.log")" == "ANNOTATE crc-ols/expires-at=2027-02-17" ]]'

echo "S1 store-key.sh: CRC down -> reminder, exit 0"
reset; rm "$STATE/ols_up"
run bash "$STORE" --key KEYNEW --model m1 --expires-at 2027-05-01
chk "stored, not synced, hint" '[[ $rc -eq 0 && "$OUT" == *"OLS NOT synced"* && "$OUT" == *"--expires-at 2027-05-01"* ]]'
chk "keyring has KEYNEW, MAAS kept" 'grep -q KEYNEW "$STATE/keyring.json" && grep -q CUSTOM_MAAS_API_KEY "$STATE/keyring.json"'

echo "S2 store-key.sh: CRC up -> OLS synced"
reset; run bash "$STORE" --key KEYNEW --model m1 --expires-at 2027-05-01
chk "synced" '[[ $rc -eq 0 && "$OUT" == *"uses the same key as goose"* && "$(data)" == KEYNEW && "$(ann crc-ols/expires-at)" == 2027-05-01 ]]'
rm -f /tmp/corp-models-llmcreds.bak.*.yaml

echo "S3 store-key.sh: same key again -> labels only, no restart"
reset; run bash "$STORE" --key KEYA --model m1
chk "no SETDATA/PATCH" '[[ $rc -eq 0 && ! -s "$STATE/oc.log" ]]'

echo "S4 store-key.sh: --no-ols-sync"
reset; run bash "$STORE" --key KEYNEW --model m1 --bogus-flag 2>/dev/null; chk "unknown flag exit 2" '[[ $rc -eq 2 ]]'
reset; run bash "$STORE" --key KEYNEW --model m1 --no-ols-sync
chk "skipped, secret unchanged" '[[ $rc -eq 0 && "$OUT" == *"OLS sync skipped"* && "$(data)" == KEYA ]]'

echo "S5 store-key.sh: sync fails -> exit 5 (key kept for goose)"
reset; run env FAKE_HTTP=500 bash "$STORE" --key KEYNEW --model m1 --no-validate
chk "exit 5" '[[ $rc -eq 5 && "$OUT" == *"key IS stored for goose"* ]]'

echo "S6 store-key.sh: bad --expires-at rejected before prompting"
run bash "$STORE" --expires-at 17-02-2027; chk "exit 2" '[[ $rc -eq 2 ]]'

echo ""
echo "=== $PASS passed, $FAIL failed ==="
[[ $FAIL -eq 0 ]]
