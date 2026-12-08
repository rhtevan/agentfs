---
type: Decision
title: Sizing zram for VM Hosts
description: Sizing rule for zram when a large VM (CRC) shares a laptop with desktop apps — overflow estimate, 1.5× rule, ram/2 cap, growth limits — with measured before/after results.
tags: [zram, sizing, crc, memory, fedora, capacity-planning]
timestamp: 2026-12-08T16:15:00-05:00
---

# Sizing zram for VM Hosts

## Rule

```
overflow  = VM allocation + host apps working set − MemTotal
zram size ≈ 1.5 × overflow        (holds overflow at ~3:1 with margin)
cap       = ram / 2               (bounds the incompressible worst case)
```

| Situation | Setting |
|-----------|---------|
| No large VM, or VM < ~50 % of RAM | Fedora default `min(ram, 8192)` is fine |
| VM ≥ ~50 % of RAM, or swap pinned ≥ 90 % used | `zram-size = ram / 2`, `compression-algorithm = zstd` |
| Overflow > ~0.5 × RAM (VM ≥ ~56–60 GiB on 62 GiB) | zram alone is not enough. Add a lower-priority disk swapfile, shrink the VM, or move it to a bigger host. |

Why the cap: incompressible pages are stored raw. A full `ram / 2` zram
of incompressible data consumes half the RAM, which is survivable. A
`ram`-sized zram could consume all of it.

## Configuration

```ini
# /etc/systemd/zram-generator.conf
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
```

Apply with a **reboot** (see [reconfiguration gotchas](./zram-reconfig-gotchas.md)).
Revert by deleting the file and rebooting.

## Measured result (62.2 GiB host, CRC 48 GiB, Chrome ×59 processes)

| Metric (settled) | 8 G lzo-rle (Fedora default) | 31 G zstd |
|------------------|------------------------------|-----------|
| Swap used | **8191/8192 MB — pinned full** from minute 6 | **~11.7 GiB plateau (38 %)** |
| Page-cache refaults | ~28 k pages/min | ~5.4 k/min, falling to ~0.5 k/min |
| Swap-ins | ~7.6 k/min | ~2.2 k/min |
| `psi_full avg10` | spikes to 2.57 | 0.00 for 11 min |
| `MemAvailable` | ~5.6 GiB | ~10.3 GiB |
| Compression ratio | 2.65:1 | 3.2:1 |
| OOM / oomd kills | none | none |

The default 8 GiB zram was undersized: the real overflow was ~10–12 GiB.
Once swap is full, the kernel can reclaim only page cache, so it keeps
evicting and re-reading program code and data from disk.

## Growth

Each GiB added to the VM adds ~1 GiB of overflow. 31 GiB zram covers a
VM up to roughly 56–60 GiB on a 62 GiB host. Beyond that, the limits
are physical RAM (64 GB maximum on some laptops — verify the model's
spec sheet, e.g. Lenovo PSREF) and CPU overcommit.

## Related

- [CRC VM memory behavior](./crc-vm-memory-behavior.md)
- [zram swap fundamentals](./zram-swap-fundamentals.md)
- [Memory A/B test method](./memory-ab-test-method.md)
