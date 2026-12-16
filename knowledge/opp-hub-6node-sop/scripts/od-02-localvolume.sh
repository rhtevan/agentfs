#!/usr/bin/env bash
# OD-02 — LocalVolume for the ODF OSD disks on Nodes 4-6: worker Disks 4+ BY PATH, never Disk 3
# (strategy §6.2B, DEC-19; B-03, M5). Renamed from od-02-lvs.sh in v0.5: Rev 8.1 created a LocalVolumeSet, which selects
# by type and size and would claim the reserved Disk 3.
# Type: 🔧 (cluster; LSO claims the disks as block PVs — it does not wipe them).  --dry-run supported.
# One LocalVolume for all workers: G-02 requires the same by-paths on every worker. If they differ, create one
# LocalVolume per worker with a kubernetes.io/hostname selector (not scripted).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars OSD_PER_NODE WORKER_OSD_PATHS WORKER_RESERVED_DISK_PATH
ev=$(evidence OD-02); man=$OPP_HOME/manifests/OD-02; mkdir -p "$man"
read -ra osd_paths <<<"$WORKER_OSD_PATHS"
((${#osd_paths[@]} == OSD_PER_NODE)) || { echo "STOP: WORKER_OSD_PATHS has ${#osd_paths[@]} entries, OSD_PER_NODE=$OSD_PER_NODE" >&2; exit 1; }
[[ " ${osd_paths[*]} " != *" $WORKER_RESERVED_DISK_PATH "* ]] || { echo "STOP: WORKER_RESERVED_DISK_PATH is in WORKER_OSD_PATHS (DEC-19)" >&2; exit 1; }
{ cat <<EOF
apiVersion: local.storage.openshift.io/v1
kind: LocalVolume
metadata:
  name: local-nvme-osd
  namespace: openshift-local-storage
spec:
  nodeSelector:
    nodeSelectorTerms:
    - matchExpressions:
      - key: cluster.ocs.openshift.io/openshift-storage
        operator: Exists
  storageClassDevices:
  - storageClassName: localblock
    volumeMode: Block
    devicePaths:
EOF
  for d in "${osd_paths[@]}"; do echo "    - $d"; done; } >"$man/localvolume.yaml"
info "rendered $man/localvolume.yaml ($OSD_PER_NODE device paths; reserved Disk 3 not listed)"
dry_check OD-02
need_pass OD-01
if [[ -n $(oc get localvolumeset -n openshift-local-storage -o name 2>/dev/null) ]]; then
  bad "a LocalVolumeSet exists in openshift-local-storage — it could claim the reserved Disk 3. Remove it (and its PVs) before OD-02"; finish OD-02
fi

oc apply -f "$man/localvolume.yaml" >"$ev/apply.txt" 2>&1 && ok "LocalVolume local-nvme-osd applied" || { bad "apply LocalVolume (see $ev/apply.txt)"; finish OD-02; }

# Wait for OSD_PER_NODE localblock PVs on each worker (Available, or Bound on a re-run after OD-03).
want=$((3 * OSD_PER_NODE)); deadline=$((SECONDS + 900))
pvs() { oc get pv -o json | jq -r '.items[] | select(.spec.storageClassName=="localblock")
  | "\(.metadata.name) \(.status.phase) \(.spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0]) \(.spec.capacity.storage) \(.spec.local.path // "-")"'; }
while :; do
  pvs >"$ev/pvs.txt" 2>/dev/null; got=$(grep -cE ' (Available|Bound) ' "$ev/pvs.txt" || true)
  ((got >= want)) && break; ((SECONDS < deadline)) || break; sleep 15
done
if ((got == want)); then ok "$got/$want localblock PVs"; else bad "$got localblock PVs, want $want (see $ev/pvs.txt)"; fi
for n in $WORKERS; do
  node=$(nv "$n" NAME); c=$(awk -v n="$node" '$3==n' "$ev/pvs.txt" | wc -l)
  ((c == OSD_PER_NODE)) && ok "$node: $c PVs" || bad "$node: $c PVs (want $OSD_PER_NODE)"
done
stray=$(awk -v w=" $(for n in $WORKERS; do printf '%s ' "$(nv "$n" NAME)"; done)" 'index(w, " "$3" ")==0 {print $1"@"$3}' "$ev/pvs.txt" | paste -sd' ')
[[ -z $stray ]] && ok "no localblock PV outside Nodes 4-6 (master disks untouched)" || bad "localblock PVs outside Nodes 4-6: $stray"
res=$(basename "$WORKER_RESERVED_DISK_PATH")
if grep -qF "$res" "$ev/pvs.txt"; then bad "a localblock PV points at the reserved Disk 3 ($res) — DEC-19"; else ok "no localblock PV on the reserved Disk 3 ($res)"; fi
mode=$(oc get sc localblock -o jsonpath='{.volumeBindingMode}' 2>/dev/null)
[[ $mode == WaitForFirstConsumer ]] && ok "StorageClass localblock (WaitForFirstConsumer)" || bad "StorageClass localblock volumeBindingMode '${mode:-missing}'"
oc get localvolume local-nvme-osd -n openshift-local-storage -o yaml >"$ev/localvolume.yaml" 2>&1
finish OD-02
