#!/usr/bin/env bash
# G-03 — DNS forward + reverse records on EVERY DNS server.  Type: 🔍
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars CLUSTER_NAME BASE_DOMAIN NODE_DOMAIN API_VIP INGRESS_VIP DNS_SERVERS GUEST_API_FQDN METALLB_GUEST_API_IP
c="$CLUSTER_NAME.$BASE_DOMAIN"
fwd() { local s=$1 name=$2 want=$3 got; got=$(dig +short @"$s" "$name" A | tail -1)
  if [[ "$got" == "$want" ]]; then ok "@$s $name -> $got"; else bad "@$s $name -> '${got}' want $want"; fi; }
rev() { local s=$1 ip=$2 want=$3 got; got=$(dig +short @"$s" -x "$ip" | sed 's/\.$//' | head -1)
  if [[ "$got" == "$want" ]]; then ok "@$s PTR $ip -> $got"; else bad "@$s PTR $ip -> '${got}' want $want"; fi; }
for s in $DNS_SERVERS; do
  echo "DNS server $s"
  fwd "$s" "api.$c" "$API_VIP"
  fwd "$s" "api-int.$c" "$API_VIP"
  fwd "$s" "sop-probe-$RANDOM.apps.$c" "$INGRESS_VIP"      # wildcard *.apps
  fwd "$s" "$GUEST_API_FQDN" "$METALLB_GUEST_API_IP"      # hosted cluster API (M11)
  for n in $NODES; do fqdn="$(nv "$n" NAME).$NODE_DOMAIN"
    fwd "$s" "$fqdn" "$(nv "$n" IP)"; rev "$s" "$(nv "$n" IP)" "$fqdn"; done
done
finish G-03
