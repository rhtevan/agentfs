#!/usr/bin/env bash
# G-02 comparator — READ-ONLY. Compares one node report with the params file.
# Usage: bash g02-check.sh <node 1..6> <report-file>
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
n=${1:?node number} rep=${2:?report file}
echo "node$n ($(nv "$n" NAME), $(nv "$n" ROLE))"
role=$(nv "$n" ROLE)
dev_of()  { awk -v l="${1##*/}" '$1=="BYPATH" && $2==l {print $3}' "$rep"; }
blk()     { awk -v d="$1" '$1=="BLK" && $2==d' "$rep"; }
sig()     { awk -v d="$1" '$1=="SIG" && $2==d {print $3}' "$rep"; }
nic_mac() { awk -v i="$1" '$1=="NIC" && $2==i {print tolower($3)}' "$rep"; }
nic_spd() { awk -v i="$1" '$1=="NIC" && $2==i {print $6}' "$rep"; }
for k in A B; do
  v="BOND0_NIC_$k"; want=$(nv "$n" "BOND0_MAC_$k" | tr 'A-F' 'a-f'); got=$(nic_mac "${!v}")
  if [[ -n "$got" && "$got" == "$want" ]]; then ok "${!v} mac $got"; else bad "${!v} mac '$got' want '$want'"; fi
  # bond1 (storage network) on ALL six nodes in Model 1 Rev 8.2: masters are RBD clients over the shim (DEC-17, G-05 N4).
  v="BOND1_NIC_$k"; m1=$(nic_mac "${!v}"); s1=$(nic_spd "${!v}")
  if [[ -n "$m1" ]]; then ok "${!v} present (mac $m1)"; else bad "${!v} missing (the SN-02 NNCP would fail; master bond1 cabling gate)"; fi
  if [[ $s1 =~ ^[0-9]+$ ]] && ((s1 > 0)); then
    ((s1 >= BOND1_LINK_GBPS * 1000)) && ok "${!v} link ${s1} Mb/s" || bad "${!v} link ${s1} Mb/s < BOND1_LINK_GBPS=${BOND1_LINK_GBPS}G (migration cap assumes it, DEC-20)"
  elif [[ -n "$m1" ]]; then info "${!v} link speed unreadable ('${s1:-}', interface down in the live ISO) — SN-01 requires link up"; fi
done
if grep -q '^BONDPARTNER 00:00:00:00:00:00' "$rep"; then bad "bond0 LACP partner not negotiated (switch LACP config, G-05)"; fi
if grep -q '^BOND .*hash=layer3+4' "$rep"; then ok "bond0 hash layer3+4"; else bad "bond0 hash policy is not layer3+4 (temporary bond not up?)"; fi
d=$(dev_of "$(nv "$n" ROOT_DEVICE_PATH)"); if [[ -n "$d" ]]; then ok "root LD -> $d"; else bad "root by-path $(nv "$n" ROOT_DEVICE_PATH) not found"; fi
# data_disks LABEL PATH... — each disk found, ROTA=0, clean; prints "INFO nodeN LABEL <dev> bytes=<b> model=<m>" per disk
data_disks() { local label=$1 p d size rota model; shift
  for p in "$@"; do d=$(dev_of "$p"); [[ -z "$d" ]] && { bad "$label disk ${p##*/} not found (see BYPATH lines in $rep)"; continue; }
    read -r _ _ size rota _ model <<<"$(blk "$d")"
    [[ "$rota" == 0 ]] && ok "$label $d ROTA=0" || bad "$label $d ROTA=$rota (the NonRotational filter would skip it)"
    [[ "$(sig "$d")" == clean ]] && ok "$label $d clean" || bad "$label $d not clean: $(sig "$d") (run §R)"
    info "node$n $label $d bytes=$size model=${model:-?}"
  done; }
if [[ $role == master ]]; then
  data_disks etcd "$ETCD_DEVICE_PATH"
  read -ra lv <<<"$MASTER_LVMS_PATHS"; ((${#lv[@]} >= 1)) || bad "MASTER_LVMS_PATHS is empty"
  data_disks lvms "${lv[@]}"
  for p in "${lv[@]}"; do [[ $p == "$ETCD_DEVICE_PATH" ]] && bad "MASTER_LVMS_PATHS contains the etcd disk $p"; done
else
  read -ra op <<<"$WORKER_OSD_PATHS"
  # DEC-19: worker Disk 3 is reserved (raw, never an OSD); it must exist and be clean, and must not be in the OSD list.
  data_disks reserved "$WORKER_RESERVED_DISK_PATH"
  for p in "${op[@]}"; do [[ $p == "$WORKER_RESERVED_DISK_PATH" ]] && bad "WORKER_OSD_PATHS contains the reserved Disk 3 $p (DEC-19)"; done
  ((${#op[@]} == OSD_PER_NODE)) && ok "WORKER_OSD_PATHS has $OSD_PER_NODE entries" || bad "WORKER_OSD_PATHS has ${#op[@]} entries, OSD_PER_NODE=$OSD_PER_NODE"
  data_disks osd "${op[@]}"
  min=$((OSD_SIZE_MIN_TIB * 1024**4)); max=$((OSD_SIZE_MAX_TIB * 1024**4)); sizes=""
  for p in "${op[@]}"; do d=$(dev_of "$p"); [[ -z $d ]] && continue; read -r _ _ size _ _ model <<<"$(blk "$d")"
    if (( size >= min && size <= max )); then ok "osd $d $size B in window"; else bad "osd $d $size B outside ${OSD_SIZE_MIN_TIB}-${OSD_SIZE_MAX_TIB}Ti (G-02 sanity window)"; fi
    sizes+="$size:${model// /_} "; done
  u=$(tr ' ' '\n' <<<"$sizes" | grep . | sort -u | wc -l)
  ((u <= 1)) && ok "osd disks are one model and size on this node (${sizes%% *})" || bad "osd disks differ on this node: $sizes (SAT-02: all OSD disks, Disks 4+, must be one model and size)"
  if grep -q '^SVM yes' "$rep"; then ok "AMD-V"; else bad "AMD-V (svm) missing — enable in BIOS"; fi
  g=$(awk '$1=="IOMMU_GROUPS"{print $2}' "$rep"); if (( ${g:-0} > 0 )); then ok "IOMMU groups $g"; else bad "IOMMU off — enable in BIOS"; fi
fi
c=$(awk '$1=="CPU"{split($2,a,"="); split($3,b,"="); print a[2]*b[2]}' "$rep")
if [[ -z "${CORES_PER_NODE:-}" || "$c" == "$CORES_PER_NODE" ]]; then ok "cores $c"; else bad "cores $c != CORES_PER_NODE=$CORES_PER_NODE"; fi
((FAILS==0))
