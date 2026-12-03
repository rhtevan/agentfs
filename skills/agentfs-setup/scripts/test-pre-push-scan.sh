#!/usr/bin/env bash
# test-pre-push-scan.sh — Validate pre-push-scan.sh catches all categories.
#
# Creates a temp git repo with planted sensitive data, stages it,
# and verifies the scan detects every category.

set -euo pipefail

# Source trace library if available
if [[ -f "$HOME/.agents/scripts/trace-lib.sh" ]]; then
  source "$HOME/.agents/scripts/trace-lib.sh"
else
  trace_step() { echo "[trace] $*" >&2; }
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCAN_SCRIPT="$SCRIPT_DIR/pre-push-scan.sh"

PASSED=0
FAILED=0

assert_output_contains() {
  local label="$1"
  local pattern="$2"
  local output="$3"
  if echo "$output" | grep -qE "$pattern"; then
    echo "  ✅ $label"
    PASSED=$((PASSED + 1))
  else
    echo "  ❌ $label — expected pattern: $pattern"
    FAILED=$((FAILED + 1))
  fi
}

run_scan() {
  # Capture output and exit code without || true swallowing the code
  local rc=0
  SCAN_OUTPUT=$(bash "$SCAN_SCRIPT" --mode cached 2>&1) || rc=$?
  SCAN_RC=$rc
}

assert_exit_code() {
  local label="$1"
  local expected="$2"
  local actual="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "  ✅ $label (exit $actual)"
    PASSED=$((PASSED + 1))
  else
    echo "  ❌ $label — expected exit $expected, got $actual"
    FAILED=$((FAILED + 1))
  fi
}

# ── Setup temp repo ────────────────────────────────────────────────
TMP_DIR=$(mktemp -d)
trap "rm -rf $TMP_DIR" EXIT

cd "$TMP_DIR"
git init -q
git config user.email "test@test.com"
git config user.name "Test"

# Create initial commit so we can diff
# Pre-populate log.md with today's date so Log coverage check passes
TODAY=$(date '+%Y-%m-%d')
echo "init" > init.txt
printf '# Log\n\n<!-- anchor -->\n\n## %s\n\n- init\n' "$TODAY" > log.md
git add init.txt log.md
git commit -q -m "init"

# ── Test 1: Clean file ─────────────────────────────────────────────
echo "=== Test 1: Clean file ==="
echo "hello world" > clean.txt
git add clean.txt
run_scan
RC=$SCAN_RC
assert_exit_code "Clean file exits 0" "0" "$RC"
assert_output_contains "Clean verdict" "ALL CLEAN" "$SCAN_OUTPUT"
git reset -q HEAD clean.txt
rm -f clean.txt

# ── Test 2: Secrets ────────────────────────────────────────────────
echo "=== Test 2: Secrets detection ==="
cat > secrets.txt << 'EOF'
api_key = "sk-12345abcdef"
password: hunter2
authorization: Bearer tok_abc123
EOF
git add secrets.txt
run_scan
RC=$SCAN_RC
assert_exit_code "Secrets exits 1" "1" "$RC"
assert_output_contains "Detects secrets" "Secrets.*FOUND" "$SCAN_OUTPUT"
git reset -q HEAD secrets.txt
rm -f secrets.txt

# ── Test 3: Hardcoded user paths ───────────────────────────────────
echo "=== Test 3: Hardcoded paths ==="
CURRENT_USER=$(whoami)
echo "path = /home/$CURRENT_USER/projects/app" > paths.txt
git add paths.txt
run_scan
RC=$SCAN_RC
assert_exit_code "Hardcoded paths exits 1" "1" "$RC"
assert_output_contains "Detects hardcoded paths" "Hardcoded.*FOUND" "$SCAN_OUTPUT"
git reset -q HEAD paths.txt
rm -f paths.txt

# ── Test 4: IP addresses ───────────────────────────────────────────
echo "=== Test 4: IP addresses ==="
echo "server = 192.168.1.100" > ips.txt
git add ips.txt
run_scan
RC=$SCAN_RC
assert_exit_code "IP addresses exits 1" "1" "$RC"
assert_output_contains "Detects IPs" "IP address.*FOUND" "$SCAN_OUTPUT"
git reset -q HEAD ips.txt
rm -f ips.txt

# ── Test 5: Sensitive URLs ─────────────────────────────────────────
echo "=== Test 5: Sensitive URLs ==="
echo "endpoint = https://internal.corp.example.com/api" > urls.txt
git add urls.txt
run_scan
RC=$SCAN_RC
assert_exit_code "Sensitive URLs exits 1" "1" "$RC"
assert_output_contains "Detects sensitive URLs" "Sensitive.*FOUND" "$SCAN_OUTPUT"
git reset -q HEAD urls.txt
rm -f urls.txt

# ── Test 6: PII ────────────────────────────────────────────────────
echo "=== Test 6: PII detection ==="
cat > pii.txt << 'EOF'
contact: john.doe@example.com
phone: 555-123-4567
EOF
git add pii.txt
run_scan
RC=$SCAN_RC
assert_exit_code "PII exits 1" "1" "$RC"
assert_output_contains "Detects PII" "PII.*FOUND" "$SCAN_OUTPUT"
git reset -q HEAD pii.txt
rm -f pii.txt

# Phone-shape discrimination. The original pattern made every
# separator optional, so any 10-digit run matched — including the
# decimal tail of an SDM confidence float. That fired on every
# scores.yaml in the library and taught the reader to ignore the PII
# row. These cases pin both directions: real phone formats stay
# caught, numeric data stays quiet.
c6_check() {
  local label="$1" content="$2" expect="$3"
  printf '%s\n' "$content" > pii-shape.txt
  git add pii-shape.txt
  run_scan
  if [[ "$expect" == "found" ]]; then
    assert_output_contains "$label" "PII.*FOUND" "$SCAN_OUTPUT"
  else
    assert_output_contains "$label" "PII.*Clean" "$SCAN_OUTPUT"
  fi
  git reset -q HEAD pii-shape.txt
  rm -f pii-shape.txt
}

c6_check "C6.1: dashed phone"          'call 555-867-5309 today'      found
c6_check "C6.2: parenthesised phone"   'ring (212) 555-0199 please'   found
c6_check "C6.3: +1 E.164 phone"        'dial +14155552671 now'        found
c6_check "C6.4: dotted phone"          'fax 415.555.2671 asap'        found
c6_check "C6.5: confidence float"      'confidence: 0.9626730730490257' clean
c6_check "C6.6: repeating-decimal float" 'score: 83.33333333333334'   clean
c6_check "C6.7: large integer constant" 'FNV offset basis 2166136261' clean
c6_check "C6.8: power of two"          'addressable 4294967296 bytes' clean

# ── Test 7: README audit signal ────────────────────────────────────
# Category 7 was a "README staleness" string check until
# agentfs-readme-audit v1.2.0 replaced it with the README_AUDIT_REQUIRED
# signal — the audit is semantic and belongs to that skill, not to a
# grep in this one. The assertion was never updated, so this test
# failed continuously and the suite sat permanently red. A suite that
# is always red is a suite nobody reads.
echo "=== Test 7: README audit signal ==="
mkdir -p skills
echo "new skill" > skills/test-skill.txt
git add skills/test-skill.txt
run_scan
assert_output_contains "C7.1: agentfs file staged → README_AUDIT_REQUIRED" \
  "README audit.*README_AUDIT_REQUIRED" "$SCAN_OUTPUT"
git reset -q HEAD skills/test-skill.txt
rm -rf skills

# Negative case: a non-agentfs file must NOT raise the signal.
echo 'plain' > plain-c7.txt
git add plain-c7.txt
run_scan
assert_output_contains "C7.2: non-agentfs file → no audit required" \
  "README audit.*N/A" "$SCAN_OUTPUT"
git reset -q HEAD plain-c7.txt
rm -f plain-c7.txt

# ── Test 8: All categories in one file ─────────────────────────────
echo "=== Test 8: Multi-category detection ==="
cat > multi.txt << EOF
api_key = "secret123"
path = /home/$CURRENT_USER/data
server = 10.0.1.50
url = https://internal.example.com
email: test@company.com
EOF
git add multi.txt
run_scan
RC=$SCAN_RC
assert_exit_code "Multi-category exits 1" "1" "$RC"
assert_output_contains "Multi: secrets" "Secrets.*FOUND" "$SCAN_OUTPUT"
assert_output_contains "Multi: paths" "Hardcoded.*FOUND" "$SCAN_OUTPUT"
assert_output_contains "Multi: IPs" "IP address.*FOUND" "$SCAN_OUTPUT"
assert_output_contains "Multi: URLs" "Sensitive.*FOUND" "$SCAN_OUTPUT"
assert_output_contains "Multi: PII" "PII.*FOUND" "$SCAN_OUTPUT"
git reset -q HEAD multi.txt
rm -f multi.txt

# ── Test 9: CHANGELOG coverage (Category 9) ───────────────────────
echo "=== Test 9: CHANGELOG coverage ==="

# T-C9.1: Staged SKILL.md with no same-day CHANGELOG entry → GAP
mkdir -p skills/myskill
cat > skills/myskill/SKILL.md << 'EOF'
---
metadata:
  name: myskill
  version: "1.0.0"
---
# myskill
EOF
# Write a CHANGELOG with an old date only
cat > skills/myskill/CHANGELOG.md << 'EOF'
# myskill Changelog
| Updated | Change |
|---------|--------|
| 2020-01-01 | v1.0.0 — old entry |
EOF
git add skills/myskill/
run_scan
assert_output_contains "C9.1: CHANGELOG gap detected" "CHANGELOG.*GAP" "$SCAN_OUTPUT"
git reset -q HEAD skills/myskill/
rm -rf skills/myskill

# T-C9.2: Staged SKILL.md with same-day CHANGELOG entry → Clean
TODAY=$(date '+%Y-%m-%d')
mkdir -p skills/myskill2
cat > skills/myskill2/SKILL.md << 'EOF'
---
metadata:
  name: myskill2
  version: "1.0.0"
---
# myskill2
EOF
printf '# myskill2 Changelog\n| Updated | Change |\n|---------|--------|\n| %s | v1.0.0 — today entry |\n' "$TODAY" > skills/myskill2/CHANGELOG.md
git add skills/myskill2/
run_scan
assert_output_contains "C9.2: CHANGELOG clean" "CHANGELOG coverage.*✅" "$SCAN_OUTPUT"
git reset -q HEAD skills/myskill2/
rm -rf skills/myskill2

# T-C9.3: No staged SKILL.md → CHANGELOG clean (stage a neutral file)
echo 'neutral' > neutral-c9.txt
git add neutral-c9.txt
run_scan
assert_output_contains "C9.3: No SKILL.md staged → clean" "CHANGELOG coverage.*✅" "$SCAN_OUTPUT"
git reset -q HEAD neutral-c9.txt
rm -f neutral-c9.txt

# ── Test 10: Memory file PII detection (Category 10) ───────────────
echo "=== Test 10: Memory file PII detection ==="

# T-C10.1: Staged memory file → REVIEW flag
mkdir -p .agents/memories
cat > .agents/memories/MEMORY.md << 'EOF'
# Memories
- User prefers concise answers
EOF
git add .agents/memories/MEMORY.md
run_scan
assert_output_contains "C10.1: Memory file flagged" "Memory files staged.*REVIEW" "$SCAN_OUTPUT"
git reset -q HEAD .agents/memories/MEMORY.md
rm -rf .agents

# T-C10.2: Staged profile memory file → REVIEW flag
mkdir -p .agents/profiles/verifier/memories
cat > .agents/profiles/verifier/memories/MEMORY.md << 'EOF'
# Verifier Memories
- Checks plans for gaps
EOF
git add .agents/profiles/verifier/memories/MEMORY.md
run_scan
assert_output_contains "C10.2: Profile memory file flagged" "Memory files staged.*REVIEW" "$SCAN_OUTPUT"
git reset -q HEAD .agents/profiles/verifier/memories/MEMORY.md
rm -rf .agents

# T-C10.3: No memory files staged → None (stage a neutral file)
echo 'neutral' > neutral-c10.txt
git add neutral-c10.txt
run_scan
assert_output_contains "C10.3: No memory files → None" "Memory files staged.*✅" "$SCAN_OUTPUT"
git reset -q HEAD neutral-c10.txt
rm -f neutral-c10.txt

# ── Test 11: Scan modes (auto / range) ─────────────────────────────
# Regression guard: a clean worktree with unpushed commits is the state
# a push actually happens in. Scanning only the index there finds
# nothing and exits 0 — a false CLEAN. These tests pin that behaviour.
echo "=== Test 11: Scan modes (auto/range) ==="

C11_ROOT="$(mktemp -d)"
git init -q --bare "$C11_ROOT/remote"
git init -q -b main "$C11_ROOT/work"
(
  cd "$C11_ROOT/work"
  git config user.email t@example.com && git config user.name t
  echo "# Directory Update Log" > log.md
  git add -A && git commit -qm init
  git remote add origin "$C11_ROOT/remote" && git push -q -u origin main
  # Commit a credential, then leave the worktree clean.
  printf 'AKIAIOSFODNN7EXAMPLE\n' > planted.txt
  git add -A && git commit -qm planted
)

C11_CACHED=$(cd "$C11_ROOT/work" && bash "$SCAN_SCRIPT" --mode cached 2>&1 || true)
assert_output_contains "C11.1: cached mode sees nothing (documents the gap)" \
  "No changes to scan" "$C11_CACHED"

C11_AUTO=$(cd "$C11_ROOT/work" && bash "$SCAN_SCRIPT" 2>&1 || true)
assert_output_contains "C11.2: auto falls back to unpushed range" \
  "Scan scope: commit range .*index empty" "$C11_AUTO"
assert_output_contains "C11.3: auto detects secret in unpushed commit" \
  "Secrets / API keys.*FOUND" "$C11_AUTO"

C11_RANGE=$(cd "$C11_ROOT/work" && bash "$SCAN_SCRIPT" --mode range 2>&1 || true)
assert_output_contains "C11.4: explicit range mode detects it too" \
  "Secrets / API keys.*FOUND" "$C11_RANGE"

# Never-pushed branch: no upstream, clean tree. Must diff empty-tree..HEAD,
# not HEAD (which compares the worktree and is empty here).
C11_NOUP="$(mktemp -d)"
(
  cd "$C11_NOUP" && git init -q -b main .
  git config user.email t@example.com && git config user.name t
  echo "# Directory Update Log" > log.md
  printf 'AKIAIOSFODNN7EXAMPLE\n' > planted.txt
  git add -A && git commit -qm init
)
C11_NOUP_OUT=$(cd "$C11_NOUP" && bash "$SCAN_SCRIPT" 2>&1 || true)
assert_output_contains "C11.5: no upstream → scans whole branch" \
  "Secrets / API keys.*FOUND" "$C11_NOUP_OUT"

# Usage errors must exit 2, not 1.
for c11_arg in "--mode bogus" "--mode" "--range" "--badflag"; do
  c11_rc=0
  (cd "$C11_ROOT/work" && bash "$SCAN_SCRIPT" $c11_arg >/dev/null 2>&1) || c11_rc=$?
  assert_exit_code "C11.6: '$c11_arg' exits 2" 2 "$c11_rc"
done

# Empty repo (zero commits) must not error.
C11_EMPTY="$(mktemp -d)"
(cd "$C11_EMPTY" && git init -q -b main .)
c11_rc=0
(cd "$C11_EMPTY" && bash "$SCAN_SCRIPT" >/dev/null 2>&1) || c11_rc=$?
assert_exit_code "C11.7: empty repo exits 0" 0 "$c11_rc"

rm -rf "$C11_ROOT" "$C11_NOUP" "$C11_EMPTY"

# ── Test 12: Shape-based credential detection ──────────────────────
# The keyword-assignment regex only fires on `keyword: value`. A bare
# credential on its own line has no keyword in front of it.
echo "=== Test 12: Shape-based credentials ==="

c12_check() {
  local label="$1" payload="$2" want="$3"
  echo "$payload" > shape-c12.txt
  git add shape-c12.txt
  run_scan
  if [[ "$want" == "found" ]]; then
    assert_output_contains "$label" "Secrets / API keys.*FOUND" "$SCAN_OUTPUT"
  else
    assert_output_contains "$label" "Secrets / API keys.*✅" "$SCAN_OUTPUT"
  fi
  git reset -q HEAD shape-c12.txt
  rm -f shape-c12.txt
}

c12_check "C12.1: bare AWS access key id"  'AKIAIOSFODNN7EXAMPLE' found
c12_check "C12.2: GitHub personal token"   'ghp_abcdefghijklmnopqrstuvwxyz0123456789' found
c12_check "C12.3: PEM private key header"  '-----BEGIN RSA PRIVATE KEY-----' found
c12_check "C12.4: Google API key"          'AIzaSyA1234567890abcdefghijklmnopqrstuvw' found
c12_check "C12.5: ordinary prose is clean" 'The disk-storage and risk-sharing notes.' clean
c12_check "C12.6: short sk- word is clean" 'Use the sk-demo flag for testing.' clean

# ── Test 13: Post-write coverage for index.md (marker-aware) ───────
# Managed indexes (agentfs:generated marker) are skipped; hand-maintained
# index.md needs a "(relpath)" log trace — the shared basename alone
# must not satisfy it. Separate repo so log.md/index.md don't leak.
echo "=== Test 13: index.md post-write coverage ==="
C13_ROOT=$(mktemp -d)
C13_TODAY=$(date +%F)
c13_repo() {
  rm -rf "$C13_ROOT"; mkdir -p "$C13_ROOT"; cd "$C13_ROOT"
  git init -q; git config user.email t@example.com; git config user.name t
  mkdir -p knowledge/b1 skills
  printf '# Log\n\n<!-- Append-only. -->\n' > log.md
  printf '# Root\n' > index.md
  printf '# B1\n' > knowledge/b1/index.md
  printf '# Skills\n' > skills/index.md
  git add -A; git commit -qm init
}
c13_log() { printf '\n## %s 10:00\n- edit (%s)\n' "$C13_TODAY" "$1" >> log.md; }

c13_repo; echo x >> knowledge/b1/index.md; git add -A; run_scan
assert_output_contains "C13.1: unmarked bundle index, no log → GAP" "Post-write coverage.*GAP.*knowledge/b1/index.md" "$SCAN_OUTPUT"
c13_repo; printf '# Skills\n\n<!-- agentfs:generated by regen-indexes.py (skills) -->\n' > skills/index.md; git add -A; run_scan
assert_output_contains "C13.2: managed index (marker), no log → clean" "Post-write coverage.*✅" "$SCAN_OUTPUT"
c13_repo; echo x >> knowledge/b1/index.md; c13_log knowledge/b1/index.md; git add -A; run_scan
assert_output_contains "C13.3: unmarked index + (relpath) log → clean" "Post-write coverage.*✅" "$SCAN_OUTPUT"
c13_repo; echo x >> index.md; c13_log knowledge/b1/index.md; git add -A; run_scan
assert_output_contains "C13.4: root index, only another index logged → GAP" "Post-write coverage.*GAP.*index.md" "$SCAN_OUTPUT"
c13_repo; echo x >> index.md; c13_log index.md; git add -A; run_scan
assert_output_contains "C13.5: root index + (index.md) log → clean" "Post-write coverage.*✅" "$SCAN_OUTPUT"

# Log window = since the last push (@{upstream} committer time), not today.
# Upstream pushed yesterday 09:00; the change was logged yesterday 10:00
# (after the push) → in window. Logged yesterday 08:00 (before it) → GAP.
C13_YDAY=$(date -d yesterday +%F)
C13_REMOTE=$(mktemp -d)
c13_pushed_repo() {
  c13_repo
  rm -rf "$C13_REMOTE"; git init -q --bare "$C13_REMOTE"
  GIT_COMMITTER_DATE="$C13_YDAY 09:00" git commit -q --amend --no-edit
  git remote add origin "$C13_REMOTE"; git push -q -u origin HEAD 2>/dev/null
}
c13_pushed_repo; echo x >> knowledge/b1/index.md
printf '\n## %s 10:00\n- edit (knowledge/b1/index.md)\n' "$C13_YDAY" >> log.md; git add -A; run_scan
assert_output_contains "C13.6: logged yesterday after last push → clean" "Post-write coverage.*✅" "$SCAN_OUTPUT"
c13_pushed_repo; echo x >> knowledge/b1/index.md
printf '\n## %s 08:00\n- edit (knowledge/b1/index.md)\n' "$C13_YDAY" >> log.md; git add -A; run_scan
assert_output_contains "C13.7: logged before the file's last push → GAP" "Post-write coverage.*GAP.*knowledge/b1/index.md \\(since its last push" "$SCAN_OUTPUT"
# Per-file window: the file was last pushed yesterday 09:00; its change was
# logged at 10:00, then ANOTHER file was pushed at 12:00 without it → the
# trace is still after this file's last push → clean.
c13_pushed_repo; echo y >> skills/index.md; git add -A
GIT_COMMITTER_DATE="$C13_YDAY 12:00" git commit -qm other; git push -q 2>/dev/null
echo x >> knowledge/b1/index.md
printf '\n## %s 10:00\n- edit (knowledge/b1/index.md)\n' "$C13_YDAY" >> log.md; git add -A; run_scan
assert_output_contains "C13.8: logged between pushes, left out of the later one → clean" "Post-write coverage.*✅" "$SCAN_OUTPUT"
cd "$TMP_DIR"; rm -rf "$C13_ROOT" "$C13_REMOTE"

# ── Summary ────────────────────────────────────────────────────────
echo ""
echo "=== Summary ==="
echo "  Passed: $PASSED"
echo "  Failed: $FAILED"
[[ $FAILED -eq 0 ]] && echo "  ✅ All tests passed." || echo "  ❌ $FAILED test(s) failed."
exit $( [[ $FAILED -eq 0 ]] && echo 0 || echo 1 )
