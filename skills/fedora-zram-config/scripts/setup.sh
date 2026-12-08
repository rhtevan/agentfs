#!/usr/bin/env bash
# fedora-zram-config — setup.sh
# Converges /etc/systemd/zram-generator.conf (or removes it for --revert).
# Interface (args, signals, exit codes) is owned by ../SKILL.md.
# Implementation notes: config comparison is whitespace/comment-insensitive;
# --size is evaluated with a whitelisted Python AST (ram/min/max, + - * /) only
# to report the expected MiB and compare with the live device; the write itself
# goes through sudo (exit 3 with the exact command when sudo is not cached).
set -euo pipefail

SKILL="fedora-zram-config"
VERSION="1.0.0"
CONF="/etc/systemd/zram-generator.conf"

# shellcheck source=/dev/null
source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "$SKILL" "$VERSION" 2>/dev/null || true

finish() { trace_end 2>/dev/null || true; exit "$1"; }

SIZE="ram / 2"; ALGO="zstd"; DRY_RUN=false; REVERT=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --size)      SIZE="${2:-}"; shift 2 ;;
    --algorithm) ALGO="${2:-}"; shift 2 ;;
    --dry-run)   DRY_RUN=true; shift ;;
    --revert)    REVERT=true; shift ;;
    -h|--help)   echo "Usage: setup.sh [--size EXPR] [--algorithm ALG] [--revert] [--dry-run]  (see SKILL.md)"; finish 0 ;;
    *) echo "❌ Unknown argument: $1"; trace_step 1 "args" 2 "unknown argument" 2>/dev/null || true; finish 2 ;;
  esac
done

# ── Step 1: validate inputs ─────────────────────────────────
if [[ "$REVERT" == "false" ]]; then
  if [[ -z "$SIZE" || ! "$SIZE" =~ ^[0-9a-z\ \(\)/*+.,-]+$ ]]; then
    echo "❌ Invalid --size '$SIZE' (allowed: digits, 'ram', min/max, + - * / ( ) ,)"
    trace_step 1 "validate" 2 "bad size" 2>/dev/null || true; finish 2
  fi
  AVAIL_ALGOS="zstd lzo-rle lz4 lzo lz4hc 842"
  [[ -r /sys/block/zram0/comp_algorithm ]] && AVAIL_ALGOS=$(tr -d '[]' </sys/block/zram0/comp_algorithm)
  ALGO_OK=false
  for a in $AVAIL_ALGOS; do [[ "$a" == "$ALGO" ]] && ALGO_OK=true; done
  if [[ "$ALGO_OK" != "true" ]]; then
    echo "❌ Algorithm '$ALGO' not supported by this kernel (available: $AVAIL_ALGOS)"
    trace_step 1 "validate" 2 "bad algo=$ALGO" 2>/dev/null || true; finish 2
  fi
  MEM_MIB=$(awk '/^MemTotal:/ {printf "%d", $2/1024}' /proc/meminfo)
  EXPECT_MIB=$(python3 - "$SIZE" "$MEM_MIB" <<'PY' 2>/dev/null || true
import ast, sys
expr, ram = sys.argv[1], int(sys.argv[2])
tree = ast.parse(expr, mode="eval")
ok = (ast.Expression, ast.BinOp, ast.Call, ast.Name, ast.Constant, ast.Load,
      ast.Add, ast.Sub, ast.Mult, ast.Div, ast.UnaryOp, ast.USub)
for n in ast.walk(tree):
    if not isinstance(n, ok) or (isinstance(n, ast.Name) and n.id not in ("ram", "min", "max")):
        raise SystemExit(1)
print(int(eval(compile(tree, "<size>", "eval"), {"__builtins__": {}}, {"ram": ram, "min": min, "max": max})))
PY
)
  if [[ -z "$EXPECT_MIB" ]]; then
    echo "❌ Could not evaluate --size '$SIZE'"
    trace_step 1 "validate" 2 "eval failed" 2>/dev/null || true; finish 2
  fi
  echo "Desired: zram-size = $SIZE (→ ${EXPECT_MIB} MiB on this host), compression-algorithm = $ALGO"
  DESIRED=$(printf '[zram0]\nzram-size = %s\ncompression-algorithm = %s\n' "$SIZE" "$ALGO")
  trace_step 1 "validate" 0 "size=$SIZE expect_mib=$EXPECT_MIB algo=$ALGO" 2>/dev/null || true
else
  echo "Desired: no override ($CONF absent) → vendor default"
  trace_step 1 "validate" 0 "revert" 2>/dev/null || true
fi

# ── Step 2: compare config ──────────────────────────────────
norm() { sed -e 's/#.*//' -e 's/[[:space:]]//g' -e '/^$/d'; }
if [[ "$REVERT" == "true" ]]; then
  [[ -e "$CONF" ]] && CONFIG_STATE="PENDING" || CONFIG_STATE="CONVERGED"
else
  if [[ -f "$CONF" ]] && [[ "$(norm <"$CONF")" == "$(norm <<<"$DESIRED")" ]]; then
    CONFIG_STATE="CONVERGED"
  else
    CONFIG_STATE="PENDING"
  fi
fi
if [[ -f "$CONF" ]]; then echo "Current $CONF:"; sed 's/^/  /' "$CONF"; else echo "Current: $CONF absent"; fi
trace_step 2 "compare-config" 0 "state=$CONFIG_STATE" 2>/dev/null || true

# ── Step 3: compare live device (informational) ─────────────
LIVE="unknown"
if [[ -r /sys/block/zram0/disksize ]]; then
  LIVE_ALGO=$(sed -n 's/.*\[\([^]]*\)\].*/\1/p' /sys/block/zram0/comp_algorithm)
  LIVE_MIB=$(( $(cat /sys/block/zram0/disksize) / 1048576 ))
  echo "Live /dev/zram0: ${LIVE_MIB} MiB, $LIVE_ALGO"
  if [[ "$REVERT" == "false" ]]; then
    if [[ "$LIVE_ALGO" == "$ALGO" ]] && (( LIVE_MIB * 100 >= EXPECT_MIB * 98 && LIVE_MIB * 100 <= EXPECT_MIB * 102 )); then
      LIVE="match"
    else
      LIVE="mismatch"
    fi
  fi
fi
trace_step 3 "compare-live" 0 "live=$LIVE" 2>/dev/null || true

# ── Step 4: dry-run / converged exit ────────────────────────
if [[ "$CONFIG_STATE" == "CONVERGED" ]]; then
  echo "✅ zram config already converged"
  [[ "$LIVE" == "mismatch" ]] && echo "⚠️  Live device differs from config — reboot pending to activate."
  if [[ "$DRY_RUN" == "true" ]]; then echo "DRY_RUN_RESULT=CONVERGED"; else echo "APPLY_RESULT=OK"; fi
  trace_step 4 "converged" 0 "live=$LIVE" 2>/dev/null || true
  finish 0
fi
if [[ "$DRY_RUN" == "true" ]]; then
  echo "Change needed: $([[ "$REVERT" == "true" ]] && echo "remove $CONF" || echo "write $CONF")"
  echo "DRY_RUN_RESULT=PENDING"
  trace_step 4 "dry-run" 0 "pending" 2>/dev/null || true
  finish 0
fi

# ── Step 5: apply (privilege gate) ──────────────────────────
TS=$(date +%Y%m%d%H%M%S)
if [[ "$REVERT" == "true" ]]; then
  CMD="sudo mv $CONF $CONF.bak.$TS"
else
  BACKUP=""
  [[ -f "$CONF" ]] && BACKUP="sudo cp -p $CONF $CONF.bak.$TS && "
  CMD="${BACKUP}printf '%s\n' '[zram0]' 'zram-size = $SIZE' 'compression-algorithm = $ALGO' | sudo tee $CONF"
fi
if ! sudo -n true 2>/dev/null; then
  echo "🔒 Privilege required. Run in your terminal:"
  echo ""
  echo "  $CMD"
  echo ""
  echo "Then reboot (sudo systemctl reboot) and re-run: status.sh"
  echo "APPLY_RESULT=PRIVILEGE_REQUIRED"
  trace_step 5 "apply" 3 "sudo required" 2>/dev/null || true
  finish 3
fi
if ! bash -c "$CMD" >/dev/null; then
  echo "❌ Apply failed: $CMD"
  trace_step 5 "apply" 1 "command failed" 2>/dev/null || true
  finish 1
fi
echo "✅ Wrote change ($([[ "$REVERT" == "true" ]] && echo "override moved to $CONF.bak.$TS" || echo "$CONF"))"
echo "⚠️  Reboot required to activate. Do NOT live-reset /dev/zram0 (EBUSY; systemd re-creates it)."
echo "APPLY_RESULT=OK"
echo "REBOOT_REQUIRED=yes"
trace_step 5 "apply" 0 "applied reboot_required" 2>/dev/null || true
finish 0
