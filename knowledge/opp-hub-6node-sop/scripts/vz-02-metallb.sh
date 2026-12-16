#!/usr/bin/env bash
# VZ-02 — MetalLB L2 for the hosted kube-apiserver (strategy §9.1; M11 address checks).
# Model 1: MetalLB is a worker workload (strategy §4 table, §9.1) — controller AND speakers on Nodes 4-6.
# The CR sets only nodeSelector (speakers); the controller lands on the workers through the cluster default
# node selector (D1-02), so no controller placement or master toleration is rendered.
# Type: 🔧 (cluster).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
require_vars GUEST_NAME METALLB_GUEST_API_IP MACHINE_CIDR API_VIP INGRESS_VIP
ev=$(evidence VZ-02); man=$OPP_HOME/manifests/VZ-02; mkdir -p "$man"
POOL=hcp-${GUEST_NAME}-api; HCP_NS=clusters-$GUEST_NAME

# 1. Address plan: a host address in MACHINE_CIDR that is not a VIP or a node IP.
nodeips=$(for n in $NODES; do printf '%s ' "$(nv "$n" IP)"; done)
if out=$(python3 - "$METALLB_GUEST_API_IP" "$MACHINE_CIDR" "$API_VIP" "$INGRESS_VIP" $nodeips 2>&1 <<'PY'
import ipaddress, sys
ip, net = ipaddress.ip_address(sys.argv[1]), ipaddress.ip_network(sys.argv[2], strict=False); err = []
if ip not in net or ip in (net.network_address, net.broadcast_address): err.append(f"{ip} is not a host address in MACHINE_CIDR {net}")
if sys.argv[1] in sys.argv[3:5]: err.append(f"{ip} equals API_VIP or INGRESS_VIP")
if sys.argv[1] in sys.argv[5:]: err.append(f"{ip} equals a NODEn_IP")
print("; ".join(err) if err else "ok"); sys.exit(1 if err else 0)
PY
); then ok "address plan: $METALLB_GUEST_API_IP in $MACHINE_CIDR, not a VIP or node IP"
else bad "address plan: $out"; finish VZ-02; fi

# 2. Render.
{ cat <<'EOF'
apiVersion: metallb.io/v1beta1
kind: MetalLB
metadata:
  name: metallb
  namespace: metallb-system
spec:
  nodeSelector:
    node-role.kubernetes.io/hypervisor: ""
EOF
} >"$man/metallb.yaml"
cat >"$man/l2-pool.yaml" <<EOF
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: $POOL
  namespace: metallb-system
spec:
  addresses:
  - $METALLB_GUEST_API_IP/32
  autoAssign: true
  serviceAllocation:
    namespaces:
    - $HCP_NS
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: hcp-${GUEST_NAME}-l2
  namespace: metallb-system
spec:
  ipAddressPools:
  - $POOL
  interfaces:
  - br-ex
  nodeSelectors:
  - matchLabels:
      node-role.kubernetes.io/hypervisor: ""
EOF
info "rendered $man/metallb.yaml and $man/l2-pool.yaml"
dry_check VZ-02
need_pass VZ-01

# 3. The address must be free unless a LoadBalancer Service already holds it (re-run after VZ-05).
holder=$(oc get svc -A -o json 2>/dev/null | jq -r --arg ip "$METALLB_GUEST_API_IP" '.items[] | select(any(.status.loadBalancer.ingress[]?; .ip==$ip)) | "\(.metadata.namespace)/\(.metadata.name)"' | head -1)
if [[ -n $holder ]]; then info "$METALLB_GUEST_API_IP already assigned to Service $holder (re-run) — skipping the free-address check"
elif ping -c 2 -W 1 "$METALLB_GUEST_API_IP" >/dev/null 2>&1; then bad "$METALLB_GUEST_API_IP answers ping but no Service holds it — address in use on the machine network"; finish VZ-02
else ok "$METALLB_GUEST_API_IP is free (no ping answer)"; fi

# 4. MetalLB CR → controller and speakers on the 3 workers (Nodes 4-6).
if oc apply -f "$man/metallb.yaml" >"$ev/apply.txt" 2>&1; then ok "MetalLB CR applied"
else bad "apply MetalLB (see $ev/apply.txt)"; finish VZ-02; fi
spk_ok() { [[ $(oc get ds speaker -n metallb-system -o json 2>/dev/null | jq -r '"\(.status.desiredNumberScheduled) \(.status.numberReady)"') == "3 3" ]]; }
ctl_ok() { [[ $(oc get deploy controller -n metallb-system -o jsonpath='{.status.readyReplicas}' 2>/dev/null) -ge 1 ]]; }
if wait_until 600 15 spk_ok; then ok "speaker DaemonSet 3/3"; else bad "speaker DaemonSet not 3/3 after 10 min — oc get ds speaker -n metallb-system"; fi
if wait_until 600 15 ctl_ok; then ok "controller ready"; else bad "MetalLB controller not ready after 10 min"; fi
off=$(off_workers metallb-system component=controller | paste -sd' ')
[[ -z $off ]] && ok "controller on Nodes 4-6" || bad "controller off the workers: $off (metallb-system must keep the default worker selector — D1-02)"
off=$(off_workers metallb-system component=speaker | paste -sd' ')
[[ -z $off ]] && ok "speakers on Nodes 4-6 only" || bad "speakers off the hypervisors: $off"

# 5. Pool + L2Advertisement.
if oc apply -f "$man/l2-pool.yaml" >>"$ev/apply.txt" 2>&1; then ok "IPAddressPool $POOL + L2Advertisement applied"
else bad "apply pool/L2Advertisement (see $ev/apply.txt)"; finish VZ-02; fi
got=$(oc get ipaddresspool "$POOL" -n metallb-system -o json 2>/dev/null | jq -r '"\(.spec.addresses | join(",")) \(.spec.serviceAllocation.namespaces // [] | join(","))"')
[[ $got == "$METALLB_GUEST_API_IP/32 $HCP_NS" ]] && ok "pool $POOL: $METALLB_GUEST_API_IP/32, only for namespace $HCP_NS" || bad "pool $POOL '$got' (want '$METALLB_GUEST_API_IP/32 $HCP_NS')"
got=$(oc get l2advertisement "hcp-${GUEST_NAME}-l2" -n metallb-system -o json 2>/dev/null | jq -r '"\(.spec.ipAddressPools | join(",")) \(.spec.interfaces | join(","))"')
[[ $got == "$POOL br-ex" ]] && ok "L2Advertisement hcp-${GUEST_NAME}-l2: pool $POOL on br-ex" || bad "L2Advertisement '$got' (want '$POOL br-ex')"
info "the address is announced once the hosted kube-apiserver Service exists (VZ-05); SAT-17 in VZ-06 proves it"
finish VZ-02
