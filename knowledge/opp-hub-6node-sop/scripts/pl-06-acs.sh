#!/usr/bin/env bash
# PL-06 — Red Hat Advanced Cluster Security: Central on Nodes 1-3, Central DB + Scanner V4 DB on ODF RBD
# (strategy §8.6, DEC-17, DEC-22). Type: 🔧 (cluster; creates the Central CR and two RBD PVCs).  --dry-run supported.
# Field names of the Central CR are checked against the installed CRD by a server dry-run (OI-14). The classic StackRox
# Scanner gets the same placement (SOP addition, Appendix B): the strategy CR omits it, and stackrox has no namespace
# placement. SecuredCluster (Sensor, Admission Control, Collector) needs an init bundle from Central — ✋ follow-up.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
ev=$(evidence PL-06); man=$OPP_HOME/manifests/PL-06; mkdir -p "$man"
NS=stackrox; CR=stackrox-central-services; RBD=ocs-storagecluster-ceph-rbd
place() { local p=$1; printf '%snodeSelector:\n%s  node-role.kubernetes.io/infra: ""\n%stolerations:\n' "$p" "$p" "$p"; infra_tol "$p"; }
pvc() { printf '%spersistence:\n%s  persistentVolumeClaim:\n%s    claimName: %s\n%s    storageClassName: %s\n' "$1" "$1" "$1" "$2" "$1" "$RBD"
  [[ -n ${3:-} ]] && printf '%s    size: %s\n' "$1" "$3"; return 0; }
{ printf 'apiVersion: platform.stackrox.io/v1alpha1\nkind: Central\nmetadata:\n  name: %s\n  namespace: %s\nspec:\n' "$CR" "$NS"
  echo "  central:"; place "    "
  echo "    db:"; place "      "; pvc "      " central-db "${ACS_CENTRAL_DB_SIZE:-100Gi}"
  echo "  scanner:"; echo "    analyzer:"; place "      "; echo "    db:"; place "      "
  echo "  scannerV4:"; echo "    db:"; place "      "; pvc "      " scanner-v4-db
  echo "    indexer:"; place "      "; echo "    matcher:"; place "      "
} >"$man/central.yaml"
info "rendered $man/central.yaml"
dry_check PL-06
need_pass OD-05 OP-04

oc get crd centrals.platform.stackrox.io >/dev/null 2>&1 || { bad "CRD centrals.platform.stackrox.io missing — rhacs-operator not installed (OP-02/OP-03)"; finish PL-06; }
if oc apply --dry-run=server -f "$man/central.yaml" >"$ev/dryrun.txt" 2>&1; then ok "Central CR accepted by the API (server dry-run, OI-14)"
else bad "Central CR rejected (see $ev/dryrun.txt) — field names differ in this ACS version (OI-14)"; finish PL-06; fi
oc apply -f "$man/central.yaml" >"$ev/apply.txt" 2>&1 && ok "Central $CR applied" || { bad "apply Central (see $ev/apply.txt)"; finish PL-06; }

deployed() { [[ $(cond "central/$CR" "$NS" Deployed) == True ]]; }
wait_until 1800 30 deployed && ok "Central $CR Deployed" || bad "Central $CR not Deployed after 30 min (oc get central $CR -n $NS -o yaml)"
for d in central central-db scanner-v4-db scanner-v4-indexer scanner-v4-matcher; do
  if oc get deploy "$d" -n "$NS" >/dev/null 2>&1; then
    oc rollout status "deploy/$d" -n "$NS" --timeout=15m >/dev/null 2>&1 && ok "$d rolled out" || bad "$d not rolled out after 15 min"
  else info "deployment $d not present (component disabled in this ACS version?)"; fi
done
# Databases on RBD (DEC-17), all stackrox pods on Nodes 1-3.
for c in central-db scanner-v4-db; do
  read -r ph cls < <(oc get pvc "$c" -n "$NS" -o jsonpath='{.status.phase} {.spec.storageClassName}' 2>/dev/null) || true
  [[ $ph == Bound && $cls == "$RBD" ]] && ok "PVC $c Bound on $cls" || bad "PVC $c: phase '${ph:-absent}', class '${cls:-none}' (want Bound on $RBD)"
done
off=$(off_masters "$NS" | paste -sd' ')
[[ -z $off ]] && ok "all $NS pods on Nodes 1-3" || bad "$NS pods off the masters: $off"
ep=$(oc get route central -n "$NS" -o jsonpath='{.spec.host}' 2>/dev/null)
info "Central UI: https://${ep:-<route central>} — admin password in secret central-htpasswd (key password); never copy it into evidence"
info "✋ next: generate an init bundle in Central and create the SecuredCluster (Sensor + Admission Control on Nodes 1-3, Collector on all nodes, strategy §8.6)"
info "OI-07: ACS covering tenant workloads must stay inside the infra entitlement — record the Red Hat answer"
finish PL-06
