#!/usr/bin/env bash
# placement-audit.sh — per owning workload: infra nodeSelector? master + control-plane NoSchedule tolerations?
# Usage: placement-audit.sh <namespace>...
# One line per owner (pod-template hash stripped), tab-separated:
#   <ns>  <Kind>/<owner>  sel=Y|n  tol-master=Y|n  tol-cp=Y|n  <phase>[ (tolerates-all)]
# Exit: 0 ok · 2 usage · 1 oc/jq failure
set -uo pipefail
source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-gitops-pipelines-config" "placement-audit" 2>/dev/null || true

[[ $# -ge 1 ]] || { echo "Usage: placement-audit.sh <namespace>..." >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "❌ jq not found" >&2; exit 1; }
rc=0
for ns in "$@"; do
  # Missing namespaces print nothing (an optional component may not exist).
  oc get ns "$ns" >/dev/null 2>&1 || continue
  json=$(oc get pods -n "$ns" -o json --request-timeout=20s 2>/dev/null) || { echo "❌ oc get pods -n $ns failed" >&2; rc=1; continue; }
  jq -r --arg ns "$ns" '
    .items[] | select(.status.phase=="Running" or .status.phase=="Pending")
    | (.metadata.ownerReferences[0] // {kind:"none",name:.metadata.name}) as $o
    | ($o.name | sub("-[a-z0-9]{8,10}$"; "")) as $owner
    | ((.spec.nodeSelector // {}) | has("node-role.kubernetes.io/infra")) as $sel
    | ([.spec.tolerations[]? | select(.key=="node-role.kubernetes.io/master" and .effect=="NoSchedule")] | length > 0) as $tm
    | ([.spec.tolerations[]? | select(.key=="node-role.kubernetes.io/control-plane" and .effect=="NoSchedule")] | length > 0) as $tc
    | ([.spec.tolerations[]? | select(.operator=="Exists" and (.key==null or .key==""))] | length > 0) as $all
    | "\($ns)\t\($o.kind)/\($owner)\tsel=\(if $sel then "Y" else "n" end)\ttol-master=\(if $tm or $all then "Y" else "n" end)\ttol-cp=\(if $tc or $all then "Y" else "n" end)\t\(.status.phase)\(if $all then " (tolerates-all)" else "" end)"' <<<"$json"
done | sort -u
trace_step 1 "audit" "$rc" "" 2>/dev/null || true
trace_end 2>/dev/null || true
exit "$rc"
