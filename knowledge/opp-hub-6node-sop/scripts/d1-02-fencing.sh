#!/usr/bin/env bash
# D1-02 — workload fencing: platform namespaces (strategy §7.1) + scheduler defaultNodeSelector (SOP addition, B2; Appendix B).
# Type: 🔧 (cluster, no reboot).  --dry-run supported.  Safe to re-run as a namespace sweep after Part 5 and Part 9.
# Order matters: every platform namespace gets openshift.io/node-selector="" BEFORE the cluster default is set,
# otherwise pods (re)created there get node-role.kubernetes.io/worker= added and can never land on Nodes 1-3.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
ev=$(evidence D1-02); man=$OPP_HOME/manifests/D1-02; mkdir -p "$man"
DEFAULT_SELECTOR='node-role.kubernetes.io/worker='
# Infra tolerations: both taint keys (OCP 5 seam, H1) + infra.
INFRA_TOL='[{"key":"node-role.kubernetes.io/master","operator":"Exists","effect":"NoSchedule"},{"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"},{"key":"node-role.kubernetes.io/infra","operator":"Exists","effect":"NoSchedule"}]'

ns() { # name  [label]  [node-selector]  [default-tolerations]
  echo "---"; echo "apiVersion: v1"; echo "kind: Namespace"; echo "metadata:"; echo "  name: $1"
  [[ -n ${2:-} ]] && printf '  labels:\n    %s\n' "$2"
  echo "  annotations:"; echo "    openshift.io/node-selector: \"${3:-}\""
  [[ -n ${4:-} ]] && echo "    scheduler.alpha.kubernetes.io/defaultTolerations: '$4'"
  return 0; }
{ ns openshift-nmstate
  ns openshift-local-storage
  ns openshift-storage 'openshift.io/cluster-monitoring: "true"'
  ns open-cluster-management
  ns multicluster-engine
  ns quay-enterprise '' 'node-role.kubernetes.io/infra=' "$INFRA_TOL"
  ns openshift-cnv
  ns metallb-system
  # LVMS for the master infra PVCs (DEC-15, strategy §7.1): own namespace.
  ns "${LVMS_NAMESPACE:-openshift-lvm-storage}" 'openshift.io/cluster-monitoring: "true"'
  # Rev 8.2 platform services (DEC-21, DEC-22, strategy §7.1). Placement comes from Subscription config / CR fields.
  ns rhacs-operator
  ns stackrox
  ns openshift-operators-redhat 'openshift.io/cluster-monitoring: "true"'
  ns openshift-logging 'openshift.io/cluster-monitoring: "true"'
  ns openshift-gitops-operator
  ns openshift-workload-availability
} >"$man/10-namespaces.yaml"
cat >"$man/20-scheduler.yaml" <<EOF
apiVersion: config.openshift.io/v1
kind: Scheduler
metadata:
  name: cluster
spec:
  defaultNodeSelector: $DEFAULT_SELECTOR
EOF
info "rendered $man/10-namespaces.yaml and $man/20-scheduler.yaml"
dry_check D1-02
need_pass D1-01

# 1. Strategy §7.1 namespaces (create or update annotations).
if oc apply -f "$man/10-namespaces.yaml" >"$ev/apply.txt" 2>&1; then ok "platform namespaces applied"; else bad "oc apply namespaces (see $ev/apply.txt)"; fi

# 2. Sweep: every openshift-* / kube-* namespace, and any namespace running a DaemonSet, keeps "no project selector".
#    Existing values are never overwritten.
: >"$ev/annotated.txt"
mapfile -t cand < <( { oc get ns -o name | sed 's#^namespace/##' | grep -E '^(openshift|kube)(-|$)';
                       oc get ds -A --no-headers -o custom-columns=NS:.metadata.namespace; } | sort -u)
has_sel() { oc get ns "$1" -o json 2>/dev/null | jq -e '(.metadata.annotations // {}) | has("openshift.io/node-selector")' >/dev/null; }
for n in "${cand[@]}"; do
  has_sel "$n" && continue
  if oc annotate ns "$n" openshift.io/node-selector= >/dev/null; then echo "$n" >>"$ev/annotated.txt"; else bad "annotate $n"; fi
done
info "sweep annotated $(wc -l <"$ev/annotated.txt") namespace(s) (list: $ev/annotated.txt)"
missing=$(for n in "${cand[@]}"; do has_sel "$n" || echo "$n"; done | paste -sd' ')
if [[ -z $missing ]]; then ok "all ${#cand[@]} platform/DaemonSet namespaces carry openshift.io/node-selector"; else bad "still unannotated: $missing"; fi

# 3. Cluster-wide default for everything else (user namespaces → workers only).
if oc patch scheduler cluster --type=merge -p "{\"spec\":{\"defaultNodeSelector\":\"$DEFAULT_SELECTOR\"}}" >/dev/null; then ok "scheduler defaultNodeSelector set"; else bad "patch scheduler"; fi
got=$(oc get scheduler cluster -o jsonpath='{.spec.defaultNodeSelector}')
if [[ $got == "$DEFAULT_SELECTOR" ]]; then ok "defaultNodeSelector = $got"; else bad "defaultNodeSelector '$got'"; fi

# 4. Admission probes (server-side dry-run: nothing is created).
probe() { oc run sop-fence-probe -n "$1" --image=registry.redhat.io/ubi9/ubi-minimal --restart=Never --dry-run=server -o jsonpath='{.spec.nodeSelector}' 2>&1; }
oc create ns sop-fence-probe >/dev/null 2>&1 || true
sel=$(probe sop-fence-probe)
if [[ $sel == *'"node-role.kubernetes.io/worker"'* ]]; then ok "user namespace pod gets worker selector ($sel)"; else bad "user namespace pod selector: '$sel'"; fi
oc delete ns sop-fence-probe --wait=false >/dev/null 2>&1 || true
sel=$(probe openshift-storage)
if [[ $sel != *worker* ]]; then ok "openshift-storage pod is not fenced to workers (${sel:-none})"; else bad "openshift-storage pod got '$sel'"; fi
sel=$(probe quay-enterprise)
if [[ $sel == *'"node-role.kubernetes.io/infra"'* && $sel != *worker* ]]; then ok "quay-enterprise pod gets infra selector ($sel)"; else bad "quay-enterprise pod selector: '$sel'"; fi

oc get scheduler cluster -o yaml >"$ev/scheduler.yaml" 2>&1
finish D1-02
