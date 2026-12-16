#!/usr/bin/env bash
# PL-02 — platform monitoring on Nodes 1-3 with local LVMS storage (strategy §8.3, §6.3; H1, B5 consumer).
# Model 1 (DEC-17): Prometheus/Alertmanager PVCs use lvms-infra (named; not the default, DEC-18) (master Disks 4+, OD-05). Each local PV pins its
# replica to one master; the 2 replicas give availability, not the volume (strategy §6.3 consequence table).
# Type: 🔧 (cluster; Prometheus/Alertmanager restart onto PVCs — metrics history before this step is lost).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
ev=$(evidence PL-02); man=$OPP_HOME/manifests/PL-02; mkdir -p "$man"
NS=openshift-monitoring; SC=${MON_SC:-lvms-infra}
place() { printf '%snodeSelector:\n%s  node-role.kubernetes.io/infra: ""\n%stolerations:\n' "$1" "$1" "$1"; infra_tol "$1"; }
vct() { printf '%svolumeClaimTemplate:\n%s  spec:\n%s    storageClassName: %s\n%s    resources:\n%s      requests:\n%s        storage: %s\n' \
  "$1" "$1" "$1" "$SC" "$1" "$1" "$1" "$2"; }
{ cat <<'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  name: cluster-monitoring-config
  namespace: openshift-monitoring
  labels:
    opp-hub.sop/step: PL-02
data:
  config.yaml: |
    prometheusK8s:
      retention: 15d
      retentionSize: 80Gi
EOF
  place "      "; vct "      " 100Gi
  echo "    alertmanagerMain:"; place "      "; vct "      " 20Gi
  for c in thanosQuerier prometheusOperator prometheusOperatorAdmissionWebhook kubeStateMetrics openshiftStateMetrics telemeterClient metricsServer monitoringPlugin; do
    echo "    $c:"; place "      "; done
} >"$man/cluster-monitoring-config.yaml"
info "rendered $man/cluster-monitoring-config.yaml"
dry_check PL-02
need_pass PL-01

# 0. Never overwrite a ConfigMap that someone else wrote.
if cur=$(oc get cm cluster-monitoring-config -n "$NS" -o json 2>/dev/null); then
  if [[ $(jq -r '.metadata.labels["opp-hub.sop/step"] // ""' <<<"$cur") != PL-02 ]]; then
    jq '{apiVersion, kind, metadata: {name: .metadata.name, namespace: .metadata.namespace}, data}' <<<"$cur" >"$ev/cluster-monitoring-config.before.json"
    bad "cluster-monitoring-config exists and was not written by this SOP — saved to $ev/cluster-monitoring-config.before.json. Merge its settings into the rendered file by hand, or delete it, then re-run"
    finish PL-02
  fi
fi

# 1. Apply.
if oc apply -f "$man/cluster-monitoring-config.yaml" >"$ev/apply.txt" 2>&1; then ok "cluster-monitoring-config applied"
else bad "apply cluster-monitoring-config (see $ev/apply.txt)"; finish PL-02; fi

# 2. Prometheus 2/2 and Alertmanager 2/2 Ready on their new volumes (≤ 15 min).
deadline=$((SECONDS + 900))
ready() { oc get sts "$1" -n "$NS" -o jsonpath='{.status.readyReplicas}/{.spec.replicas}' 2>/dev/null; }
until [[ $(ready prometheus-k8s) == 2/2 && $(ready alertmanager-main) == 2/2 ]]; do ((SECONDS < deadline)) || break; sleep 20; done
for s in prometheus-k8s alertmanager-main; do r=$(ready "$s")
  [[ $r == 2/2 ]] && ok "$s $r Ready" || bad "$s ${r:-0/?} Ready after 15 min"; done

# 3. PVCs: 4 × Bound on lvms-infra, on 2 distinct masters per StatefulSet.
oc get pvc -n "$NS" -o json >"$ev/pvcs.json" 2>/dev/null
for p in prometheus-k8s-db-prometheus-k8s-0 prometheus-k8s-db-prometheus-k8s-1 alertmanager-main-db-alertmanager-main-0 alertmanager-main-db-alertmanager-main-1; do
  got=$(jq -r --arg p "$p" '.items[] | select(.metadata.name==$p) | "\(.status.phase) \(.spec.storageClassName) \(.status.capacity.storage)"' "$ev/pvcs.json")
  [[ $got == "Bound $SC "* ]] && ok "PVC $p: $got" || bad "PVC $p: '${got:-missing}' (want Bound on $SC)"
done
for s in prometheus-k8s alertmanager-main; do
  nn=$(oc get pods -n "$NS" -l "app.kubernetes.io/name=${s%-*}" -o json 2>/dev/null | jq -r '[.items[] | select(.metadata.name | startswith("'"$s"'-")) | .spec.nodeName] | unique | length')
  [[ $nn == 2 ]] && ok "$s replicas on 2 distinct masters (local PVs)" || bad "$s replicas on ${nn:-0} distinct node(s) (want 2 — a single master would hold both local volumes)"
done

# 4. Every non-DaemonSet monitoring pod on Nodes 1-3.
off=$(off_masters "$NS" | paste -sd' ')
[[ -z $off ]] && ok "all $NS pods (except node-exporter DaemonSet) on Nodes 1-3" || bad "$NS pods off the masters: $off"

# 5. Operator health (≤ 10 min).
deadline=$((SECONDS + 600))
co() { oc get co monitoring -o json 2>/dev/null | jq -r '[.status.conditions[] | select(.type=="Available" or .type=="Degraded") | "\(.type)=\(.status)"] | sort | join(" ")'; }
until [[ $(co) == "Available=True Degraded=False" ]]; do ((SECONDS < deadline)) || break; sleep 20; done
c=$(co); [[ $c == "Available=True Degraded=False" ]] && ok "ClusterOperator monitoring $c" || bad "ClusterOperator monitoring '${c:-unknown}'"
finish PL-02
