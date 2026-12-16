#!/usr/bin/env bash
# OD-01 — LocalVolumeDiscovery on Nodes 4-6 + SAT-11 OSD disk gate (strategy §6.2A; M5, B-03).
# Type: 🔧 (cluster; discovery is read-only on the disks).  --dry-run supported.
# SAT-11 (ODF half, Rev 8.2): on every worker each WORKER_OSD_PATHS disk (Disks 4+) is Available, NonRotational and
# inside the G-02 size window; the reserved Disk 3 (WORKER_RESERVED_DISK_PATH, DEC-19) is present, NOT in the OSD set
# and still Available (raw); the root logical drive is not Available.
# The LVMS half of SAT-11 (masters) is OD-05.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars WORKER_OSD_PATHS WORKER_RESERVED_DISK_PATH OSD_PER_NODE OSD_SIZE_MIN_TIB OSD_SIZE_MAX_TIB
ev=$(evidence OD-01); man=$OPP_HOME/manifests/OD-01; mkdir -p "$man"
cat >"$man/localvolumediscovery.yaml" <<'YAML'
apiVersion: local.storage.openshift.io/v1alpha1
kind: LocalVolumeDiscovery
metadata:
  name: auto-discover-devices
  namespace: openshift-local-storage
spec:
  nodeSelector:
    nodeSelectorTerms:
    - matchExpressions:
      - key: cluster.ocs.openshift.io/openshift-storage
        operator: Exists
YAML
info "rendered $man/localvolumediscovery.yaml"
dry_check OD-01
need_pass SN-04 SN-05
read -ra osd_paths <<<"$WORKER_OSD_PATHS"
((${#osd_paths[@]} == OSD_PER_NODE)) || { bad "WORKER_OSD_PATHS has ${#osd_paths[@]} entries, OSD_PER_NODE=$OSD_PER_NODE"; finish OD-01; }
[[ " ${osd_paths[*]} " != *" $WORKER_RESERVED_DISK_PATH "* ]] || { bad "WORKER_RESERVED_DISK_PATH is listed in WORKER_OSD_PATHS (DEC-19)"; finish OD-01; }
min=$((OSD_SIZE_MIN_TIB * 1024**4)); max=$((OSD_SIZE_MAX_TIB * 1024**4))

oc apply -f "$man/localvolumediscovery.yaml" >"$ev/apply.txt" 2>&1 && ok "LocalVolumeDiscovery applied" || { bad "apply LVD (see $ev/apply.txt)"; finish OD-01; }

# 1. Wait for one discovery result per worker.
deadline=$((SECONDS + 600))
while :; do
  oc get localvolumediscoveryresults -n openshift-local-storage -o json >"$ev/lvd-results.json" 2>/dev/null
  have=0; for n in $WORKERS; do
    jq -e --arg n "$(nv "$n" NAME)" '.items[] | select(.spec.nodeName==$n) | .status.discoveredDevices | length > 0' "$ev/lvd-results.json" >/dev/null 2>&1 && have=$((have+1)); done
  ((have == 3)) && break; ((SECONDS < deadline)) || break; sleep 15
done
((have == 3)) && ok "discovery results for 3/3 workers ($ev/lvd-results.json — SAT-11 evidence)" || bad "discovery results for $have/3 workers after 10 min"
nres=$(jq '[.items[]] | length' "$ev/lvd-results.json" 2>/dev/null)
[[ ${nres:-0} == 3 ]] && ok "no discovery result outside Nodes 4-6" || bad "$nres discovery results (want 3) — storage label on a master? (SAT-05)"

# 2. Per worker: resolve by-path → kernel name on the node, then compare with the discovery result.
: >"$ev/bypath-map.txt"
for n in $WORKERS; do
  node=$(nv "$n" NAME); root=$(nv "$n" ROOT_DEVICE_PATH)
  map=$(oc debug "node/$node" --quiet -- chroot /host bash -c "for p in ${osd_paths[*]} $WORKER_RESERVED_DISK_PATH $root; do echo \"\$p \$(readlink -f \$p)\"; done" </dev/null 2>/dev/null)
  echo "$map" | sed "s/^/$node /" >>"$ev/bypath-map.txt"
  want=$(for p in "${osd_paths[@]}"; do awk -v p="$p" '$1==p{print $2}' <<<"$map"; done | sort | paste -sd' ')
  rootdev=$(awk -v p="$root" '$1==p{print $2}' <<<"$map"); resdev=$(awk -v p="$WORKER_RESERVED_DISK_PATH" '$1==p{print $2}' <<<"$map")
  if [[ $(wc -w <<<"$want") != "$OSD_PER_NODE" || $want == *"/dev/disk/"* ]]; then bad "$node: could not resolve the OSD by-path names (see $ev/bypath-map.txt)"; continue; fi
  got=$(jq -r --arg n "$node" --argjson lo "$min" --argjson hi "$max" --arg w "$want" '($w | split(" ")) as $ws
    | .items[] | select(.spec.nodeName==$n) | .status.discoveredDevices[] | select(.path as $p | $ws | index($p))
    | select(.state=="Available" and .type=="disk" and .property=="NonRotational" and .size>=$lo and .size<=$hi) | .path' "$ev/lvd-results.json" | sort | paste -sd' ')
  if [[ $got == "$want" ]]; then ok "SAT-11 $node: all $OSD_PER_NODE WORKER_OSD_PATHS disks Available, NonRotational, in window ($got)"
  else bad "SAT-11 $node: usable OSD disks '$got', expected '$want' (wrong path, in use, rotational or outside the window)"; fi
  if [[ -z $resdev || $resdev == *"/dev/disk/"* ]]; then bad "SAT-11 $node: reserved Disk 3 $WORKER_RESERVED_DISK_PATH not found"
  elif [[ " $want " == *" $resdev "* ]]; then bad "SAT-11 $node: reserved Disk 3 resolves to an OSD device ($resdev)"
  else
    rst=$(jq -r --arg n "$node" --arg p "$resdev" '.items[] | select(.spec.nodeName==$n) | .status.discoveredDevices[] | select(.path==$p) | .state' "$ev/lvd-results.json")
    [[ $rst == Available ]] && ok "SAT-11 $node: reserved Disk 3 $resdev present and raw (DEC-19)" || bad "SAT-11 $node: reserved Disk 3 $resdev state '${rst:-not listed}' (want Available = raw)"
  fi
  if [[ -n $rootdev ]]; then
    st=$(jq -r --arg n "$node" --arg p "$rootdev" '.items[] | select(.spec.nodeName==$n) | .status.discoveredDevices[] | select(.path==$p) | .state' "$ev/lvd-results.json")
    [[ $st != Available ]] && ok "SAT-11 $node: root LD $rootdev is ${st:-not listed} (excluded)" || bad "SAT-11 $node: root LD $rootdev is Available"
  fi
  other=$(jq -r --arg n "$node" --arg w "$want $resdev" '($w | split(" ")) as $ws | .items[] | select(.spec.nodeName==$n) | .status.discoveredDevices[]
    | select(.state=="Available") | select(.path as $p | $ws | index($p) | not) | "\(.path):\(.size):\(.property)"' "$ev/lvd-results.json" | paste -sd' ')
  [[ -z $other ]] || info "$node: other Available devices, not OSD and not reserved (ignored — the LocalVolume lists paths): $other"
done
finish OD-01
