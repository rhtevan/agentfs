#!/usr/bin/env bash
# VZ-06 — Part 9 acceptance: SAT-08 (both halves), SAT-16, SAT-17, M1, VM live-migratability; records SAT-HOLD T0
# (soak start for SAT-18 24 h p95 and the SAT-24 load window, Part 10). Strategy §12 rows SAT-08/16/17 (GAP-11, GAP-12).
# Type: 🔍 (read-only; writes the hosted admin kubeconfig to ~/opp-hub/install/ and the T0 stamp to evidence).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
require_vars GUEST_NAME GUEST_API_FQDN METALLB_GUEST_API_IP HCP_ETCD_SC OVN_MTU
G=$GUEST_NAME; HC_NS=clusters; HCP_NS=$HC_NS-$G; NP_REPLICAS=${GUEST_NODEPOOL_REPLICAS:-2}
ev=$(evidence VZ-06); t0=$(evidence SAT-HOLD)/t0.txt
need_pass VZ-05

# 1. SAT-08, CNV half: every openshift-cnv pod on Nodes 4-6.
off=$(off_workers openshift-cnv | paste -sd' ')
[[ -z $off ]] && ok "SAT-08 openshift-cnv: all pods on Nodes 4-6 (CNV isolated)" || bad "SAT-08 openshift-cnv: $off"

# 2. SAT-08, infra + ODF split: re-run PL-05 — it now also audits the ACM / MCE / HyperShift namespaces.
if bash "$SOP_DIR/pl-05-placement.sh" >"$ev/pl-05.txt" 2>&1; then ok "SAT-08 placement: PL-05 re-run PASS ($(grep -c 'PASS SAT-08' "$ev/pl-05.txt") checks)"
else bad "SAT-08 placement: PL-05 re-run FAIL — $(grep 'FAIL SAT-08' "$ev/pl-05.txt" | head -3 | sed 's/^ *FAIL //' | paste -sd';')"; fi

# 3. SAT-16: hosted control plane on the hypervisors; 3/3 etcd Running on 3 workers with Bound PVCs.
f16=$FAILS
npods=$(oc get pods -n "$HCP_NS" -o json 2>/dev/null | jq '[.items[] | select(.status.phase=="Running")] | length')
off=$(off_workers "$HCP_NS" | paste -sd' ')
[[ -z $off && ${npods:-0} -gt 0 ]] && ok "SAT-16 $HCP_NS: all $npods Running pods on Nodes 4-6" || bad "SAT-16 $HCP_NS: ${off:-no Running pods}"
etcd=$(oc get pods -n "$HCP_NS" -l app=etcd -o json 2>/dev/null | jq -r '[.items[] | select(.status.phase=="Running") | .spec.nodeName] | "\(length) \(unique | length) \(join(","))"')
[[ $etcd == "3 3 "* ]] && ok "SAT-16 etcd: 3 Running on 3 distinct workers (${etcd##* })" || bad "SAT-16 etcd: '${etcd:-none}' (want 3 Running on 3 distinct workers)"
pvc=$(oc get pvc -n "$HCP_NS" -o json 2>/dev/null | jq -r --arg sc "$HCP_ETCD_SC" '[.items[] | select(.metadata.name | startswith("data-etcd-"))]
  | "\(length) \([.[] | select(.status.phase=="Bound" and .spec.storageClassName==$sc)] | length)"')
[[ $pvc == "3 3" ]] && ok "SAT-16 etcd PVCs: 3/3 Bound on $HCP_ETCD_SC" || bad "SAT-16 etcd PVCs: '${pvc:-none}' (want '3 3' = 3 PVCs, 3 Bound on $HCP_ETCD_SC)"
hpm=$(oc get pods -n "$HCP_NS" -o json 2>/dev/null | jq -r '[.items[] | select(.metadata.name | startswith("kube-apiserver")) | .metadata.name][0] // empty')
if [[ -n $hpm ]]; then
  pmtu=$(oc exec -n "$HCP_NS" "$hpm" -c kube-apiserver </dev/null -- cat /sys/class/net/eth0/mtu 2>/dev/null)
  [[ $pmtu =~ ^[0-9]+$ ]] && ((pmtu <= 8800)) && ok "SAT-16 HCP pod MTU $pmtu ≤ 8800" || info "SAT-16 HCP pod MTU '${pmtu:-unreadable}' (strategy: ≤ 8800 — check by hand if unreadable)"
fi
if ((FAILS == f16)); then
  if [[ -s $t0 ]]; then info "SAT-HOLD T0 already recorded: $(cat "$t0") (kept)"
  else date -u +%Y-%m-%dT%H:%M:%SZ >"$t0"; ok "SAT-HOLD T0 recorded: $(cat "$t0") ($t0)"; fi
fi

# 4. SAT-17: MetalLB VIP holds the hosted API; DNS resolves; /readyz → 200 from this host.
lb=$(oc get svc kube-apiserver -n "$HCP_NS" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null)
[[ $lb == "$METALLB_GUEST_API_IP" ]] && ok "SAT-17 kube-apiserver LoadBalancer IP $lb" || bad "SAT-17 kube-apiserver LoadBalancer IP '${lb:-none}' (want $METALLB_GUEST_API_IP)"
dns=$(getent ahostsv4 "$GUEST_API_FQDN" 2>/dev/null | awk '{print $1}' | sort -u | paste -sd' ')
[[ $dns == "$METALLB_GUEST_API_IP" ]] && ok "SAT-17 DNS $GUEST_API_FQDN → $dns" || bad "SAT-17 DNS $GUEST_API_FQDN → '${dns:-no answer}' (want $METALLB_GUEST_API_IP; G-03)"
code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 15 --resolve "$GUEST_API_FQDN:6443:$METALLB_GUEST_API_IP" "https://$GUEST_API_FQDN:6443/readyz" 2>/dev/null)
[[ $code == 200 ]] && ok "SAT-17 https://$GUEST_API_FQDN:6443/readyz via $METALLB_GUEST_API_IP → 200" || bad "SAT-17 /readyz via $METALLB_GUEST_API_IP → ${code:-no answer}"
code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 15 "https://$GUEST_API_FQDN:6443/readyz" 2>/dev/null)
[[ $code == 200 ]] && ok "SAT-17 https://$GUEST_API_FQDN:6443/readyz via DNS → 200" || bad "SAT-17 /readyz via DNS → ${code:-no answer}"

# 5. Inside the hosted cluster: nodes, operators, MTU (M1).
GKC=$INSTALL_DIR/$G-kubeconfig
if (umask 077; oc extract "secret/$G-admin-kubeconfig" -n "$HC_NS" --keys=kubeconfig --to=- >"$GKC" 2>/dev/null) && [[ -s $GKC ]]; then
  ok "hosted admin kubeconfig saved: $GKC (mode 600)"
  ready=$(oc --kubeconfig "$GKC" get nodes -o json 2>/dev/null | jq '[.items[] | select(any(.status.conditions[]; .type=="Ready" and .status=="True"))] | length')
  [[ $ready == "$NP_REPLICAS" ]] && ok "hosted cluster: $ready/$NP_REPLICAS nodes Ready" || bad "hosted cluster: ${ready:-0}/$NP_REPLICAS nodes Ready"
  cobad=$(oc --kubeconfig "$GKC" get co -o json 2>/dev/null | jq -r '[.items[] | select(any(.status.conditions[]; (.type=="Available" and .status!="True") or (.type=="Degraded" and .status=="True"))) | .metadata.name] | join(" ")')
  nco=$(oc --kubeconfig "$GKC" get co -o json 2>/dev/null | jq '.items | length')
  [[ ${nco:-0} -gt 0 && -z $cobad ]] && ok "hosted cluster: all $nco ClusterOperators Available, none Degraded" || bad "hosted cluster ClusterOperators not healthy: ${cobad:-none listed (query failed)}"
  gmtu=$(oc --kubeconfig "$GKC" get network.config cluster -o jsonpath='{.status.clusterNetworkMTU}' 2>/dev/null)
  if [[ $gmtu =~ ^[0-9]+$ ]] && ((gmtu <= OVN_MTU - 100)); then ok "M1 hosted pod MTU $gmtu ≤ $((OVN_MTU - 100))"
  else bad "M1 hosted pod MTU '${gmtu:-unknown}' (want ≤ $((OVN_MTU - 100)) = hub OVN_MTU − 100)"; fi
else bad "cannot read secret/$G-admin-kubeconfig in $HC_NS"; fi

# 6. NodePool VMs: on the hypervisors and live-migratable (SAT-21 drains a hypervisor later).
vmi=$(oc get vmi -n "$HCP_NS" -o json 2>/dev/null | jq -r --arg w "$WORKER_NAMES" '[.items[] | select(.status.phase=="Running")]
  | "\(length) \([.[] | select(any(.status.conditions[]?; .type=="LiveMigratable" and .status=="True"))] | length) \([.[] | (.status.nodeName // "-") as $n | select($w | contains(" " + $n + " "))] | length)"')
[[ $vmi == "$NP_REPLICAS $NP_REPLICAS $NP_REPLICAS" ]] && ok "NodePool VMs: $NP_REPLICAS Running, all LiveMigratable, all on Nodes 4-6" \
  || bad "NodePool VMs '${vmi:-none}' (want '$NP_REPLICAS $NP_REPLICAS $NP_REPLICAS' = running, live-migratable, on workers)"
# DEC-20: migrations of these VMs use migration-network (bond1.<MIGRATION_VLAN_ID>), not the pod network. SAT-25 measures the load.
mnet=$(oc get hyperconverged kubevirt-hyperconverged -n openshift-cnv -o jsonpath='{.spec.liveMigrationConfig.network}' 2>/dev/null)
[[ $mnet == migration-network ]] && ok "live migration network: $mnet (DEC-20)" || bad "live migration network '${mnet:-pod network}' (want migration-network — VZ-01)"
finish VZ-06
