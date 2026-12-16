#!/usr/bin/env bash
# D0-03 — generate inputs/agent-config.yaml: 6 hosts, static bond0 (802.3ad, MTU HOST_MTU, layer3+4 = M17).
# Type: 🔧 (bastion).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
dry_check D0-03
need_pass D0-02
require_vars CLUSTER_NAME RENDEZVOUS_IP GATEWAY MACHINE_PREFIX HOST_MTU BOND0_NIC_A BOND0_NIC_B DNS_SERVERS NTP_SERVERS
for n in $NODES; do require_vars "NODE${n}_NAME" "NODE${n}_ROLE" "NODE${n}_IP" "NODE${n}_BOND0_MAC_A" "NODE${n}_BOND0_MAC_B" "NODE${n}_ROOT_DEVICE_PATH"; done
is_master=0; for n in $MASTERS; do [[ "$(nv "$n" IP)" == "$RENDEZVOUS_IP" ]] && is_master=1; done
if ((is_master)); then ok "RENDEZVOUS_IP is a master"; else bad "RENDEZVOUS_IP $RENDEZVOUS_IP is not a master IP"; finish D0-03; fi
eth() { cat <<YAML
    - name: $1
      type: ethernet
      state: up
      mtu: ${HOST_MTU}
      ipv4: {enabled: false}
      ipv6: {enabled: false}
YAML
}
{
cat <<YAML
apiVersion: v1beta1
kind: AgentConfig
metadata:
  name: ${CLUSTER_NAME}
rendezvousIP: ${RENDEZVOUS_IP}
additionalNTPSources:
$(for s in $NTP_SERVERS; do echo "- $s"; done)
hosts:
YAML
for n in $NODES; do
cat <<YAML
- hostname: $(nv "$n" NAME)
  role: $(nv "$n" ROLE)
  rootDeviceHints:
    deviceName: $(nv "$n" ROOT_DEVICE_PATH)
  interfaces:
  - name: ${BOND0_NIC_A}
    macAddress: $(nv "$n" BOND0_MAC_A)
  - name: ${BOND0_NIC_B}
    macAddress: $(nv "$n" BOND0_MAC_B)
  networkConfig:
    interfaces:
$(eth "$BOND0_NIC_A")
$(eth "$BOND0_NIC_B")
    - name: bond0
      type: bond
      state: up
      mtu: ${HOST_MTU}
      ipv4:
        enabled: true
        dhcp: false
        address:
        - ip: $(nv "$n" IP)
          prefix-length: ${MACHINE_PREFIX}
      ipv6: {enabled: false}
      link-aggregation:
        mode: 802.3ad
        options:
          miimon: "100"
          lacp_rate: fast
          xmit_hash_policy: layer3+4
        port:
        - ${BOND0_NIC_A}
        - ${BOND0_NIC_B}
    dns-resolver:
      config:
        server:
$(for s in $DNS_SERVERS; do echo "        - $s"; done)
    routes:
      config:
      - destination: 0.0.0.0/0
        next-hop-address: ${GATEWAY}
        next-hop-interface: bond0
        table-id: 254
YAML
done
} >"$INPUT_DIR/agent-config.yaml"
ok "wrote $INPUT_DIR/agent-config.yaml (6 hosts)"
finish D0-03
