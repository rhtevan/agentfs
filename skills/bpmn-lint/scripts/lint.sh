#!/usr/bin/env bash
# lint.sh — trace-instrumented wrapper around bpmn_lint.py
# Usage: bash lint.sh FILE [FILE ...]
set -uo pipefail

SKILL_VERSION="1.0.0"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "bpmn-lint" "$SKILL_VERSION" 2>/dev/null || true

if [[ $# -lt 1 ]]; then
  echo "❌ usage: bash lint.sh FILE [FILE ...]   (.bpmn XML or .drawio)"
  trace_step 1 "args" 2 "missing file argument" 2>/dev/null || true
  trace_end 2>/dev/null || true
  exit 2
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "❌ python3 not found on PATH"
  trace_step 1 "python3" 1 "missing" 2>/dev/null || true
  trace_end 2>/dev/null || true
  exit 1
fi
trace_step 1 "args" 0 "files=$#" 2>/dev/null || true

# bpmn_lint.py already returns the 0/1/2 contract; pass it through unchanged
RC=0
python3 "$HERE/bpmn_lint.py" "$@" || RC=$?
trace_step 2 "lint" "$RC" "files=$#" 2>/dev/null || true
trace_end 2>/dev/null || true
exit "$RC"
