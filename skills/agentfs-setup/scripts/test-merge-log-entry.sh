#!/usr/bin/env bash
# test-merge-log-entry.sh — Validate merge-log-entry.sh guards.
#
# Covers the defect classes found in ~/.agents/log.md on 2026-11-13:
#   raw <tag> HTML injection, missing bullet prefix, embedded newline,
#   missing (path) suffix, second-header injection, comment loss.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MERGE="$SCRIPT_DIR/merge-log-entry.sh"

PASSED=0
FAILED=0

pass() { echo "  ✅ $1"; PASSED=$((PASSED + 1)); }
fail() { echo "  ❌ $1 — $2"; FAILED=$((FAILED + 1)); }

assert_rc() { # label expected actual
  [[ "$3" -eq "$2" ]] && pass "$1" || fail "$1" "expected exit $2, got $3"
}
assert_contains() { # label pattern text
  grep -qE "$2" <<< "$3" && pass "$1" || fail "$1" "missing pattern: $2"
}
assert_not_contains() { # label pattern text
  grep -qE "$2" <<< "$3" && fail "$1" "unexpected pattern: $2" || pass "$1"
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# Keep test locks out of the real /tmp/agentfs-locks-$UID
export AGENTFS_LOCK_DIR="$TMP/locks"

fresh_log() { # path
  printf '# Directory Update Log\n\n<!-- Append-only. Newest entries at top. -->\n\n## 2020-01-01 00:00\n- Old entry (x.md)\n' > "$1"
}

# ── Test 1: raw <tag> is wrapped in backticks ──────────────────────
echo "=== Test 1: Raw HTML tag auto-fixed ==="
L="$TMP/t1.md"; fresh_log "$L"
OUT=$(bash "$MERGE" "$L" "- Change template to <computed> (skills/x/SKILL.md)" 2>&1); rc=$?
assert_rc "Exits 0" 0 "$rc"
assert_contains "Warns about the raw tag" "Raw <tag> wrapped" "$OUT"
assert_contains "Tag is backticked in the file" '`<computed>`' "$(cat "$L")"
assert_not_contains "No bare tag remains" '[^`]<computed>' "$(cat "$L")"

# ── Test 2: tag already inside backticks is left alone ─────────────
echo "=== Test 2: Already-backticked tag untouched ==="
L="$TMP/t2.md"; fresh_log "$L"
bash "$MERGE" "$L" '- Route to `.traces/<skill>.jsonl` (scripts/trace-lib.sh)' >/dev/null 2>&1
assert_not_contains "No double backticks" '``' "$(cat "$L")"
assert_contains "Entry intact" '`\.traces/<skill>\.jsonl`' "$(cat "$L")"

# ── Test 3: line without a bullet is rejected ──────────────────────
echo "=== Test 3: Missing bullet prefix rejected ==="
L="$TMP/t3.md"; fresh_log "$L"
BEFORE=$(cat "$L")
OUT=$(bash "$MERGE" "$L" "No bullet prefix here (x.md)" 2>&1); rc=$?
assert_rc "Exits 2" 2 "$rc"
assert_contains "Explains the rule" "must start with" "$OUT"
[[ "$(cat "$L")" == "$BEFORE" ]] && pass "Log unmodified" || fail "Log unmodified" "file changed"

# ── Test 4: indented sub-bullets are allowed ───────────────────────
echo "=== Test 4: Nested sub-bullets accepted ==="
L="$TMP/t4.md"; fresh_log "$L"
OUT=$(bash "$MERGE" "$L" '- Parent entry (skills/x/SKILL.md)\n  - child detail' 2>&1); rc=$?
assert_rc "Exits 0" 0 "$rc"
assert_contains "Child line present" "^  - child detail$" "$(cat "$L")"

# ── Test 5: embedded literal newline rejected via the bullet rule ──
echo "=== Test 5: Embedded newline rejected ==="
L="$TMP/t5.md"; fresh_log "$L"
OUT=$(bash "$MERGE" "$L" "- Broken $(printf 'one\ntwo') tail (x.md)" 2>&1); rc=$?
assert_rc "Exits 2" 2 "$rc"
assert_not_contains "Orphan line not written" "^two tail" "$(cat "$L")"

# ── Test 6: missing (path) warns but succeeds ──────────────────────
echo "=== Test 6: Missing path suffix warns ==="
L="$TMP/t6.md"; fresh_log "$L"
OUT=$(bash "$MERGE" "$L" "- No path at all" 2>&1); rc=$?
assert_rc "Exits 0" 0 "$rc"
assert_contains "Warns" "no trailing \(path\)" "$OUT"

# ── Test 7: malformed header refused (no second header injected) ───
echo "=== Test 7: Malformed log header refused ==="
L="$TMP/t7.md"
printf 'r# Directory Update Log\n\n## 2020-01-01 00:00\n- Old (x.md)\n' > "$L"
OUT=$(bash "$MERGE" "$L" "- New entry (x.md)" 2>&1); rc=$?
assert_rc "Exits 1" 1 "$rc"
assert_contains "Names the bad first line" "does not start with" "$OUT"
[[ $(grep -c '# Directory Update Log' "$L") -eq 1 ]] \
  && pass "No second header injected" || fail "No second header injected" "header duplicated"

# ── Test 8: Append-only comment preserved past head -3 ─────────────
echo "=== Test 8: Comment preserved below line 3 ==="
L="$TMP/t8.md"
printf '# Directory Update Log\n\n\n\n<!-- Append-only. Newest entries at top. -->\n\n## 2020-01-01 00:00\n- Old (x.md)\n' > "$L"
bash "$MERGE" "$L" "- New (x.md)" >/dev/null 2>&1
[[ $(grep -c 'Append-only' "$L") -eq 1 ]] \
  && pass "Comment retained exactly once" || fail "Comment retained exactly once" "count=$(grep -c 'Append-only' "$L")"

# ── Test 9: lock lives in the lock dir, survives (concurrency safety) ──
echo "=== Test 9: Lock file in lock dir, not deleted, no litter ==="
L="$TMP/t9.md"; fresh_log "$L"
bash "$MERGE" "$L" "- Entry one (x.md)" >/dev/null 2>&1
KEY=$(realpath "$L" | sha256sum | cut -c1-32)
[[ -f "$AGENTFS_LOCK_DIR/$KEY.lock" ]] && pass "Lock file persists in lock dir" \
  || fail "Lock file persists in lock dir" "lock missing — inode race possible"
[[ ! -e "$L.lock" ]] && pass "No log.md.lock next to the log" || fail "No log.md.lock next to the log" "litter created"
[[ $(stat -c %a "$AGENTFS_LOCK_DIR") == 700 ]] && pass "Lock dir mode 0700" \
  || fail "Lock dir mode 0700" "mode $(stat -c %a "$AGENTFS_LOCK_DIR")"

# ── Test 10: newest-first ordering and idempotent heading merge ────
echo "=== Test 10: Ordering and heading merge ==="
L="$TMP/t10.md"; fresh_log "$L"
bash "$MERGE" "$L" "- First (x.md)"  >/dev/null 2>&1
bash "$MERGE" "$L" "- Second (x.md)" >/dev/null 2>&1
NEW_HEADS=$(grep -c "^## $(date '+%Y-%m-%d %H:%M')" "$L")
[[ "$NEW_HEADS" -eq 1 ]] && pass "Same-minute writes share one heading" \
  || fail "Same-minute writes share one heading" "found $NEW_HEADS headings"
[[ $(grep -n '^## ' "$L" | head -1 | cut -d: -f2) != "## 2020-01-01 00:00" ]] \
  && pass "New section is on top" || fail "New section is on top" "old section first"
assert_contains "Old entry preserved" "Old entry \(x.md\)" "$(cat "$L")"

# ── Test 11: timestamp guard still active (regression) ─────────────
echo "=== Test 11: Leading timestamp still stripped ==="
L="$TMP/t11.md"; fresh_log "$L"
OUT=$(bash "$MERGE" "$L" "- 2026-11-13 20:20 Did a thing (x.md)" 2>&1)
assert_contains "Warns" "Leading timestamp removed" "$OUT"
assert_contains "Entry stored without the date" "^- Did a thing \(x.md\)$" "$(cat "$L")"

# ── Test 12: one lock per log, whatever the path used ──────────────
echo "=== Test 12: Symlinked/relative paths share one lock ==="
mkdir -p "$TMP/real12"; ln -s "$TMP/real12" "$TMP/link12"
L="$TMP/real12/log.md"; fresh_log "$L"
export AGENTFS_LOCK_DIR="$TMP/locks12"
bash "$MERGE" "$L" "- Via real path (x.md)" >/dev/null 2>&1
bash "$MERGE" "$TMP/link12/log.md" "- Via symlink (x.md)" >/dev/null 2>&1
(cd "$TMP/real12" && bash "$MERGE" log.md "- Via relative path (x.md)" >/dev/null 2>&1)
N=$(find "$AGENTFS_LOCK_DIR" -name '*.lock' | wc -l)
[[ "$N" -eq 1 ]] && pass "Exactly one lock file" || fail "Exactly one lock file" "found $N"
[[ $(grep -c '^- Via ' "$L") -eq 3 ]] && pass "All three entries written" || fail "All three entries written" "lost entries"

# ── Test 13: symlinked lock dir refused (shared /tmp hijack) ────────
echo "=== Test 13: Symlinked lock dir refused ==="
L="$TMP/t13.md"; fresh_log "$L"; BEFORE=$(cat "$L")
mkdir -p "$TMP/elsewhere"; ln -s "$TMP/elsewhere" "$TMP/locks13"
export AGENTFS_LOCK_DIR="$TMP/locks13"
OUT=$(bash "$MERGE" "$L" "- Should not land (x.md)" 2>&1); rc=$?
assert_rc "Exits 3" 3 "$rc"
assert_contains "Explains the refusal" "Unsafe lock directory" "$OUT"
[[ "$(cat "$L")" == "$BEFORE" ]] && pass "Log unmodified" || fail "Log unmodified" "file changed"
[[ -z "$(ls -A "$TMP/elsewhere")" ]] && pass "Nothing written via symlink" || fail "Nothing written via symlink" "lock planted"
# (Foreign-owned dir refusal (-O) needs a second user/root; not testable here.)

# ── Test 14: loose permissions on own lock dir tightened ───────────
echo "=== Test 14: Own lock dir tightened to 0700 ==="
L="$TMP/t14.md"; fresh_log "$L"
mkdir -m 755 "$TMP/locks14"; export AGENTFS_LOCK_DIR="$TMP/locks14"
bash "$MERGE" "$L" "- Tighten (x.md)" >/dev/null 2>&1; rc=$?
assert_rc "Exits 0" 0 "$rc"
[[ $(stat -c %a "$TMP/locks14") == 700 ]] && pass "Mode tightened to 0700" || fail "Mode tightened to 0700" "mode $(stat -c %a "$TMP/locks14")"

# ── Test 15: concurrent writers are serialized (no lost entries) ───
echo "=== Test 15: 20 parallel writers, no lost entries ==="
L="$TMP/t15.md"; fresh_log "$L"; export AGENTFS_LOCK_DIR="$TMP/locks15"
for i in $(seq 1 20); do bash "$MERGE" "$L" "- Parallel $i (x.md)" >/dev/null 2>&1 & done; wait
[[ $(grep -c '^- Parallel ' "$L") -eq 20 ]] && pass "All 20 entries present" \
  || fail "All 20 entries present" "found $(grep -c '^- Parallel ' "$L")"
[[ -z "$(find "$TMP" -maxdepth 1 -name 't15.md.*')" ]] && pass "No temp files left" || fail "No temp files left" "leftover mktemp files"

# ── Summary ────────────────────────────────────────────────────────
echo ""
echo "=== Summary ==="
echo "  Passed: $PASSED"
echo "  Failed: $FAILED"
[[ $FAILED -eq 0 ]] && echo "  ✅ All tests passed." || echo "  ❌ $FAILED test(s) failed."
exit $(( FAILED > 0 ? 1 : 0 ))
