#!/usr/bin/env bash
# post-edit.sh — Post-edit checks and audit trail verification for AgentFS.
#
# Run after editing any file under .agents/ (either scope).
# Handles structural integrity (indexes, anchors) AND detects
# unlogged modifications (log drift) to catch missed Post-Write
# rule obligations.
#
# Usage: bash post-edit.sh [--user] [--project] [--all]
#   --user     Check USER scope (~/.agents/) only
#   --project  Check PROJECT scope (./.agents/) only
#   --all      Check both scopes (default)
#
# What it does:
#   1. Regenerate managed indexes via regen-indexes.py (skills/,
#      knowledge/, plugins/, scripts/ — whichever exist in scope)
#   2. Validate log.md comment-line anchors
#   3. Detect unlogged skill modifications (log drift)
#   4. Report results
#
# Exit codes:
#   0 = all checks passed
#   1 = issues found (reported on stdout)

set -euo pipefail

# Source trace library if available
if [[ -f "$HOME/.agents/scripts/trace-lib.sh" ]]; then
  source "$HOME/.agents/scripts/trace-lib.sh"
else
  trace_step() { echo "[trace] $*" >&2; }
fi

# ── Parse args ─────────────────────────────────────────────────────
CHECK_USER=false
CHECK_PROJECT=false

case "${1:-}" in
  --user)    CHECK_USER=true ;;
  --project) CHECK_PROJECT=true ;;
  --all|'')  CHECK_USER=true; CHECK_PROJECT=true ;;
  *) echo "Usage: bash post-edit.sh [--user] [--project] [--all]"; exit 1 ;;
esac

ISSUES=0
ACTIONS=0

info()  { echo "  ✅ $*"; }
warn()  { echo "  ⚠️  $*"; ISSUES=$((ISSUES + 1)); }
action() { echo "  🔧 $*"; ACTIONS=$((ACTIONS + 1)); }

# ── Managed (L1 collection) index regeneration ─────────────────────
# One dispatcher owns every managed index: skills/, knowledge/,
# plugins/, scripts/ (regen-indexes.py registry). Each managed index
# ends with the agentfs:generated marker and is written only when its
# content changes. Root index.md and knowledge bundle internals are
# hand-maintained (unmarked) and are not touched here.
regen_managed_indexes() {
  local agents_root="$1"
  local scope_label="$2"

  [[ -d "$agents_root" ]] || return 0
  echo "[$scope_label] Regenerating managed indexes (regen-indexes.py)..."
  local script_dir out
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  out="$(python3 "${script_dir}/regen-indexes.py" "$agents_root" 2>&1 || true)"
  [[ -n "$out" ]] && echo "$out"
  # L0 root index is hand-maintained: surface its lint findings as issues
  if grep -q 'root index:' <<<"$out"; then
    warn "[$scope_label] Root index.md gaps — edit it by hand, then run post-write.sh on it"
  fi
}

# ── Knowledge index audit ──────────────────────────────────────────
# Regeneration moved to regen-indexes.py; this audits the bundles for
# missing/broken entries.
audit_knowledge_index() {
  local knowledge_root="$1"
  local scope_label="$2"

  if [[ ! -d "$knowledge_root" ]]; then
    return
  fi

  # Count bundles (directories with index.md)
  local bundle_count=0
  for d in "$knowledge_root"/*/; do
    [[ -f "${d}index.md" ]] && bundle_count=$((bundle_count + 1))
  done

  if [[ $bundle_count -eq 0 ]]; then
    return
  fi

  # Audit for missing/broken entries
  local audit_script
  audit_script="${HOME}/.agents/skills/okf-bundle-index/scripts/audit-index.sh"
  if [[ ! -f "$audit_script" ]]; then
    info "[$scope_label/knowledge] Skipping audit (okf-bundle-index skill not installed)"
    return
  fi

  # Read-only audit of the top-level index AND every bundle / sub-bundle
  # index (L2 is owned by the okf skills — detected here, never rewritten).
  # Reserved directories (okf-bundle-index RESERVED) and dot-paths skipped.
  echo "[$scope_label] Auditing knowledge indexes ($bundle_count bundles, recursive)..."

  local idx d r audit_output broken missing findings="" dir_count=0
  while IFS= read -r idx; do
    r="${idx#"$knowledge_root"}"
    [[ "$r" =~ /\. ]] && continue
    [[ "$r" =~ /(assets|samples|references|scripts|templates|archive)/ ]] && continue
    d="$(dirname "$idx")"
    dir_count=$((dir_count + 1))
    audit_output="$(bash "$audit_script" "$d" 2>&1 || true)"
    # Lines between '--- BROKEN LINKS ---' and the next '--- ' heading
    # (audit-index.sh ≥ okf-bundle-index 1.5.1 skips external URLs itself)
    broken="$(awk '/^--- BROKEN LINKS ---/{s=1;next} /^--- /{s=0} s && NF && $0!="(none)"' <<<"$audit_output")"
    missing="$(grep -E '^(CONCEPT|SUB-BUNDLE)\|' <<<"$audit_output" | cut -d'|' -f2 || true)"
    r="knowledge${d#"$knowledge_root"}/"
    [[ -n "$broken" ]]  && findings+="    $r broken link(s): $(paste -sd' ' <<<"$broken")\n"
    [[ -n "$missing" ]] && findings+="    $r missing entr(y/ies): $(paste -sd' ' <<<"$missing")\n"
  done < <(find "$knowledge_root" -name index.md -type f | sort)

  if [[ -n "$findings" ]]; then
    warn "[$scope_label/knowledge] Index gaps found — run: load_skill(name: \"okf-bundle-index\")"
    echo -e "$findings" | sed '/^$/d' | head -20
  else
    info "[$scope_label/knowledge] All $dir_count knowledge indexes complete ($bundle_count bundles)"
  fi
}

# ── Log.md comment-line validation ─────────────────────────────────
check_log_anchor() {
  local log_file="$1"
  local scope_label="$2"

  if [[ ! -f "$log_file" ]]; then
    return
  fi

  # Check for comment line
  if ! head -3 "$log_file" | grep -q '<!-- Append-only'; then
    warn "[$scope_label] $log_file missing comment-line anchor"
  else
    info "[$scope_label] $log_file has comment-line anchor"
  fi
}

# ── Log drift detection ────────────────────────────────────────────
# Compares latest file modification time in each skill directory
# against the latest log entry timestamp. Warns if a skill has files
# newer than the last log entry, indicating a missed post-write.sh call.
check_log_drift() {
  local skills_root="$1"
  local log_file="$2"
  local scope_label="$3"

  if [[ ! -d "$skills_root" ]] || [[ ! -f "$log_file" ]]; then
    return
  fi

  # Extract the latest log timestamp as epoch seconds
  # Log format: ## YYYY-MM-DD HH:MM
  local latest_log_ts=0
  local latest_log_line
  latest_log_line="$(grep -m1 '^## [0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}' "$log_file" || true)"
  if [[ -n "$latest_log_line" ]]; then
    local log_datetime
    log_datetime="$(echo "$latest_log_line" | sed 's/^## //')"
    latest_log_ts="$(date -d "$log_datetime" '+%s' 2>/dev/null || echo 0)"
  fi

  if [[ "$latest_log_ts" -eq 0 ]]; then
    return  # Can't parse log timestamps — skip drift check
  fi

  # Check each skill directory
  for skill_dir in "$skills_root"/*/; do
    [[ -f "${skill_dir}SKILL.md" ]] || continue

    local skill_name
    skill_name="$(basename "$skill_dir")"

    # Find the latest modification time across all files in the skill
    local latest_file_ts=0
    local latest_file=""
    while IFS= read -r line; do
      local file_ts file_path
      # %T@ gives fractional epoch — truncate to integer
      file_ts="$(echo "$line" | cut -d'.' -f1)"
      file_path="$(echo "$line" | sed 's/^[^ ]* //')"
      if [[ "$file_ts" -gt "$latest_file_ts" ]]; then
        latest_file_ts="$file_ts"
        latest_file="$file_path"
      fi
    done < <(find "$skill_dir" -type f ! -name 'index.md' -printf '%T@ %p\n' 2>/dev/null)

    if [[ "$latest_file_ts" -eq 0 ]]; then
      continue
    fi

    # Allow 120-second grace period (log entry may be written slightly
    # before the last file touch during the same post-write cycle)
    local drift_threshold=$((latest_log_ts + 120))

    if [[ "$latest_file_ts" -gt "$drift_threshold" ]]; then
      local file_time log_time
      file_time="$(date -d "@$latest_file_ts" '+%Y-%m-%d %H:%M:%S')"
      log_time="$(date -d "@$latest_log_ts" '+%Y-%m-%d %H:%M')"
      warn "[$scope_label] Log drift: $skill_name/ has file modified at $file_time but latest log entry is $log_time"
      echo "    File: $(basename "$latest_file")"
    fi
  done
}

# ── Main ───────────────────────────────────────────────────────────
echo "=== AgentFS Post-Edit Check ==="
echo

if $CHECK_USER; then
  USER_ROOT="${HOME}/.agents"
  if [[ -d "$USER_ROOT" ]]; then
    echo "[USER] Checking ~/.agents/"
    regen_managed_indexes "$USER_ROOT" "USER"
    audit_knowledge_index "$USER_ROOT/knowledge" "USER"
    # Conditional KGM reindex (only when KGM extension is enabled)
    KGM_REINDEX="$USER_ROOT/skills/goose-kgm/scripts/reindex-kgm.sh"
    if [[ -f "$KGM_REINDEX" ]]; then
      bash "$KGM_REINDEX" --check-enabled 2>/dev/null || true
    fi
    check_log_anchor "$USER_ROOT/log.md" "USER"
    check_log_anchor "$USER_ROOT/knowledge/log.md" "USER/knowledge"
    check_log_drift "$USER_ROOT/skills" "$USER_ROOT/log.md" "USER"
    echo
  fi
fi

if $CHECK_PROJECT; then
  PROJECT_ROOT="./.agents"
  if [[ -d "$PROJECT_ROOT" ]]; then
    echo "[PROJECT] Checking ./.agents/"
    regen_managed_indexes "$PROJECT_ROOT" "PROJECT"
    check_log_anchor "./.agents/log.md" "PROJECT"
    check_log_drift "$PROJECT_ROOT/skills" "./.agents/log.md" "PROJECT"
    echo
  fi
fi

# ── Summary ────────────────────────────────────────────────────────
echo "=== Summary ==="
if [[ $ISSUES -eq 0 ]]; then
  echo "  ✅ All checks passed."
else
  echo "  ⚠️  $ISSUES issue(s) found."
fi
echo
echo "Reminder: If you modified a skill, run:"
echo "  bash ~/.agents/skills/agentfs-setup/scripts/merge-changelog-entry.sh <skill-path>/CHANGELOG.md <version> \"<description>\""
echo "  bash ~/.agents/skills/agentfs-setup/scripts/merge-log-entry.sh <scope-log.md> \"- <entry>\""

exit $( [[ $ISSUES -eq 0 ]] && echo 0 || echo 1 )
