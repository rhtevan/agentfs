#!/usr/bin/env bash
# G-02 wipe — clear leftover data disks before a REPEATED install on the same hardware (SOP Part R, R16).
# Why: the Agent-based Installer rewrites only the root disk (and zeroes 512 B of other *bootable* disks); old
# Ceph BlueStore / LUKS / LVM signatures on data disks survive, and LSO, Rook and LVMS do not wipe disks.
# Type: ⛔ (destroys the data disks). Runs only on nodes booted into the G-02 live ISO (/run/ostree-live) and
# refuses while an API answers on API_VIP. Approval: type the cluster name, or SOP_APPROVE="G-02-wipe:<cluster-name>".
# Disks: masters ETCD_DEVICE_PATH + MASTER_LVMS_PATHS; workers WORKER_RESERVED_DISK_PATH + WORKER_OSD_PATHS.
# The root disk is never touched (the installer rewrites it at D0-07). Only disks that are not clean are wiped.
# Per disk (Rook docs, Storage-Configuration/ceph-teardown.md "Zapping Devices"): deactivate LVM on it, wipefs -a,
# sgdisk --zap-all, zero 200 KiB at 0 / 1 / 10 / 100 / 1000 GiB, blkdiscard, partprobe; then re-check.
# --dry-run is a read-only scan: CONVERGED if every data disk is clean, else PENDING. Afterwards re-run g02-collect.sh.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
need_pass G-02-boot
require_vars API_VIP ETCD_DEVICE_PATH MASTER_LVMS_PATHS WORKER_OSD_PATHS WORKER_RESERVED_DISK_PATH
for n in $NODES; do require_vars "NODE${n}_IP" "NODE${n}_ROLE" "NODE${n}_ROOT_DEVICE_PATH"; done
ev=$(evidence G-02)
if curl -sk --max-time 5 "https://$API_VIP:6443/readyz" >/dev/null 2>&1; then
  echo "STOP: an API answers on $API_VIP:6443. Boot the nodes into the G-02 live ISO first (g02-boot.sh --force)." >&2; exit 1; fi
paths_for() { if [[ $(nv "$1" ROLE) == master ]]; then echo "$ETCD_DEVICE_PATH $MASTER_LVMS_PATHS"; else echo "$WORKER_RESERVED_DISK_PATH $WORKER_OSD_PATHS"; fi; }
for n in $NODES; do for p in $(paths_for "$n"); do
  [[ $p == /dev/disk/by-path/* && $p != *REPLACE* ]] || { echo "STOP: node$n path '$p' is not a real /dev/disk/by-path/ entry (G-02 D)" >&2; exit 1; }
done; done

# remote <node> check|wipe — prints "DISK <by-path> <dev> clean|<signatures>"; exit 3 = not the live ISO.
remote() { local n=$1
  # shellcheck disable=SC2046  # the by-path list is split on purpose (no spaces in by-path names)
  ssh "${SSH_OPTS[@]}" core@"$(nv "$n" IP)" sudo bash -s -- "$2" "$(nv "$n" ROOT_DEVICE_PATH)" $(paths_for "$n") <<'EOF'
mode=$1; root=$(readlink -f "$2"); shift 2; rc=0
[[ -e /run/ostree-live ]] || { echo "NOT-LIVE: this node is not running the live ISO"; exit 3; }
sig() { local d=$1 fs pt parts w
  fs=$(lsblk -dno FSTYPE "$d" | tr -d ' '); pt=$(lsblk -dno PTTYPE "$d" | tr -d ' ')
  parts=$(lsblk -nro TYPE "$d" | grep -c '^part$'); w=$(wipefs -n "$d" 2>/dev/null | tail -n +2 | grep -c .)
  if [[ -z $fs$pt && $parts -eq 0 && $w -eq 0 ]]; then echo clean; else echo "fs=${fs:-none},pt=${pt:-none},parts=$parts,sigs=$w"; fi; }
for p in "$@"; do
  d=$(readlink -f "$p"); [[ -b $d ]] || { echo "MISSING $p"; rc=1; continue; }
  [[ $d == "$root" ]] && { echo "REFUSED $p is the root disk $root"; rc=1; continue; }
  if [[ $mode == wipe && $(sig "$d") != clean ]]; then
    for vg in $(pvs --noheadings -o vg_name "$d"* 2>/dev/null | sort -u); do vgchange -an "$vg" >/dev/null 2>&1; done
    wipefs -af "$d" >/dev/null 2>&1
    sgdisk --zap-all "$d" >/dev/null 2>&1
    size=$(blockdev --getsize64 "$d")
    for g in 0 1 10 100 1000; do
      (( g * 1024**3 < size )) && dd if=/dev/zero of="$d" bs=1K count=200 oflag=direct,dsync seek=$((g * 1024**2)) status=none
    done
    blkdiscard "$d" >/dev/null 2>&1; partprobe "$d" >/dev/null 2>&1
  fi
  echo "DISK $p $d $(sig "$d")"
done
exit $rc
EOF
}

# 1. Read-only scan of every node.
dirty=""; for n in $NODES; do
  remote "$n" check >"$ev/wipe-scan-node$n.txt" 2>&1; rc=$?
  ((rc == 3)) && { echo "STOP: node$n is not running the G-02 live ISO. Nothing was wiped." >&2; exit 1; }
  grep -E '^(MISSING|REFUSED)' "$ev/wipe-scan-node$n.txt" | sed "s/^/STOP: node$n /" >&2
  grep -qE '^(MISSING|REFUSED)' "$ev/wipe-scan-node$n.txt" && exit 1
  ((rc == 0)) || { echo "STOP: scan of node$n failed (see $ev/wipe-scan-node$n.txt)" >&2; exit 1; }
  while read -r _ p d s; do [[ $s == clean ]] && info "node$n ${p##*/} ($d) clean" || { info "node$n ${p##*/} ($d) NOT clean: $s"; dirty+="$n "; }
  done < <(grep '^DISK ' "$ev/wipe-scan-node$n.txt")
done
dirty=$(tr ' ' '\n' <<<"$dirty" | grep . | sort -u | paste -sd' ')
if ((DRY_RUN)); then [[ -z $dirty ]] && dry_exit CONVERGED || dry_exit PENDING; fi
[[ -n $dirty ]] || { ok "all data disks are clean; nothing to wipe"; finish G-02-wipe; }

# 2. Wipe (only the nodes with leftovers; only their data disks that are not clean).
approve G-02-wipe "wipe the leftover data disks (not the root disk) on node(s) $dirty of $CLUSTER_NAME"
for n in $dirty; do
  remote "$n" wipe >"$ev/wipe-node$n.txt" 2>&1; rc=$?
  left=$(grep '^DISK ' "$ev/wipe-node$n.txt" | grep -vc ' clean$')
  ((rc == 0 && left == 0)) && ok "node$n: data disks clean after the wipe" || bad "node$n: rc=$rc, $left disk(s) still not clean (see $ev/wipe-node$n.txt; Part R manual steps)"
done
info "next: re-run bash ~/opp-hub/sop/g02-collect.sh (G-02 D)"
finish G-02-wipe
