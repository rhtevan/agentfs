#!/usr/bin/env bash
# G-02 part 2 — boot all 6 nodes into the discovery live ISO and wait for SSH.
# Type: ✋/🔧 — power-cycles the servers. Disks are NOT touched.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
need_pass G-02-iso
if curl -sk --max-time 5 "https://$API_VIP:6443/readyz" >/dev/null 2>&1 && [[ " $* " != *" --force "* ]]; then
  echo "STOP: an API answers on $API_VIP:6443, so a cluster is running on these nodes. Run §R first, or add --force if you are sure." >&2; exit 1; fi
bash "$SOP_DIR/redfish-vmedia.sh" boot g02-live.iso || exit 1
info "waiting for SSH on all nodes (up to 20 min each)"
for n in $NODES; do ip=$(nv "$n" IP); t=0
  until ssh "${SSH_OPTS[@]}" core@"$ip" true 2>/dev/null; do
    t=$((t+15)); if ((t>1200)); then break; fi; sleep 15; done
  if ((t>1200)); then bad "node$n $ip: no SSH after 20 min (check the iLO console; fallback commands: $(evidence G-02)/console-fallback.txt)"
  else ok "node$n $ip SSH up"; fi
done
finish G-02-boot
