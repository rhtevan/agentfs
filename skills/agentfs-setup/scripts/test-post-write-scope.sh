#!/usr/bin/env bash
# test-post-write-scope.sh — post-write.sh scope detection is independent of cwd.
# Regression for 2026-12-11: PROJECT_ROOT was ./.agents relative to cwd, so a call
# from inside .agents/memories/ failed with "not under .agents/". Uses throwaway
# projects and a fake HOME under mktemp; touches no real log.
set -uo pipefail
PW="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/post-write.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
HDR='# Directory Update Log\n\n<!-- Append-only. Newest entries at top. -->\n'
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "  ✅ $1"; else fail=$((fail+1)); echo "  ❌ $1"; fi; }
mk() {  # project fixture: .agents/{log.md,index.md,memories/MEMORY.md}
  mkdir -p "$1/.agents/memories"; (cd "$1" && git init -q)
  printf "$HDR" > "$1/.agents/log.md"; echo x > "$1/.agents/memories/MEMORY.md"
  printf '# Index\n\n- [memories/MEMORY.md](memories/MEMORY.md)\n- [log.md](log.md)\n' > "$1/.agents/index.md"
  (cd "$1" && bash "$PW" .agents/index.md "fixture" >/dev/null 2>&1)
}
mk "$T/p"; mk "$T/q"; L="$T/p/.agents/log.md"
FH="$T/home"; mkdir -p "$FH/.agents/knowledge/b1"
for l in "$FH/.agents/log.md" "$FH/.agents/knowledge/log.md" "$FH/.agents/knowledge/b1/log.md"; do printf "$HDR" > "$l"; done
echo z > "$FH/.agents/knowledge/b1/c.md"; echo y > "$T/p/notes.md"

echo "post-write scope detection:"
(cd "$T/p/.agents/memories" && bash "$PW" "$T/p/.agents/memories/MEMORY.md" "s1" >/dev/null 2>&1)
ok "S1 from .agents/memories/ (absolute path) → rc 0, project log" "[[ \$? -eq 0 ]] && grep -q 's1 (memories/MEMORY.md)' '$L'"
(cd "$T/p" && bash "$PW" .agents/memories/MEMORY.md "s2" >/dev/null 2>&1)
ok "S2 from project root (relative path) → rc 0, project log" "[[ \$? -eq 0 ]] && grep -q 's2 (memories/MEMORY.md)' '$L'"
(cd "$T/q" && bash "$PW" "$T/p/.agents/memories/MEMORY.md" "s3" >/dev/null 2>&1)
ok "S3 from another project → logs to the file's project, not cwd's" "grep -q 's3' '$L' && ! grep -q 's3' '$T/q/.agents/log.md'"
(cd "$T/p" && bash "$PW" "$T/p/notes.md" "s4" >/dev/null 2>&1); rc=$?
ok "S4 file outside any .agents/ → rc 1" "[[ $rc -eq 1 ]]"
(cd "$T/p/.agents/memories" && bash "$PW" "$T/p/.agents/memories/GONE.md" "s5" --deleted >/dev/null 2>&1)
ok "S5 --deleted from a subdirectory → project log" "grep -q 's5 (memories/GONE.md)' '$L'"
(cd "$T/p/.agents/memories" && HOME="$FH" bash "$PW" "$FH/.agents/knowledge/b1/c.md" "s6" >/dev/null 2>&1)
ok "S6 knowledge bundle from a project subdir → triple-log in USER scope" \
   "grep -q s6 '$FH/.agents/knowledge/b1/log.md' && grep -q s6 '$FH/.agents/knowledge/log.md' && grep -q s6 '$FH/.agents/log.md' && ! grep -q s6 '$L'"

echo "post-write scope: passed $pass, failed $fail"
[[ $fail -eq 0 ]]
