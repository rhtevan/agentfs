#!/usr/bin/env bash
# SAT-14 — hub etcd disk latency stress (strategy Rev 8.2 §12 SAT-14): `etcd-perf` (fio) on each master, one at a
# time, against a TEST DIRECTORY on the master Disk 3 filesystem (/var/lib/etcd/sat14-etcd-perf). Pass: p99
# fdatasync < 10 ms on all 3 masters.
# ⚠ Never mount the live /var/lib/etcd with :Z — it relabels etcd's data. This script mounts only the test
#   directory and disables SELinux labelling for the test container instead (--security-opt label=disable).
# Image: ETCD_PERF_IMAGE (pin it by digest for the run). The test adds short fsync load on a live etcd disk.
# Type: 🔧 (creates and removes the test directory; no cluster object changes). --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
ev=$(evidence SAT-14)
need_pass VZ-06
require_vars ETCD_PERF_IMAGE
dry_check SAT-14
for n in $MASTERS; do node=$(nv "$n" NAME)
  # The test path is a literal on purpose: the cleanup never builds an rm path from a variable.
  oc debug "node/$node" --quiet -- chroot /host bash -c "
    mountpoint -q /var/lib/etcd || { echo 'STOP: /var/lib/etcd is not a mount (Disk 3, D0-04)'; exit 3; }
    trap 'rm -rf /var/lib/etcd/sat14-etcd-perf' EXIT
    mkdir -p /var/lib/etcd/sat14-etcd-perf
    podman run --rm --authfile /var/lib/kubelet/config.json --security-opt label=disable \
      --volume /var/lib/etcd/sat14-etcd-perf:/var/lib/etcd $ETCD_PERF_IMAGE" </dev/null >"$ev/$node.txt" 2>&1
  rc=$?
  ns=$(grep -oP '99th percentile of fsync is \K[0-9]+' "$ev/$node.txt" | tail -1)
  if [[ -n $ns ]] && ((ns < 10000000)); then ok "$node: p99 fdatasync $(awk -v n="$ns" 'BEGIN{printf "%.2f", n/1e6}') ms"
  elif [[ -n $ns ]]; then bad "$node: p99 fdatasync $(awk -v n="$ns" 'BEGIN{printf "%.2f", n/1e6}') ms (want < 10 ms)"
  else bad "$node: no etcd-perf result (rc=$rc; see $ev/$node.txt)"; fi
done
finish SAT-14
