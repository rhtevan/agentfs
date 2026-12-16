#!/usr/bin/env bash
# SAT-13 — Ceph health record (strategy Rev 8.2 §12 SAT-13): HEALTH_OK, 3 × OSD_PER_NODE OSDs up and in,
# OSD_PER_NODE OSDs on each worker. Saves `ceph status` and `ceph osd tree` as the SAT record.
# Type: 🔍 (read-only). Runs the ceph CLI in the rook-ceph-operator pod (ODF KCS method, config + admin keyring
# under /var/lib/rook/openshift-storage/); no toolbox is deployed.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
ev=$(evidence SAT-13)
need_pass VZ-06
require_vars OSD_PER_NODE
NS=openshift-storage; want=$((3 * OSD_PER_NODE))
ceph_cli() { oc exec -n "$NS" deploy/rook-ceph-operator </dev/null -- ceph --cluster="$NS" \
  --conf="/var/lib/rook/$NS/$NS.config" --keyring="/var/lib/rook/$NS/client.admin.keyring" "$@" 2>/dev/null; }

if ceph_cli status >"$ev/ceph-status.txt" && ceph_cli status --format json >"$ev/ceph-status.json"; then
  h=$(jq -r '.health.status // "none"' "$ev/ceph-status.json")
  [[ $h == HEALTH_OK ]] && ok "Ceph $h" \
    || bad "Ceph $h: $(jq -r '.health.checks // {} | to_entries | map("\(.key): \(.value.summary.message)") | join("; ")' "$ev/ceph-status.json")"
  read -r n up in < <(jq -r '(.osdmap.osdmap // .osdmap) | "\(.num_osds) \(.num_up_osds) \(.num_in_osds)"' "$ev/ceph-status.json")
  [[ $n == "$want" && $up == "$want" && $in == "$want" ]] && ok "OSDs: $n total, $up up, $in in (3 × OSD_PER_NODE = $want)" \
    || bad "OSDs: $n total, $up up, $in in (want $want each)"
else
  bad "ceph status failed in deploy/rook-ceph-operator ($NS). CephCluster health: $(oc get cephcluster -n "$NS" -o jsonpath='{.items[0].status.ceph.health}' 2>/dev/null)"
fi

# OSDs per worker host (CRUSH host buckets carry the node names).
if ceph_cli osd tree --format json >"$ev/osd-tree.json"; then
  ceph_cli osd tree >"$ev/osd-tree.txt"
  for n in $WORKERS; do node=$(nv "$n" NAME)
    k=$(jq -r --arg h "$node" '[.nodes[] | select(.type=="host" and (.name==$h or (.name|split(".")[0])==($h|split(".")[0]))) | .children[]] | length' "$ev/osd-tree.json")
    [[ $k == "$OSD_PER_NODE" ]] && ok "$node: $k OSDs" || bad "$node: ${k:-0} OSDs in the CRUSH tree (want $OSD_PER_NODE)"
  done
else bad "ceph osd tree failed"; fi
finish SAT-13
