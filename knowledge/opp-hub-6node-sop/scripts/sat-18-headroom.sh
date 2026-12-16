#!/usr/bin/env bash
# SAT-18 — master headroom (strategy Rev 8.2 §12 SAT-18, Appendix A PromQL): on each of the 3 masters, CPU and
# memory requests ≤ 60 % and p95 24 h usage ≤ 60 %, with all platform services running (ACS, LokiStack, Quay,
# ACM, GitOps, Pipelines). Runs after the SAT-HOLD soak: ≥ 24 h since VZ-06 T0. Query 4 is the R15 form (avg by instance).
# Type: 🔍 (read-only).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
ev=$(evidence SAT-18)
need_pass VZ-06
t0f=$EVIDENCE_DIR/SAT-HOLD/t0.txt
[[ -s $t0f ]] || { echo "STOP: $t0f missing. VZ-06 records SAT-HOLD T0." >&2; exit 1; }
t0=$(head -1 "$t0f"); t0s=$(date -d "$t0" +%s) || { echo "STOP: bad T0 '$t0' in $t0f" >&2; exit 1; }
age=$(( ($(date +%s) - t0s) / 3600 ))
((age >= 24)) || { echo "STOP: SAT-HOLD has run ${age} h since T0 $t0. SAT-18 needs 24 h (ready at $(date -u -d "@$((t0s + 86400))" +%FT%TZ))." >&2; exit 1; }
info "SAT-HOLD T0 $t0 (${age} h ago)"

# 1. Platform services present and running (the 60 % must hold WITH them).
for ns in stackrox openshift-logging quay-enterprise open-cluster-management multicluster-engine openshift-gitops openshift-pipelines; do
  json=$(oc get pods -n "$ns" -o json 2>/dev/null) || { bad "$ns: query failed"; continue; }
  tot=$(jq '.items | length' <<<"$json")
  nr=$(jq -r '[.items[] | select(.status.phase!="Running" and .status.phase!="Succeeded") | .metadata.name] | join(" ")' <<<"$json")
  if ((tot == 0)); then bad "$ns: no pods (platform service missing)"
  elif [[ -n $nr ]]; then bad "$ns: not Running: $nr"
  else ok "$ns: $tot pods Running/Completed"; fi
done

# 2. Appendix A. Each inner expression gives one value per master; the gate is count(inner <= 0.60) == 3.
name=([1]="CPU requests" [2]="memory requests" [3]="p95 24 h CPU usage" [4]="p95 24 h memory usage")
q=()
q[1]='(sum(cluster:namespace:pod_cpu:active:kube_pod_container_resource_requests{resource="cpu"}
  * on(node) group_left() kube_node_role{role="master"}) by (node)
    / sum(kube_node_status_allocatable{resource="cpu"}
  * on(node) group_left() kube_node_role{role="master"}) by (node))'
q[2]='(sum(cluster:namespace:pod_memory:active:kube_pod_container_resource_requests{resource="memory"}
  * on(node) group_left() kube_node_role{role="master"}) by (node)
    / sum(kube_node_status_allocatable{resource="memory"}
  * on(node) group_left() kube_node_role{role="master"}) by (node))'
q[3]='quantile_over_time(0.95,
    (1 - avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[5m])))[24h:5m])
  * on(instance) group_left()
  label_replace(kube_node_role{role="master"}, "instance", "$1", "node", "(.+)")'
q[4]='quantile_over_time(0.95,
    (1 - avg by (instance) (node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes))[24h:5m])
  * on(instance) group_left()
  label_replace(kube_node_role{role="master"}, "instance", "$1", "node", "(.+)")'
: >"$ev/queries.promql"
for i in 1 2 3 4; do
  gate="count(
${q[i]} <= 0.60
) == 3"
  printf '# %s. %s\n%s\n\n' "$i" "${name[i]}" "$gate" >>"$ev/queries.promql"
  prom_json "${q[i]}" >"$ev/q$i-per-master.json"
  per=$(jq -r '[.[] | "\(.metric.node // .metric.instance)=\(.value[1] | tonumber * 10000 | round / 100)%"] | join(" ")' "$ev/q$i-per-master.json" 2>/dev/null)
  v=$(prom_query "$gate")
  [[ $v == 3 ]] && ok "${name[i]} ≤ 60 % on all 3 masters (${per:-no series})" \
    || bad "${name[i]}: not ≤ 60 % on all 3 masters (${per:-no series})"
done
finish SAT-18
