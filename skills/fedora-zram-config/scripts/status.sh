#!/usr/bin/env bash
# fedora-zram-config — status.sh
# Read-only report; interface and SUGGESTION rules are owned by ../SKILL.md.
# Implementation notes: no `set -e` so a missing tool (crc, tuned-adm, journalctl
# permissions) degrades a section instead of aborting; CRC guest RAM is shmem,
# so qemu VmSwap is not used for swapped guest pages.
set -uo pipefail

SKILL="fedora-zram-config"
VERSION="1.0.1"
CONF="/etc/systemd/zram-generator.conf"
VENDOR_CONF="/usr/lib/systemd/zram-generator.conf"

# shellcheck source=/dev/null
source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "$SKILL" "$VERSION" 2>/dev/null || true

if [[ ! -r /proc/meminfo ]]; then
  echo "❌ /proc/meminfo not readable — not a Linux host?"
  trace_step 1 "meminfo" 1 "unreadable" 2>/dev/null || true
  trace_end 2>/dev/null || true
  exit 1
fi

mi() { awk -v k="$1:" '$1==k {print $2}' /proc/meminfo; }   # kB
gib() { awk -v kb="$1" 'BEGIN {printf "%.1f", kb/1048576}'; }

# ── 1. Host RAM ──────────────────────────────────────────────
MEM_TOTAL_KB=$(mi MemTotal); MEM_AVAIL_KB=$(mi MemAvailable); SHMEM_KB=$(mi Shmem)
SWAP_TOTAL_KB=$(mi SwapTotal); SWAP_FREE_KB=$(mi SwapFree)
SWAP_USED_KB=$(( SWAP_TOTAL_KB - SWAP_FREE_KB ))
SWAP_PCT=0; (( SWAP_TOTAL_KB > 0 )) && SWAP_PCT=$(( SWAP_USED_KB * 100 / SWAP_TOTAL_KB ))
echo "=== Host memory ==="
echo "MemTotal:      $(gib "$MEM_TOTAL_KB") GiB"
echo "MemAvailable:  $(gib "$MEM_AVAIL_KB") GiB"
echo "Shmem:         $(gib "$SHMEM_KB") GiB   (CRC guest RAM is shmem-backed)"
echo "Swap used:     $(gib "$SWAP_USED_KB") / $(gib "$SWAP_TOTAL_KB") GiB (${SWAP_PCT}%)"
trace_step 1 "host-memory" 0 "total_kb=$MEM_TOTAL_KB swap_pct=$SWAP_PCT" 2>/dev/null || true

# ── 2. zram device + swap devices ────────────────────────────
echo ""
echo "=== zram / swap devices ==="
ZRAM_ALGO="none"; ZRAM_DISK_B=0
if command -v zramctl >/dev/null 2>&1 && [[ -e /sys/block/zram0 ]]; then
  zramctl 2>/dev/null || true
  ZRAM_ALGO=$(sed -n 's/.*\[\([^]]*\)\].*/\1/p' /sys/block/zram0/comp_algorithm 2>/dev/null)
  ZRAM_DISK_B=$(cat /sys/block/zram0/disksize 2>/dev/null || echo 0)
  if [[ -r /sys/block/zram0/mm_stat ]]; then
    read -r ORIG COMPR USED _ <<<"$(cat /sys/block/zram0/mm_stat)"
    # Ratio is meaningless on a near-empty device (4 KiB / 64 B = 64:1).
    if (( ORIG >= 1048576 && COMPR > 0 )); then
      echo "Compression ratio: $(awk -v o="$ORIG" -v c="$COMPR" 'BEGIN{printf "%.2f", o/c}'):1  (mem_used_total $(awk -v b="$USED" 'BEGIN{printf "%.1f", b/1073741824}') GiB)"
    fi
  fi
else
  echo "No /dev/zram0 present."
fi
echo "--- /proc/swaps ---"
cat /proc/swaps
trace_step 2 "zram-device" 0 "algo=$ZRAM_ALGO disksize=$ZRAM_DISK_B" 2>/dev/null || true

# ── 3. Generator config ──────────────────────────────────────
echo ""
echo "=== zram-generator config ==="
if [[ -f "$CONF" ]]; then
  echo "$CONF (override, active):"; sed 's/^/  /' "$CONF"
  CONF_STATE="override"
else
  echo "$CONF: absent → vendor default applies"
  [[ -f "$VENDOR_CONF" ]] && grep -v '^\s*#' "$VENDOR_CONF" | grep -v '^\s*$' | sed 's/^/  /'
  CONF_STATE="default"
fi
for d in /etc/systemd/zram-generator.conf.d /usr/lib/systemd/zram-generator.conf.d /run/systemd/zram-generator.conf.d; do
  if compgen -G "$d/*.conf" >/dev/null; then
    printf 'Drop-ins in %s:' "$d"; for f in "$d"/*.conf; do printf ' %s' "${f##*/}"; done; echo
  fi
done
grep -qw 'systemd.zram=0' /proc/cmdline && echo "⚠️  kernel cmdline has systemd.zram=0 — zram disabled"
trace_step 3 "generator-config" 0 "state=$CONF_STATE" 2>/dev/null || true

# ── 4. Tuning ───────────────────────────────────────────────
echo ""
echo "=== Tuning ==="
SWAPPINESS=$(cat /proc/sys/vm/swappiness)
echo "vm.swappiness: $SWAPPINESS"
SYSCTL_FILES=$(grep -ls 'swappiness' /etc/sysctl.d/*.conf /etc/sysctl.conf 2>/dev/null | tr '\n' ' ')
echo "swappiness pinned by: ${SYSCTL_FILES:-none (tuned/kernel default)}"
if command -v tuned-adm >/dev/null 2>&1; then
  tuned-adm active 2>/dev/null | sed 's/^/tuned: /'
fi
trace_step 4 "tuning" 0 "swappiness=$SWAPPINESS" 2>/dev/null || true

# ── 5. CRC VM ───────────────────────────────────────────────
echo ""
echo "=== CRC VM ==="
CRC_MEM_MIB=""
if command -v crc >/dev/null 2>&1; then
  CRC_MEM_MIB=$(crc config get memory 2>/dev/null | grep -oE '[0-9]+' | tail -1)
fi
if [[ -z "$CRC_MEM_MIB" && -r "${HOME}/.crc/crc.json" ]]; then
  CRC_MEM_MIB=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("memory",""))' "${HOME}/.crc/crc.json" 2>/dev/null)
fi
if [[ -n "$CRC_MEM_MIB" ]]; then
  echo "CRC configured memory: ${CRC_MEM_MIB} MiB ($(awk -v m="$CRC_MEM_MIB" 'BEGIN{printf "%.1f", m/1024}') GiB)"
else
  echo "CRC not installed/configured."
fi
QPID=$(pgrep -f 'qemu-system.*crc' | head -1 || true)
if [[ -n "$QPID" ]]; then
  QRSS_KB=$(awk '/^VmRSS:/ {print $2}' "/proc/$QPID/status" 2>/dev/null)
  echo "qemu (pid $QPID) RSS: $(gib "${QRSS_KB:-0}") GiB  — swapped guest pages are shmem, not in VmSwap"
else
  echo "CRC VM not running."
fi
# systemd logs a per-scope resource summary when the VM stops; it is the
# only post-hoc record of the session's true RAM and swap peaks.
LAST=$(journalctl -q --no-pager -o short-iso -S -14d -g 'crc\.scope: Consumed' 2>/dev/null | tail -1 || true)
if [[ -n "$LAST" ]]; then
  L_END=$(cut -d' ' -f1 <<<"$LAST")
  L_WALL=$(sed -n 's/.* over \(.*\) wall clock time.*/\1/p' <<<"$LAST" | sed 's/\.[0-9]*s$/s/')
  L_MEM=$(sed -n 's/.* \([0-9.]*[KMGT]\) memory peak.*/\1/p' <<<"$LAST")
  L_SWAP=$(sed -n 's/.* \([0-9.]*[KMGT]\) memory swap peak.*/\1/p' <<<"$LAST")
  L_PCT=""
  if [[ "$L_SWAP" == *G ]] && (( ZRAM_DISK_B > 0 )); then
    L_PCT=" ($(awk -v s="${L_SWAP%G}" -v d="$ZRAM_DISK_B" 'BEGIN{printf "%d", s*1073741824*100/d}')% of current zram)"
  fi
  echo "Last CRC session (ended $L_END, ${L_WALL:-?}): RAM peak ${L_MEM:-?}, swap peak ${L_SWAP:-?}${L_PCT}"
else
  echo "Last CRC session: no record in the journal (last 14 days)"
fi
trace_step 5 "crc" 0 "crc_mem_mib=${CRC_MEM_MIB:-none} running=$([[ -n "$QPID" ]] && echo yes || echo no)" 2>/dev/null || true

# ── 6. Pressure + OOM ───────────────────────────────────────
echo ""
echo "=== Pressure / OOM (this boot) ==="
[[ -r /proc/pressure/memory ]] && sed 's/^/psi /' /proc/pressure/memory
OOMD_KILLS=$(journalctl -u systemd-oomd -b --no-pager 2>/dev/null | grep -ci 'killed' || true)
KERN_OOM=$(journalctl -k -b --no-pager 2>/dev/null | grep -ci 'out of memory' || true)
echo "systemd-oomd kills: ${OOMD_KILLS:-0}   kernel OOM events: ${KERN_OOM:-0}"
trace_step 6 "pressure" 0 "oomd=$OOMD_KILLS kern_oom=$KERN_OOM" 2>/dev/null || true

# ── 7. Deterministic suggestion ─────────────────────────────
echo ""
echo "=== Suggestion ==="
MEM_TOTAL_MIB=$(( MEM_TOTAL_KB / 1024 ))
BIG_VM=no
[[ -n "$CRC_MEM_MIB" ]] && (( CRC_MEM_MIB * 2 >= MEM_TOTAL_MIB )) && BIG_VM=yes
SWAP_FULL=no; (( SWAP_PCT >= 90 )) && SWAP_FULL=yes
HALF_B=$(( MEM_TOTAL_MIB / 2 * 1048576 ))
AT_HALF=no
(( ZRAM_DISK_B * 100 >= HALF_B * 98 )) && [[ "$ZRAM_ALGO" == "zstd" ]] && AT_HALF=yes
if [[ "$AT_HALF" == "yes" ]]; then
  if [[ "$SWAP_FULL" == "yes" ]]; then
    echo "SUGGESTION=GROW_BEYOND_ZRAM  zram already ram/2 zstd and ≥90% full → add a disk swapfile tier or reduce VM/app memory."
  else
    echo "SUGGESTION=OK  zram is ram/2 zstd; swap ${SWAP_PCT}% used."
  fi
elif [[ "$BIG_VM" == "yes" || "$SWAP_FULL" == "yes" ]]; then
  echo "SUGGESTION=RESIZE  big_vm=$BIG_VM swap_full=$SWAP_FULL → run: setup.sh --size 'ram / 2' --algorithm zstd --dry-run"
else
  echo "SUGGESTION=OK  default zram is adequate (big_vm=no, swap ${SWAP_PCT}% used)."
fi
trace_step 7 "suggestion" 0 "big_vm=$BIG_VM swap_full=$SWAP_FULL at_half=$AT_HALF" 2>/dev/null || true
trace_end 2>/dev/null || true
exit 0
