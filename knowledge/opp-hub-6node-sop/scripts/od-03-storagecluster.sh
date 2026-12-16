#!/usr/bin/env bash
# OD-03 — ODF StorageCluster on Nodes 4-6, every Ceph daemon + NooBaa on the workers, Ceph public network on Multus
# (strategy §6.2C, D1, DEC-16; B-03). No master tolerations anywhere in the StorageCluster. count = OSD_PER_NODE
# (worker Disks 4+ only; Disk 3 is reserved, DEC-19).
# Type: 🔧 (cluster; Ceph takes the localblock disks — from here on the OSD disks hold data).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars OSD_PER_NODE
ev=$(evidence OD-03); man=$OPP_HOME/manifests/OD-03; mkdir -p "$man"
# Storage-node affinity, repeated on every component key except csi-plugin: a component key may REPLACE the
# `all` placement instead of merging with it (ocs-operator behaviour not verified on 4.22), so each key carries it.
aff() { printf '%snodeAffinity:\n%s  requiredDuringSchedulingIgnoredDuringExecution:\n%s    nodeSelectorTerms:\n%s    - matchExpressions:\n%s      - key: cluster.ocs.openshift.io/openshift-storage\n%s        operator: Exists\n' \
  "$1" "$1" "$1" "$1" "$1" "$1"; }
anti() { printf '%spodAntiAffinity:\n%s  requiredDuringSchedulingIgnoredDuringExecution:\n%s  - labelSelector:\n%s      matchExpressions:\n%s      - key: app\n%s        operator: In\n%s        values: ["%s"]\n%s    topologyKey: kubernetes.io/hostname\n' \
  "$1" "$1" "$1" "$1" "$1" "$1" "$1" "$2" "$1"; }
{ cat <<'EOF'
apiVersion: ocs.openshift.io/v1
kind: StorageCluster
metadata:
  name: ocs-storagecluster
  namespace: openshift-storage
spec:
  manageNodes: false
  monDataDirHostPath: /var/lib/rook
  resourceProfile: balanced
  encryption:
    clusterWide: true
  network:
    provider: multus
    selectors:
      public: openshift-storage/odf-public-net
  placement:
    all:
      nodeAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          nodeSelectorTerms:
          - matchExpressions:
            - key: cluster.ocs.openshift.io/openshift-storage
              operator: Exists
EOF
  echo "    mds:"; aff "      "; anti "      " rook-ceph-mds
  echo "    rgw:"; aff "      "; anti "      " rook-ceph-rgw
  # csi-plugin: no entry — it would apply to the RBD AND CephFS node plugins. The RBD plugin's master tolerations go on
  # the csi.ceph.io Driver CR instead (OD-04, KCS 7144083); CephFS stays on Nodes 4-6 (SAT-12: RBD 6/6, CephFS 3/3).
  for k in csi-provisioner noobaa-core; do echo "    $k:"; aff "      "; done
  cat <<EOF
  storageDeviceSets:
  - name: ocs-deviceset
    count: $OSD_PER_NODE
    replica: 3
    portable: false
    dataPVCTemplate:
      spec:
        accessModes:
        - ReadWriteOnce
        resources:
          requests:
            storage: "1"
        storageClassName: localblock
        volumeMode: Block
EOF
} >"$man/storagecluster.yaml"
info "rendered $man/storagecluster.yaml"
dry_check OD-03
need_pass OD-02
NS=openshift-storage; OSDS=$((3 * OSD_PER_NODE))
WORKER_NAMES=" $(for n in $WORKERS; do printf '%s ' "$(nv "$n" NAME)"; done)"

oc apply -f "$man/storagecluster.yaml" >"$ev/apply.txt" 2>&1 && ok "StorageCluster ocs-storagecluster applied" || { bad "apply StorageCluster (see $ev/apply.txt)"; finish OD-03; }

# 1. StorageCluster Ready (typically 15-30 min).
deadline=$((SECONDS + 3600))
until [[ $(oc get storagecluster ocs-storagecluster -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null) == Ready ]]; do
  ((SECONDS < deadline)) || break; sleep 30; done
ph=$(oc get storagecluster ocs-storagecluster -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null)
[[ $ph == Ready ]] && ok "StorageCluster phase Ready" || bad "StorageCluster phase '${ph:-none}' after 60 min — oc describe storagecluster -n $NS"

# 2. Ceph HEALTH_OK (fresh clusters can show HEALTH_WARN for a few minutes).
deadline=$((SECONDS + 1200))
until [[ $(oc get cephcluster -n "$NS" -o jsonpath='{.items[0].status.ceph.health}' 2>/dev/null) == HEALTH_OK ]]; do
  ((SECONDS < deadline)) || break; sleep 30; done
oc get cephcluster -n "$NS" -o json >"$ev/cephcluster.json" 2>&1
h=$(jq -r '.items[0].status.ceph.health // "none"' "$ev/cephcluster.json")
[[ $h == HEALTH_OK ]] && ok "Ceph $h" || bad "Ceph $h after 20 min: $(jq -r '.items[0].status.ceph.details // {} | to_entries | map("\(.key): \(.value.message)") | join("; ")' "$ev/cephcluster.json")"
prov=$(jq -r '.items[0].spec.network.provider // "none"' "$ev/cephcluster.json")
[[ $prov == multus ]] && ok "CephCluster network provider multus" || bad "CephCluster network provider '$prov'"

# 3. OSDs: exactly 3 x OSD_PER_NODE running, OSD_PER_NODE per worker, attached to odf-public-net.
oc get pods -n "$NS" -o json >"$ev/pods.json"
osd=$(jq -r '.items[] | select(.metadata.labels.app=="rook-ceph-osd" and .status.phase=="Running") | .spec.nodeName' "$ev/pods.json")
c=$(grep -c . <<<"$osd" || true)
[[ $c == "$OSDS" ]] && ok "$c/$OSDS OSD pods Running" || bad "$c OSD pods Running (want $OSDS)"
for n in $WORKERS; do node=$(nv "$n" NAME); k=$(grep -cx "$node" <<<"$osd" || true)
  [[ $k == "$OSD_PER_NODE" ]] && ok "$node: $k OSDs" || bad "$node: $k OSDs (want $OSD_PER_NODE)"; done
mult=$(jq -r '[.items[] | select(.metadata.labels.app=="rook-ceph-osd")
  | .metadata.annotations["k8s.v1.cni.cncf.io/network-status"] // "[]" | fromjson | any(.name=="openshift-storage/odf-public-net")] | all' "$ev/pods.json")
[[ $mult == true ]] && ok "every OSD pod has an interface on openshift-storage/odf-public-net" || bad "some OSD pods are not on odf-public-net"

# 4. Ceph daemons and NooBaa only on Nodes 4-6 (D1: master maintenance is Ceph-free).
off=$(jq -r --arg w "$WORKER_NAMES" '.items[] | select(.metadata.labels.app // "" | test("^rook-ceph-(mon|mgr|osd|mds|rgw|crashcollector|exporter)$|^noobaa"))
  | select(.status.phase=="Running") | (.spec.nodeName // "-") as $node | select($w | contains(" " + $node + " ") | not) | "\(.metadata.name)@\($node)"' "$ev/pods.json" | paste -sd' ')
[[ -z $off ]] && ok "mon/mgr/osd/mds/rgw/noobaa pods all on Nodes 4-6" || bad "Ceph/NooBaa pods outside Nodes 4-6: $off"
mons=$(jq -r '[.items[] | select(.metadata.labels.app=="rook-ceph-mon" and .status.phase=="Running") | .spec.nodeName] | "\(length) \(unique | length)"' "$ev/pods.json")
[[ $mons == "3 3" ]] && ok "3 MONs on 3 distinct workers" || bad "MONs '$mons' (want '3 3' = 3 running on 3 distinct workers)"
csi=$(jq -r '.items[] | select(.metadata.name | test("ctrlplugin|provisioner")) | "\(.metadata.name | sub("-[a-z0-9]+-[a-z0-9]+$"; ""))@\(.spec.nodeName // "-")"' "$ev/pods.json" | sort -u | paste -sd' ')
[[ -z $csi ]] || info "CSI controller pods (placement audited by PL-05, SAT-08): $csi"
finish OD-03
