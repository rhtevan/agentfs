#!/bin/bash
# apply-max-pods.sh — raise the kubelet pod limit on CRC via a KubeletConfig.
#
# CRC has no `crc config` setting for maxPods; the kubelet default is 250, and ACM + MCE
# alone add ~60 pods ("0/1 nodes are available: 1 Too many pods"). The MCO turns the
# KubeletConfig into MachineConfig 99-master-generated-kubelet (/etc/kubernetes/kubelet.conf)
# and the MCD applies it with a node reboot. scripts/setup.sh pauses the master pool around
# this script and apply-system-reserved.sh so both changes share ONE reboot.
#
# Usage: apply-max-pods.sh [N]   (default 350; CRC's /23 per-node pod CIDR caps it near 510)
# Safe to run repeatedly — prints "Nothing to do" when the KubeletConfig already has N.
set -euo pipefail

NAME="crc-max-pods"
N="${1:-350}"
[[ "$N" =~ ^[0-9]+$ ]] || { echo "❌ maxPods must be an integer: $N" >&2; exit 2; }

CUR=$(oc get kubeletconfig "$NAME" -o jsonpath='{.spec.kubeletConfig.maxPods}' 2>/dev/null || true)
if [[ "$CUR" == "$N" ]]; then
  echo "✅ KubeletConfig $NAME already has maxPods $N. Nothing to do."
  exit 0
fi

cat <<EOF | oc apply -f -
apiVersion: machineconfiguration.openshift.io/v1
kind: KubeletConfig
metadata:
  name: ${NAME}
spec:
  machineConfigPoolSelector:
    matchLabels:
      pools.operator.machineconfiguration.openshift.io/master: ""
  kubeletConfig:
    maxPods: ${N}
EOF
echo "✅ KubeletConfig $NAME applied (maxPods ${CUR:-250 default} → $N)"
