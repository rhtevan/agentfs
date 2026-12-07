#!/usr/bin/env bash
# test.sh — run bpmn-lint against bundled fixtures and compare exit codes and rule hits
# Usage: bash test.sh
set -uo pipefail

SKILL_VERSION="1.0.0"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FIX="$HERE/../tests"

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "bpmn-lint" "$SKILL_VERSION" 2>/dev/null || true

PASS=0
FAIL=0

# expect <test-id> <expected-rc> <required-rules (space separated, may be empty)> <args...>
expect() {
  local id="$1" want="$2" rules="$3"
  shift 3
  local out rc=0
  out="$(bash "$HERE/lint.sh" "$@" 2>&1)" || rc=$?
  local ok=1
  [[ "$rc" == "$want" ]] || ok=0
  for r in $rules; do
    grep -q " $r " <<<"$out" || ok=0
  done
  if [[ $ok == 1 ]]; then
    echo "✅ $id rc=$rc ${rules:+rules=[$rules]}"
    PASS=$((PASS + 1))
  else
    echo "❌ $id rc=$rc (want $want) ${rules:+rules=[$rules]}"
    sed 's/^/     /' <<<"$out"
    FAIL=$((FAIL + 1))
  fi
  trace_step "$((PASS + FAIL))" "$id" "$([[ $ok == 1 ]] && echo 0 || echo 1)" "rc=$rc" 2>/dev/null || true
}

expect T1-good-bpmn    0 ""            "$FIX/good.bpmn"
expect T2-bad-bpmn     1 "T1 T2 E1 E2" "$FIX/bad.bpmn"
expect T3-good-drawio  0 ""            "$FIX/good.drawio"
expect T4-bad-drawio   1 "T1 T2 E1"    "$FIX/bad.drawio"
expect T5-usage        2 ""
expect T6-not-bpmn     2 ""            "$HERE/lint.sh"
expect T7-multi-file   1 ""            "$FIX/good.bpmn" "$FIX/bad.drawio"

echo "Results: $PASS passed, $FAIL failed"
trace_end 2>/dev/null || true
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
