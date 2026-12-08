---
type: Reference
title: Visible vs Installed RAM
description: Why a 64 GB x86 laptop shows ~62 GiB MemTotal — firmware carve-outs before boot plus kernel reservations at boot — and how to account for it.
tags: [memory, linux, firmware, e820, igpu, fedora]
timestamp: 2026-12-08T16:15:00-05:00
---

# Visible vs Installed RAM

A 64 GB (64 GiB) machine reporting ~62 GiB in `free -h` is normal. The
gap has two independent causes.

## Accounting (ThinkPad P1 Gen 7, Intel Meteor Lake, LUKS root)

| Stage | Amount | Evidence |
|-------|--------|----------|
| Installed RAM | 67,108,864 kB | 64 GiB DIMM capacity |
| − Firmware / hardware carve-outs | ~571 MiB | e820 map offers 66,523,964 kB |
| − Linux boot reservations | ~1.22 GiB | kernel `Memory:` line: `1506096K reserved` |
| **= `MemTotal`** | **65,246,096 kB ≈ 62.2 GiB** | `/proc/meminfo` |

## Cause 1 — Firmware carve-outs (never reach Linux)

- **Integrated GPU stolen memory** — iGPUs (e.g. Intel Arc on Meteor Lake) have no VRAM; firmware reserves system RAM for the frame buffer / GTT.
- Intel Management Engine and SMM reserves.
- Tunable only via BIOS options (DVMT / shared display memory), which ThinkPad BIOSes usually do not expose.

## Cause 2 — Kernel reservations at boot

- **initramfs** — larger with LUKS (dracut image that unlocks the root disk).
- Kernel image, page tables for 64 GiB, ACPI and EFI runtime regions.

## Commands

```bash
grep MemTotal /proc/meminfo
journalctl -k -b --grep='Memory:'     # "available/total ... reserved"
journalctl -k -b --grep='e820'        # firmware memory map
lspci | grep -iE 'vga|3d|display'     # iGPU present?
```

`dmesg` is restricted for non-root users on Fedora
(`kernel.dmesg_restrict`). `journalctl -k` reads the same kernel log.

## Related

- [zram swap fundamentals](./zram-swap-fundamentals.md)
