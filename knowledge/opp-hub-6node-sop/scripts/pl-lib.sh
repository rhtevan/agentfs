#!/usr/bin/env bash
# pl-lib.sh — helpers for Part 8 (platform services) and Part 9 (virt + HCP). Sourced after sop-lib.sh; never run directly.
# shellcheck disable=SC2034
MASTER_NAMES=" $(for n in $MASTERS; do printf '%s ' "$(nv "$n" NAME)"; done)"
WORKER_NAMES=" $(for n in $WORKERS; do printf '%s ' "$(nv "$n" NAME)"; done)"

# infra_tol <indent> — the three infra tolerations (master, control-plane, infra) as a YAML list.
infra_tol() { local p=$1 k; for k in master control-plane infra; do
  printf '%s- key: node-role.kubernetes.io/%s\n%s  operator: Exists\n%s  effect: NoSchedule\n' "$p" "$k" "$p" "$p"; done; }

# off_masters <namespace> [label-selector] — prints "pod@node" for every Running/Pending pod that is NOT on
# Nodes 1-3. DaemonSet pods and static (Node-owned) pods are skipped. Fails closed: prints QUERY-FAILED.
off_masters() { local ns=$1 sel=${2:-} json
  json=$(oc get pods -n "$ns" ${sel:+-l "$sel"} -o json 2>/dev/null) || { echo "QUERY-FAILED@$ns"; return; }
  jq -r --arg m "$MASTER_NAMES" '.items[]
    | select(.status.phase=="Running" or .status.phase=="Pending")
    | select([.metadata.ownerReferences[]?.kind] | any(.=="DaemonSet" or .=="Node") | not)
    | (.spec.nodeName // "-") as $node | select($m | contains(" " + $node + " ") | not)
    | "\(.metadata.name)@\($node)"' <<<"$json" 2>/dev/null || echo "JQ-FAILED@$ns"; }

# prom_query <promql> — first sample value from the in-cluster Prometheus (empty if none).
prom_query() { oc exec -n openshift-monitoring prometheus-k8s-0 -c prometheus </dev/null -- \
  curl -s --data-urlencode "query=$1" http://localhost:9090/api/v1/query 2>/dev/null | jq -r '.data.result[0].value[1] // empty' 2>/dev/null; }
# prom_json <promql> — the full result array as compact JSON ([] if none). Used by the SAT scripts for per-node evidence.
prom_json() { local r; r=$(oc exec -n openshift-monitoring prometheus-k8s-0 -c prometheus </dev/null -- \
  curl -s --data-urlencode "query=$1" http://localhost:9090/api/v1/query 2>/dev/null | jq -c '.data.result // []' 2>/dev/null); printf '%s\n' "${r:-[]}"; }

# off_workers <namespace> [label-selector] — prints "pod@node" for every Running/Pending pod that is NOT on
# Nodes 4-6. DaemonSet pods ARE included (CNV / HCP must stay on the hypervisors); static pods are skipped.
off_workers() { local ns=$1 sel=${2:-} json
  json=$(oc get pods -n "$ns" ${sel:+-l "$sel"} -o json 2>/dev/null) || { echo "QUERY-FAILED@$ns"; return; }
  jq -r --arg w "$WORKER_NAMES" '.items[]
    | select(.status.phase=="Running" or .status.phase=="Pending")
    | select([.metadata.ownerReferences[]?.kind] | any(.=="Node") | not)
    | (.spec.nodeName // "-") as $node | select($w | contains(" " + $node + " ") | not)
    | "\(.metadata.name)@\($node)"' <<<"$json" 2>/dev/null || echo "JQ-FAILED@$ns"; }

# cond <resource> <namespace|""> <condition-type> — prints the condition status (True/False/Unknown).
cond() { oc get "$1" ${2:+-n "$2"} -o json 2>/dev/null | jq -r --arg t "$3" '[.status.conditions[]? | select(.type==$t) | .status][0] // "Unknown"' 2>/dev/null || echo Unknown; }

# wait_until <timeout-sec> <interval-sec> <command...> — 0 as soon as the command succeeds, 1 on timeout.
wait_until() { local end=$((SECONDS + $1)) i=$2; shift 2
  while :; do "$@" && return 0; ((SECONDS < end)) || return 1; sleep "$i"; done; }
