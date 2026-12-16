#!/usr/bin/env bash
# G-04 — NTP reachability from every node on the machine network (nodes still in the G-02 live ISO).  Type: 🔍
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
need_pass G-02-boot
d=$(evidence G-04); : >"$d/g04.txt"
for n in $NODES; do ip=$(nv "$n" IP)
  ssh "${SSH_OPTS[@]}" core@"$ip" "sudo systemctl stop chronyd" 2>/dev/null   # live ISO only; frees the socket for chronyd -Q
  for s in $NTP_SERVERS; do
    out=$(ssh "${SSH_OPTS[@]}" core@"$ip" "sudo chronyd -Q -t 20 'server $s iburst maxsamples 4'" 2>&1)
    echo "node$n $s: $out" >>"$d/g04.txt"
    if grep -q 'System clock wrong by' <<<"$out"; then ok "node$n -> $s ($(grep -o 'wrong by.*' <<<"$out"))"; else bad "node$n -> $s: $(tail -1 <<<"$out")"; fi
  done
done
finish G-04
