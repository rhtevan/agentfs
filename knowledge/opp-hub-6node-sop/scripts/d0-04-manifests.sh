#!/usr/bin/env bash
# D0-04 — write Butane sources and render MachineConfigs into inputs/openshift/.  Type: 🔧 (bastion).  --dry-run supported.
#   cluster-network-03-config.yaml      OVN MTU (Gate 7)
#   98-master-var-lib-etcd              master Disk 3 -> /var/lib/etcd, xfs prjquota, restorecon (Gate 1, M7)
#   99-master-kubelet-reserved          master systemReserved KubeletConfig at Day-0 (strategy §5.3C, DEC-10; OI-01 → D1-03 fallback)
#   99-{master,worker}-chrony           chrony to NTP_SERVERS (H9)
#   99-{master,worker}-psi              kernel argument psi=1
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
dry_check D0-04
need_pass D0-03
require_vars OVN_MTU ETCD_DEVICE_PATH BUTANE_VARIANT_VERSION NTP_SERVERS MASTER_SYSRES_CPU MASTER_SYSRES_MEM
B="$INPUT_DIR/butane" O="$INPUT_DIR/openshift"; mkdir -p "$B" "$O"
cat >"$O/cluster-network-03-config.yaml" <<YAML
apiVersion: operator.openshift.io/v1
kind: Network
metadata:
  name: cluster
spec:
  defaultNetwork:
    type: OVNKubernetes
    ovnKubernetesConfig:
      mtu: ${OVN_MTU}
YAML
cat >"$B/98-master-var-lib-etcd.bu" <<YAML
variant: openshift
version: ${BUTANE_VARIANT_VERSION}
metadata:
  name: 98-master-var-lib-etcd
  labels:
    machineconfiguration.openshift.io/role: master
storage:
  disks:
  - device: ${ETCD_DEVICE_PATH}
    wipe_table: true
    partitions:
    - number: 1
      label: var-lib-etcd
      start_mib: 0
      size_mib: 0
  filesystems:
  - device: /dev/disk/by-partlabel/var-lib-etcd
    path: /var/lib/etcd
    format: xfs
    mount_options: [defaults, prjquota]
    with_mount_unit: true
systemd:
  units:
  - name: restorecon-var-lib-etcd.service
    enabled: true
    contents: |
      [Unit]
      Description=Restore SELinux labels on /var/lib/etcd
      Requires=var-lib-etcd.mount
      After=var-lib-etcd.mount
      Before=kubelet.service
      ConditionPathIsMountPoint=/var/lib/etcd
      [Service]
      Type=oneshot
      RemainAfterExit=yes
      ExecStart=/usr/sbin/restorecon -R /var/lib/etcd
      [Install]
      WantedBy=multi-user.target
YAML
# Model 1: worker Disk 3 is reserved and left raw (DEC-19); OSDs use Disks 4+ — no worker partitions. Remove leftovers of a Model 2 run.
rm -f "$B/98-worker-hcp-etcd-partitions.bu" "$O/98-worker-hcp-etcd-partitions.yaml"
cat >"$O/99-master-kubelet-reserved.yaml" <<YAML
apiVersion: machineconfiguration.openshift.io/v1
kind: KubeletConfig
metadata:
  name: master-system-reserved
spec:
  autoSizingReserved: false
  machineConfigPoolSelector:
    matchLabels:
      pools.operator.machineconfiguration.openshift.io/master: ""
  kubeletConfig:
    systemReserved:
      cpu: "${MASTER_SYSRES_CPU}"
      memory: "${MASTER_SYSRES_MEM}"
YAML
for role in master worker; do
cat >"$B/99-$role-chrony.bu" <<YAML
variant: openshift
version: ${BUTANE_VARIANT_VERSION}
metadata:
  name: 99-$role-chrony
  labels:
    machineconfiguration.openshift.io/role: $role
storage:
  files:
  - path: /etc/chrony.conf
    mode: 0644
    overwrite: true
    contents:
      inline: |
$(for s in $NTP_SERVERS; do echo "        server $s iburst"; done)
        driftfile /var/lib/chrony/drift
        makestep 1.0 3
        rtcsync
        logdir /var/log/chrony
YAML
cat >"$O/99-$role-psi.yaml" <<YAML
apiVersion: machineconfiguration.openshift.io/v1
kind: MachineConfig
metadata:
  name: 99-$role-psi
  labels:
    machineconfiguration.openshift.io/role: $role
spec:
  kernelArguments:
  - psi=1
YAML
done
for bu in "$B"/*.bu; do out="$O/$(basename "${bu%.bu}").yaml"
  if butane --strict -o "$out" "$bu"; then ok "rendered $(basename "$out")"; else bad "butane failed on $bu"; fi; done
n=$(find "$O" -name '*.yaml' | wc -l); if [[ $n == 7 ]]; then ok "manifests: $n in $O"; else bad "manifests: $n in $O (want 7: network, etcd disk, 2 chrony, 2 psi, master KubeletConfig)"; fi
finish D0-04
