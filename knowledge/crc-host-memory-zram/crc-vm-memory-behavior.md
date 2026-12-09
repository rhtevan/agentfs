---
type: Reference
title: CRC VM Memory Behavior on the Host
description: How a CRC (OpenShift Local) libvirt VM consumes host memory — no balloon, shmem-backed guest RAM, step-wise growth to the full allocation, swap invisible in per-process VmSwap.
tags: [crc, openshift-local, libvirt, qemu, memory, swap, shmem]
timestamp: 2026-12-09T12:45:00-05:00
---

# CRC VM Memory Behavior on the Host

## Key facts

| Fact | Evidence | Consequence |
|------|----------|-------------|
| **No memory balloon** | `virsh -c qemu:///system dumpxml crc` → `<memballoon model='none'/>` | Every page the guest touches stays allocated on the host until swapped. The VM grows toward its **full** `memory` allocation and never returns pages. |
| **Guest RAM is shared memory** | `Shmem` in `/proc/meminfo` ≈ VM size (42 GiB with a 48 GiB VM) | Swapped guest pages are **not attributed** to qemu in per-process `VmSwap`. |
| **Swappable** | no `<hugepages/>` or `<locked/>` in `<memoryBacking>` | Cold guest pages can move to zram. Zeroed guest pages are nearly free in zram. |
| **Guest page cache is host anonymous memory** | — | Guest file cache counts as swap-backed memory on the host. |
| **Growth is step-wise** | swap flat for minutes, then +0.3–1.5 GiB jumps | Operator reconciles, pod starts and guest caching touch new chunks in bursts. Growth stops when the VM reaches its allocation. |

## Accounting the VM on the host

```
qemu RSS  +  swap not attributed to any process  ≈  CRC memory allocation
38.8 GiB  +  ~9.2 GiB                            ≈  48 GiB
```

```bash
crc config get memory                                   # MiB
ps -o rss,cmd -C qemu-system-x86_64                     # qemu RSS (KiB)
grep -E '^(Shmem|SwapTotal|SwapFree):' /proc/meminfo
# attributed swap = sum of VmSwap over /proc/*/status;
# total swap − attributed ≈ VM's swapped shmem
```

qemu runs as user `qemu`, so `smaps_rollup` for it is not readable
without root. Use the subtraction above instead.

## Startup profile (CRC 48 GiB + Chrome on a 62 GiB host)

| Time after `crc start` | Observation |
|-------------------------|-------------|
| 0–2 min | `MemAvailable` drops from ~50 GiB to ~19 GiB |
| 2–6 min | zram fills. The page cache is evicted and re-read heavily (`workingset_refault_file` +5 M pages in the 8 GiB-zram case) |
| 6–40 min | Step-wise growth until the VM reaches its allocation. Then swap plateaus. |

## Measuring a session after the fact

When the VM stops, systemd logs a resource summary for its scope.
It is the only post-hoc record of the session's true peaks, and it
needs no logger running during the session:

```bash
journalctl -q -o short-iso -S -14d -g 'crc\.scope: Consumed' | tail -2
# machine-qemu\x2d1\x2dcrc.scope: Consumed 1d 53min CPU time over 7h 51min
#   wall clock time, 46.3G memory peak, 18.6G memory swap peak.
```

Two sessions of the same 48 GiB VM on a 62 GiB host:

| Session | Host zram | Length | RAM peak | Swap peak | Note |
|---------|-----------|--------|----------|-----------|------|
| Baseline | 8 GiB lzo-rle | 37 min | 48.3G | 4.5G | zram full. The VM stayed in RAM, so the host evicted page cache instead (refault storm). |
| After resize | 31 GiB zstd (`ram / 2`) | 7 h 51 min | 46.3G | 18.6G (60% of zram) | Cold guest pages moved to zram. No PSI and no OOM kills. ~10 GiB swap headroom at peak. |

Use the swap peak, not current swap, to judge sizing. Current swap
reads 0 after `crc stop` or a reboot. A peak at ≥ 90% of zram means
the session nearly ran out of swap. `fedora-zram-config` `status.sh`
prints this line as `Last CRC session`.

## vCPU overcommit

CRC may be given more vCPUs than host threads (e.g. 40 vCPUs on a
22-thread Core Ultra 7 165H) to satisfy pod CPU **requests**. Requests
are scheduling reservations, not usage, so the overcommit is a valid
way to get pods scheduled. It matters only when many pods are busy at
once. Then host CPU saturation slows kswapd and zram compression, which
shows up as guest steal time (`%st`).

## Related

- [Sizing zram for VM hosts](./zram-sizing-for-vm-hosts.md)
- [Memory A/B test method](./memory-ab-test-method.md)
