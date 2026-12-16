#!/usr/bin/env bash
# OP-02 — OperatorGroups + Subscriptions (strategy §7.2; DEC-09, B6, H1).
# Type: 🔧 (cluster).  --dry-run supported.
# installPlanApproval: Manual and NO startingCSV (strategy §7.2 rule 1): OLM resolves the channel head, and OP-03
# approves the InstallPlan only if its CSVs match the run-time lookup from OP-01. Nothing installs before that.
# Infra operators (LVMS, ACM, Quay, ACS, Loki, Logging, GitOps, Pipelines, NHC, SNR) get spec.config with the infra
# nodeSelector + both taint keys. ODF keeps the default placement (Nodes 4-6, DEC-16).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$SOP_DIR/op-lib.sh"
require_vars OP_CATALOG
ev=$(evidence OP-02); man=$OPP_HOME/manifests/OP-02; mkdir -p "$man"
csvenv=$EVIDENCE_DIR/OP-01/csv.env
if [[ -f $csvenv ]]; then source "$csvenv"
elif ((DRY_RUN)); then info "OP-01 not run yet — rendering with placeholder CSVs"
else echo "STOP: $csvenv missing. Run OP-01 first." >&2; exit 1; fi

# 1. Render one OperatorGroup file and one Subscription file per operator.
rm -f "$man"/*.yaml
while IFS='|' read -r key pkg ns chvar place og sub; do
  ch=${!chvar:-}
  {
    echo "# Input for OP-02 only. Never oc apply by hand: OP-02 skips it when $ns already has an OperatorGroup;"
    echo "# a second OperatorGroup stops every CSV in the namespace (TooManyOperatorGroups)."
    echo "apiVersion: operators.coreos.com/v1"; echo "kind: OperatorGroup"; echo "metadata:"
    echo "  name: $(op_og_name "$ns")"; echo "  namespace: $ns"
    if [[ $og == all ]]; then echo "spec: {}"; else echo "spec:"; echo "  targetNamespaces:"; echo "  - $ns"; fi
  } >"$man/$key-10-operatorgroup.yaml"
  {
    echo "apiVersion: operators.coreos.com/v1alpha1"; echo "kind: Subscription"; echo "metadata:"
    echo "  name: $sub"; echo "  namespace: $ns"; echo "spec:"
    echo "  channel: $ch"; echo "  name: $pkg"; echo "  source: $OP_CATALOG"
    echo "  sourceNamespace: openshift-marketplace"; echo "  installPlanApproval: Manual"
    [[ $place == infra ]] && op_infra_config_yaml "  "
  } >"$man/$key-20-subscription.yaml"
done < <(op_rows)
info "rendered $(find "$man" -name '*.yaml' | wc -l) manifests in $man"
dry_check OP-02
need_pass OP-01 D1-02

# 2. Apply. Never add a second OperatorGroup to a namespace (OLM stops with TooManyOperatorGroups).
while IFS='|' read -r key _ ns _ _ _ sub; do
  if ! oc get ns "$ns" >/dev/null 2>&1; then bad "$key: namespace $ns missing — re-run D1-02"; continue; fi
  want=$(op_og_name "$ns"); have=$(oc get operatorgroup -n "$ns" -o name 2>/dev/null | sed 's#.*/##' | paste -sd' ')
  if [[ -z $have || " $have " == *" $want "* ]]; then
    if oc apply -f "$man/$key-10-operatorgroup.yaml" >>"$ev/apply.txt" 2>&1; then ok "$key: OperatorGroup $want"; else bad "$key: apply OperatorGroup (see $ev/apply.txt)"; fi
  else
    info "$key: namespace $ns already has OperatorGroup '$have' — keeping it, not adding $want"
  fi
  if oc apply -f "$man/$key-20-subscription.yaml" >>"$ev/apply.txt" 2>&1; then ok "$key: Subscription $sub"; else bad "$key: apply Subscription (see $ev/apply.txt)"; fi
done < <(op_rows)
((FAILS==0)) || finish OP-02

# 3. Wait until OLM has resolved every Subscription into an InstallPlan (still unapproved).
deadline=$((SECONDS + 900))
while :; do
  pending=""
  while IFS='|' read -r key _ ns _ _ _ sub; do
    ip=$(oc get subscription.operators.coreos.com "$sub" -n "$ns" -o jsonpath='{.status.installPlanRef.name}' 2>/dev/null)
    [[ -n $ip ]] || pending+=" $key"
  done < <(op_rows)
  [[ -z $pending ]] && break
  ((SECONDS < deadline)) || break
  sleep 15
done
: >"$ev/installplans.txt"
while IFS='|' read -r key _ ns _ _ _ sub; do
  ip=$(oc get subscription.operators.coreos.com "$sub" -n "$ns" -o jsonpath='{.status.installPlanRef.name}' 2>/dev/null)
  st=$(oc get subscription.operators.coreos.com "$sub" -n "$ns" -o jsonpath='{.status.state}' 2>/dev/null)
  if [[ -n $ip ]]; then ok "$key: InstallPlan $ip (state ${st:-unknown})"; echo "$ns $ip $key" >>"$ev/installplans.txt"
  else bad "$key: no InstallPlan after 15 min — oc describe subscription.operators.coreos.com $sub -n $ns"; fi
done < <(op_rows)
oc get subscription.operators.coreos.com -A -o wide >"$ev/subscriptions.txt" 2>&1
finish OP-02
