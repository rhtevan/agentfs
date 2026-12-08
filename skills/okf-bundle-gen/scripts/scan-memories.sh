#!/usr/bin/env bash
# scan-memories.sh — Discover and display all MEMORY.md and USER.md files
#                    under the .agents/ directory tree.
#
# Usage: bash scan-memories.sh <DOTAGENTS_ROOT>
#
# Scans:
#   <root>/memories/MEMORY.md         — default agent
#   <root>/memories/USER.md           — default agent
#   <root>/profiles/*/memories/MEMORY.md  — named agent profiles
#   <root>/profiles/*/memories/USER.md    — named agent profiles
#
# For each file found, prints the source (default or profile name),
# the file type (MEMORY or USER), and its entries as numbered lines
# (§-delimited records, or bullet/paragraph blocks when no § is present;
# HTML comments and template headings are never counted).
#
# Output is designed for the agent to read and use as input for
# pattern extraction — structured, parseable, and complete.

set -euo pipefail

# Trace instrumentation
# shellcheck source=/dev/null
source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "okf-bundle-gen" "3.4.1" 2>/dev/null || true

DOTAGENTS_ROOT="${1:?Usage: scan-memories.sh <DOTAGENTS_ROOT>}"
DOTAGENTS_ROOT="$(cd "$DOTAGENTS_ROOT" && pwd)"

echo "═══════════════════════════════════════════════════════════════"
echo "  Memory Scan"
echo "  Root: $DOTAGENTS_ROOT"
echo "═══════════════════════════════════════════════════════════════"
echo ""

TOTAL_FILES=0
TOTAL_ENTRIES=0
FILES_WITH_ENTRIES=0

# Function: parse and display a memory file
display_memory_file() {
  local filepath="$1"
  local source_label="$2"
  local file_type="$3"

  if [[ ! -f "$filepath" ]]; then
    return
  fi

  local content
  content="$(cat "$filepath")"

  # Skip empty files
  [[ -z "$(echo "$content" | tr -d '[:space:]')" ]] && return

  TOTAL_FILES=$((TOTAL_FILES + 1))

  echo "── $file_type ($source_label) ──"
  echo "   File: ${filepath#"$DOTAGENTS_ROOT"/}"
  echo ""

  # Entry extraction (one awk pass, emits "H<TAB>heading" / "E<TAB>entry"):
  # - HTML comments are stripped first, including multi-line template blocks,
  #   so seeded template guidance is never counted as an entry.
  # - Heading lines (#...) are context only; level-1 titles are dropped.
  # - Pass 1 (NR==FNR) sets the mode: § in comment-stripped text → "section".
  # - In section mode entries are §-delimited records (blank lines
  #   inside a record do not split it). Otherwise each bullet (- / *) or
  #   plain paragraph is one entry; indented/continuation lines are joined.
  local entry_num=0 kind text

  while IFS=$'\t' read -r kind text; do
    case "$kind" in
      H) echo "   ── $text" ;;
      E) entry_num=$((entry_num + 1))
         TOTAL_ENTRIES=$((TOTAL_ENTRIES + 1))
         echo "   [$entry_num] $text" ;;
    esac
  done < <(awk '
    function strip(l,   o, s, e) {
      o = ""
      while (1) {
        if (inc) { e = index(l, "-->"); if (!e) return o
                   l = substr(l, e + 3); inc = 0 }
        s = index(l, "<!--"); if (!s) return o l
        o = o substr(l, 1, s - 1); l = substr(l, s + 4); inc = 1
      }
    }
    function flush() {
      gsub(/[[:space:]]+/, " ", cur); sub(/^ /, "", cur); sub(/ $/, "", cur)
      if (cur != "") print "E\t" cur
      cur = ""
    }
    NR == FNR { if (index(strip($0), "§")) mode = "section"; next }
    FNR == 1  { inc = 0; if (mode == "") mode = "block" }
    {
      out = strip($0)
      if (out ~ /^[[:space:]]*#/) {
        flush()
        if (out ~ /^[[:space:]]*##/) { h = out; sub(/^[[:space:]]*#+[[:space:]]*/, "", h); print "H\t" h }
        next
      }
      if (mode == "section") {
        n = split(out, parts, "§")
        for (i = 1; i <= n; i++) { if (i > 1) flush(); cur = cur " " parts[i] }
        next
      }
      if (out ~ /^[[:space:]]*$/)       { flush(); next }
      if (out ~ /^[-*][[:space:]]+/)    { flush(); sub(/^[-*][[:space:]]+/, "", out) }
      cur = cur " " out
    }
    END { flush() }' "$filepath" "$filepath")

  if (( entry_num == 0 )); then
    echo "   (no entries — template/comments only)"
  else
    FILES_WITH_ENTRIES=$((FILES_WITH_ENTRIES + 1))
  fi
  echo ""
}

# 1. Default agent memories
display_memory_file "$DOTAGENTS_ROOT/memories/MEMORY.md" "default-agent" "MEMORY"
display_memory_file "$DOTAGENTS_ROOT/memories/USER.md" "default-agent" "USER"

# 2. Named agent profile memories
if [[ -d "$DOTAGENTS_ROOT/profiles" ]]; then
  while IFS= read -r -d '' profile_dir; do
    profile_name="$(basename "$profile_dir")"
    display_memory_file "$profile_dir/memories/MEMORY.md" "profile:$profile_name" "MEMORY"
    display_memory_file "$profile_dir/memories/USER.md" "profile:$profile_name" "USER"
  done < <(find "$DOTAGENTS_ROOT/profiles" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null | sort -z)
fi

# Summary
echo "═══════════════════════════════════════════════════════════════"
echo "  Total files scanned: $TOTAL_FILES"
echo "  Files with entries:  $FILES_WITH_ENTRIES"
echo "  Total entries found: $TOTAL_ENTRIES"
echo "═══════════════════════════════════════════════════════════════"
