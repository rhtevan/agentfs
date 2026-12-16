#!/usr/bin/env bash
# G-02 part 3 — collect reports, run the bond0 jumbo/LACP mesh, compare every node with the params, SAT-02 OSD uniformity.  Type: 🔍
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
need_pass G-02-boot
d=$(evidence G-02)
echo "Collecting hardware reports"
for n in $NODES; do
  if ssh "${SSH_OPTS[@]}" core@"$(nv "$n" IP)" sudo bash -s <"$SOP_DIR/g02-hw-discovery.sh" >"$d/g02-node$n.txt"; then ok "node$n report -> g02-node$n.txt"; else bad "node$n report failed"; fi
done
echo "Jumbo mesh on bond0 ($((HOST_MTU-28))-byte payload, do-not-fragment)"
for n in $NODES; do for m in $NODES; do [[ $n == "$m" ]] && continue
  if ssh "${SSH_OPTS[@]}" core@"$(nv "$n" IP)" "ping -M do -s $((HOST_MTU-28)) -c 3 -W 1 $(nv "$m" IP) >/dev/null"; then echo "  PASS jumbo node$n->node$m"; else echo "  FAIL jumbo node$n->node$m"; fi
done; done | tee "$d/g02-jumbo.txt"
grep -q FAIL "$d/g02-jumbo.txt" && FAILS=$((FAILS+1))
echo "Comparing with $SITE_PARAMS"
for n in $NODES; do bash "$SOP_DIR/g02-check.sh" "$n" "$d/g02-node$n.txt"; done | tee "$d/g02-check.txt"
grep -q FAIL "$d/g02-check.txt" && FAILS=$((FAILS+1))
# SAT-02: every worker OSD disk (Disks 4+; the reserved Disk 3 is excluded, DEC-19) is the same model and size across Nodes 4-6.
combos=$(awk '$1=="INFO" && $2 ~ /^node[456]$/ && $3=="osd" {b=""; m=""; for(i=4;i<=NF;i++){if($i ~ /^bytes=/) b=$i; if($i ~ /^model=/) m=$i}; print b" "m}' "$d/g02-check.txt" | sort | uniq -c)
nosd=$(awk '{s+=$1} END {print s+0}' <<<"$combos"); ncombo=$(grep -c . <<<"$combos" || true)
if [[ $nosd == $((3 * OSD_PER_NODE)) && $ncombo == 1 ]]; then ok "SAT-02 worker OSD disks: $nosd disks, one model/size ($(xargs <<<"$combos"))"
else bad "SAT-02 worker OSD disks: $nosd found (want $((3 * OSD_PER_NODE))), $ncombo model/size combination(s): $(paste -sd';' <<<"$combos")"; fi
finish G-02
