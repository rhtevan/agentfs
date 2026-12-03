#!/usr/bin/env bash
# agentfs-contract-lint.sh — fail if a contract name is hardcoded outside
# scripts/agentfs-contract.sh. Scans code only under plugins/, scripts/,
# skills/ of ~/.agents (or $1). Docs may mention names.
#   KGM extension key   : *.sh, *.json
#   managed index marker: *.sh, *.json, *.py (tests excluded — fixtures
#                         must write the literal marker they assert on)
# Exit: 0 clean, 1 literal copies found, 2 contract file missing.
#
# Group: Contract & sync
set -uo pipefail
ROOT="${1:-$HOME/.agents}"
CONTRACT="$ROOT/scripts/agentfs-contract.sh"
[[ -f "$CONTRACT" ]] || { echo "[contract-lint] ❌ missing $CONTRACT"; exit 2; }
# shellcheck source=/dev/null
source "$CONTRACT"
hits=$(cd "$ROOT" && grep -rnF "$KGM_EXT_KEY" --include='*.sh' --include='*.json' plugins scripts skills 2>/dev/null \
  | grep -v '^scripts/agentfs-contract\.sh:' || true)
if [[ -n "$hits" ]]; then
  echo "[contract-lint] ❌ hardcoded KGM name '$KGM_EXT_KEY' (use \$KGM_EXT_KEY / \$KGM_TOOL_PREFIX / \$KGM_SEARCH_TOOL from scripts/agentfs-contract.sh):"
  echo "$hits" | sed 's/^/  /'
  exit 1
fi
hits=$(cd "$ROOT" && grep -rnF --include='*.sh' --include='*.json' --include='*.py' -e "$AGENTFS_INDEX_MARKER" plugins scripts skills 2>/dev/null \
  | grep -v '^scripts/agentfs-contract\.sh:' | grep -vE '(^|/)tests/|(^|/)test-[^/:]*:' || true)
if [[ -n "$hits" ]]; then
  echo "[contract-lint] ❌ hardcoded managed-index marker (use \$AGENTFS_INDEX_MARKER / agentfs_is_managed_index, or agentfs_contract.INDEX_MARKER in Python):"
  echo "$hits" | sed 's/^/  /'
  exit 1
fi
echo "[contract-lint] ✅ no hardcoded contract names"
