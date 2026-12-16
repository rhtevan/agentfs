#!/usr/bin/env bash
# sop-lib-gates.test.sh — unit test for the shared SOP gates (no cluster, no oc).
# Covers: params check, need_pass, dry_check, finish, wait_until (pl-lib), passed_after (op-lib), approve.
# Run: bash scripts/tests/sop-lib-gates.test.sh   → "N/N PASS", exit 0 (exit 1 on any failure).
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/sop"; cp "$SRC/sop-lib.sh" "$SRC/pl-lib.sh" "$SRC/op-lib.sh" "$T/sop/"
printf 'CLUSTER_NAME=testhub\n' >"$T/opp-hub.params.env"
pass=0; fail=0
# run_case <name> <expected rc> <stdout/stderr regex or ""> <bash snippet run after sourcing sop-lib with args $ARGS>
run_case() { local name=$1 want=$2 re=$3 code=$4 out rc
  out=$(cd "$T" && SITE_PARAMS="${PARAMS:-$T/opp-hub.params.env}" bash -c "source sop/sop-lib.sh ${ARGS:-}; source sop/pl-lib.sh; source sop/op-lib.sh; $code" 2>&1 </dev/null); rc=$?
  if [[ $rc == "$want" && ( -z $re || $out =~ $re ) ]]; then pass=$((pass+1)); echo "  PASS $name"
  else fail=$((fail+1)); echo "  FAIL $name (rc=$rc want=$want) output: ${out//$'\n'/ | }"; fi
  : >"$T/sop-state.log"; }
: >"$T/sop-state.log"

PARAMS=$T/missing.env run_case "missing params file → STOP, exit 2" 2 "STOP: params file" "true"
run_case "need_pass: step never ran → STOP, exit 1" 1 "STOP: step X-01 has not passed yet" "need_pass X-01; echo reached"
run_case "need_pass: only a FAIL line → STOP, exit 1" 1 "STOP: step X-01" "echo 'X-01 FAIL 2026 c1' >>\$STATE_FILE; need_pass X-01"
run_case "need_pass: PASS line → continues" 0 "^reached$" "echo 'X-01 PASS 2026 c1' >>\$STATE_FILE; need_pass X-01; echo reached"
ARGS=--dry-run run_case "dry_check --dry-run, not passed → PENDING, stops" 0 "^DRY_RUN_RESULT=PENDING$" "dry_check X-02; echo reached"
ARGS=--dry-run run_case "dry_check --dry-run, passed → CONVERGED, stops" 0 "^DRY_RUN_RESULT=CONVERGED$" "echo 'X-02 PASS 2026 c1' >>\$STATE_FILE; dry_check X-02; echo reached"
run_case "dry_check without --dry-run → continues" 0 "^reached$" "dry_check X-02; echo reached"
run_case "finish, no FAIL → PASS line recorded" 0 "==> PASS X-03" "ok fine; finish X-03; grep -q '^X-03 PASS ' \$STATE_FILE"
run_case "finish after bad → exit 1, FAIL line recorded" 1 "1 check\(s\) failed" "bad broken; finish X-03; echo reached"
run_case "wait_until: true at once → 0" 0 "" "s=\$SECONDS; wait_until 5 1 true; ((SECONDS - s < 2))"
run_case "wait_until: never true → 1 after timeout" 0 "" "s=\$SECONDS; if wait_until 2 1 false; then exit 9; fi; ((SECONDS - s >= 2))"
run_case "wait_until: true on 3rd call → 0" 0 "" "n=0; f() { n=\$((n+1)); ((n >= 3)); }; wait_until 10 1 f && ((n == 3))"
run_case "passed_after: B after A → true" 0 "" "printf 'A PASS 1\nB PASS 2\n' >>\$STATE_FILE; passed_after A B"
run_case "passed_after: A re-run after B, or B missing → false" 0 "" "printf 'B PASS 1\nA PASS 2\n' >>\$STATE_FILE; ! passed_after A B && ! passed_after A C"
SOP_APPROVE=X-04:testhub run_case "approve: SOP_APPROVE matches → APPROVED line" 0 "" "approve X-04 'wipe disks' 2>/dev/null; grep -q '^X-04 APPROVED ' \$STATE_FILE"
SOP_APPROVE=X-04:otherhub run_case "approve: wrong cluster, no input → STOP, exit 1" 1 "STOP: X-04 not approved" "approve X-04 'wipe disks'; echo reached"

echo "$pass/$((pass + fail)) PASS"
((fail == 0))
