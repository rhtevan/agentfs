---
type: Reference
title: zram Swap Fundamentals
description: What swap and zram are, which pages they hold, how zram consumes RAM (on demand plus a fixed table), Fedora defaults, and lzo-rle vs zstd.
tags: [zram, swap, linux, fedora, memory, compression]
timestamp: 2026-12-08T16:15:00-05:00
---

# zram Swap Fundamentals

## What swap holds

RAM holds two kinds of pages. Only one kind ever goes to swap.

| Page kind | Examples | Eviction path |
|-----------|----------|---------------|
| **File-backed** (page cache) | executables, libraries, files read | Clean pages are dropped and re-read from disk on demand. Dirty pages are written back to their file. **Never swapped.** |
| **Anonymous** | heap, stacks, browser tab state, VM guest RAM | No disk home — swap is the only place they can go. |
| **Shmem / tmpfs** | `/dev/shm`, memfd-backed VM memory | Swap-backed like anonymous pages. |

Without any swap, an out-of-memory condition goes straight to the OOM
killer (kernel) or `systemd-oomd` (userspace, Fedora).

## What zram is

zram is a **compressed block device that lives in RAM**. Swapped pages
are compressed and stored in a RAM pool instead of on disk.

```
Disk swap:  RAM (fast, small)  <->  Disk (slow, big)        "overflow to disk"
zram swap:  RAM uncompressed   <->  RAM compressed (~1/3)   "deflate in place"
```

| Property | zram | Disk swap (NVMe + LUKS) |
|----------|------|-------------------------|
| Swap-in cost per 4 KiB page | a few µs (decompress) | ~50–100+ µs (read + decrypt) |
| SSD wear | none | yes |
| Capacity | limited by RAM × compression ratio | limited by disk |

## How much RAM zram really uses

`DISKSIZE` is a **ceiling on uncompressed data**, not a reservation.

| Cost | When | Size |
|------|------|------|
| Compressed pool (`TOTAL` / `mem_used_total`) | grows page by page as data arrives | ≈ data ÷ compression ratio |
| Per-page lookup table | allocated when the device is initialised | ~16–24 bytes per 4 KiB page of `DISKSIZE` (≈0.4–0.6 %) — ~32–48 MiB for 8 GiB, ~125–190 MiB for 31 GiB (estimate) |

Worst case: incompressible pages (already-compressed or encrypted data)
are stored raw, so a full zram of incompressible data consumes its full
`DISKSIZE` in RAM. `mem_limit=0` means no separate physical cap. This
worst case is the reason to cap zram size.

### Reading the counters

```
NAME       ALGORITHM DISKSIZE DATA COMPR TOTAL STREAMS MOUNTPOINT
/dev/zram0 zstd         31.1G 9.8G  3.2G  3.2G         [SWAP]
```

| Field | Meaning |
|-------|---------|
| `DATA` | uncompressed bytes stored |
| `COMPR` | compressed size |
| `TOTAL` | real RAM consumed (data + allocator overhead; excludes the lookup table) |

`/sys/block/zram0/mm_stat` fields: `orig_data_size compr_data_size mem_used_total mem_limit mem_used_max same_pages pages_compacted huge_pages huge_pages_since`.

## Fedora defaults

`/usr/lib/systemd/zram-generator.conf` (package `zram-generator-defaults`):

```ini
[zram0]
zram-size = min(ram, 8192)
```

- Any machine with ≥8 GiB RAM gets an **8 GiB cap**.
- Fedora installs **no disk swap** by default.
- Override with `/etc/systemd/zram-generator.conf`. An empty file disables zram.
- Default algorithm on Fedora kernels: `lzo-rle`. Available algorithms: `cat /sys/block/zram0/comp_algorithm`.

## Algorithms: lzo-rle vs zstd

| | lzo-rle | zstd |
|---|---|---|
| Typical ratio (desktop + VM memory) | ~2.5:1 | ~3.2–4:1 |
| Compress cost per page | a few µs | tens of µs |
| Decompress cost per page | ~1 µs | a few µs |
| Best when | CPU-bound, latency-critical | memory-bound, CPU has headroom |

Measured on a Meteor Lake laptop with CRC + Chrome: lzo-rle 2.65:1,
zstd 3.2:1 (4.2:1 at times). The ratio gain matters most when the host
runs near its RAM limit: every GiB zram does not consume stays available
for the hot working set. `lz4` is the fallback if zstd's CPU cost shows
up as guest steal time or stutter.

All-zero pages are detected (`same_pages`) and stored almost free under
any algorithm.

## Related

- [Sizing zram for VM hosts](./zram-sizing-for-vm-hosts.md)
- [Swappiness and tuned profiles](./swappiness-and-tuned.md)
- [zram reconfiguration gotchas](./zram-reconfig-gotchas.md)
