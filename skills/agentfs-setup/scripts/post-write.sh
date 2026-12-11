#!/usr/bin/env bash
# post-write.sh — Single-call post-write orchestrator for AgentFS files.
#
# Replaces the manual 4-step sequence (merge-log, merge-changelog,
# post-edit, link check) with one invocation per modified file.
#
# Usage:
#   bash post-write.sh <modified-file> "<description>" [--version <ver>] [--deleted]
#
# Arguments:
#   modified-file   Path to the file that was written/edited (or deleted)
#   description     What changed (will be bullet-prefixed if not already)
#   --version <ver> Optional: version string for skill changelog entry
#   --deleted       File was deleted — skip existence checks and changelog;
#                   log, then run post-edit (managed indexes drop the row)
#
# Behaviour:
#   1. Detects scope (USER vs PROJECT vs knowledge bundle)
#   2. Calls merge-log-entry.sh for the correct log(s)
#   3. Calls merge-changelog-entry.sh if file is under skills/*/ and --version given
#   4. Calls post-edit.sh for the detected scope
#
# Self-referential files (log.md, CHANGELOG.md) are skipped to avoid
# infinite loops. index.md is skipped only when it carries the
# agentfs:generated marker (managed index); unmarked ones are logged.
#
# Exit codes:
#   0 = success
#   1 = error (bad args, path not under .agents/)

set -euo pipefail

# Source trace library if available
if [[ -f "$HOME/.agents/scripts/trace-lib.sh" ]]; then
  source "$HOME/.agents/scripts/trace-lib.sh"
else
  trace_step() { echo "[trace] $*" >&2; }
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Parse args ─────────────────────────────────────────────────────
MODIFIED_FILE="${1:?Usage: post-write.sh <modified-file> \"<description>\" [--version <ver>]}"
DESCRIPTION="${2:?Usage: post-write.sh <modified-file> \"<description>\" [--version <ver>]}"
VERSION=""
DELETED=false

shift 2
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="${2:?--version requires a value}"; shift 2 ;;
    --deleted) DELETED=true; shift ;;
    *) echo "[post-write] Unknown arg: $1"; exit 1 ;;
  esac
done

# ── Normalize path ─────────────────────────────────────────────────
# Resolve to absolute for reliable prefix matching
ABS_FILE="$(realpath -m "$MODIFIED_FILE")"
USER_ROOT="$(realpath -m "${HOME}/.agents")"
# PROJECT_ROOT: the nearest ancestor of the file named .agents, so the call
# works from any cwd (e.g. run from inside .agents/memories/). Before 7.15.2
# (2026-12-11) it was ./.agents relative to cwd only: from a subdirectory
# every project file failed with "not under .agents/". Fallback: ./.agents.
find_project_root() {
  local d; d="$(dirname "$1")"
  while [[ -n "$d" && "$d" != "/" ]]; do
    if [[ "$(basename "$d")" == ".agents" ]]; then echo "$d"; return 0; fi
    d="$(dirname "$d")"
  done
  return 1
}
PROJECT_ROOT="$(find_project_root "$ABS_FILE" || realpath -m "./.agents")"

# post-edit.sh checks ./.agents, so PROJECT scope runs it from the project dir.
run_post_edit() {
  if [[ "$POST_EDIT_FLAG" == "--project" ]]; then
    (cd "$(dirname "$PROJECT_ROOT")" && bash "$SCRIPT_DIR/post-edit.sh" --project)
  else
    bash "$SCRIPT_DIR/post-edit.sh" "$POST_EDIT_FLAG"
  fi
}

# ── Skip self-referential files ────────────────────────────────────
# Managed-index marker: single source in agentfs-contract.sh. If it cannot
# be sourced, nothing counts as managed (fail closed: every index.md logged).
source "$HOME/.agents/scripts/agentfs-contract.sh" 2>/dev/null || true
type agentfs_is_managed_index >/dev/null 2>&1 || agentfs_is_managed_index() { return 1; }
BASENAME="$(basename "$ABS_FILE")"
case "$BASENAME" in
  log.md)
    echo "[post-write] Skipping self-referential file: $BASENAME"
    exit 0
    ;;
  CHANGELOG.md)
    echo "[post-write] Skipping self-referential file: $BASENAME"
    exit 0
    ;;
  index.md)
    # Auto-generated = carries the agentfs:generated marker written by
    # regen-indexes.py / regen-skill-index.py (AGENTS.md Rule 6 exempts only
    # auto-generated index.md). Unmarked index.md files — root index,
    # knowledge bundle indexes — are hand-maintained and are logged.
    if agentfs_is_managed_index "$ABS_FILE"; then
      echo "[post-write] Skipping auto-generated file: $BASENAME (agentfs:generated marker)"
      exit 0
    fi
    echo "[post-write] $BASENAME has no agentfs:generated marker — hand-maintained, logging"
    ;;
esac

# ── Scope detection ───────────────────────────────────────────────
SCOPE=""
LOGS=()
POST_EDIT_FLAG=""

if [[ "$ABS_FILE" == "$USER_ROOT/knowledge/"* ]]; then
  # Knowledge bundle — triple-log
  SCOPE="USER/knowledge"
  # Extract bundle name: ~/.agents/knowledge/<bundle>/...
  BUNDLE_REL="${ABS_FILE#"$USER_ROOT/knowledge/"}"
  BUNDLE_NAME="${BUNDLE_REL%%/*}"
  BUNDLE_LOG="$USER_ROOT/knowledge/$BUNDLE_NAME/log.md"
  KNOWLEDGE_LOG="$USER_ROOT/knowledge/log.md"

  LOGS+=("$BUNDLE_LOG")
  # Only add knowledge log if it's a different file than bundle log
  if [[ "$BUNDLE_LOG" != "$KNOWLEDGE_LOG" ]]; then
    LOGS+=("$KNOWLEDGE_LOG")
  fi
  LOGS+=("$USER_ROOT/log.md")
  POST_EDIT_FLAG="--user"

elif [[ "$ABS_FILE" == "$USER_ROOT/"* ]]; then
  SCOPE="USER"
  LOGS+=("$USER_ROOT/log.md")
  POST_EDIT_FLAG="--user"

elif [[ "$ABS_FILE" == "$PROJECT_ROOT/"* ]]; then
  SCOPE="PROJECT"
  LOGS+=("$PROJECT_ROOT/log.md")
  POST_EDIT_FLAG="--project"

else
  echo "[post-write] ERROR: $MODIFIED_FILE is not under a project .agents/ directory or ~/.agents/"
  exit 1
fi

# ── Prepare descriptions ───────────────────────────────────────────
# Log entries include the relative filename for traceability.
# Format: "- <description> (<relative-path>)"
# This ensures batch invocations with the same description still
# produce distinguishable log entries.

# Build a short relative path for the log entry
REL_PATH=""
if [[ "$ABS_FILE" == "$USER_ROOT/"* ]]; then
  REL_PATH="${ABS_FILE#"$USER_ROOT/"}"
elif [[ "$ABS_FILE" == "$PROJECT_ROOT/"* ]]; then
  REL_PATH="${ABS_FILE#"$PROJECT_ROOT/"}"
else
  REL_PATH="$BASENAME"
fi

LOG_DESCRIPTION="$DESCRIPTION"
if [[ "$LOG_DESCRIPTION" != "- "* ]]; then
  LOG_DESCRIPTION="- $DESCRIPTION"
fi
# Append the relative path unless the description already carries it.
# Only a full REL_PATH match suppresses the suffix — a bare basename does
# not, because names like restore.sh / setup.sh / SKILL.md recur across
# skills and would leave the entry ambiguous.
if [[ "$LOG_DESCRIPTION" != *"$REL_PATH"* ]]; then
  LOG_DESCRIPTION="$LOG_DESCRIPTION ($REL_PATH)"
fi
# Strip bullet prefix for changelog (table row, not a list)
CHANGELOG_DESCRIPTION="${DESCRIPTION#- }"

# ── Deleted mode: log, skip changelog, run post-edit ──────────────
# post-edit regenerates the managed indexes so the deleted item's row
# disappears (a deletion is a change to the collection like any other).
if $DELETED; then
  for log in "${LOGS[@]}"; do
    log_dir="$(dirname "$log")"
    if [[ ! -d "$log_dir" ]]; then
      echo "[post-write] Skipping log $log (parent dir does not exist)"
      continue
    fi
    echo "[post-write] Logging deletion to $log"
    bash "$SCRIPT_DIR/merge-log-entry.sh" "$log" "$LOG_DESCRIPTION"
  done
  echo "[post-write] Running post-edit checks ($POST_EDIT_FLAG)"
  run_post_edit
  echo "[post-write] ✓ Deletion logged (scope: $SCOPE)"
  exit 0
fi

# ── Pre-flight: Validate version requirement before side effects ──
# Detect if file is under a skills/*/ directory
SKILL_DIR=""
if [[ "$ABS_FILE" == */skills/*/* ]]; then
  # Extract the skill directory path
  # e.g., ~/.agents/skills/my-skill/scripts/foo.sh → ~/.agents/skills/my-skill
  REMAINDER="${ABS_FILE#*skills/}"
  SKILL_NAME="${REMAINDER%%/*}"
  if [[ "$ABS_FILE" == "$USER_ROOT/"* ]]; then
    SKILL_DIR="$USER_ROOT/skills/$SKILL_NAME"
  else
    SKILL_DIR="$PROJECT_ROOT/skills/$SKILL_NAME"
  fi
fi

if [[ -n "$SKILL_DIR" ]]; then
  FILE_IN_SKILL="${ABS_FILE#"$SKILL_DIR/"}"
  VERSION_REQUIRED=false
  case "$FILE_IN_SKILL" in
    SKILL.md|scripts/*) VERSION_REQUIRED=true ;;
  esac

  if $VERSION_REQUIRED && [[ -z "$VERSION" ]]; then
    echo "[post-write] ❌ Skill behavioral file modified ($FILE_IN_SKILL) but no --version provided."
    echo "  Re-run with: bash post-write.sh <file> \"<description>\" --version <ver>"
    exit 1
  fi

  # Guard: --version is the SKILL version and must never go backwards.
  # Runs before any log/changelog write so a rejected call leaves no trace.
  # (A per-script version — set-default.sh v2.2.0 — passed here regressed
  # hosted-model-ctl 7.10.1 → 2.2.0; 13 other skills regressed likewise.)
  if [[ -n "$VERSION" && -f "$SKILL_DIR/CHANGELOG.md" ]]; then
    if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
      echo "[post-write] ❌ --version '$VERSION' is not MAJOR.MINOR.PATCH (no 'v' prefix)."
      exit 1
    fi
    LATEST_VER=$(grep -oE '^\|[^|]*\|[[:space:]]*v+[0-9]+\.[0-9]+\.[0-9]+' "$SKILL_DIR/CHANGELOG.md" \
      | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+$' || true)   # newest row (table is newest-first)
    if [[ -n "$LATEST_VER" && "$VERSION" != "$LATEST_VER" ]] \
       && [[ "$(printf '%s\n%s\n' "$VERSION" "$LATEST_VER" | sort -V | tail -1)" == "$LATEST_VER" ]]; then
      echo "[post-write] ❌ --version $VERSION is LOWER than the newest CHANGELOG entry $LATEST_VER ($SKILL_DIR/CHANGELOG.md)."
      echo "  --version is the skill version, not a script version. Use $LATEST_VER (same release) or higher."
      exit 1
    fi
  fi
fi

# ── Step 1: Log entries ────────────────────────────────────────────
for log in "${LOGS[@]}"; do
  # Ensure parent directory exists (knowledge bundle logs may not exist yet)
  log_dir="$(dirname "$log")"
  if [[ ! -d "$log_dir" ]]; then
    echo "[post-write] Skipping log $log (parent dir does not exist)"
    continue
  fi
  echo "[post-write] Logging to $log"
  bash "$SCRIPT_DIR/merge-log-entry.sh" "$log" "$LOG_DESCRIPTION"
done

# ── Step 2: Changelog (if skill + version provided) ───────────────
if [[ -n "$SKILL_DIR" ]]; then
  if [[ -n "$VERSION" ]]; then
    echo "[post-write] Updating changelog: $SKILL_DIR/CHANGELOG.md v$VERSION"
    bash "$SCRIPT_DIR/merge-changelog-entry.sh" "$SKILL_DIR/CHANGELOG.md" "$VERSION" "$CHANGELOG_DESCRIPTION"

    # Also update version: in SKILL.md frontmatter to stay in sync
    SKILL_MD="$SKILL_DIR/SKILL.md"
    if [[ -f "$SKILL_MD" ]]; then
      CURRENT_VER=$(grep -m1 -oP '^\s*version:\s*"\K[^"]+' "$SKILL_MD" 2>/dev/null || echo "")
      if [[ -n "$CURRENT_VER" && "$CURRENT_VER" != "$VERSION" ]]; then
        sed -i "s/^\(\s*version:\s*\"\)${CURRENT_VER}\"/\1${VERSION}\"/" "$SKILL_MD"
        echo "[post-write] Updated SKILL.md version: $CURRENT_VER → $VERSION"
      fi
    fi
  else
    echo "[post-write] ℹ️  Supporting file modified ($FILE_IN_SKILL) — no version bump required."
  fi
fi

# Detect if file is under a plugins/*/ directory
PLUGIN_DIR=""
if [[ "$ABS_FILE" == */plugins/*/* ]]; then
  REMAINDER="${ABS_FILE#*plugins/}"
  PLUGIN_NAME="${REMAINDER%%/*}"
  if [[ "$ABS_FILE" == "$USER_ROOT/"* ]]; then
    PLUGIN_DIR="$USER_ROOT/plugins/$PLUGIN_NAME"
  else
    PLUGIN_DIR="$PROJECT_ROOT/plugins/$PLUGIN_NAME"
  fi
fi

if [[ -n "$PLUGIN_DIR" && -z "$SKILL_DIR" ]]; then
  if [[ -z "$VERSION" ]]; then
    echo "[post-write] ⚠️  Plugin file modified ($PLUGIN_DIR) but no --version provided."
    echo "  Update version in $PLUGIN_DIR/plugin.json manually if this is a meaningful change."
  fi
fi

# ── Step 3: Post-edit checks ──────────────────────────────────────
echo "[post-write] Running post-edit checks ($POST_EDIT_FLAG)"
run_post_edit

echo "[post-write] ✓ Complete (scope: $SCOPE)"
