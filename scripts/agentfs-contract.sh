#!/usr/bin/env bash
# agentfs-contract.sh — single source of truth for external names AgentFS
# depends on. Source it; do not execute it:
#   source "$HOME/.agents/scripts/agentfs-contract.sh"
# Lint: bash ~/.agents/scripts/agentfs-contract-lint.sh (no literal copies
# of these names in plugins/, scripts/, skills/ code).
#
# Group: Contract & sync
#
# KGM (Knowledge Graph Memory) extension
#   goose names MCP tools <prefix>__<tool>. The prefix comes from the
#   extension's `name` field, NOT its config key: lowercased, whitespace
#   removed, characters outside [a-z0-9_-] replaced by '_'. Verified
#   2026-11-17 on goose 1.59.2: key 'kgmkey' + name 'Probe Name Field' ->
#   probenamefield__search_nodes; name 'KGM-Test_2 x.y' -> kgm-test_2x_y__.
#   Renaming the display name therefore renames every KGM tool.

export KGM_EXT_KEY="knowledgegraphmemory"     # config.yaml: extensions.<key>
export KGM_EXT_NAME="Knowledge Graph Memory"  # extensions.<key>.name -> tool prefix

# kgm_tool_prefix [NAME] — the tool prefix goose derives from an extension name.
kgm_tool_prefix() {
  local n="${1-$KGM_EXT_NAME}"
  n="${n,,}"
  n="${n//[[:space:]]/}"
  printf '%s' "${n//[^a-z0-9_-]/_}"
}

KGM_TOOL_PREFIX="$(kgm_tool_prefix)"
KGM_SEARCH_TOOL="${KGM_TOOL_PREFIX}__search_nodes"
export KGM_TOOL_PREFIX KGM_SEARCH_TOOL

# Managed index marker (index maintenance)
#   A managed (generated) index.md carries a line starting with this
#   prefix. Generators write it (agentfs-setup regen-indexes.py,
#   regen-skill-index.py); post-write.sh, post-edit.sh, pre-push-scan.sh,
#   the post-write-enforce plugin and agentfs-eval B1 skip only marked
#   index.md files. Unmarked index.md is hand-maintained and is logged.
#   Python reads this value through scripts/agentfs_contract.py, which
#   parses this file — keep the `export NAME="value"` form.
export AGENTFS_INDEX_MARKER="<!-- agentfs:generated"

# agentfs_is_managed_index FILE — 0 when FILE exists and carries the marker.
agentfs_is_managed_index() {
  [[ -n "${AGENTFS_INDEX_MARKER:-}" && -f "${1:-}" ]] && grep -qF -- "$AGENTFS_INDEX_MARKER" "$1"
}
