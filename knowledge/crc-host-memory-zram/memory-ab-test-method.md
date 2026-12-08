---
type: Procedure
title: Memory A/B Test Method
description: How to compare host memory settings (zram size, algorithm, swappiness) with real workloads — logger fields, settled windows, per-minute rates, and decision criteria fixed before looking at data.
tags: [testing, methodology, memory, zram, psi, observability]
timestamp: 2026-12-08T16:15:00-05:00
---

# Memory A/B Test Method

## Principles

1. **Test before making a change permanent.** Use runtime changes when they stick (sysctl). Use config + reboot when they do not (zram).
2. **Change one variable per comparison** when attribution matters. Changing zram size and swappiness together produced a good result but no attribution.
3. **Compare settled windows only.** Wait until swap is flat for ~10 minutes. VM memory growth inflates every rate.
4. **Compare per-minute rates, not cumulative counters.** Cumulative refault counts are dominated by the startup burst. Comparing them made one result look 8× better when the settled rates were equal at that time.
5. **Fix the decision criteria before looking at the data.**
6. **Treat noise honestly.** Within one setting, refaults ranged 0.5–9.3 k/min, so require ≥ 2× differences.
7. **Keep the same power profile** for both arms, because tuned profiles change swappiness.

## Logger (one line per minute)

```bash
#!/bin/bash
LOG="${1:?logfile}"
echo "# start $(date '+%F %T') zram=$(zramctl --noheadings --raw -o ALGORITHM,DISKSIZE) swappiness=$(cat /proc/sys/vm/swappiness) profile=$(tuned-adm active | awk -F': ' '{print $2}')" >> "$LOG"
while true; do
  echo "$(date +%T) psi_full=$(awk '/^full/{print $2}' /proc/pressure/memory) mem_avail_mb=$(free -m | awk '/Mem/{print $7}') swap_mb=$(free -m | awk '/Swap/{print $3}') zram=[$(zramctl --noheadings --raw -o DATA,COMPR,TOTAL)] $(grep -E '^(pswpin|workingset_refault_file) ' /proc/vmstat | tr '\n' ' ')" >> "$LOG"
  sleep 60
done
```

Start it detached: `setsid nohup ./memlog.sh ~/memtest/run.log >/dev/null 2>&1 < /dev/null &`.
Mark setting switches in the log: `echo "# SWITCH $(date +%T) ..." >> run.log`.

## Metrics and decision criteria

| Priority | Metric | Meaning | "B is worse" if |
|----------|--------|---------|-----------------|
| 1 | `psi_full avg10` (`/proc/pressure/memory`) | % time all tasks stalled on memory | repeated spikes > 1 % |
| 2 | `workingset_refault_file` rate | page-cache evicted then re-read from disk (~10–20× costlier than a zram swap-in) | ≥ 2× the other arm |
| 3 | User-perceived stutter | ground truth | any |
| — | `pswpin` rate | swap-ins. Expected to move with swappiness, so it is a trade-off, not a criterion | — |
| — | swap used, zram `DATA/COMPR`, oomd and kernel OOM kills | context | — |

Decision rule: if no criterion triggers, the arms are "the same". Keep
the default.

## Procedure

1. Baseline arm: current settings, real workload (VM + usual apps loaded, tabs clicked through after a reboot), logger running. 30–60 min is enough once swap plateaus.
2. Switch the setting (runtime, or config + reboot).
3. Test arm: same workload, same profile, new log file.
4. Wait for the plateau. Compute settled per-minute rates for each arm.
5. Apply the criteria. Make permanent only what wins.
6. Stop the logger. Remove the test logs.

## Case study outcome

| Question | Result |
|----------|--------|
| 8 G lzo-rle vs 31 G zstd (CRC 48 GiB host) | 31 G zstd clearly better. Swap plateaued at 38 % instead of pinning at 100 %, refaults fell 5×, stalls reached 0. Made permanent. |
| swappiness 100 vs 60 (31 G zstd) | No criterion triggered. Kept default 60. |

## Related

- [Sizing zram for VM hosts](./zram-sizing-for-vm-hosts.md)
- [Swappiness and tuned profiles](./swappiness-and-tuned.md)
- [CRC VM memory behavior](./crc-vm-memory-behavior.md)
