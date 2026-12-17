#!/usr/bin/env bash
# crc-cleanup.sh — Reclaim disk space inside the CRC VM
# Usage: bash crc-cleanup.sh [--dry-run] [--targets LIST] [--help]
#
# Targets (comma-separated, or "all"; default: images,journal,apilogs,succeeded):
#   images     Unused CRI-O images              (crictl rmi --prune)
#   journal    systemd journal vacuumed to 256M (journalctl --vacuum-size)
#   apilogs    API server *.log older than 3 days (kube/openshift/oauth-apiserver)
#   succeeded  Pods in phase Succeeded, all namespaces
#   failed     Pods in phase Failed, all namespaces. Opt-in: they may be
#              demo or debugging evidence.
#
# Contract (knowledge: agentfs-engineering-evolution/dry-run-and-compliance-plan.md):
#   --dry-run  Measures every target read-only, prints per-target lines and
#              DRY_RUN_RESULT=PENDING|CONVERGED (exit 0), or
#              DRY_RUN_RESULT=UNKNOWN when a selected target cannot be measured (exit 1).
#   apply      Runs only the selected targets, prints APPLY_RESULT=OK|PARTIAL (exit 0).
#   exit 1     Precondition failed: VM down, SSH, oc not pointed at CRC, measurement error.
#   exit 2     Usage error (unknown argument or target). Nothing is changed.
#
# Requires: CRC VM running, SSH on 127.0.0.1:2222, oc pointed at the CRC API, jq + numfmt on host.
# shellcheck disable=SC2034  # CNT_<t>/EST_<t> are read via indirect expansion ${!c}
set -uo pipefail

# shellcheck source=/dev/null
source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-ctl" "3.0.0" 2>/dev/null || true

SSH_KEY="$HOME/.crc/machines/crc/id_ed25519"
SSH_HOST="127.0.0.1"
SSH_PORT="2222"
SSH_USER="core"
CRC_API="https://api.crc.testing:6443"
JOURNAL_MAX="256M"
JOURNAL_MAX_BYTES=$((256 * 1024 * 1024))
APILOG_DIRS="/var/log/kube-apiserver /var/log/openshift-apiserver /var/log/oauth-apiserver"
APILOG_AGE_DAYS=3
ALL_TARGETS="images journal apilogs succeeded failed"
DEFAULT_TARGETS="images,journal,apilogs,succeeded"
MIB=$((1024 * 1024))

# --- helpers ---

usage() { sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'; }
die() { echo "ERROR: $*" >&2; exit 1; }
usage_err() { echo "ERROR: $*" >&2; echo "No changes made. See --help." >&2; exit 2; }
human() { numfmt --to=iec-i --suffix=B "${1:-0}" 2>/dev/null || echo "${1:-0}B"; }

ssh_cmd() {
  ssh -i "$SSH_KEY" \
      -o StrictHostKeyChecking=no \
      -o UserKnownHostsFile=/dev/null \
      -o LogLevel=ERROR \
      -o BatchMode=yes \
      -o ConnectTimeout=10 \
      -p "$SSH_PORT" \
      "${SSH_USER}@${SSH_HOST}" "$@"
}

selected() { [[ " $TARGETS " == *" $1 "* ]]; }

# Remote snippet: existing API log dirs only (find with no path would search ".")
APILOG_FIND="dirs=''; for d in $APILOG_DIRS; do [ -d \"\$d\" ] && dirs=\"\$dirs \$d\"; done; [ -n \"\$dirs\" ] || exit 0; sudo find \$dirs -type f -name '*.log' -mtime +$APILOG_AGE_DAYS"

sysroot_used() { ssh_cmd "df -B1 --output=used /sysroot | tail -1" 2>/dev/null | tr -d ' '; }

# --- argument parsing (unknown arguments never fall through to apply) ---

DRY_RUN=false
TARGETS_RAW="$DEFAULT_TARGETS"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)   DRY_RUN=true ;;
    --targets)   [[ $# -ge 2 && -n "$2" ]] || usage_err "--targets needs a value"
                 TARGETS_RAW="$2"; shift ;;
    --targets=*) TARGETS_RAW="${1#*=}"; [[ -n "$TARGETS_RAW" ]] || usage_err "--targets needs a value" ;;
    -h|--help)   usage; exit 0 ;;
    *)           usage_err "unknown argument: $1" ;;
  esac
  shift
done

TARGETS=""
IFS=',' read -r -a _req <<< "$TARGETS_RAW"
for t in "${_req[@]}"; do
  t="${t// /}"
  [[ -z "$t" ]] && continue
  if [[ "$t" == "all" ]]; then TARGETS="$ALL_TARGETS"; continue; fi
  [[ " $ALL_TARGETS " == *" $t "* ]] || usage_err "unknown target: $t (valid: ${ALL_TARGETS// /,},all)"
  selected "$t" || TARGETS="${TARGETS:+$TARGETS }$t"
done
[[ -n "$TARGETS" ]] || usage_err "no targets selected"

# --- pre-flight ---

for cmd in crc oc ssh jq numfmt; do
  command -v "$cmd" >/dev/null 2>&1 || die "required command not found: $cmd"
done
[[ -f "$SSH_KEY" ]] || die "SSH key not found: $SSH_KEY"

crc status 2>/dev/null | grep -qE '^CRC VM:[[:space:]]+Running' \
  || die "CRC VM is not running. Start it first (crcstart)."

ssh_cmd "true" >/dev/null 2>&1 || die "Cannot SSH into CRC VM on ${SSH_HOST}:${SSH_PORT}"

# Cluster guard: pod actions must hit CRC, never whatever context is current
OC_SERVER=$(oc whoami --show-server 2>/dev/null || true)
[[ "$OC_SERVER" == "$CRC_API" ]] \
  || die "oc points at '${OC_SERVER:-<no context>}', not $CRC_API. Refusing to run. Fix: oc config use-context crc-admin"
if selected succeeded || selected failed; then
  oc whoami >/dev/null 2>&1 || die "oc is not logged in to $CRC_API (needed for pod targets). Fix: oc login -u kubeadmin $CRC_API"
fi
OC_CONTEXT=$(oc config current-context 2>/dev/null || echo "?")

TMP=$(mktemp -d) || die "mktemp failed"
trap 'rm -rf "$TMP"' EXIT

# --- before state ---

DISK_BEFORE=$(sysroot_used)
[[ "$DISK_BEFORE" =~ ^[0-9]+$ ]] || die "cannot read /sysroot usage inside the VM"
DISK_SIZE=$(ssh_cmd "df -B1 --output=size /sysroot | tail -1" 2>/dev/null | tr -d ' ')

echo "=== CRC Disk Usage (Before) ==="
echo "Disk (/sysroot): $(human "$DISK_BEFORE") of $(human "$DISK_SIZE") ($(( DISK_BEFORE * 100 / DISK_SIZE ))%)"
echo "Cluster:         $OC_SERVER (context $OC_CONTEXT)"
echo "Targets:         ${TARGETS// /,}"
echo ""

# --- dry-run: measure, never change ---
# Each measure_* sets CNT_<t> and EST_<t> (bytes; -1 = not measurable) or returns 1.

measure_images() {
  ssh_cmd "sudo crictl images -o json" > "$TMP/images.json" 2>/dev/null || return 1
  ssh_cmd "sudo crictl ps -a -o json"  > "$TMP/ctrs.json"   2>/dev/null || return 1
  local out
  out=$(jq -rn --slurpfile i "$TMP/images.json" --slurpfile c "$TMP/ctrs.json" '
    def norm: ltrimstr("sha256:");
    ([ $c[0].containers[] | (.image.image // empty), (.imageRef // empty) ]
       | map(select(. != "") | norm | {(.): true}) | add // {}) as $used
    | [ $i[0].images[]
        | select(.pinned != true)
        | select(([.id] + (.repoDigests // []) + (.repoTags // [])) | map(norm) | any($used[.]) | not) ]
    | "\(length) \(map(.size | tonumber) | add // 0)"') || return 1
  read -r CNT_images EST_images <<< "$out"
}

measure_journal() {
  local out total archived
  out=$(ssh_cmd "sudo find /var/log/journal /run/log/journal -type f -name '*.journal*' -printf '%s %f\n' 2>/dev/null; true") || return 1
  total=$(awk '{s+=$1} END{print s+0}' <<< "$out")
  archived=$(awk '$2 ~ /@/ {s+=$1} END{print s+0}' <<< "$out")
  JOURNAL_TOTAL=$total
  # vacuum removes archived files only, until the total is <= JOURNAL_MAX
  local over=$(( total - JOURNAL_MAX_BYTES ))
  (( over < 0 )) && over=0
  EST_journal=$(( over < archived ? over : archived ))
  CNT_journal=$(( EST_journal >= MIB ? 1 : 0 ))
}

measure_apilogs() {
  local out
  out=$(ssh_cmd "$APILOG_FIND -printf '%s\n'") || return 1
  CNT_apilogs=$(grep -c . <<< "$out")
  EST_apilogs=$(awk '{s+=$1} END{print s+0}' <<< "$out")
}

measure_pods() {   # $1 = succeeded|failed
  local phase out
  phase="$(tr '[:lower:]' '[:upper:]' <<< "${1:0:1}")${1:1}"
  out=$(oc get pods -A --field-selector="status.phase=$phase" \
        -o jsonpath='{range .items[*]}{.metadata.namespace}{"\n"}{end}' 2>/dev/null) || return 1
  printf -v "CNT_$1" '%s' "$(grep -c . <<< "$out")"
  printf -v "EST_$1" '%s' "-1"
  printf -v "NS_$1" '%s' "$(grep . <<< "$out" | sort | uniq -c | sort -rn | awk '{printf "%s%s %s", (NR>1?", ":""), $1, $2}')"
}

describe() {   # $1 = target → one human line for dry-run
  local t=$1 c e
  c="CNT_$t"; e="EST_$t"; c=${!c}; e=${!e}
  case "$t" in
    images)    (( c > 0 )) && echo "WOULD PRUNE $c unused image(s), up to ~$(human "$e") (shared layers: upper bound)" \
                           || echo "NO CHANGE (no unused images)" ;;
    journal)   (( c > 0 )) && echo "WOULD VACUUM ~$(human "$e") (journal $(human "$JOURNAL_TOTAL") → target ${JOURNAL_MAX}iB)" \
                           || echo "NO CHANGE (journal $(human "$JOURNAL_TOTAL"), at or under target ${JOURNAL_MAX}iB)" ;;
    apilogs)   (( c > 0 )) && echo "WOULD DELETE $c log file(s) older than ${APILOG_AGE_DAYS}d, ~$(human "$e") (audit history lost)" \
                           || echo "NO CHANGE (no *.log older than ${APILOG_AGE_DAYS}d)" ;;
    succeeded|failed)
      local ns="NS_$t"; ns=${!ns}
      (( c > 0 )) && echo "WOULD DELETE $c pod(s): $ns" \
                  || echo "NO CHANGE (no $t pods)" ;;
  esac
}

if $DRY_RUN; then
  CHANGES=0; MEASURE_ERR=0; EST_TOTAL=0
  step=0
  for t in $ALL_TARGETS; do
    step=$((step + 1))
    case "$t" in
      succeeded|failed) measure_pods "$t" ;;
      *) "measure_$t" ;;
    esac
    rc=$?
    if selected "$t"; then tag="[dry-run]"; else tag="[skipped]"; fi
    if (( rc != 0 )); then
      printf '%s %-10s ERROR: could not measure\n' "$tag" "$t:"
      selected "$t" && MEASURE_ERR=$((MEASURE_ERR + 1))
      continue
    fi
    line=$(describe "$t")
    selected "$t" || line="${line/WOULD /not selected, would }"
    printf '%s %-10s %s\n' "$tag" "$t:" "$line"
    trace_step "$step" "measure-$t" "$rc" "" 2>/dev/null || true
    if selected "$t"; then
      c="CNT_$t"; e="EST_$t"
      (( ${!c} > 0 )) && CHANGES=$((CHANGES + 1))
      (( ${!e} > 0 )) && EST_TOTAL=$((EST_TOTAL + ${!e}))
    fi
  done
  echo ""
  echo "Estimated reclaim (selected, upper bound): ~$(human "$EST_TOTAL") + pod storage"
  if (( MEASURE_ERR > 0 )); then
    echo "DRY_RUN_RESULT=UNKNOWN"
    echo "$MEASURE_ERR selected target(s) could not be measured. Do not apply."
    trace_end 2>/dev/null || true
    exit 1
  elif (( CHANGES == 0 )); then
    echo "DRY_RUN_RESULT=CONVERGED"
    echo "Nothing to reclaim for the selected targets."
  else
    echo "DRY_RUN_RESULT=PENDING"
    echo "$CHANGES target(s) would change. Destructive: get approval per target, then run with --targets <approved>."
  fi
  trace_end 2>/dev/null || true
  exit 0
fi

# --- apply: selected targets only ---

FAILS=0
fail() { echo "  FAILED: $*"; FAILS=$((FAILS + 1)); }

if selected images; then
  echo "--- images: pruning unused container images ---"
  out=$(ssh_cmd "sudo crictl rmi --prune" 2>&1); rc=$?
  n=$(grep -c '^Deleted' <<< "$out")
  echo "  Pruned $n image(s)"
  (( rc != 0 )) && fail "crictl rmi --prune exit $rc: $(grep -v '^Deleted' <<< "$out" | head -3 | tr '\n' ' ')"
  trace_step 1 "images" "$rc" "" 2>/dev/null || true
fi

if selected journal; then
  echo "--- journal: vacuuming to $JOURNAL_MAX ---"
  out=$(ssh_cmd "sudo journalctl --vacuum-size=$JOURNAL_MAX" 2>&1); rc=$?
  freed=0
  while read -r tok; do
    tok=${tok%B}; [[ -z "$tok" ]] && continue
    b=$(numfmt --from=iec "$tok" 2>/dev/null || echo 0)
    freed=$((freed + b))
  done < <(grep -oP 'freed \K\S+' <<< "$out")
  echo "  Journal freed: $(human "$freed")"
  (( rc != 0 )) && fail "journalctl --vacuum-size exit $rc: $(tail -2 <<< "$out" | tr '\n' ' ')"
  trace_step 2 "journal" "$rc" "" 2>/dev/null || true
fi

if selected apilogs; then
  echo "--- apilogs: deleting *.log older than ${APILOG_AGE_DAYS}d ---"
  out=$(ssh_cmd "$APILOG_FIND -print -delete" 2>&1); rc=$?
  echo "  Deleted $(grep -c '^/' <<< "$out") log file(s)"
  (( rc != 0 )) && fail "find -delete exit $rc: $(grep -v '^/' <<< "$out" | head -3 | tr '\n' ' ')"
  trace_step 3 "apilogs" "$rc" "" 2>/dev/null || true
fi

for t in succeeded failed; do
  selected "$t" || continue
  phase="$(tr '[:lower:]' '[:upper:]' <<< "${t:0:1}")${t:1}"
  echo "--- $t: deleting pods in phase $phase ---"
  out=$(oc delete pods -A --field-selector="status.phase=$phase" --wait=false 2>&1); rc=$?
  echo "  Deleted $(grep -c ' deleted' <<< "$out") pod(s)"
  (( rc != 0 )) && fail "oc delete ($phase) exit $rc: $(head -3 <<< "$out" | tr '\n' ' ')"
  trace_step 4 "pods-$t" "$rc" "" 2>/dev/null || true
done

# --- after state ---

echo ""
echo "=== CRC Disk Usage (After) ==="
DISK_AFTER=$(sysroot_used)
if [[ "$DISK_AFTER" =~ ^[0-9]+$ ]]; then
  echo "Disk (/sysroot): $(human "$DISK_AFTER") of $(human "$DISK_SIZE") ($(( DISK_AFTER * 100 / DISK_SIZE ))%)"
  delta=$(( DISK_BEFORE - DISK_AFTER ))
  if (( delta >= 0 )); then
    echo "Total space reclaimed: ~$(human "$delta")"
  else
    echo "Total space reclaimed: 0 (disk grew by $(human $(( -delta ))) during cleanup; workloads still writing)"
  fi
else
  fail "cannot read /sysroot usage after cleanup"
fi

echo ""
if (( FAILS == 0 )); then
  echo "APPLY_RESULT=OK"
else
  echo "APPLY_RESULT=PARTIAL"
  echo "$FAILS step(s) failed. Review above."
fi
trace_end 2>/dev/null || true
exit 0
