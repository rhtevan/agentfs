#!/usr/bin/env bash
# fix-addon-csr.test.sh — Offline regression test for fix-addon-csr.sh. A stateful fake `oc` on PATH
# replays the 2026-12-21 hypershift-addon CSR-cap deadlock and its edge cases. Never touches a cluster.
# Usage: bash fix-addon-csr.test.sh        Exit: 0 all pass · 1 any fail
set -uo pipefail
F="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/fix-addon-csr.sh"
H=$(mktemp -d /tmp/fix-addon-csr-test.XXXXXX); trap 'rm -rf "$H"' EXIT
mkdir -p "$H/bin"
cat > "$H/bin/oc" <<'EOF'
#!/usr/bin/env bash
S=$STATE; a="$*"
cond() { printf '{"status":{"namespace":"open-cluster-management-agent-addon","conditions":[{"type":"ClusterCertificateRotated","status":"%s","message":"%s"}],"registrations":[{"type":"kubeClient","kubeClient":{"subject":{"user":"system:open-cluster-management:cluster:local-cluster:addon:hypershift-addon:agent:l9kkc"}}}]}}' "$(cat "$S/rot")" "$(cat "$S/msg")"; }
case "$a" in
  whoami) echo kubeadmin ;;
  "get managedclusteraddon"*) [ -f "$S/noaddon" ] && exit 1; cond ;;
  "get secret"*) [ -f "$S/secret" ] ;;
  "get csr"*"-o json") n=$(cat "$S/csr"); printf '{"items":['; for ((i=0;i<n;i++)); do ((i)) && printf ','; printf '{}'; done; printf ']}' ;;
  "get csr"*"--no-headers") n=$(cat "$S/csr"); for ((i=1;i<=n;i++)); do echo "csr$i"; done ;;
  "get deploy"*) r=0; [ -f "$S/secret" ] && r=1; printf '{"items":[{"metadata":{"name":"hypershift-addon-agent"},"spec":{"replicas":1,"template":{"spec":{"volumes":[{"secret":{"secretName":"hypershift-addon-hub-kubeconfig"}}]}}},"status":{"updatedReplicas":%s,"readyReplicas":%s}}]}' $r $r ;;
  "get pods"*) n=$(cat "$S/mgrs"); printf '{"items":['; for ((i=0;i<n;i++)); do ((i)) && printf ','; printf '{"metadata":{"name":"hypershift-addon-manager-x%d"},"status":{"phase":"Running"}}' $i; done; printf ']}' ;;
  "delete csr"*) echo "deleted $(cat "$S/csr") csr"; echo DELETED >> "$S/actions"
                 if [ "$(cat "$S/heal")" = yes ]; then echo 1 > "$S/csr"; touch "$S/secret"; echo True > "$S/rot"; echo ok > "$S/msg"; else echo 0 > "$S/csr"; fi ;;
  *) echo "SHIM-UNHANDLED: $a" >&2; exit 9 ;;
esac
EOF
chmod +x "$H/bin/oc"

setup() { # name csr_count managers [rot_msg] [heal]
  STATE="$H/s-$1"; export STATE; mkdir -p "$STATE"; echo "$2" > "$STATE/csr"; echo "$3" > "$STATE/mgrs"
  echo False > "$STATE/rot"; echo "${4-Stop creating csr since there are too many csr created already on hub}" > "$STATE/msg"
  echo "${5:-yes}" > "$STATE/heal"; : > "$STATE/actions"; }
# shellcheck disable=SC2034  # rc is read inside the eval'd chk expressions
run() { PATH="$H/bin:$PATH" bash "$F" "$@" > "$STATE/out" 2>&1; rc=$?; }
pass=0; fail=0
chk() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; sed 's/^/     /' "$STATE/out"; fail=$((fail+1)); fi; }
deleted() { grep -q DELETED "$STATE/actions"; }

setup S1 10 1; run --check
chk "S1 deadlock --check → PENDING, exit 0, no delete" '[ $rc = 0 ] && grep -q DRY_RUN_RESULT=PENDING "$STATE/out" && ! deleted'
run --wait-secs 30
chk "S1 apply → one delete, Done, CSRs now 1" '[ $rc = 0 ] && grep -q "✅ Done." "$STATE/out" && [ "$(grep -c DELETED "$STATE/actions")" = 1 ] && grep -q "CSRs now: 1" "$STATE/out"'
run --check
chk "S1 after fix --check → CONVERGED" '[ $rc = 0 ] && grep -q DRY_RUN_RESULT=CONVERGED "$STATE/out"'

setup S2 10 2; run
chk "S2 two managers (upgrade overlap) → wait, exit 1, no delete" '[ $rc = 1 ] && grep -q "2 hypershift-addon-manager pods" "$STATE/out" && ! deleted'

setup S3 3 1 "some other error"; run --check
chk "S3 under cap, other error → UNKNOWN, exit 1, no delete" '[ $rc = 1 ] && grep -q DRY_RUN_RESULT=UNKNOWN "$STATE/out" && ! deleted'
run
chk "S3 apply refuses too" '[ $rc = 1 ] && ! deleted'

setup S4 10 1 "" no; run --wait-secs 0
chk "S4 klusterlet does not heal → Not converged, exit 1" '[ $rc = 1 ] && grep -q "Not converged" "$STATE/out" && deleted'

setup S5 8 1; touch "$STATE/secret"; echo True > "$STATE/rot"; echo ok > "$STATE/msg"; run --check
chk "S5 healthy at 8 CSRs → CONVERGED + near-cap warning, no delete" '[ $rc = 0 ] && grep -q CONVERGED "$STATE/out" && grep -q "close to the cap" "$STATE/out" && ! deleted'

setup S6 0 1; touch "$STATE/noaddon"; run --check
chk "S6 addon not found → UNKNOWN, exit 1" '[ $rc = 1 ] && grep -q DRY_RUN_RESULT=UNKNOWN "$STATE/out"'

for o in "$H"/s-*/out; do grep -h SHIM-UNHANDLED "$o" && fail=$((fail+1)); done
echo "=== $pass passed, $fail failed ==="
[ "$fail" = 0 ]
