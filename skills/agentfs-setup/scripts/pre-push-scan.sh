#!/usr/bin/env bash
# pre-push-scan.sh — Pre-push security scan for git repositories.
#
# Usage: bash pre-push-scan.sh [--mode auto|cached|unstaged|range] [--range REV]
#   --mode auto      Scan staged changes; if the index is empty, fall
#                    back to the unpushed commit range (default)
#   --mode cached    Scan staged changes only
#   --mode unstaged  Scan unstaged changes only
#   --mode range     Scan the unpushed commit range @{upstream}..HEAD
#   --range REV      Override the range expression used by 'range' mode
#
# Scans git diff output for secrets, hardcoded paths, username leakage,
# IP addresses, sensitive URLs, and PII. Outputs a structured report.
#
# Why 'auto' is the default: a clean working tree with unpushed commits
# is exactly the state a push happens in. Scanning only the index there
# finds nothing and exits 0 — a false CLEAN at the moment it matters
# most. 'auto' scans what is actually about to leave the machine.
#
# Exit codes:
#   0 = all checks clean
#   1 = findings detected
#   2 = usage error, or 'range' requested with no resolvable upstream

set -euo pipefail

# Source trace library if available
if [[ -f "$HOME/.agents/scripts/trace-lib.sh" ]]; then
  source "$HOME/.agents/scripts/trace-lib.sh"
else
  trace_step() { echo "[trace] $*" >&2; }
fi

# ── Parse args ─────────────────────────────────────────────────────
MODE="auto"
RANGE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)  [[ $# -ge 2 ]] || { echo "❌ --mode needs a value" >&2; exit 2; }; MODE="$2"; shift 2 ;;
    --range) [[ $# -ge 2 ]] || { echo "❌ --range needs a value" >&2; exit 2; }; RANGE="$2"; shift 2 ;;
    *) echo "Usage: bash pre-push-scan.sh [--mode auto|cached|unstaged|range] [--range REV]" >&2; exit 2 ;;
  esac
done

case "$MODE" in
  auto|cached|unstaged|range) ;;
  *) echo "❌ Unknown mode '$MODE'. Expected: auto|cached|unstaged|range" >&2; exit 2 ;;
esac

# Resolve the unpushed commit range. Prefer an explicit --range, else
# the branch's configured upstream. No upstream means nothing has been
# pushed yet, so every commit on this branch is unpushed — fall back to
# the root. Returns non-zero if nothing can be resolved.
resolve_range() {
  if [[ -n "$RANGE" ]]; then echo "$RANGE"; return 0; fi
  local up
  if up=$(git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null) && [[ -n "$up" ]]; then
    echo "${up}..HEAD"; return 0
  fi
  # No upstream: nothing on this branch has been pushed, so every commit
  # is unpushed. Diff against the empty tree rather than HEAD — `git diff
  # HEAD` compares the WORKTREE to HEAD, which is empty on a clean tree
  # and would silently report nothing in exactly the never-pushed case
  # this fallback exists to cover.
  if git rev-parse --verify -q HEAD >/dev/null 2>&1; then
    echo "$(git hash-object -t tree /dev/null)..HEAD"; return 0
  fi
  return 1
}

SCAN_SCOPE=""
case "$MODE" in
  cached)   DIFF_CMD="git diff --cached"; SCAN_SCOPE="staged changes" ;;
  unstaged) DIFF_CMD="git diff";          SCAN_SCOPE="unstaged changes" ;;
  range)
    RESOLVED=$(resolve_range) || {
      echo "❌ --mode range: no upstream and no commits — nothing to scan." >&2; exit 2; }
    DIFF_CMD="git diff $RESOLVED"; SCAN_SCOPE="commit range $RESOLVED"
    ;;
  auto)
    if [[ -n "$(git diff --cached --name-only 2>/dev/null || true)" ]]; then
      DIFF_CMD="git diff --cached"; SCAN_SCOPE="staged changes"
    elif RESOLVED=$(resolve_range 2>/dev/null) \
         && [[ -n "$(git diff --name-only $RESOLVED 2>/dev/null || true)" ]]; then
      # Index is empty but commits are unpushed — this is the state the
      # old cached-only default silently reported as clean.
      DIFF_CMD="git diff $RESOLVED"; SCAN_SCOPE="commit range $RESOLVED (index empty)"
    else
      DIFF_CMD="git diff --cached"; SCAN_SCOPE="staged changes"
    fi
    ;;
esac

echo "Scan scope: $SCAN_SCOPE" >&2

# ── Get diff content ───────────────────────────────────────────────
DIFF_CONTENT=$($DIFF_CMD 2>/dev/null || true)
if [[ -z "$DIFF_CONTENT" ]]; then
  echo "No changes to scan (mode: $MODE, scope: $SCAN_SCOPE)."
  exit 0
fi

# Only scan added lines (lines starting with +, excluding +++ headers)
ADDED_LINES=$(echo "$DIFF_CONTENT" | grep '^+' | grep -v '^+++' || true)
if [[ -z "$ADDED_LINES" ]]; then
  echo "No added lines to scan."
  exit 0
fi

# ── Gather system context ──────────────────────────────────────────
CURRENT_USER=$(whoami 2>/dev/null || echo "")
LOCAL_IPS=$(hostname -I 2>/dev/null || echo "")
SSH_HOSTS=""
if [[ -f "$HOME/.ssh/config" ]]; then
  SSH_HOSTS=$(grep -i '^\s*Host\b' "$HOME/.ssh/config" 2>/dev/null | awk '{for(i=2;i<=NF;i++) print $i}' | grep -v '[*?]' || true)
fi

FINDINGS=0
DETAILS=""

report_category() {
  local category="$1"
  local matches="$2"
  if [[ -n "$matches" ]]; then
    FINDINGS=$((FINDINGS + 1))
    DETAILS+="| $category | ⚠️  FOUND |\n"
    while IFS= read -r line; do
      DETAILS+="|  | \`${line:0:80}\` |\n"
    done <<< "$matches"
  else
    DETAILS+="| $category | ✅ Clean |\n"
  fi
}

# ── Category 1: Secrets / API keys ────────────────────────────────
SECRETS=$(echo "$ADDED_LINES" | grep -iE '(secret|api_key|apikey|password|passwd|bearer|authorization)\s*[:=]' || true)

# The assignment pattern above only fires on `keyword: value` or
# `keyword=value`. A bare credential with no keyword in front of it —
# an AWS key id on its own line, a PEM block, a pasted token — slips
# straight through. These are shape-based patterns for credentials
# that are self-identifying, chosen for a near-zero false-positive
# rate: each prefix is vendor-assigned and means nothing else.
KEY_SHAPES=$(echo "$ADDED_LINES" | grep -nE \
  -e 'AKIA[0-9A-Z]{16}' \
  -e 'ASIA[0-9A-Z]{16}' \
  -e 'gh[pousr]_[A-Za-z0-9]{30,}' \
  -e 'glpat-[A-Za-z0-9_-]{20,}' \
  -e 'xox[baprs]-[A-Za-z0-9-]{10,}' \
  -e 'AIza[0-9A-Za-z_-]{35}' \
  -e 'sk-[A-Za-z0-9]{20,}' \
  -e 'sk-(proj|ant|live)-[A-Za-z0-9_-]{20,}' \
  -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' \
  || true)
if [[ -n "$KEY_SHAPES" ]]; then
  SECRETS="${SECRETS:+$SECRETS$'\n'}$KEY_SHAPES"
fi
report_category "Secrets / API keys" "$SECRETS"

# ── Category 2: Hardcoded user paths ──────────────────────────────
HARDCODED_PATHS=""
if [[ -n "$CURRENT_USER" ]]; then
  HARDCODED_PATHS=$(echo "$ADDED_LINES" | grep -E "(/home/$CURRENT_USER/|/Users/$CURRENT_USER/)" || true)
fi
report_category "Hardcoded user paths" "$HARDCODED_PATHS"

# ── Category 3: Username leakage ──────────────────────────────────
USERNAME_LEAKS=""
if [[ -n "$CURRENT_USER" ]]; then
  # Exclude path contexts — look for username in non-path positions
  USERNAME_LEAKS=$(echo "$ADDED_LINES" | grep -v "/home/$CURRENT_USER" | grep -v "/Users/$CURRENT_USER" | grep -w "$CURRENT_USER" || true)
fi
# Also check SSH host aliases
if [[ -n "$SSH_HOSTS" ]]; then
  while IFS= read -r host; do
    HOST_MATCHES=$(echo "$ADDED_LINES" | grep -w "$host" || true)
    if [[ -n "$HOST_MATCHES" ]]; then
      USERNAME_LEAKS+="$HOST_MATCHES"
    fi
  done <<< "$SSH_HOSTS"
fi
report_category "Username / SSH host leakage" "$USERNAME_LEAKS"

# ── Category 4: IP addresses ──────────────────────────────────────
# Check for local IPs and RFC 1918 addresses
IP_MATCHES=""
# Local IPs
if [[ -n "$LOCAL_IPS" ]]; then
  for ip in $LOCAL_IPS; do
    ESCAPED_IP=$(echo "$ip" | sed 's/\./\\./g')
    IP_HIT=$(echo "$ADDED_LINES" | grep -E "$ESCAPED_IP" || true)
    if [[ -n "$IP_HIT" ]]; then
      IP_MATCHES+="$IP_HIT"
    fi
  done
fi
# RFC 1918 addresses (site-specific, not common defaults like 127.0.0.1)
RFC1918=$(echo "$ADDED_LINES" | grep -oE '(10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3}\.[0-9]{1,3}|192\.168\.[0-9]{1,3}\.[0-9]{1,3})' || true)
if [[ -n "$RFC1918" ]]; then
  IP_MATCHES+="$RFC1918"
fi
report_category "IP addresses" "$IP_MATCHES"

# ── Category 5: Sensitive URLs ────────────────────────────────────
SENSITIVE_URLS=$(echo "$ADDED_LINES" | grep -iE '(https?://(localhost|internal|intranet|staging|dev\.|corp\.|private))' || true)
report_category "Sensitive URLs" "$SENSITIVE_URLS"

# ── Category 6: PII ───────────────────────────────────────────────
# Email addresses
EMAIL_MATCHES=$(echo "$ADDED_LINES" | grep -oE '[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}' || true)
# Phone numbers (common formats).
#
# Every separator in this pattern is REQUIRED somewhere: a bare run of
# ten digits is not treated as a phone number. The previous pattern
# made all of them optional, so any 10-digit substring matched — and
# the decimal tail of an SDM confidence float is exactly that:
#   0.9626730730490257  ->  ".9626730730"
# That false positive fired on every scores.yaml in the library and
# trained the reader to skip the PII row, which is the one row that
# must never be skipped.
#
# A real phone number is recognisable by its SHAPE, not its length, so
# require one of three unambiguous forms:
#   1. +1 country code prefix   -> +14155552671, +1 (415) 555-2671
#   2. parenthesised area code  -> (415) 555-2671
#   3. separated triples        -> 415-555-2671, 415.555.2671
# The lookarounds reject a match that is part of a longer number or
# sits immediately after a decimal point.
PHONE_RX='(?<![0-9.])(\+1[-. ]?\(?[0-9]{3}\)?[-. ]?[0-9]{3}[-. ]?[0-9]{4}|\([0-9]{3}\)[-. ]?[0-9]{3}[-. ]?[0-9]{4}|[0-9]{3}[-.][0-9]{3}[-.][0-9]{4})(?![0-9])'
PHONE_MATCHES=$(echo "$ADDED_LINES" | grep -oP "$PHONE_RX" || true)
PII=""
[[ -n "$EMAIL_MATCHES" ]] && PII+="$EMAIL_MATCHES"
[[ -n "$PHONE_MATCHES" ]] && PII+="${PII:+\n}$PHONE_MATCHES"
report_category "PII (email, phone)" "$PII"

# ── Category 7: README Audit Signal ──────────────────────────────
# When agentfs files (skills/, knowledge/, AGENTS.md) are staged,
# emit README_AUDIT_REQUIRED so the agent runs agentfs-readme-audit
# to semantically compare the existing README against staged changes.
# This fires regardless of whether README.md is itself staged.
CHANGED_FILES=$($DIFF_CMD --name-only 2>/dev/null || true)
# Deleted files have no CHANGELOG or per-file post-write trace to check
# (the deletion itself is logged); coverage categories use this list.
LIVE_FILES=$($DIFF_CMD --name-only --diff-filter=d 2>/dev/null || true)
README_AUDIT_REQUIRED=""
if grep -qE '(skills/|knowledge/|AGENTS\.md)' <<<"$CHANGED_FILES"; then
  README_AUDIT_REQUIRED="yes"
fi
if [[ -n "$README_AUDIT_REQUIRED" ]]; then
  DETAILS+="| README audit | ⚠️  README_AUDIT_REQUIRED — agentfs files staged; agent must run agentfs-readme-audit |\n"
else
  DETAILS+="| README audit | ✅ N/A — no agentfs files staged |\n"
fi

# ── Category 8: Log Coverage ───────────────────────────────────────
# Check that edited scopes have a same-day log.md entry
TODAY=$(date '+%Y-%m-%d')
LOG_GAPS=""

# Resolve log.md path — USER scope keeps it at repo root,
# PROJECT scope keeps it under .agents/
SCOPE_EDITS=$(echo "$CHANGED_FILES" | grep -vE '^(\.agents/)?log\.md$' | head -1 || true)
if [[ -n "$SCOPE_EDITS" ]]; then
  # Find log.md: try repo root first (USER scope), then .agents/ (PROJECT scope)
  LOG_FILE=""
  if [[ -f "log.md" ]]; then
    LOG_FILE="log.md"
  elif [[ -f ".agents/log.md" ]]; then
    LOG_FILE=".agents/log.md"
  fi

  if [[ -n "$LOG_FILE" ]]; then
    if ! grep -q "^## $TODAY" "$LOG_FILE"; then
      LOG_GAPS="Edited files in scope but $LOG_FILE has no entry for $TODAY"
    fi
  else
    LOG_GAPS="Edited files in scope but log.md does not exist"
  fi
fi

if [[ -n "$LOG_GAPS" ]]; then
  FINDINGS=$((FINDINGS + 1))
  DETAILS+="| Log coverage (G#5) | ⚠️  GAP — $LOG_GAPS |\n"
else
  DETAILS+="| Log coverage (G#5) | ✅ Clean |\n"
fi

# ── Category 9: CHANGELOG Coverage ────────────────────────────────
# Check that staged SKILL.md files have a same-day CHANGELOG.md entry
CHANGELOG_GAPS=""
STAGED_SKILL_MDS=$(echo "$LIVE_FILES" | grep 'SKILL\.md$' || true)
if [[ -n "$STAGED_SKILL_MDS" ]]; then
  while IFS= read -r skill_md; do
    SKILL_DIR=$(dirname "$skill_md")
    CHANGELOG="$SKILL_DIR/CHANGELOG.md"
    if [[ ! -f "$CHANGELOG" ]]; then
      CHANGELOG_GAPS+="$SKILL_DIR: CHANGELOG.md missing; "
    elif ! grep -q "^| $TODAY" "$CHANGELOG" 2>/dev/null; then
      CHANGELOG_GAPS+="$SKILL_DIR: no entry for $TODAY; "
    fi
  done <<< "$STAGED_SKILL_MDS"
fi

if [[ -n "$CHANGELOG_GAPS" ]]; then
  FINDINGS=$((FINDINGS + 1))
  DETAILS+="| CHANGELOG coverage (G#5) | ⚠️  GAP — ${CHANGELOG_GAPS%; } |\n"
else
  DETAILS+="| CHANGELOG coverage (G#5) | ✅ Clean |\n"
fi

# ── Category 10: Post-Write Coverage ──────────────────────────────
# Verify that each staged file under .agents/ (or ~/.agents/) has a
# corresponding log.md entry since that file was last pushed. post-write.sh leaves a trace
# in log.md that includes the filename — absence means it was skipped.
# This is an L3→L2 graduation: deterministic enforcement of Rule 3
# (Post-Write rule) which the model may skip mid-workflow.
# Managed-index marker: single source in agentfs-contract.sh. If it cannot
# be sourced, nothing counts as managed (fail closed: every index.md logged).
source "$HOME/.agents/scripts/agentfs-contract.sh" 2>/dev/null || true
type agentfs_is_managed_index >/dev/null 2>&1 || agentfs_is_managed_index() { return 1; }
PW_GAPS=""
# Self-referential / auto-generated files that post-write.sh skips.
# index.md is NOT here: only managed indexes (agentfs:generated marker)
# are skipped; hand-maintained index.md (root, knowledge bundles) needs
# a post-write trace like any other file — see the marker check below.
PW_SKIP_PATTERN='(log\.md|CHANGELOG\.md|\.kgm-|\.session-marker|\.checkpoint|\.pre-push-allowlist|\.gitignore|template-scores\.md|patterns\.txt|plugin\.json)'
# Path prefixes to skip entirely (infrastructure, not agent-edited content)
PW_SKIP_PATHS='(^plugins/)'

# Collect staged .agents/ files (for both USER and PROJECT scope).
# ^index\.md$ = USER root index (L0, hand-maintained, logged).
PW_CANDIDATES=$(echo "$LIVE_FILES" | grep -E '(^\.agents/|^skills/|^knowledge/|^plugins/|^scripts/|^profiles/|^memories/|^README\.md$|^AGENTS\.md$|^index\.md$)' || true)

if [[ -n "$PW_CANDIDATES" ]]; then
  # Resolve log.md path
  PW_LOG=""
  if [[ -f "log.md" ]]; then
    PW_LOG="log.md"
  elif [[ -f ".agents/log.md" ]]; then
    PW_LOG=".agents/log.md"
  fi

  if [[ -n "$PW_LOG" ]]; then
    # Log window, per file = entries at or after the last PUSHED commit that
    # touched this file (committer time on @{upstream}, local time, minute
    # precision — the heading format). File never pushed, or no upstream →
    # the whole log. Was today-only (false GAP for a change logged yesterday,
    # pushed today), then since-@{upstream} (false GAP for a change logged
    # before the last push but left out of it).
    PW_HAS_UPSTREAM=false
    git rev-parse -q --verify '@{upstream}' >/dev/null 2>&1 && PW_HAS_UPSTREAM=true

    while IFS= read -r staged_file; do
      [[ -z "$staged_file" ]] && continue
      # Skip self-referential/auto-generated files
      BASENAME=$(basename "$staged_file")
      if grep -qE "$PW_SKIP_PATTERN" <<<"$BASENAME"; then
        continue
      fi
      # Skip infrastructure path prefixes
      if echo "$staged_file" | grep -qE "$PW_SKIP_PATHS"; then
        continue
      fi
      # index.md: managed (marker) → skip; hand-maintained → its basename is
      # shared by every index, so require the scope-relative path that
      # post-write.sh writes as "(relpath)" in the log entry.
      PW_NEEDLE="$BASENAME"
      if [[ "$BASENAME" == "index.md" ]]; then
        if agentfs_is_managed_index "$staged_file"; then
          continue
        fi
        PW_NEEDLE="(${staged_file#.agents/})"
      fi
      # Check if the log window mentions this file (basename or relative path)
      # Here-string, not "echo | grep -q": under pipefail grep -q exiting early
      # SIGPIPEs echo on a large log and reported a false GAP (2026-11-24, 7/200).
      PW_SINCE=""
      if $PW_HAS_UPSTREAM; then
        PW_SINCE=$(git log -1 --format=%cd --date=format-local:'%Y-%m-%d %H:%M' '@{upstream}' -- "$staged_file" 2>/dev/null || true)
      fi
      PW_WINDOW_LOG=$(awk -v since="$PW_SINCE" '/^## / { ts = $2 " " $3; in_win = (since == "" || ts >= since) } in_win { print }' "$PW_LOG")
      if ! grep -qF "$PW_NEEDLE" <<<"$PW_WINDOW_LOG"; then
        PW_GAPS+="$staged_file${PW_SINCE:+ (since its last push $PW_SINCE)}; "
      fi
    done <<< "$PW_CANDIDATES"
  fi
fi

if [[ -n "$PW_GAPS" ]]; then
  FINDINGS=$((FINDINGS + 1))
  DETAILS+="| Post-write coverage | ⚠️  GAP — no post-write trace in log.md: ${PW_GAPS%; } |\n"
else
  DETAILS+="| Post-write coverage | ✅ Clean |\n"
fi

# ── Category 11: Memory File PII Risk ─────────────────────────────
# Detect staged memory files — flag for agent semantic PII review
STAGED_MEMORY_FILES=$(echo "$CHANGED_FILES" | grep -E '(\.agents/memories/|profiles/.*/memories/)' || true)
if [[ -n "$STAGED_MEMORY_FILES" ]]; then
  MEMORY_LIST=$(echo "$STAGED_MEMORY_FILES" | tr '\n' ' ' | sed 's/ $//')
  DETAILS+="| Memory files staged | ⚠️  REVIEW — agent must read staged diff for PII: $MEMORY_LIST |\n"
  # Note: this does not increment FINDINGS — it is a mandatory agent review
  # flag, not a blocker. The agent performs the semantic check.
else
  DETAILS+="| Memory files staged | ✅ None |\n"
fi

# ── Category 12: Seed Template Version Bump ────────────────────────
# If seed-agents-md.sh was modified, SKILL.md version must also change.
SEED_VERSION_GAP=""
if grep -qF 'seed-agents-md.sh' <<<"$CHANGED_FILES"; then
  if ! grep -qE 'agentfs-setup/SKILL\.md$' <<<"$CHANGED_FILES"; then
    SEED_VERSION_GAP="seed-agents-md.sh modified but agentfs-setup/SKILL.md version not bumped"
  fi
fi

if [[ -n "$SEED_VERSION_GAP" ]]; then
  FINDINGS=$((FINDINGS + 1))
  DETAILS+="| Seed version bump | ⚠️  GAP — $SEED_VERSION_GAP |\n"
else
  DETAILS+="| Seed version bump | ✅ Clean |\n"
fi

# ── Category 13: log.md Integrity ──────────────────────────────────
# Whole-file lint of every staged log.md: corruption can arrive by hand
# as well as through merge-log-entry.sh, and an unclosed raw <tag>
# silently swallows the rendered content that follows it.
LOG_ISSUES=""
for _log in $(echo "$CHANGED_FILES" | grep -E '(^|/)log\.md$' || true); do
  [[ -f "$_log" ]] || continue
  _out="$(LOGFILE="$_log" python3 - <<'PYEOF' || true
import os, re
from collections import Counter
p = os.environ["LOGFILE"]
L = open(p).read().split("\n")
HDR = re.compile(r'^## (\d{4}-\d{2}-\d{2} \d{2}:\d{2})$')
issues = []
if L and L[0] != "# Directory Update Log":
    issues.append("first line is not '# Directory Update Log'")
if sum(1 for x in L if x == "# Directory Update Log") > 1:
    issues.append("duplicate '# Directory Update Log' header inside the file")
for i, line in enumerate(L):
    if not (line.startswith("- ") or line.startswith("  - ")):
        continue
    for m in re.finditer(r'<[^ >`][^>]*>', line):
        if line[:m.start()].count("`") % 2 == 0:
            issues.append("line %d: raw HTML tag %s outside backticks" % (i + 1, m.group(0)))
hs = [(i, HDR.match(x).group(1)) for i, x in enumerate(L) if HDR.match(x)]
for t, n in Counter(t for _, t in hs).items():
    if n > 1:
        issues.append("duplicate heading '## %s' (%d times)" % (t, n))
for a, b in zip(hs, hs[1:]):
    if a[1] < b[1]:
        issues.append("line %d: out of order — '%s' precedes '%s'" % (a[0] + 1, a[1], b[1]))
# Stray text = a non-blank line that is neither a heading, a list item,
# nor an indented continuation of the list item above it. Hard-wrapped
# entries ("  continued text") are valid Markdown and must not flag.
in_item = False
for i, line in enumerate(L[4:], start=5):
    if not line.strip():
        in_item = False
        continue
    if line.startswith("## "):
        in_item = False
        continue
    if re.match(r'^(  |    )?- ', line):
        in_item = True
        continue
    if in_item and line.startswith("  "):
        continue
    issues.append("line %d: stray text outside a list item" % i)
for s in issues[:12]:
    print(s)
PYEOF
)"
  [[ -n "$_out" ]] && LOG_ISSUES+="$_log: $_out"$'\n'
done

if [[ -n "$LOG_ISSUES" ]]; then
  FINDINGS=$((FINDINGS + 1))
  DETAILS+="| log.md integrity | ⚠️  FOUND |\n"
  while IFS= read -r line; do
    [[ -n "$line" ]] && DETAILS+="|  | \`${line:0:80}\` |\n"
  done <<< "$LOG_ISSUES"
else
  DETAILS+="| log.md integrity | ✅ Clean |\n"
fi

# ── Output Report ──────────────────────────────────────────────────
echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║       Pre-Push Security Report               ║"
echo "╠══════════════════════════════════════════════╣"
echo ""
echo "| Category | Status |"
echo "|----------|--------|"
echo -e "$DETAILS"

if [[ $FINDINGS -eq 0 ]]; then
  echo ""
  echo "✅ Verdict: ALL CLEAN — no sensitive content detected."
else
  echo ""
  echo "⚠️  Verdict: $FINDINGS category/categories with findings. Review before pushing."
fi



echo ""
if [[ $FINDINGS -gt 0 ]]; then
  exit 1
fi
exit 0
