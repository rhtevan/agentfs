#!/usr/bin/env bash
# SN-02 — per-node NodeNetworkConfigurationPolicy: bond1 → bond1.<ODF_VLAN> → odf-pub-shim on ALL six nodes, plus
# bond1.<MIGRATION_VLAN_ID> (live migration, DEC-20) on the workers (strategy §6.1A; M4).
# Rev 8.2: the masters mount RBD volumes (DEC-17), so they need the shim; they run no Ceph pods.
# Type: 🔧 (cluster; host networking on bond1 only — bond0 / br-ex are not touched).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars BOND1_NIC_A BOND1_NIC_B HOST_MTU ODF_VLAN ODF_PUBLIC_CIDR ODF_SHIM_CIDR MIGRATION_VLAN_ID
for n in $NODES; do require_vars "NODE${n}_NAME" "NODE${n}_SHIM_IP"; done
ev=$(evidence SN-02); man=$OPP_HOME/manifests/SN-02; mkdir -p "$man"
VIF="bond1.${ODF_VLAN}"; MVIF="bond1.${MIGRATION_VLAN_ID}"

# 1. Address plan checks (before anything is rendered): unique shim IPs inside ODF_SHIM_CIDR, no overlap with the pod range.
shims=$(for n in $NODES; do printf '%s ' "$(nv "$n" SHIM_IP)"; done)
if out=$(python3 - "$ODF_PUBLIC_CIDR" "$ODF_SHIM_CIDR" "$ODF_VLAN" "$MIGRATION_VLAN_ID" $shims 2>&1 <<'PY'
import ipaddress, sys
pub, shim = ipaddress.ip_network(sys.argv[1], strict=True), ipaddress.ip_network(sys.argv[2], strict=True)
vlan, mvlan, ips = int(sys.argv[3]), int(sys.argv[4]), [ipaddress.ip_address(x) for x in sys.argv[5:]]
err = []
if pub.overlaps(shim): err.append(f"ODF_PUBLIC_CIDR {pub} overlaps ODF_SHIM_CIDR {shim}")
if not 1 <= vlan <= 4094: err.append(f"ODF_VLAN {vlan} out of range")
if not 1 <= mvlan <= 4094: err.append(f"MIGRATION_VLAN_ID {mvlan} out of range")
if mvlan == vlan: err.append(f"MIGRATION_VLAN_ID {mvlan} equals ODF_VLAN")
if len(set(ips)) != len(ips): err.append("NODEn_SHIM_IP values are not unique")
for ip in ips:
    if ip not in shim or ip in (shim.network_address, shim.broadcast_address): err.append(f"shim IP {ip} not a host address in {shim}")
print("; ".join(err) if err else f"prefix={shim.prefixlen}")
sys.exit(1 if err else 0)
PY
); then PREFIX=${out#prefix=}; ok "address plan: 6 unique shim IPs (masters + workers) in $ODF_SHIM_CIDR (/$PREFIX), no overlap with $ODF_PUBLIC_CIDR"
else bad "address plan: $out"; finish SN-02; fi

# 2. Render one NNCP per node (strategy §6.1A name bond1-net-<node>). Workers also get the migration VLAN (no IP;
#    the migration-network NAD in VZ-01 attaches to it).
for n in $NODES; do
  node=$(nv "$n" NAME); shim=$(nv "$n" SHIM_IP)
  mig=""
  if [[ " $WORKERS " == *" $n "* ]]; then mig="    - name: $MVIF
      type: vlan
      state: up
      mtu: $HOST_MTU
      vlan:
        base-iface: bond1
        id: $MIGRATION_VLAN_ID
      ipv4:
        enabled: false
      ipv6:
        enabled: false
"; fi
  cat >"$man/nncp-$node.yaml" <<EOF
apiVersion: nmstate.io/v1
kind: NodeNetworkConfigurationPolicy
metadata:
  name: bond1-net-$node
spec:
  nodeSelector:
    kubernetes.io/hostname: $node
  desiredState:
    interfaces:
    - name: bond1
      type: bond
      state: up
      mtu: $HOST_MTU
      link-aggregation:
        mode: 802.3ad
        options:
          miimon: "100"
          xmit_hash_policy: layer3+4
          lacp_rate: fast
        port:
        - $BOND1_NIC_A
        - $BOND1_NIC_B
      ipv4:
        enabled: false
      ipv6:
        enabled: false
    - name: $VIF
      type: vlan
      state: up
      mtu: $HOST_MTU
      vlan:
        base-iface: bond1
        id: $ODF_VLAN
      ipv4:
        enabled: false
      ipv6:
        enabled: false
${mig}    - name: odf-pub-shim
      description: Host macvlan shim interface for ODF storage traffic
      type: mac-vlan
      state: up
      mtu: $HOST_MTU
      mac-vlan:
        base-iface: $VIF
        mode: bridge
        promiscuous: true
      ipv4:
        enabled: true
        dhcp: false
        address:
        - ip: $shim
          prefix-length: $PREFIX
      ipv6:
        enabled: false
    routes:
      config:
      - destination: $ODF_PUBLIC_CIDR
        next-hop-interface: odf-pub-shim
EOF
done
info "rendered $(wc -w <<<"$NODES") NNCPs (all nodes; $MVIF on the workers) in $man"

# 3. Offline schema check of each desiredState with nmstatectl (installed by G-00).
for f in "$man"/nncp-*.yaml; do
  python3 -c 'import sys,yaml; yaml.safe_dump(yaml.safe_load(open(sys.argv[1]))["spec"]["desiredState"], open(sys.argv[2],"w"))' "$f" "$ev/$(basename "$f" .yaml).state.yaml" \
    || { bad "YAML parse failed: $f"; continue; }
  if nmstatectl gc "$ev/$(basename "$f" .yaml).state.yaml" >/dev/null 2>"$ev/$(basename "$f" .yaml).gc.err"; then ok "nmstatectl gc accepts $(basename "$f")"
  else bad "nmstatectl gc rejects $(basename "$f") (see $ev/$(basename "$f" .yaml).gc.err)"; fi
done
((FAILS==0)) || finish SN-02
dry_check SN-02
need_pass SN-01

# 4. Apply and wait per node (NMState rolls back a node automatically if it loses the API). Masters one at a time
#    first would be safer on a live cluster; here bond0/br-ex are untouched, so all six are applied together.
for n in $NODES; do
  node=$(nv "$n" NAME)
  oc apply -f "$man/nncp-$node.yaml" >>"$ev/apply.txt" 2>&1 || bad "$node: apply NNCP (see $ev/apply.txt)"
done
for n in $NODES; do
  node=$(nv "$n" NAME); p=bond1-net-$node
  if oc wait "nncp/$p" --for=condition=Available --timeout=10m >/dev/null 2>&1; then ok "$p Available"
  else bad "$p not Available — oc get nnce $node.$p -o yaml"; fi
done

# 5. Verify the live state of every node.
for n in $NODES; do
  node=$(nv "$n" NAME); shim=$(nv "$n" SHIM_IP)
  oc get nns "$node" -o json >"$ev/nns-$node.json" 2>/dev/null || { bad "$node: no NodeNetworkState"; continue; }
  got=$(jq -r --arg v "$VIF" --arg m "$MVIF" '
    [.status.currentState.interfaces[] | select(.name=="bond1" or .name==$v or .name==$m or .name=="odf-pub-shim")
     | "\(.name):\(.state):\(.mtu)"] | sort | join(" ")' "$ev/nns-$node.json")
  want="bond1:up:$HOST_MTU $VIF:up:$HOST_MTU odf-pub-shim:up:$HOST_MTU"
  if [[ " $WORKERS " == *" $n "* ]]; then want+=" $MVIF:up:$HOST_MTU"; fi
  [[ $got == "$(tr ' ' '\n' <<<"$want" | sort | paste -sd' ')" ]] && ok "$node: $got" || bad "$node: interfaces '$got' (want $want)"
  ports=$(jq -r '.status.currentState.interfaces[] | select(.name=="bond1") | (."link-aggregation".port // []) | sort | join(",")' "$ev/nns-$node.json")
  [[ $ports == "$(printf '%s\n' "$BOND1_NIC_A" "$BOND1_NIC_B" | sort | paste -sd,)" ]] && ok "$node: bond1 ports $ports" || bad "$node: bond1 ports '$ports'"
  jq -e --arg ip "$shim" '.status.currentState.interfaces[] | select(.name=="odf-pub-shim") | .ipv4.address[]? | select(.ip==$ip)' "$ev/nns-$node.json" >/dev/null \
    && ok "$node: odf-pub-shim has $shim" || bad "$node: odf-pub-shim missing $shim"
  jq -e --arg d "$ODF_PUBLIC_CIDR" '.status.currentState.routes.running[]? | select(.destination==$d and ."next-hop-interface"=="odf-pub-shim")' "$ev/nns-$node.json" >/dev/null \
    && ok "$node: route $ODF_PUBLIC_CIDR via odf-pub-shim" || bad "$node: route $ODF_PUBLIC_CIDR via odf-pub-shim missing"
done
finish SN-02
