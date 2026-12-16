#!/usr/bin/env bash
# HPE iLO 6 virtual media helper (Redfish).  Type: ✋/🔧 — "boot" power-cycles servers.
# Usage:
#   bash redfish-vmedia.sh status [nodes...]
#   bash redfish-vmedia.sh boot <iso-file-in-ISO_HTTP_DIR> [nodes...]   # insert, boot once from CD, power on/restart
#   bash redfish-vmedia.sh eject [nodes...]
# nodes = node numbers 1..6 (default: all six)
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars BMC_NETRC ISO_HTTP_BASE
VM=${ILO_VMEDIA_PATH:-/redfish/v1/Managers/1/VirtualMedia/2}
cmd=${1:-status}; shift || true
iso=""; if [[ $cmd == boot ]]; then iso=${1:?missing ISO file name}; shift; fi
targets=${*:-$NODES}
if [[ $cmd == boot ]] && ! curl -sfI "$ISO_HTTP_BASE/$iso" >/dev/null; then
  echo "STOP: $ISO_HTTP_BASE/$iso is not reachable. Start serve-iso.sh in another tmux window first." >&2; exit 1; fi
for n in $targets; do
  b=$(nv "$n" BMC); [[ -n $b ]] || { bad "node$n: NODE${n}_BMC is empty"; continue; }
  case $cmd in
  status)
    printf '  node%s %s power=%s media=%s\n' "$n" "$b" \
      "$(redfish "$b" GET /redfish/v1/Systems/1 | jq -r .PowerState)" \
      "$(redfish "$b" GET "$VM" | jq -r '(.Inserted|tostring)+" "+(.Image//"-")')" ;;
  eject)
    if redfish "$b" POST "$VM/Actions/VirtualMedia.EjectMedia" '{}' >/dev/null; then ok "node$n media ejected"; else info "node$n nothing to eject (or eject failed)"; fi ;;
  boot)
    redfish "$b" POST "$VM/Actions/VirtualMedia.EjectMedia" '{}' >/dev/null 2>&1 || true
    if redfish "$b" POST "$VM/Actions/VirtualMedia.InsertMedia" "{\"Image\":\"$ISO_HTTP_BASE/$iso\"}" >/dev/null 2>&1 \
       || redfish "$b" POST "$VM/Actions/Oem/Hpe/HpeiLOVirtualMedia.InsertVirtualMedia" "{\"Image\":\"$ISO_HTTP_BASE/$iso\"}" >/dev/null; then
      ok "node$n media inserted ($iso)"
    else bad "node$n insert failed (check ILO_VMEDIA_PATH with: bash redfish-vmedia.sh status $n)"; continue; fi
    if redfish "$b" PATCH /redfish/v1/Systems/1 '{"Boot":{"BootSourceOverrideTarget":"Cd","BootSourceOverrideEnabled":"Once"}}' >/dev/null
    then ok "node$n next boot: CD (once)"; else bad "node$n boot override failed"; continue; fi
    if [[ $(redfish "$b" GET /redfish/v1/Systems/1 | jq -r .PowerState) == On ]]; then rt=ForceRestart; else rt=On; fi
    if redfish "$b" POST /redfish/v1/Systems/1/Actions/ComputerSystem.Reset "{\"ResetType\":\"$rt\"}" >/dev/null
    then ok "node$n $rt"; else bad "node$n reset failed"; fi ;;
  *) echo "usage: bash $0 status|boot <iso>|eject [nodes]" >&2; exit 2 ;;
  esac
done
((FAILS==0))
