#!/usr/bin/env bash
# prune-memory.sh — Remove graduated entries from a MEMORY.md file.
#
# Usage: bash prune-memory.sh <MEMORY_FILE> <ENTRY_CONTENT> [<ENTRY_CONTENT>...]
#
# Entry rules match okf-bundle-gen/scripts/scan-memories.sh, so the text that
# scanner prints after "[N]" can be passed back verbatim (or any unique
# substring of it; whitespace and a leading "- " are normalised):
#   - HTML comments (incl. multi-line template blocks) and heading lines are
#     never matched and never removed.
#   - § mode (a § outside comments exists): entries are the §-delimited
#     records; the preamble before the first § is protected.
#   - Block mode: each bullet (- / *) or plain paragraph is one entry and is
#     removed together with its continuation lines.
# A match must be unique; ambiguous or missing entries are left untouched.
# A timestamped backup is written only when the file is actually changed.
#
# Exit codes:
#   0 — All requested entries removed
#   1 — At least one entry not found or ambiguous (others may be removed)
#   2 — Usage error, file not found, or file not writable

set -euo pipefail

# shellcheck source=/dev/null
source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "okf-bundle-harvest" "7.4.1" 2>/dev/null || true

if [[ $# -lt 2 ]]; then
  echo "Usage: prune-memory.sh <MEMORY_FILE> <ENTRY_CONTENT> [<ENTRY_CONTENT>...]" >&2
  trace_step 1 "args" 2 "usage" 2>/dev/null || true; trace_end 2>/dev/null || true
  exit 2
fi
MEMORY_FILE="$1"; shift

if [[ ! -f "$MEMORY_FILE" ]]; then
  echo "ERROR: File not found: $MEMORY_FILE" >&2
  trace_step 1 "args" 2 "file not found" 2>/dev/null || true; trace_end 2>/dev/null || true
  exit 2
fi
if [[ ! -w "$MEMORY_FILE" ]]; then
  echo "ERROR: File is not writable: $MEMORY_FILE" >&2
  echo "SKIP: Cannot prune from read-only file. Remove manually." >&2
  trace_step 1 "args" 2 "not writable" 2>/dev/null || true; trace_end 2>/dev/null || true
  exit 2
fi
trace_step 1 "args" 0 "entries=$#" 2>/dev/null || true

RC=0
python3 - "$MEMORY_FILE" "$@" <<'PYEOF' || RC=$?
import re, shutil, sys, time

path, searches = sys.argv[1], sys.argv[2:]
norm = lambda s: re.sub(r"\s+", " ", s).strip()
searches = [re.sub(r"^[-*]\s+", "", norm(s)) for s in searches]
if any(not s for s in searches):
    print("ERROR: Empty entry content provided", file=sys.stderr)
    sys.exit(2)

with open(path) as f:
    text = f.read()

# Character mask of HTML comments (an unterminated comment runs to EOF).
in_comment = [False] * len(text)
for m in re.finditer(r"<!--.*?(-->|\Z)", text, re.S):
    for i in range(m.start(), m.end()):
        in_comment[i] = True
visible = lambda a, b: "".join(c for i, c in enumerate(text[a:b], a) if not in_comment[i])
seps = [i for i, c in enumerate(text) if c == "§" and not in_comment[i]]

# Build entries as (start, end, normalised visible text) character spans.
entries = []
if seps:
    mode = "section"
    bounds = seps + [len(text)]
    for k, s in enumerate(seps):
        body = visible(s + 1, bounds[k + 1])
        body = "\n".join(l for l in body.splitlines() if not l.lstrip().startswith("#"))
        if norm(body):
            entries.append((s, bounds[k + 1], norm(body)))
else:
    mode = "block"
    pos, cur = 0, None   # cur = [start, end, text]
    def flush():
        global cur
        if cur and norm(cur[2]):
            entries.append((cur[0], cur[1], norm(cur[2])))
        cur = None
    for line in text.splitlines(keepends=True):
        a, b = pos, pos + len(line)
        pos = b
        vis = visible(a, b)
        if vis.lstrip().startswith("#") or not vis.strip():
            flush(); continue
        if re.match(r"[-*]\s+", vis):
            flush()
            vis = re.sub(r"^[-*]\s+", "", vis)
        if cur is None:
            cur = [a, b, vis]
        else:
            cur[1], cur[2] = b, cur[2] + " " + vis
    flush()

removals, rc = [], 0
for s in searches:
    hits = [e for e in entries if s in e[2]]
    if len(hits) == 1:
        if hits[0] not in removals:
            removals.append(hits[0])
        print(f"PRUNED: {hits[0][2][:80]}")
    elif not hits:
        print(f"NOT FOUND: No entry matching: {s[:60]}")
        rc = 1
    else:
        print(f"AMBIGUOUS: {len(hits)} entries match '{s[:60]}' — pass a longer, unique substring:")
        for h in hits:
            print(f"  - {h[2][:80]}")
        rc = 1

if removals:
    backup = f"{path}.bak.{int(time.time())}"
    shutil.copy2(path, backup)
    out = text
    for a, b, _ in sorted(removals, reverse=True):
        out = out[:a] + out[b:]
        # Collapse a double blank line only at the removal seam.
        while a >= 2 and out[a - 2:a] == "\n\n" and out[a:a + 1] == "\n":
            out = out[:a] + out[a + 1:]
    out = out.rstrip() + "\n"
    with open(path, "w") as f:
        f.write(out)
    print(f"  Mode: {mode}   Removed: {len(removals)}   Source: {path}   Backup: {backup}")
else:
    print(f"  Mode: {mode}   No changes written: {path}")
sys.exit(rc)
PYEOF

trace_step 2 "prune" "$RC" "file=$(basename "$MEMORY_FILE")" 2>/dev/null || true
trace_end 2>/dev/null || true
exit "$RC"
