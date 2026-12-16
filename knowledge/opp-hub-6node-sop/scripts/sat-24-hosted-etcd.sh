#!/usr/bin/env bash
# SAT-24 — hosted etcd latency (strategy Rev 8.2 §12 SAT-24, §9.2, Appendix I): p99 WAL fsync < 10 ms on all 3
# hosted etcd members (clusters-<GUEST_NAME>, ODF RBD) over the SAT-HOLD load window (T0 → now, at most 24 h,
# at least 1 h). The p99 is taken over every fsync in the window (histogram increase), not a single 5-min sample.
# Type: 🔍 (read-only). FAIL → strategy Appendix I fallback decision by the owner (not scripted).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
ev=$(evidence SAT-24)
need_pass VZ-06
require_vars GUEST_NAME
HNS=clusters-$GUEST_NAME
t0f=$EVIDENCE_DIR/SAT-HOLD/t0.txt
[[ -s $t0f ]] || { echo "STOP: $t0f missing. VZ-06 records SAT-HOLD T0." >&2; exit 1; }
t0=$(head -1 "$t0f"); t0s=$(date -d "$t0" +%s) || { echo "STOP: bad T0 '$t0' in $t0f" >&2; exit 1; }
age=$(( ($(date +%s) - t0s) / 3600 ))
((age >= 1)) || { echo "STOP: SAT-HOLD started less than 1 h ago ($t0). Run SAT-24 after the load window." >&2; exit 1; }
W=$(( age > 24 ? 24 : age ))h
info "load window: last $W (SAT-HOLD T0 $t0). The hosted cluster must have carried its test load in this window."

# 1. Three hosted etcd members Running.
pods=$(oc get pods -n "$HNS" -l app=etcd -o json 2>/dev/null)
r=$(jq '[.items[] | select(.status.phase=="Running")] | length' <<<"${pods:-{\}}" 2>/dev/null)
[[ $r == 3 ]] && ok "hosted etcd: 3 members Running in $HNS" || bad "hosted etcd: ${r:-0} Running members in $HNS (want 3)"

# 2. p99 WAL fsync per member over the window.
q="histogram_quantile(0.99, sum by (pod, le) (increase(etcd_disk_wal_fsync_duration_seconds_bucket{namespace=\"$HNS\"}[$W])))"
printf '%s\n' "$q" >"$ev/query.promql"
prom_json "$q" >"$ev/p99-per-member.json"
jq -r '.[] | "\(.metric.pod) \(.value[1])"' "$ev/p99-per-member.json" >"$ev/p99.txt" 2>/dev/null
n=$(grep -c . "$ev/p99.txt" || true)
((n == 3)) || bad "hub Prometheus returned $n hosted etcd series for $HNS (want 3; is the namespace scraped by platform monitoring?)"
while read -r pod v; do
  [[ -n $pod ]] || continue
  ms=$(awk -v v="$v" 'BEGIN{ if (v=="NaN") print "NaN"; else printf "%.2f", v*1000 }')
  if [[ $ms != NaN ]] && awk -v m="$ms" 'BEGIN{exit !(m < 10)}'; then ok "$pod: p99 WAL fsync $ms ms over $W"
  else bad "$pod: p99 WAL fsync $ms ms over $W (want < 10 ms; Appendix I decision)"; fi
done <"$ev/p99.txt"
finish SAT-24
