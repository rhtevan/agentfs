#!/usr/bin/env bash
# VZ-03 — hosted etcd storage readiness on ODF Ceph RBD (strategy Rev 8.2 §9.2, Appendix I; DEC-14, DEC-19).
# Type: 🔧 (cluster; creates and deletes a temporary namespace with one probe PVC per worker).  --dry-run supported.
# Model 1: hosted etcd runs as a 3-member StatefulSet in clusters-<guest> on Nodes 4-6, each member on an RBD PVC
# from HCP_ETCD_SC (ocs-storagecluster-ceph-rbd). No local disk, hostPath or LocalVolume is created here.
# This step only proves the class is usable from every worker and records an etcd-like sync-write latency
# (INFO). The real gate is SAT-24 (p99 WAL fsync < 10 ms under load, Part 10). The fallback (LVMS device class
# hcp-etcd on the reserved worker Disk 3, Appendix I, DEC-14/19) is not scripted — it is decided on test hardware.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
require_vars HCP_ETCD_SC HCP_ETCD_SIZE
ev=$(evidence VZ-03); man=$OPP_HOME/manifests/VZ-03; mkdir -p "$man"; rm -f "$man"/*.yaml
TNS=sat-hcp-etcd; DEF_SC=ocs-storagecluster-ceph-rbd; RBD_PROV=openshift-storage.rbd.csi.ceph.com
IMG=${SAT_PVC_IMAGE:-registry.access.redhat.com/ubi9/ubi-minimal:latest}
WRITES=${VZ03_PROBE_WRITES:-2000}
[[ $HCP_ETCD_SIZE =~ ^[0-9]+Gi$ ]] || { echo "STOP: HCP_ETCD_SIZE '$HCP_ETCD_SIZE' must be <n>Gi" >&2; exit 1; }

{ cat <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $TNS
EOF
  for n in $WORKERS; do node=$(nv "$n" NAME); cat <<EOF
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: etcd-probe-node$n
  namespace: $TNS
spec:
  accessModes: ["ReadWriteOnce"]
  storageClassName: $HCP_ETCD_SC
  resources:
    requests:
      storage: 1Gi
---
apiVersion: v1
kind: Pod
metadata:
  name: etcd-probe-node$n
  namespace: $TNS
spec:
  restartPolicy: Never
  nodeSelector:
    kubernetes.io/hostname: $node
  securityContext:
    runAsNonRoot: true
    seccompProfile: {type: RuntimeDefault}
  containers:
  - name: probe
    image: $IMG
    # etcd-like WAL pattern: small sequential writes, each synced before the next (oflag=dsync).
    command: ["/bin/sh", "-c", "dd if=/dev/zero of=/data/wal bs=2300 count=$WRITES oflag=dsync 2>&1 | tail -1"]
    securityContext:
      allowPrivilegeEscalation: false
      capabilities: {drop: ["ALL"]}
    volumeMounts:
    - {name: data, mountPath: /data}
  volumes:
  - name: data
    persistentVolumeClaim:
      claimName: etcd-probe-node$n
EOF
  done; } >"$man/etcd-probe.yaml"
info "rendered $man/etcd-probe.yaml (one RBD probe per worker, $WRITES × 2300-byte dsync writes)"
dry_check VZ-03
need_pass VZ-02

# 1. The StorageClass hosted etcd will name explicitly (strategy §6.2E row 3, §9.3).
scj=$(oc get sc "$HCP_ETCD_SC" -o json 2>/dev/null)
got=$(jq -r '"\(.provisioner) \(.metadata.annotations["storageclass.kubernetes.io/is-default-class"] // "false") \(.allowVolumeExpansion // false)"' <<<"$scj" 2>/dev/null)
# Rev 8.2 (DEC-18): ocs-storagecluster-ceph-rbd is also the cluster default; hosted etcd names the class explicitly,
# so only the provisioner matters here.
[[ $got == "$RBD_PROV "* ]] && ok "StorageClass $HCP_ETCD_SC: $RBD_PROV (cluster default: $(cut -d' ' -f2 <<<"$got"), expansion: ${got##* })" \
  || bad "StorageClass $HCP_ETCD_SC '${got:-missing}' (want provisioner $RBD_PROV — DEC-14)"
defs=$(oc get sc -o json 2>/dev/null | jq -r '[.items[] | select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"]=="true") | .metadata.name] | join(" ")')
[[ $defs == "$DEF_SC" ]] && ok "cluster default StorageClass is $DEF_SC (DEC-18)" || bad "default StorageClass(es) '${defs:-none}' (want $DEF_SC only — OD-05)"

# 2. Ceph health before the probe (a degraded cluster makes the latency numbers meaningless).
ch=$(oc get cephcluster -n openshift-storage -o jsonpath='{.items[0].status.ceph.health}' 2>/dev/null)
[[ $ch == HEALTH_OK ]] && ok "CephCluster health $ch" || bad "CephCluster health '${ch:-unknown}' (want HEALTH_OK before hosted etcd goes on it)"

# 3. HCP scheduling labels on the workers (D1-01): HighlyAvailable needs 3 distinct workers.
hl=" $(oc get nodes -l hypershift.openshift.io/control-plane=true -o json 2>/dev/null | jq -r '[.items[].metadata.name] | sort | join(" ")') "
[[ $hl == "$WORKER_NAMES" ]] && ok "hypershift.openshift.io/control-plane=true on exactly:${WORKER_NAMES% }" \
  || bad "hypershift.openshift.io/control-plane=true on '$(xargs <<<"$hl")' (want${WORKER_NAMES% } — D1-01)"

# 4. Probe: RBD PVC binds, mounts and takes sync writes on every worker. Latency is INFO; SAT-24 is the gate.
trap 'oc delete ns "$TNS" --ignore-not-found --wait=false >/dev/null 2>&1 || true' EXIT
oc delete ns "$TNS" --ignore-not-found --wait=true --timeout=180s >/dev/null 2>&1 || true
rm -f "$ev"/probe-*.txt
if oc apply -f "$man/etcd-probe.yaml" >"$ev/probe-apply.txt" 2>&1; then
  for n in $WORKERS; do node=$(nv "$n" NAME); p=etcd-probe-node$n
    if oc wait "pod/$p" -n "$TNS" --for=jsonpath='{.status.phase}'=Succeeded --timeout=600s >/dev/null 2>&1; then
      line=$(oc logs "$p" -n "$TNS" 2>/dev/null | tail -1); echo "$line" >"$ev/probe-node$n.txt"
      secs=$(sed -nE 's/.* copied, ([0-9.]+) s.*/\1/p' <<<"$line")
      if [[ -n $secs ]]; then
        avg=$(awk -v s="$secs" -v w="$WRITES" 'BEGIN {printf "%.2f", s * 1000 / w}')
        ok "RBD probe on $node: PVC bound, $WRITES sync writes done"
        info "$node average sync-write latency ${avg} ms (etcd target p99 < 10 ms — SAT-24 measures the real p99 under load)"
        awk -v a="$avg" 'BEGIN {exit !(a >= 10)}' && info "⚠️ $node average already ≥ 10 ms — investigate bond1 / Ceph before Part 10 (Appendix I fallback trigger: reserved Disk 3)"
      else bad "RBD probe on $node: could not parse dd output '$line'"; fi
    else
      bad "RBD probe on $node failed (see $ev/probe-node$n.txt)"
      { oc describe pvc "$p" -n "$TNS"; oc describe pod "$p" -n "$TNS"; oc logs "$p" -n "$TNS"; } >"$ev/probe-node$n.txt" 2>&1
    fi
  done
else bad "apply probe (see $ev/probe-apply.txt)"; fi
info "hosted etcd: 3 × $HCP_ETCD_SIZE RBD PVCs per HA hosted cluster on $HCP_ETCD_SC (VZ-05 sets it in the HostedCluster)"
finish VZ-03
