#!/usr/bin/env bash
# post-write-enforce: detect writes to .agents/ paths and set pending flag.
# Called by AfterFileEdit (matcher: .agents/) and PostToolUse (matcher: ^write$).
#
# Exempt files: log.md, CHANGELOG.md, and index.md files that carry the
# agentfs:generated marker (managed indexes). Unmarked index.md is flagged.
set -euo pipefail

payload="$(cat)"
session_id="$(printf '%s' "$payload" | jq -r '.session_id')"
event="$(printf '%s' "$payload" | jq -r '.event // ""')"

# Get the file path from the event
file_path=""
if [[ "$event" == "AfterFileEdit" ]]; then
  # AfterFileEdit: path is in tool_input
  file_path="$(printf '%s' "$payload" | jq -r '.tool_input.path // ""')"
elif [[ "$event" == "PostToolUse" ]]; then
  # PostToolUse for write tool: path is in tool_input
  file_path="$(printf '%s' "$payload" | jq -r '.tool_input.path // ""')"
fi

# Only flag if path contains .agents/
case "$file_path" in
  *.agents/*) ;;
  *) exit 0 ;;
esac

# Managed-index marker: single source in agentfs-contract.sh. If it cannot
# be sourced, nothing counts as managed (fail closed: every index.md logged).
source "$HOME/.agents/scripts/agentfs-contract.sh" 2>/dev/null || true
type agentfs_is_managed_index >/dev/null 2>&1 || agentfs_is_managed_index() { return 1; }

# Exempt self-referential files, and index.md only when auto-generated
# (1.7.0: carries the agentfs:generated marker; unmarked = hand-maintained)
basename="$(basename "$file_path")"
case "$basename" in
  log.md|CHANGELOG.md) exit 0 ;;
  index.md)
    if agentfs_is_managed_index "$file_path"; then
      exit 0
    fi
    ;;
esac

# Set pending flag
flag_dir="/tmp/goose-postwrite"
mkdir -p "$flag_dir"
echo "$file_path" >> "${flag_dir}/${session_id}"
