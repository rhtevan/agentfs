#!/usr/bin/env bash
# PL-01 — default IngressController on Nodes 1-3 (strategy §8.1; H1, H4, M13/DEC-12).
# Type: 🔧 (cluster; routers move, the ingress VIP follows them — expect a short *.apps blip).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
require_vars INGRESS_VIP CLUSTER_NAME BASE_DOMAIN
ev=$(evidence PL-01); man=$OPP_HOME/manifests/PL-01; mkdir -p "$man"
{ cat <<'EOF'
spec:
  replicas: 3
  routeAdmission:
    wildcardPolicy: WildcardsAllowed
  nodePlacement:
    nodeSelector:
      matchLabels:
        node-role.kubernetes.io/infra: ""
    tolerations:
EOF
  infra_tol "    "; } >"$man/ingresscontroller-patch.yaml"
info "rendered $man/ingresscontroller-patch.yaml"
dry_check PL-01
need_pass OD-05
IC=(ingresscontroller.operator.openshift.io default -n openshift-ingress-operator)
SEL=ingresscontroller.operator.openshift.io/deployment-ingresscontroller=default
HOST=console-openshift-console.apps.$CLUSTER_NAME.$BASE_DOMAIN

# 1. Patch + spec check.
if oc patch "${IC[@]}" --type merge --patch-file "$man/ingresscontroller-patch.yaml" >"$ev/patch.txt" 2>&1; then ok "IngressController default patched"
else bad "patch IngressController (see $ev/patch.txt)"; finish PL-01; fi
oc get "${IC[@]}" -o json >"$ev/ingresscontroller.json"
spec=$(jq -r '[.spec.replicas, .spec.routeAdmission.wildcardPolicy, (.spec.nodePlacement.nodeSelector.matchLabels["node-role.kubernetes.io/infra"] != null),
  ([.spec.nodePlacement.tolerations[]?.key] | (index("node-role.kubernetes.io/master") != null and index("node-role.kubernetes.io/control-plane") != null))] | map(tostring) | join(" ")' "$ev/ingresscontroller.json")
if [[ $spec == "3 WildcardsAllowed true true" ]]; then ok "spec: replicas 3, WildcardsAllowed, infra nodeSelector, master + control-plane tolerations"
else bad "IngressController spec '$spec' (want '3 WildcardsAllowed true true')"; fi

# 2. Routers: 3 Ready, 3 distinct masters.
oc rollout status deploy/router-default -n openshift-ingress --timeout=600s >"$ev/rollout.txt" 2>&1 || bad "router-default rollout not complete after 10 min (see $ev/rollout.txt)"
nodes=$(oc get pods -n openshift-ingress -l "$SEL" -o json | jq -r '.items[] | select(.status.phase=="Running" and .metadata.deletionTimestamp==null) | .spec.nodeName' | sort)
uniq_n=$(sort -u <<<"$nodes" | grep -c . || true); off=$(off_masters openshift-ingress "$SEL" | paste -sd' ')
if [[ $uniq_n == 3 && -z $off ]]; then ok "3 routers on 3 distinct masters: $(paste -sd' ' <<<"$nodes")"
else bad "routers: $uniq_n distinct node(s) [$(paste -sd' ' <<<"$nodes")]${off:+, off the masters: $off}"; fi

# 3. Ingress VIP (keepalived) follows the routers: exactly one holder, and it is a master. Up to 3 min.
for try in 1 2 3 4; do
  holders=""
  for n in $NODES; do node=$(nv "$n" NAME)
    oc debug "node/$node" --quiet -- chroot /host ip -4 -o addr show </dev/null 2>/dev/null | grep -q " $INGRESS_VIP/" && holders+="$node "
  done; holders=${holders% }
  [[ -n $holders && $holders != *" "* && $MASTER_NAMES == *" $holders "* ]] && break
  ((try < 4)) && sleep 45
done
echo "$holders" >"$ev/vip-holder.txt"
if [[ -n $holders && $holders != *" "* && $MASTER_NAMES == *" $holders "* ]]; then ok "ingress VIP $INGRESS_VIP held by master $holders"
else bad "ingress VIP $INGRESS_VIP held by '${holders:-nobody}' (want exactly one master)"; fi

# 4. Reachability from this host: through the VIP, and through DNS.
code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 15 --resolve "$HOST:443:$INGRESS_VIP" "https://$HOST/" 2>/dev/null)
[[ $code == 200 ]] && ok "https://$HOST via $INGRESS_VIP → 200" || bad "https://$HOST via $INGRESS_VIP → ${code:-no answer}"
code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 15 "https://$HOST/" 2>/dev/null)
[[ $code == 200 ]] && ok "https://$HOST via DNS → 200" || bad "https://$HOST via DNS → ${code:-no answer} (G-03 *.apps record?)"

# 5. Operator health.
co=$(oc get co ingress -o json 2>/dev/null | jq -r '[.status.conditions[] | select(.type=="Available" or .type=="Degraded") | "\(.type)=\(.status)"] | sort | join(" ")')
[[ $co == "Available=True Degraded=False" ]] && ok "ClusterOperator ingress $co" || bad "ClusterOperator ingress '${co:-unknown}'"
info "wildcard routes are allowed on the hub (needed by hosted-cluster ingress) — tenancy note in DEC-12 (M13)"
finish PL-01
