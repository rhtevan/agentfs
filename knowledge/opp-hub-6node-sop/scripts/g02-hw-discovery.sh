#!/usr/bin/env bash
# G-02 on-node collector — READ-ONLY. Runs ON a node booted from the live ISO (g02-collect.sh sends it over SSH).
# Prints one tagged fact per line.
set -uo pipefail
echo "KERNEL $(uname -r)"
lsc() { lscpu | awk -F: -v k="$1" '$1==k {gsub(/^ +| +$/,"",$2); print $2}'; }
echo "CPU sockets=$(lsc 'Socket(s)') cores_per_socket=$(lsc 'Core(s) per socket') threads_per_core=$(lsc 'Thread(s) per core')"
echo "CPUMODEL $(lsc 'Model name')"
if grep -qw svm /proc/cpuinfo; then echo "SVM yes"; else echo "SVM no"; fi
echo "IOMMU_GROUPS $(find /sys/kernel/iommu_groups -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)"
echo "MEM_GB $(awk '/MemTotal/{printf "%d", $2/1024/1024}' /proc/meminfo)"
for p in /sys/bus/pci/devices/*; do c=$(cat "$p/class")
  case $c in 0x0104*|0x0107*|0x0108*) echo "CTRL ${p##*/} class=$c driver=$(basename "$(readlink -f "$p/driver" 2>/dev/null)")";; esac; done
lsblk -d -b -n -P -e 7,11 -o NAME,SIZE,ROTA,TRAN,MODEL | while read -r line; do
  eval "$line"; echo "BLK $NAME $SIZE $ROTA ${TRAN:--} ${MODEL:--}"; done
for l in /dev/disk/by-path/* /dev/disk/by-id/*; do [[ $l == *-part* ]] && continue
  t=BYPATH; [[ $l == */by-id/* ]] && t=BYID; echo "$t ${l##*/} $(basename "$(readlink -f "$l")")"; done
for d in $(lsblk -dn -e 7,11 -o NAME); do
  parts=$(lsblk -n -o TYPE "/dev/$d" | grep -c part)
  fs=$(blkid -p -o value -s TYPE "/dev/$d" 2>/dev/null); pt=$(blkid -p -o value -s PTTYPE "/dev/$d" 2>/dev/null)
  if [[ -z "$fs$pt" && $parts -eq 0 ]]; then echo "SIG $d clean"; else echo "SIG $d fs=${fs:-none},pt=${pt:-none},parts=$parts"; fi; done
for i in /sys/class/net/*; do [[ -e $i/device ]] || continue
  echo "NIC ${i##*/} $(cat "$i/address") $(basename "$(readlink -f "$i/device/driver")") $(basename "$(readlink -f "$i/device")") $(cat "$i/speed" 2>/dev/null || echo -)"; done
if [[ -r /proc/net/bonding/bond0 ]]; then
  echo "BOND $(awk -F': ' '/Transmit Hash Policy/{print "hash="$2} /LACP rate/{print "lacp="$2}' /proc/net/bonding/bond0 | paste -sd' ')"
  awk -F': ' '/Partner Mac Address/{print "BONDPARTNER "$2}' /proc/net/bonding/bond0 | sort -u
fi
