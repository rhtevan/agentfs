#!/usr/bin/env bash
# OP-04 — operator placement: patch the Subscriptions in infra namespaces (incl. ACM child subscriptions); ODF is not an
# infra namespace in Rev 8.2 (DEC-16, all ODF on Nodes 4-6). Audit Deployment pods, restart persistence check
# (GAP-08, GAP-09, M16, H1; operator half of SAT-08 — the Rev 6 SAT-09 restart check is kept as part of SAT-08).
# Type: 🔧 (cluster; operator pods restart, no node reboot).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$SOP_DIR/op-lib.sh"
ev=$(evidence OP-04); man=$OPP_HOME/manifests/OP-04; mkdir -p "$man"
HOLD=${OP_SAT09_HOLD_SEC:-120}
jq -n --argjson c "$OP_INFRA_CONFIG_JSON" '{spec:{config:$c}}' >"$man/subscription-config-patch.json"
info "rendered $man/subscription-config-patch.json (merge patch for every Subscription in an infra namespace)"
dry_check OP-04
need_pass OP-03
passed_after OP-03 D1-02 || { echo "STOP: re-run the D1-02 namespace sweep after OP-03 first (SOP §5.4)." >&2; exit 1; }

INFRA_NS=$(op_rows | awk -F'|' '$5=="infra"{print $3}' | awk '!s[$0]++')
OTHER_NS=$(op_rows | awk -F'|' '$5!="infra"{print $3}' | awk '!s[$0]++')
MASTER_NAMES=" $(for n in $MASTERS; do printf '%s ' "$(nv "$n" NAME)"; done)"
want=$(jq -S -c . <<<"$OP_INFRA_CONFIG_JSON")

# 1. Patch every Subscription in the infra namespaces (OLM-created child subscriptions included).
: >"$ev/patched.txt"
for ns in $INFRA_NS; do
  for sub in $(oc get subscription.operators.coreos.com -n "$ns" -o name 2>/dev/null | sed 's#.*/##'); do
    have=$(oc get subscription.operators.coreos.com "$sub" -n "$ns" -o json | jq -S -c '.spec.config // {}')
    if [[ $have == "$want" ]]; then ok "$ns/$sub already has the infra config"; continue; fi
    if oc patch subscription.operators.coreos.com "$sub" -n "$ns" --type merge --patch-file "$man/subscription-config-patch.json" >/dev/null; then
      ok "$ns/$sub patched with the infra config"; echo "$ns $sub" >>"$ev/patched.txt"
    else bad "$ns/$sub: patch failed"; fi
  done
done

# Wait for every Deployment in a namespace to finish rolling out.
wait_rollouts() { local ns d; for ns in "$@"; do for d in $(oc get deploy -n "$ns" -o name 2>/dev/null); do
  oc rollout status "$d" -n "$ns" --timeout=10m >/dev/null 2>&1 || bad "$ns/${d#*/}: rollout not complete after 10 min"; done; done; }
# Print "ns/deployment" for every infra Deployment pod that is NOT on Nodes 1-3.
offenders() { local ns js x; for ns in $INFRA_NS; do
  js=$(oc get pods -n "$ns" -o json 2>/dev/null) || { echo "$ns/POD-QUERY-FAILED"; continue; }
  jq -r --arg m "$MASTER_NAMES" '
    .items[] | select((.metadata.ownerReferences // [])[0].kind == "ReplicaSet")
    | (.spec.nodeName // "-") as $node
    | "\(.metadata.ownerReferences[0].name | sub("-[a-z0-9]+$"; "")) \(if ($m | contains(" " + $node + " ")) then "master" else "other" end)"' <<<"$js" \
  | while read -r d where; do
      [[ $where == master ]] || echo "$ns/$d"
    done || echo "$ns/JQ-FAILED"
  done | sort -u; }
# Deployment spec check: infra nodeSelector + both taint keys tolerated.
spec_ok() { oc get deploy "$2" -n "$1" -o json | jq -e '
  (.spec.template.spec.nodeSelector // {})["node-role.kubernetes.io/infra"] == "" and
  ([(.spec.template.spec.tolerations // [])[].key] | (index("node-role.kubernetes.io/master") != null) and (index("node-role.kubernetes.io/control-plane") != null))' >/dev/null; }
audit_specs() { local ns d; for ns in $INFRA_NS; do for d in $(oc get deploy -n "$ns" -o name 2>/dev/null | sed 's#.*/##'); do
  spec_ok "$ns" "$d" || echo "$ns/$d"; done; done; }

wait_rollouts $INFRA_NS

# 2. SAT-08 audit, with ONE rollout restart for Deployments whose pods are still elsewhere.
off=$(offenders)
if [[ -n $off ]]; then
  info "restarting once (pods on the wrong side): $off"
  for x in $off; do oc rollout restart "deploy/${x#*/}" -n "${x%%/*}" >/dev/null || bad "restart $x"; done
  wait_rollouts $INFRA_NS; off=$(offenders)
fi
if [[ -z $off ]]; then ok "SAT-08: infra Deployments in [${INFRA_NS//$'\n'/ }] on Nodes 1-3"; else bad "SAT-08: infra Deployments off Nodes 1-3: $off"; fi
bs=$(audit_specs)
if [[ -z $bs ]]; then ok "every infra Deployment has the infra nodeSelector + master and control-plane tolerations"; else bad "Deployments without infra placement: $bs"; fi

# 3. SAT-08 persistence (Rev 6 SAT-09): restart every infra Deployment, hold, re-check (OLM must not revert the placement).
for ns in $INFRA_NS; do oc rollout restart deployment -n "$ns" >/dev/null 2>&1 || true; done
wait_rollouts $INFRA_NS
info "SAT-08 persistence: holding ${HOLD}s after the restart"; sleep "$HOLD"
off=$(offenders); bs=$(audit_specs)
if [[ -z $off && -z $bs ]]; then ok "SAT-08 persistence: placement and tolerations stable ${HOLD}s after the restart"; else bad "SAT-08 persistence: after restart — wrong side: ${off:-none}; specs reverted: ${bs:-none}"; fi
for ns in $INFRA_NS; do for sub in $(oc get subscription.operators.coreos.com -n "$ns" -o name 2>/dev/null | sed 's#.*/##'); do
  have=$(oc get subscription.operators.coreos.com "$sub" -n "$ns" -o json | jq -S -c '.spec.config // {}')
  [[ $have == "$want" ]] || bad "$ns/$sub: Subscription config changed after the restart"; done; done

# 4. No Pending pods anywhere in the operator namespaces; record where the non-infra operators run.
for ns in $INFRA_NS $OTHER_NS; do
  p=$(oc get pods -n "$ns" --field-selector=status.phase=Pending -o name 2>/dev/null | paste -sd' ')
  if [[ -z $p ]]; then ok "$ns: no Pending pods"; else bad "$ns: Pending: $p"; fi
done
for ns in $INFRA_NS $OTHER_NS; do echo "### $ns"; oc get pods -n "$ns" -o wide 2>&1; done >"$ev/placement.txt"
info "pod placement saved to $ev/placement.txt (non-infra operators [${OTHER_NS//$'\n'/ }] run on Nodes 4-6 by design)"
finish OP-04
