#!/usr/bin/env bash
# SN-04 — ODF/Rook Multus validation tool against openshift-storage/odf-public-net (M4).
# Type: 🔧 (cluster; creates temporary test pods, removes them at the end).  --dry-run supported.
# Runs `rook multus validation run --config` inside the ODF rook-ceph-operator pod. It checks pod↔pod and
# host(shim)↔pod reachability on the public network for the expected daemon count per node. Needs ~10–30 min.
# Must run BEFORE the StorageCluster exists (Part 7); afterwards only hostCheckOnly mode is safe.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars OSD_PER_NODE
ev=$(evidence SN-04); man=$OPP_HOME/manifests/SN-04; mkdir -p "$man"
NS=openshift-storage; SA=multus-validation-test
NGINX=${MULTUS_VALIDATION_NGINX_IMAGE:-quay.io/nginx/nginx-unprivileged:stable-alpine}

# ServiceAccount allowed to use hostnetwork-v2 (Rook example deploy/examples/multus-validation-test-openshift.yaml).
cat >"$man/10-validation-sa.yaml" <<EOF
apiVersion: v1
kind: ServiceAccount
metadata:
  name: $SA
  namespace: $NS
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: $SA
  namespace: $NS
rules:
- apiGroups:
  - security.openshift.io
  resourceNames:
  - hostnetwork-v2
  resources:
  - securitycontextconstraints
  verbs:
  - use
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: $SA
  namespace: $NS
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: $SA
subjects:
- kind: ServiceAccount
  name: $SA
  namespace: $NS
EOF
# Two node types (Rev 8.2, strategy §6.1C "include the masters as client nodes"): Nodes 4-6 carry the OSDs and every
# other Ceph/CSI/NooBaa daemon; Nodes 1-3 are RBD clients only (osdsPerNode 0; the CSI RBD node plugin reaches Ceph
# over odf-pub-shim, DEC-17). otherDaemonsPerNode for the masters is a small client allowance.
cat >"$man/20-validation-config.yaml" <<EOF
namespace: $NS
serviceAccountName: $SA
publicNetwork: $NS/odf-public-net
clusterNetwork: ""
resourceTimeout: 3m0s
flakyThreshold: 30s
hostCheckOnly: false
nginxImage: $NGINX
nodeTypes:
  storage-nodes:
    osdsPerNode: $OSD_PER_NODE
    otherDaemonsPerNode: 20
    placement:
      nodeSelector:
        cluster.ocs.openshift.io/openshift-storage: ""
  rbd-client-masters:
    osdsPerNode: 0
    otherDaemonsPerNode: 2
    placement:
      nodeSelector:
        node-role.kubernetes.io/master: ""
      tolerations:
      - key: node-role.kubernetes.io/master
        operator: Exists
        effect: NoSchedule
      - key: node-role.kubernetes.io/control-plane
        operator: Exists
        effect: NoSchedule
EOF
info "rendered $man/10-validation-sa.yaml and $man/20-validation-config.yaml"
dry_check SN-04
need_pass SN-03

# 1. Refuse to run against a live Ceph cluster (full mode would disturb it).
if [[ -n $(oc get storagecluster -n "$NS" -o name 2>/dev/null) ]]; then
  bad "a StorageCluster already exists — full validation is unsafe now; see SOP §6.4 D (hostCheckOnly)"; finish SN-04
fi
# 2. Tool present in this ODF build?
if ! oc exec -n "$NS" deploy/rook-ceph-operator -- rook multus validation run --help >/dev/null 2>&1; then
  bad "'rook multus validation' not available in deploy/rook-ceph-operator — use the Red Hat KB 'ODF Multus prerequisite validation tool'"; finish SN-04
fi
ok "rook multus validation tool found in deploy/rook-ceph-operator"
oc apply -f "$man/10-validation-sa.yaml" >"$ev/apply.txt" 2>&1 && ok "ServiceAccount $NS/$SA (hostnetwork-v2)" || bad "apply ServiceAccount (see $ev/apply.txt)"

# 3. Run (config streamed into the pod), always clean up afterwards.
cleanup() { oc exec -n "$NS" deploy/rook-ceph-operator -- rook multus validation cleanup --namespace "$NS" >>"$ev/cleanup.log" 2>&1 || true; }
trap cleanup EXIT
info "validation running (10-30 min) — log: $ev/validation.log"
if timeout 45m oc exec -i -n "$NS" deploy/rook-ceph-operator -- bash -c \
     'cat >/tmp/sop-multus-validation.yaml && rook multus validation run --config /tmp/sop-multus-validation.yaml' \
     <"$man/20-validation-config.yaml" >"$ev/validation.log" 2>&1; then
  ok "Multus validation passed for $NS/odf-public-net (storage-nodes = Nodes 4-6, rbd-client-masters = Nodes 1-3)"
else
  bad "Multus validation failed — read the suggestions at the end of $ev/validation.log"
  tail -n 15 "$ev/validation.log" | sed 's/^/    | /'
fi
finish SN-04
