#!/usr/bin/env bash
# VZ-01 — OpenShift Virtualization: HyperConverged on Nodes 4-6 (strategy §8.5, §6.1D; DEC-20; H3 live-migration limits,
# M1 MTU, SAT-08 CNV half, strategy §6.2E defaults re-checked after CNV: RBD cluster default + virt default).
# Live migration runs on the dedicated NAD migration-network (macvlan on bond1.<MIGRATION_VLAN_ID>, whereabouts
# MIGRATION_CIDR). SN-02 already created bond1.<MIGRATION_VLAN_ID> on the workers; VZ-01 only checks it.
# Cap rule (RISK-12): MIGRATION_BW_PER_MIGRATION × MIGRATION_PARALLEL_NODE ≤ 40 % of ONE bond1 member link
# (BOND1_LINK_GBPS). Default 512Mi × 2 ≈ 8.6 Gbit/s on 25G. Migration shares bond1 with Ceph; SAT-25 checks the effect.
# Type: 🔧 (cluster).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
require_vars HOST_MTU OVN_MTU MIGRATION_VLAN_ID MIGRATION_CIDR MIGRATION_BW_PER_MIGRATION BOND1_LINK_GBPS \
  ODF_VLAN ODF_PUBLIC_CIDR ODF_SHIM_CIDR MACHINE_CIDR CLUSTER_CIDR SERVICE_CIDR
MIG_BW=$MIGRATION_BW_PER_MIGRATION; MIG_CLUSTER=${MIGRATION_PARALLEL_CLUSTER:-5}; MIG_NODE=${MIGRATION_PARALLEL_NODE:-2}
MIG_VLAN=$MIGRATION_VLAN_ID; MIG_NAD=migration-network; MVIF="bond1.$MIG_VLAN"
VIRT_SC=ocs-storagecluster-ceph-rbd-virtualization; DEF_SC=ocs-storagecluster-ceph-rbd
ev=$(evidence VZ-01); man=$OPP_HOME/manifests/VZ-01; mkdir -p "$man"
[[ -n ${MIGRATION_BANDWIDTH:-} ]] && info "MIGRATION_BANDWIDTH is obsolete (Rev 8.2) and ignored — use MIGRATION_BW_PER_MIGRATION"

# 1. Migration network plan: VLAN, CIDR overlap, and the bandwidth cap (DEC-20).
if out=$(python3 - "$MIG_VLAN" "$ODF_VLAN" "$MIGRATION_CIDR" "$MIG_BW" "$MIG_NODE" "$BOND1_LINK_GBPS" \
         "$ODF_PUBLIC_CIDR" "$ODF_SHIM_CIDR" "$MACHINE_CIDR" "$CLUSTER_CIDR" "$SERVICE_CIDR" 2>&1 <<'PY'
import ipaddress, re, sys
vlan, odf_vlan = int(sys.argv[1]), int(sys.argv[2]); err = []
if not 1 <= vlan <= 4094: err.append(f"MIGRATION_VLAN_ID {vlan} out of range")
if vlan == odf_vlan: err.append(f"MIGRATION_VLAN_ID {vlan} equals ODF_VLAN")
try:
    mig = ipaddress.ip_network(sys.argv[3], strict=True)
    for name, c in zip(["ODF_PUBLIC_CIDR", "ODF_SHIM_CIDR", "MACHINE_CIDR", "CLUSTER_CIDR", "SERVICE_CIDR"], sys.argv[7:]):
        if mig.overlaps(ipaddress.ip_network(c, strict=False)): err.append(f"MIGRATION_CIDR {mig} overlaps {name} {c}")
except ValueError as e: err.append(f"MIGRATION_CIDR: {e}")
m = re.fullmatch(r"(\d+)(Ki|Mi|Gi|K|M|G)?", sys.argv[4])
mult = {None: 1, "K": 1e3, "M": 1e6, "G": 1e9, "Ki": 2**10, "Mi": 2**20, "Gi": 2**30}
if not m: err.append(f"MIGRATION_BW_PER_MIGRATION '{sys.argv[4]}' is not a quantity like 512Mi")
else:
    gbit = int(m.group(1)) * mult[m.group(2)] * 8 * int(sys.argv[5]) / 1e9
    cap = 0.4 * float(sys.argv[6])
    if gbit > cap: err.append(f"cap: {sys.argv[4]} x {sys.argv[5]} = {gbit:.1f} Gbit/s > 40% of {sys.argv[6]}G = {cap:.1f} Gbit/s")
    else: print(f"{gbit:.1f} Gbit/s <= {cap:.1f} Gbit/s")
if err: print("; ".join(err)); sys.exit(1)
PY
); then ok "migration plan: VLAN $MIG_VLAN on bond1, $MIGRATION_CIDR (no overlap); outbound cap $MIG_BW × $MIG_NODE = $out (40 % of one ${BOND1_LINK_GBPS}G link)"
else bad "migration plan: $out"; finish VZ-01; fi
cat >"$man/migration-network.yaml" <<EOF
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata:
  name: $MIG_NAD
  namespace: openshift-cnv
spec:
  config: '{"cniVersion":"0.3.1","name":"$MIG_NAD","type":"macvlan","master":"$MVIF","mode":"bridge","mtu":$HOST_MTU,"ipam":{"type":"whereabouts","range":"$MIGRATION_CIDR"}}'
EOF
info "rendered $man/migration-network.yaml"

# 2. Render the HyperConverged CR.
cat >"$man/hyperconverged.yaml" <<EOF
apiVersion: hco.kubevirt.io/v1beta1
kind: HyperConverged
metadata:
  name: kubevirt-hyperconverged
  namespace: openshift-cnv
spec:
  infra:
    nodePlacement:
      nodeSelector:
        node-role.kubernetes.io/hypervisor: ""
  workloads:
    nodePlacement:
      nodeSelector:
        node-role.kubernetes.io/hypervisor: ""
  liveMigrationConfig:
    network: $MIG_NAD
    bandwidthPerMigration: $MIG_BW
    parallelMigrationsPerCluster: $MIG_CLUSTER
    parallelOutboundMigrationsPerNode: $MIG_NODE
EOF
info "rendered $man/hyperconverged.yaml"
dry_check VZ-01
need_pass PL-05 SN-02
HCO=(hyperconverged kubevirt-hyperconverged -n openshift-cnv)

# 3. bond1.<VLAN> up on every worker (created by SN-02), then the NAD (the HyperConverged CR references it).
for n in $WORKERS; do
  node=$(nv "$n" NAME)
  st=$(oc get nns "$node" -o json 2>/dev/null | jq -r --arg m "$MVIF" '[.status.currentState.interfaces[]? | select(.name==$m) | .state][0] // "absent"')
  [[ $st == up ]] && ok "$node: $MVIF up (SN-02)" || bad "$node: $MVIF '$st' — re-run SN-02 (G-05 N4: VLAN $MIG_VLAN tagged on the worker bond1 ports)"
done
((FAILS == 0)) || finish VZ-01
if oc apply -f "$man/migration-network.yaml" >"$ev/apply-migration.txt" 2>&1; then ok "NAD $MIG_NAD applied in openshift-cnv"
else bad "apply NAD $MIG_NAD (see $ev/apply-migration.txt)"; finish VZ-01; fi

# 4. HyperConverged → Available.
if oc apply -f "$man/hyperconverged.yaml" >"$ev/apply.txt" 2>&1; then ok "HyperConverged applied"
else bad "apply HyperConverged (see $ev/apply.txt)"; finish VZ-01; fi
if oc wait "${HCO[@]}" --for condition=Available --timeout=1200s >>"$ev/apply.txt" 2>&1; then ok "HyperConverged Available"
else bad "HyperConverged not Available after 20 min — oc get ${HCO[*]} -o jsonpath='{.status.conditions}'"; fi
deg=$(cond "hyperconverged/kubevirt-hyperconverged" openshift-cnv Degraded)
[[ $deg == False ]] && ok "HyperConverged Degraded=False" || bad "HyperConverged Degraded=$deg"
oc get "${HCO[@]}" -o json >"$ev/hyperconverged.json" 2>/dev/null
spec=$(jq -r '[(.spec.infra.nodePlacement.nodeSelector["node-role.kubernetes.io/hypervisor"] != null),
  (.spec.workloads.nodePlacement.nodeSelector["node-role.kubernetes.io/hypervisor"] != null),
  .spec.liveMigrationConfig.bandwidthPerMigration, .spec.liveMigrationConfig.parallelMigrationsPerCluster,
  .spec.liveMigrationConfig.parallelOutboundMigrationsPerNode, (.spec.liveMigrationConfig.network // "-")] | map(tostring) | join(" ")' "$ev/hyperconverged.json" 2>/dev/null)
want="true true $MIG_BW $MIG_CLUSTER $MIG_NODE $MIG_NAD"; netdesc="$MIG_NAD ($MVIF)"
[[ $spec == "$want" ]] && ok "spec: infra + workloads on hypervisors; migration $MIG_BW, $MIG_CLUSTER per cluster, $MIG_NODE per node, $netdesc" \
  || bad "HyperConverged spec '$spec' (want '$want')"

# 5. virt-handler on exactly the 3 hypervisors, and they are schedulable for VMs (svm/IOMMU work).
ds_ok() { [[ $(oc get ds virt-handler -n openshift-cnv -o json 2>/dev/null | jq -r '"\(.status.desiredNumberScheduled) \(.status.numberReady)"') == "3 3" ]]; }
if wait_until 600 30 ds_ok; then ok "virt-handler DaemonSet 3/3 (Nodes 4-6 only)"
else bad "virt-handler DaemonSet '$(oc get ds virt-handler -n openshift-cnv -o json 2>/dev/null | jq -r '"\(.status.desiredNumberScheduled) desired, \(.status.numberReady) ready"')' (want 3/3)"; fi
sched=" $(oc get nodes -l kubevirt.io/schedulable=true -o json 2>/dev/null | jq -r '[.items[].metadata.name] | sort | join(" ")') "
[[ $sched == "$WORKER_NAMES" ]] && ok "kubevirt.io/schedulable=true on exactly:${WORKER_NAMES% }" \
  || bad "kubevirt.io/schedulable=true on '$(xargs <<<"$sched")' (want${WORKER_NAMES% }) — check BIOS virtualization/IOMMU (G-02)"

# 6. SAT-08 CNV half: every openshift-cnv pod (DaemonSets included) on Nodes 4-6.
cnv_off=""; cnv_ok() { cnv_off=$(off_workers openshift-cnv | paste -sd' '); [[ -z $cnv_off ]]; }
if wait_until 600 30 cnv_ok; then ok "SAT-08 openshift-cnv: all pods on Nodes 4-6 (CNV isolated)"
else bad "SAT-08 openshift-cnv: $cnv_off"; echo "$cnv_off" >"$ev/cnv-off-workers.txt"; fi

# 7. Defaults after CNV (strategy §6.2E, DEC-18): virt default on ODF (created once CNV is present), cluster default still ODF RBD.
sc_there() { oc get sc "$VIRT_SC" >/dev/null 2>&1; }
if wait_until 600 30 sc_there; then
  for s in $(oc get sc -o json | jq -r --arg r "$VIRT_SC" '.items[] | select(.metadata.annotations["storageclass.kubevirt.io/is-default-virt-class"]=="true" and .metadata.name!=$r) | .metadata.name'); do
    oc annotate sc "$s" storageclass.kubevirt.io/is-default-virt-class- >/dev/null && info "removed virt-default flag from StorageClass $s"
  done
  oc annotate sc "$VIRT_SC" storageclass.kubevirt.io/is-default-virt-class=true --overwrite >/dev/null
  vdefs=$(oc get sc -o json | jq -r '[.items[] | select(.metadata.annotations["storageclass.kubevirt.io/is-default-virt-class"]=="true") | .metadata.name] | join(" ")')
  [[ $vdefs == "$VIRT_SC" ]] && ok "SAT-11 exactly one virt default StorageClass: $vdefs" || bad "SAT-11 virt default StorageClass(es): '${vdefs:-none}' (want $VIRT_SC only)"
else bad "StorageClass $VIRT_SC not created by ODF 10 min after CNV — oc logs -n openshift-storage deploy/ocs-operator | grep -i virtualization"; fi
for s in $(oc get sc -o json | jq -r --arg r "$DEF_SC" '.items[] | select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"]=="true" and .metadata.name!=$r) | .metadata.name'); do
  oc annotate sc "$s" storageclass.kubernetes.io/is-default-class=false --overwrite >/dev/null && info "cleared default flag on StorageClass $s (set after OD-05)"
done
defs=$(oc get sc -o json | jq -r '[.items[] | select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"]=="true") | .metadata.name] | join(" ")')
[[ $defs == "$DEF_SC" ]] && ok "SAT-11 exactly one default StorageClass: $defs" || bad "SAT-11 default StorageClass(es): '${defs:-none}' (want $DEF_SC only — OD-05)"

# 8. M1: guest VM NICs inherit the hub pod MTU; nested guest pods get 100 bytes less (checked in VZ-06).
mtu=$(oc get network.config cluster -o jsonpath='{.status.clusterNetworkMTU}' 2>/dev/null)
[[ $mtu == "$OVN_MTU" ]] && ok "hub pod MTU $mtu → guest VM NIC $mtu, nested guest pods ≤ $((mtu - 100)) (M1)" \
  || bad "hub clusterNetworkMTU '${mtu:-unknown}' (want OVN_MTU=$OVN_MTU)"
finish VZ-01
