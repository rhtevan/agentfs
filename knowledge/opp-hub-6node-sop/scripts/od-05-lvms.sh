#!/usr/bin/env bash
# OD-05 — LVMS on the masters (LVMCluster lvms-infra, strategy §6.3, DEC-15) + exactly one default StorageClass
# of each kind (strategy §6.2E, SAT-11).  Type: 🔧 (cluster; creates the LVMCluster, annotates StorageClasses).
# --dry-run supported.
# Model 1 (Rev 8.2, DEC-17): master Disks 4+ (MASTER_LVMS_PATHS, measured in SAT-02) back the replicated / TSDB PVCs
# on Nodes 1-3 (Prometheus, Alertmanager, LokiStack). Single-replica databases (Quay, Clair, ACS, RHACM search) use
# ODF RBD. Only those paths are claimed — without deviceSelector.paths LVMS would take every free disk it sees.
# Worker disks belong to ODF (OD-01..OD-03) or are reserved (worker Disk 3, DEC-19).
# Defaults (DEC-18): the LVMS device class has default: false; ocs-storagecluster-ceph-rbd is the ONLY cluster default
# and must be set before PL-04 creates the QuayRegistry (Quay's managed PVCs take the default at creation).
# Ordering: the strategy (§7.4) creates the LVMCluster before the storage network; the SOP runs it after OD-04
# so one step can enforce both defaults. The two are independent (disjoint nodes and disks) — SOP Appendix B.
# LVMS + ODF on one cluster must be confirmed supported on 4.22 (OI-02, recorded at G-01). The LSO fallback
# (RISK-10) is not scripted.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
require_vars MASTER_LVMS_PATHS NODE1_NAME
ev=$(evidence OD-05); man=$OPP_HOME/manifests/OD-05; mkdir -p "$man"
LNS=${LVMS_NAMESPACE:-openshift-lvm-storage}; TNS=sat-lvms
SC=lvms-infra; DEF_SC=ocs-storagecluster-ceph-rbd; VIRT_SC=ocs-storagecluster-ceph-rbd-virtualization
IMG=${SAT_PVC_IMAGE:-registry.access.redhat.com/ubi9/ubi-minimal:latest}
M=$(wc -w <<<"$MASTERS"); NP=$(wc -w <<<"$MASTER_LVMS_PATHS")
for p in $MASTER_LVMS_PATHS; do
  [[ $p == /dev/disk/by-path/* && $p != *REPLACE* ]] || { echo "STOP: MASTER_LVMS_PATHS entry '$p' is not a measured /dev/disk/by-path path (SAT-02)" >&2; exit 1; }
done

{ cat <<EOF
apiVersion: lvm.topolvm.io/v1alpha1
kind: LVMCluster
metadata:
  name: lvms-infra
  namespace: $LNS
spec:
  tolerations:
  - key: node-role.kubernetes.io/master
    operator: Exists
    effect: NoSchedule
  - key: node-role.kubernetes.io/control-plane
    operator: Exists
    effect: NoSchedule
  storage:
    deviceClasses:
    - name: infra
      default: false          # DEC-18: RBD is the cluster default; lvms-infra is used only when named
      fstype: xfs
      nodeSelector:
        nodeSelectorTerms:
        - matchExpressions:
          - key: node-role.kubernetes.io/infra
            operator: Exists
      deviceSelector:
        paths:
EOF
  for p in $MASTER_LVMS_PATHS; do echo "        - $p"; done
  cat <<EOF
      thinPoolConfig:
        name: thin-pool-1
        sizePercent: ${LVMS_THIN_POOL_PERCENT:-90}
        overprovisionRatio: ${LVMS_OVERPROVISION_RATIO:-4}
EOF
} >"$man/lvmcluster.yaml"
cat >"$man/smoke-test.yaml" <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $TNS
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: pvc-lvms
  namespace: $TNS
spec:
  accessModes: ["ReadWriteOnce"]
  storageClassName: $SC
  resources:
    requests:
      storage: 1Gi
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: pvc-default
  namespace: $TNS
spec:
  accessModes: ["ReadWriteOnce"]
  resources:
    requests:
      storage: 1Gi
---
apiVersion: v1
kind: Pod
metadata:
  name: probe-master
  namespace: $TNS
spec:
  restartPolicy: Never
  nodeSelector:
    kubernetes.io/hostname: $NODE1_NAME
  tolerations:
  - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
  - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
  securityContext:
    runAsNonRoot: true
    seccompProfile: {type: RuntimeDefault}
  containers:
  - name: probe
    image: $IMG
    command: ["/bin/sh", "-c", "echo sop-od05 >/data/probe && sync && cat /data/probe"]
    securityContext:
      allowPrivilegeEscalation: false
      capabilities: {drop: ["ALL"]}
    volumeMounts:
    - {name: data, mountPath: /data}
  volumes:
  - name: data
    persistentVolumeClaim:
      claimName: pvc-lvms
EOF
info "rendered $man/lvmcluster.yaml ($NP path(s) per master, default: false) and $man/smoke-test.yaml (lvms-infra PVC on $NODE1_NAME + classless PVC)"
dry_check OD-05
need_pass OD-04 OP-04

# --- 1. LVMCluster lvms-infra ---------------------------------------------------------------------------
others=$(oc get lvmcluster -A -o json 2>/dev/null | jq -r '.items[] | select(.metadata.name!="lvms-infra") | "\(.metadata.namespace)/\(.metadata.name)"')
[[ -z $others ]] || mark_fail OD-05 "another LVMCluster exists ($others) — LVMS supports one per cluster; remove it first"
oc apply -f "$man/lvmcluster.yaml" >"$ev/apply.txt" 2>&1 || mark_fail OD-05 "apply LVMCluster (see $ev/apply.txt)"
lvm_ready() { [[ $(oc get lvmcluster lvms-infra -n "$LNS" -o jsonpath='{.status.state}' 2>/dev/null) == Ready ]]; }
wait_until 900 30 lvm_ready && ok "LVMCluster lvms-infra state Ready" \
  || bad "LVMCluster lvms-infra not Ready after 15 min (state '$(oc get lvmcluster lvms-infra -n "$LNS" -o jsonpath='{.status.state}' 2>/dev/null)')"
oc get lvmcluster lvms-infra -n "$LNS" -o json >"$ev/lvmcluster.json" 2>/dev/null
# deviceClass infra Ready on exactly the 3 masters, each using every MASTER_LVMS_PATHS entry
jq -r '.status.deviceClassStatuses[]? | select(.name=="infra") | .nodeStatus[]? | "\(.node) \(.status) \((.devices // []) | length) \((.devices // []) | join(","))"' \
  "$ev/lvmcluster.json" >"$ev/nodestatus.txt" 2>/dev/null
for n in $MASTERS; do nm=$(nv "$n" NAME)
  read -r _ st cnt devs < <(awk -v n="$nm" '$1==n' "$ev/nodestatus.txt") || true
  if [[ $st == Ready && ${cnt:-0} -eq $NP ]]; then ok "SAT-11 LVMS deviceClass infra Ready on $nm ($cnt device(s))"
  else bad "SAT-11 LVMS deviceClass infra on $nm: status '${st:-absent}', ${cnt:-0} device(s) (want Ready, $NP)"; fi
  info "$nm devices: ${devs:-none}"
done
extra=$(awk -v m="$MASTER_NAMES" 'index(m, " " $1 " ")==0 {print $1}' "$ev/nodestatus.txt" | paste -sd' ')
[[ -z $extra ]] && ok "LVMS deviceClass infra on masters only" || bad "LVMS deviceClass infra also on: $extra (nodeSelector must match masters only)"
vg=$(oc get ds -n "$LNS" -o json 2>/dev/null | jq -r '.items[] | select(.metadata.name=="vg-manager") | "\(.status.numberReady // 0)/\(.status.desiredNumberScheduled // 0)"')
[[ $vg == "$M/$M" ]] && ok "vg-manager DaemonSet $vg Ready" || bad "vg-manager DaemonSet '${vg:-absent}' (want $M/$M)"
vg_off=$(oc get pods -n "$LNS" -o json 2>/dev/null | jq -r --arg m "$MASTER_NAMES" '.items[] | select(.metadata.name | startswith("vg-manager"))
  | (.spec.nodeName // "-") as $n | select($m | contains(" " + $n + " ") | not) | "\(.metadata.name)@\($n)"')
[[ -z $vg_off ]] && ok "vg-manager pods on Nodes 1-3 only" || bad "vg-manager pod(s) off the masters: $(paste -sd' ' <<<"$vg_off")"
sc_ok() { oc get sc "$SC" >/dev/null 2>&1; }
wait_until 300 15 sc_ok || true
read -r prov bind < <(oc get sc "$SC" -o jsonpath='{.provisioner} {.volumeBindingMode}' 2>/dev/null) || true
[[ $prov == topolvm.io && $bind == WaitForFirstConsumer ]] && ok "StorageClass $SC: provisioner $prov, $bind" \
  || bad "StorageClass $SC: provisioner '${prov:-absent}', binding '${bind:-absent}' (want topolvm.io, WaitForFirstConsumer)"

# --- 2. Exactly one default of each kind (strategy §6.2E, DEC-18): ocs-storagecluster-ceph-rbd ------------
if oc get sc "$DEF_SC" >/dev/null 2>&1; then
  for s in $(oc get sc -o json | jq -r --arg r "$DEF_SC" '.items[] | select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"]=="true" and .metadata.name!=$r) | .metadata.name'); do
    oc annotate sc "$s" storageclass.kubernetes.io/is-default-class=false --overwrite >/dev/null && info "cleared default flag on StorageClass $s (undo: annotate it =true)"
  done
  oc annotate sc "$DEF_SC" storageclass.kubernetes.io/is-default-class=true --overwrite >/dev/null
else bad "StorageClass $DEF_SC not found — OD-03/OD-04 not complete"; fi
if oc get sc "$VIRT_SC" >/dev/null 2>&1; then
  for s in $(oc get sc -o json | jq -r --arg r "$VIRT_SC" '.items[] | select(.metadata.annotations["storageclass.kubevirt.io/is-default-virt-class"]=="true" and .metadata.name!=$r) | .metadata.name'); do
    oc annotate sc "$s" storageclass.kubevirt.io/is-default-virt-class- >/dev/null && info "cleared virt-default flag on StorageClass $s"
  done
  oc annotate sc "$VIRT_SC" storageclass.kubevirt.io/is-default-virt-class=true --overwrite >/dev/null
else info "StorageClass $VIRT_SC not present yet — ODF creates it once OpenShift Virtualization is active; VZ-01 re-checks"; fi
oc get sc -o json >"$ev/storageclasses.json"
defs=$(jq -r '[.items[] | select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"]=="true") | .metadata.name] | join(" ")' "$ev/storageclasses.json")
[[ $defs == "$DEF_SC" ]] && ok "SAT-11 exactly one default StorageClass: $defs" || bad "SAT-11 default StorageClass(es): '${defs:-none}' (want $DEF_SC only)"
vdefs=$(jq -r '[.items[] | select(.metadata.annotations["storageclass.kubevirt.io/is-default-virt-class"]=="true") | .metadata.name] | join(" ")' "$ev/storageclasses.json")
if [[ -n $vdefs ]] || jq -e --arg v "$VIRT_SC" 'any(.items[]; .metadata.name==$v)' "$ev/storageclasses.json" >/dev/null; then
  [[ $vdefs == "$VIRT_SC" ]] && ok "SAT-11 exactly one virt default StorageClass: $vdefs" || bad "SAT-11 virt default StorageClass(es): '${vdefs:-none}' (want $VIRT_SC only)"
fi

# --- 3. Smoke test: a PVC naming lvms-infra mounts on a master; a classless PVC is given the RBD default ------
trap 'oc delete ns "$TNS" --ignore-not-found --wait=false >/dev/null 2>&1 || true' EXIT
oc delete ns "$TNS" --ignore-not-found --wait=true --timeout=180s >/dev/null 2>&1 || true
rm -f "$ev/smoke.txt"
if oc apply -f "$man/smoke-test.yaml" >"$ev/smoke-apply.txt" 2>&1; then
  if oc wait pod/probe-master -n "$TNS" --for=jsonpath='{.status.phase}'=Succeeded --timeout=300s >/dev/null 2>&1 \
     && [[ $(oc logs probe-master -n "$TNS" 2>/dev/null) == sop-od05 ]]; then
    ok "smoke test on $NODE1_NAME: lvms-infra PVC bound, mounted, written, read"
  else
    bad "smoke test on $NODE1_NAME failed (see $ev/smoke.txt)"
    { oc describe pvc pvc-lvms -n "$TNS"; oc describe pod probe-master -n "$TNS"; oc logs probe-master -n "$TNS"; } >"$ev/smoke.txt" 2>&1
  fi
  used=$(oc get pvc pvc-default -n "$TNS" -o jsonpath='{.spec.storageClassName}' 2>/dev/null)
  [[ $used == "$DEF_SC" ]] && ok "classless PVC was given the default $used (DEC-18)" || bad "classless PVC got class '${used:-none}' (want $DEF_SC — default not effective)"
else bad "apply smoke test (see $ev/smoke-apply.txt)"; fi
finish OD-05
