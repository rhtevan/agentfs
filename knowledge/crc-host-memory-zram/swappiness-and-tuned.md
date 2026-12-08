---
type: Decision
title: Swappiness and tuned Profiles
description: What vm.swappiness controls, the measured null result (60 vs 100) on a zram VM host, and how tuned's Performance profile silently sets swappiness=10 unless /etc/sysctl.d overrides it.
tags: [swappiness, sysctl, tuned, power-profile, zram, fedora]
timestamp: 2026-12-08T16:15:00-05:00
---

# Swappiness and tuned Profiles

## What swappiness controls

Swappiness decides **which** pages the kernel reclaims under pressure,
not **when** reclaim starts. With free RAM, no value causes swapping.

| Value | anon : file weighting | Behavior |
|-------|-----------------------|----------|
| 10 | 10 : 190 | almost always evicts page cache |
| 60 (Fedora default) | 60 : 140 | evicts page cache ~2.3× more readily |
| 100 | 1 : 1 | neutral |
| 180 (ChromeOS, Pop!_OS with zram) | 180 : 20 | prefers swapping anonymous pages |

Modern kernels also adjust using refault feedback, so the value is a
bias, not a hard rule. The theory for zram: a swap-in costs µs while a
file refault costs a disk read, so values ≥ 100 should help.

## Measured result — no measurable effect

Same boot, same workload (CRC 48 GiB + Chrome), 31 G zstd zram,
settled windows only:

| Metric | swappiness 100 (10 min) | swappiness 60 (20 min) | "60 worse" threshold |
|--------|-------------------------|------------------------|----------------------|
| `psi_full` peak | 0.00 | 0.05 | repeated > 1 % |
| Page-cache refaults | ~5.4 k/min | ~8.1 k/min (1.5×) | ≥ 2× |
| Swap-ins | ~2.2 k/min | ~7.3 k/min (rose, contrary to theory) | not a criterion |
| Stutter | none | none | any |

Run-to-run workload noise (0.5–9.3 k refaults/min within a single
setting) exceeded the swappiness effect. **Decision: keep the default
60. Do not change a default without evidence.**

## tuned interaction (Fedora 41+, tuned-ppd)

| Profile (`/etc/tuned/ppd.conf`) | tuned profile | Sets |
|---------------------------------|---------------|------|
| power-saver | `powersave` | — |
| balanced | `balanced` | EPP `balance_performance`, `platform_profile=balanced`, turbo on |
| performance | `throughput-performance` | EPP `performance`, `min_perf_pct=100`, `platform_profile=performance`, turbo on, readahead 4096, **`vm.swappiness=10`** |

- Switching to Performance silently sets **swappiness = 10**.
- `/etc/tuned/tuned-main.conf` has `reapply_sysctl = 1`, so files in `/etc/sysctl.d/` are re-applied **after** tuned's sysctls and win.
- To pin swappiness across profiles, use `/etc/sysctl.d/99-<name>.conf` with `vm.swappiness = <value>`. A runtime `sysctl` is overridden on the next profile change.
- `scaling_governor=powersave` under `intel_pstate` is the normal HWP governor, not a slow mode.

## Balanced vs Performance

- Peak turbo is the same in both. Performance raises the firmware power limits and fan curve, which helps **sustained** multi-core load.
- For a local dev/demo host, Balanced is the right default. Switch to Performance per session for demos.
- Keep the same profile throughout any memory A/B test, because profile changes alter swappiness.

## Related

- [Memory A/B test method](./memory-ab-test-method.md)
- [zram swap fundamentals](./zram-swap-fundamentals.md)
