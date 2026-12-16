#!/usr/bin/env bash
# OD-04 — Ceph-CSI node plugins (SAT-12, strategy §6.2D) and RBD PVC smoke test on a worker AND a master.
# Type: 🔧 (cluster; patches the RBD csi.ceph.io Driver CR, creates and deletes a temporary namespace).  --dry-run supported.
# Rev 8.2 (DEC-16, DEC-17):
#   * RBD node plugin on ALL six nodes — the masters mount RBD for single-replica databases (Quay, ACS, RHACM search).
#     Master tolerations go on the Driver CR openshift-storage.rbd.csi.ceph.com spec.nodePlugin.tolerations (ODF >= 4.20
#     runs Ceph-CSI through the CSI operator; KCS 7144083, KCS 6408481 — OI-13 closed). Tolerations only, MERGED into
#     any list already in the Driver CR (a merge patch replaces lists); then hold OD_SAT12_HOLD_SEC and re-check (SAT-12).
#     Never the pre-4.19 rook-ceph-operator-config CSI_PLUGIN_TOLERATIONS method (KCS 6110221): 4.22 ignores it.
#   * CephFS node plugin on Nodes 4-6 only (no master workload uses CephFS; PostgreSQL on CephFS is unsupported).
#   * CSI controller (provisioner) pods on Nodes 4-6 only.
# Default StorageClasses are enforced by OD-05 (ocs-storagecluster-ceph-rbd = cluster default, DEC-18).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
require_vars NODE1_NAME NODE4_NAME
ev=$(evidence OD-04); man=$OPP_HOME/manifests/OD-04; mkdir -p "$man"
NS=openshift-storage; TNS=sat-odf
IMG=${SAT_PVC_IMAGE:-registry.access.redhat.com/ubi9/ubi-minimal:latest}
RBD_SC=ocs-storagecluster-ceph-rbd
RBD_DRIVER=openshift-storage.rbd.csi.ceph.com
HOLD=${OD_SAT12_HOLD_SEC:-120}
N=$(wc -w <<<"$NODES"); W=$(wc -w <<<"$WORKERS")

cat >"$man/driver-tolerations-patch.json" <<'JSON'
{"spec":{"nodePlugin":{"tolerations":[
  {"key":"node-role.kubernetes.io/master","operator":"Exists","effect":"NoSchedule"},
  {"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"},
  {"key":"node-role.kubernetes.io/infra","operator":"Exists","effect":"NoSchedule"}]}}}
JSON
probe_pod() { # name node pvc tolerate(yes|no)
  cat <<YAML
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: $3
  namespace: $TNS
spec:
  accessModes: ["ReadWriteOnce"]
  storageClassName: $RBD_SC
  resources:
    requests:
      storage: 1Gi
---
apiVersion: v1
kind: Pod
metadata:
  name: $1
  namespace: $TNS
spec:
  restartPolicy: Never
  nodeSelector:
    kubernetes.io/hostname: $2
YAML
  [[ $4 == yes ]] && { echo "  tolerations:"; infra_tol "  "; }
  cat <<YAML
  securityContext:
    runAsNonRoot: true
    seccompProfile: {type: RuntimeDefault}
  containers:
  - name: probe
    image: $IMG
    command: ["/bin/sh", "-c", "echo sop-od04-$1 >/data/probe && sync && cat /data/probe"]
    securityContext:
      allowPrivilegeEscalation: false
      capabilities: {drop: ["ALL"]}
    volumeMounts:
    - {name: data, mountPath: /data}
  volumes:
  - name: data
    persistentVolumeClaim:
      claimName: $3
YAML
}
{ cat <<YAML
apiVersion: v1
kind: Namespace
metadata:
  name: $TNS
  annotations:
    openshift.io/node-selector: ""      # cancel the cluster default (worker=) so the master probe can schedule
YAML
  probe_pod probe-worker "$NODE4_NAME" pvc-worker no
  probe_pod probe-master "$NODE1_NAME" pvc-master yes; } >"$man/smoke-test.yaml"
info "rendered $man/driver-tolerations-patch.json and $man/smoke-test.yaml (probes on $NODE4_NAME and $NODE1_NAME)"
dry_check OD-04
need_pass OD-03

# --- 1. SAT-12: RBD node plugin N/N (all nodes), CephFS node plugin W/W (workers) ----------------------
ds_state() { oc get ds -n "$NS" -o json 2>/dev/null | jq -r '.items[] | select(.metadata.name | test("rbd|cephfs"))
  | select(.metadata.name | test("provisioner|ctrlplugin") | not)
  | "\(.metadata.name) \(.status.numberReady // 0) \(.status.desiredNumberScheduled // 0)"'; }
want_of() { case $1 in *rbd*) echo "$N" ;; *) echo "$W" ;; esac; }
ds_ok() { local s n r d; s=$(ds_state); [[ $(grep -c . <<<"$s") -ge 2 ]] || return 1
  while read -r n r d; do [[ $r == "$(want_of "$n")" && $d == "$(want_of "$n")" ]] || return 1; done <<<"$s"; }
rbd_ready() { ds_state | awk '$1 ~ /rbd/ {print $2"/"$3}' | head -1; }

if ! oc get drivers.csi.ceph.io "$RBD_DRIVER" -n "$NS" -o json >"$ev/driver-rbd-before.json" 2>"$ev/driver.err"; then
  bad "Driver CR $RBD_DRIVER not found (see $ev/driver.err) — this ODF build does not use the CSI operator (KCS 7144083 needs it); stop and open a support case"
else
  wait_until 300 15 ds_ok || true
  if [[ $(rbd_ready) != "$N/$N" ]]; then
    info "RBD node plugin $(rbd_ready) — merging master tolerations into the Driver CR (KCS 7144083)"
    # A merge patch replaces the whole list: keep every toleration already in the Driver CR.
    jq -c --slurpfile cur "$ev/driver-rbd-before.json" \
      '.spec.nodePlugin.tolerations = ((($cur[0].spec.nodePlugin.tolerations // []) + .spec.nodePlugin.tolerations) | unique_by([.key, .operator, .effect, .value]))' \
      "$man/driver-tolerations-patch.json" >"$man/driver-tolerations-patch.merged.json"
    info "tolerations to apply: $(jq -r '[.spec.nodePlugin.tolerations[].key] | join(" ")' "$man/driver-tolerations-patch.merged.json")"
    if oc patch drivers.csi.ceph.io "$RBD_DRIVER" -n "$NS" --type merge --patch-file "$man/driver-tolerations-patch.merged.json" >"$ev/driver-patch.txt" 2>&1; then
      ok "Driver $RBD_DRIVER patched (nodePlugin.tolerations: master, control-plane, infra)"
      wait_until 600 15 ds_ok || info "node plugins not at target 10 min after the patch: $(ds_state | paste -sd';')"
      info "holding ${HOLD}s (two operator reconcile periods), then re-checking (SAT-12 on-target proof)"; sleep "$HOLD"
    else bad "patch Driver $RBD_DRIVER (see $ev/driver-patch.txt)"; fi
  else ok "RBD node plugin already $N/$N"; fi
  oc get drivers.csi.ceph.io "$RBD_DRIVER" -n "$NS" -o json >"$ev/driver-rbd-after.json" 2>/dev/null
  if jq -e '[.spec.nodePlugin.tolerations[]?.key] | index("node-role.kubernetes.io/master") and index("node-role.kubernetes.io/control-plane")' "$ev/driver-rbd-after.json" >/dev/null 2>&1; then
    ok "Driver $RBD_DRIVER keeps the master tolerations after the hold"
  else bad "Driver $RBD_DRIVER lost the master tolerations — not expected (KCS 7144083); check managedFields, re-run, open a support case if it recurs"; fi
fi
ds_state >"$ev/ds.txt"
while read -r n r d; do
  [[ -n $n ]] || continue; w=$(want_of "$n")
  if [[ $r == "$w" && $d == "$w" ]]; then ok "SAT-12 $n $r/$d Ready"; else bad "SAT-12 $n $r/$d Ready (want $w/$w)"; fi
done <"$ev/ds.txt"
[[ $(grep -c . "$ev/ds.txt") -ge 2 ]] || bad "SAT-12 found $(grep -c . "$ev/ds.txt") RBD/CephFS node-plugin DaemonSets (want 2): $(paste -sd' ' "$ev/ds.txt")"

# Placement: CephFS node plugin + every CSI controller on workers; RBD node plugin is the ONLY ODF pod on the masters.
oc get pods -n "$NS" -o json 2>/dev/null >"$ev/pods.json" || bad "cannot list pods in $NS"
on_masters=$(jq -r --arg m "$MASTER_NAMES" '.items[] | select(.status.phase=="Running" or .status.phase=="Pending")
  | (.spec.nodeName // "-") as $n | select($m | contains(" " + $n + " ")) | "\(.metadata.name)@\($n)"' "$ev/pods.json" 2>/dev/null)
RBD_NP_RE='(rbd\.csi\.ceph\.com-nodeplugin|^csi-rbdplugin)-[a-z0-9]+@'   # CSI-operator name | pre-4.20 name (never the provisioner)
bad_m=$(grep -vE "$RBD_NP_RE" <<<"$on_masters" | grep . || true)
rbd_m=$(grep -cE "$RBD_NP_RE" <<<"$on_masters" || true)
if [[ -z $bad_m ]]; then ok "SAT-12 only the RBD node plugin runs on Nodes 1-3 ($rbd_m pod(s)); CephFS plugin, CSI controllers, Ceph and NooBaa on Nodes 4-6"
else bad "SAT-12 ODF pod(s) on the masters other than the RBD node plugin: $(paste -sd' ' <<<"$bad_m") — DEC-16"; fi

# --- 2. StorageClasses (information only — OD-05 enforces the defaults) --------------------------------
oc get sc -o json >"$ev/storageclasses.json" 2>/dev/null
oc get sc "$RBD_SC" >/dev/null 2>&1 && ok "StorageClass $RBD_SC exists" || bad "StorageClass $RBD_SC not found — StorageCluster not fully reconciled"
info "current default StorageClass(es): '$(jq -r '[.items[] | select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"]=="true") | .metadata.name] | join(" ")' "$ev/storageclasses.json")' — OD-05 makes $RBD_SC the only cluster default"

# --- 3. PVC smoke test: one RBD volume on a worker, one on a master (proves the master RBD path + shim) ---
trap 'oc delete ns "$TNS" --ignore-not-found --wait=false >/dev/null 2>&1 || true' EXIT
oc delete ns "$TNS" --ignore-not-found --wait=true --timeout=180s >/dev/null 2>&1 || true
rm -f "$ev"/smoke-*.txt
if oc apply -f "$man/smoke-test.yaml" >"$ev/smoke-apply.txt" 2>&1; then
  for pr in probe-worker:"$NODE4_NAME" probe-master:"$NODE1_NAME"; do
    p=${pr%%:*}; node=${pr#*:}
    if oc wait "pod/$p" -n "$TNS" --for=jsonpath='{.status.phase}'=Succeeded --timeout=300s >/dev/null 2>&1 \
       && [[ $(oc logs "$p" -n "$TNS" 2>/dev/null) == "sop-od04-$p" ]]; then
      ok "PVC smoke test on $node: RBD volume bound, mounted, written, read"
    else
      bad "PVC smoke test on $node failed (see $ev/smoke-$p.txt)"
      { oc describe pvc -n "$TNS"; oc describe pod "$p" -n "$TNS"; oc logs "$p" -n "$TNS"; } >"$ev/smoke-$p.txt" 2>&1
    fi
  done
else bad "apply smoke test (see $ev/smoke-apply.txt)"; fi
finish OD-04
