#!/usr/bin/env bash
# D0-02 — generate inputs/install-config.yaml (contains the pull secret; mode 0600).  Type: 🔧 (bastion).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
dry_check D0-02
need_pass D0-01
require_vars BASE_DOMAIN CLUSTER_NAME CLUSTER_CIDR HOST_PREFIX MACHINE_CIDR SERVICE_CIDR API_VIP INGRESS_VIP PULL_SECRET_FILE SSH_PUBKEY_FILE
umask 077
cat >"$INPUT_DIR/install-config.yaml" <<YAML
apiVersion: v1
baseDomain: ${BASE_DOMAIN}
metadata:
  name: ${CLUSTER_NAME}
fips: ${FIPS:-false}
compute:
- name: worker
  architecture: amd64
  hyperthreading: Enabled
  replicas: 3
controlPlane:
  name: master
  architecture: amd64
  hyperthreading: Enabled
  replicas: 3
networking:
  networkType: OVNKubernetes
  clusterNetwork:
  - cidr: ${CLUSTER_CIDR}
    hostPrefix: ${HOST_PREFIX}
  machineNetwork:
  - cidr: ${MACHINE_CIDR}
  serviceNetwork:
  - ${SERVICE_CIDR}
platform:
  baremetal:
    apiVIPs:
    - ${API_VIP}
    ingressVIPs:
    - ${INGRESS_VIP}
pullSecret: '$(jq -c . "$PULL_SECRET_FILE")'
sshKey: '$(cat "$SSH_PUBKEY_FILE")'
YAML
ok "wrote $INPUT_DIR/install-config.yaml"
finish D0-02
