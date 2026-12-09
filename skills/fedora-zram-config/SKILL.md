---
name: fedora-zram-config
description: >
  zram status, configure zram, size zram, revert zram, zram swap full
argument-hint: "[status | --size EXPR --algorithm ALG | --revert] [--dry-run]"
compatibility: "Fedora 33+ with systemd zram-generator (zram-generator-defaults)"
metadata:
  author: agentfs
  version: "1.0.1"
  model-tier: T2
  tags: [fedora, zram, swap, memory, systemd, crc]
user-invocable: true
disable-model-invocation: false
---

# Fedora zram Swap Configuration

Inspect and size Fedora's zram swap device. The usual reason to do this is
running a large VM (e.g. CRC at 48 GiB) next to desktop apps on a 64 GB host.
Fedora's default `zram-size = min(ram, 8192)` caps swap at 8 GiB, and that
fills up within minutes once the VM's guest RAM spills over. This skill reports the
live state. It writes `/etc/systemd/zram-generator.conf`, which takes effect
**on reboot only**. It can also revert to the vendor default.

## Overview

| Field | Value |
|-------|-------|
| **Scripts** | `scripts/status.sh` (read-only), `scripts/setup.sh` (converge / revert) |
| **Config file** | `/etc/systemd/zram-generator.conf` (overrides `/usr/lib/systemd/zram-generator.conf`) |
| **Privilege** | `sudo` for apply/revert only; the script prints the exact command (exit 3) when no cached sudo |
| **Activation** | Reboot. Never live-reset an active zram swap |
| **Recommended for big-VM hosts** | `--size 'ram / 2' --algorithm zstd` (tested: swap plateau 38%, PSI 0, ratio ~3:1) |
| **Knowledge** | [crc-host-memory-zram](~/.agents/knowledge/crc-host-memory-zram/index.md) |

## Specification

- **S1** `status.sh` MUST be read-only and exit 0. It reports RAM, zram device, `/proc/swaps`,
  generator config + drop-ins, swappiness, tuned profile, CRC memory, qemu RSS,
  the last CRC session's RAM/swap peak (systemd scope summary in the journal, last 14 days),
  PSI and oomd/kernel OOM counts, and one `SUGGESTION=OK|RESIZE|GROW_BEYOND_ZRAM` line.
  The compression ratio is shown only once zram holds ≥ 1 MiB. The last-session line is
  informational and does not change the suggestion.
- **S2** The suggestion is deterministic. It is `RESIZE` when CRC memory ≥ 50% of MemTotal or swap ≥ 90% used,
  unless zram is already ≈ ram/2 zstd. It is `GROW_BEYOND_ZRAM` when ram/2 zstd is already set and still ≥ 90% full.
- **S3** `setup.sh --dry-run` MUST NOT change anything. It prints `DRY_RUN_RESULT=CONVERGED`
  when the config file already matches (whitespace-insensitive), otherwise `PENDING`.
- **S4** `setup.sh` (apply) backs up any existing override to `*.bak.<timestamp>`, writes the
  file, and prints `APPLY_RESULT=OK` + `REBOOT_REQUIRED=yes`. Without cached sudo it exits 3 and
  prints the exact `sudo` command and `APPLY_RESULT=PRIVILEGE_REQUIRED`.
- **S5** `--revert` moves the override to `*.bak.<timestamp>` (never `rm`). The vendor default applies after reboot.
- **S6** `--size` accepts only zram-generator expressions over `ram`, `min`, `max`, numbers and
  `+ - * / ( ) ,` (MiB). `--algorithm` must appear in `/sys/block/zram0/comp_algorithm`.

## Rules

Do NOT fabricate or invent command output, status, or results.
Every report MUST come from actual script or command execution.
If a command fails, report the actual error. Do not guess.

Do NOT skip steps or combine multiple operations into one step.
Execute each step in order and verify before proceeding.

- The agent MUST NOT live-reconfigure zram (`zramctl --reset`, `swapoff /dev/zram0`, stopping
  `systemd-zram-setup@zram0`). It fails with EBUSY, systemd re-creates the default device,
  and `swapoff` of a full zram under load can trigger OOM. Use config + reboot only.
- The agent MUST get explicit user approval before apply and before `--revert`. Both change
  system config, and both need a reboot that stops running VMs.
- The agent MUST NOT change `vm.swappiness` as part of this skill. A/B testing showed 60 ≈ 100
  with zstd zram. See [swappiness-and-tuned](~/.agents/knowledge/crc-host-memory-zram/swappiness-and-tuned.md).
- The agent MUST report script output verbatim, including the `*_RESULT=` lines.

## Workflow

### Step 1 — Status

The agent MUST run:

```bash
bash ~/.agents/skills/fedora-zram-config/scripts/status.sh
```

The agent MUST report the output, then act on the `SUGGESTION=` line:
`OK` → stop; `RESIZE` → Step 2; `GROW_BEYOND_ZRAM` → tell the user to add a disk swapfile tier
or reduce VM/app memory (out of scope for this skill).

### Step 2 — Dry-run

The agent MUST run (defaults shown; the user may choose other values):

```bash
bash ~/.agents/skills/fedora-zram-config/scripts/setup.sh --size 'ram / 2' --algorithm zstd --dry-run
```

`DRY_RUN_RESULT=CONVERGED` → report "already configured" and stop (mention a reboot if the
output shows `reboot pending`). `PENDING` → Step 3. Any other output or non-zero exit → STOP and report it.

### Step 3 — Apply 🔒

After the user approves, the agent MUST run:

```bash
bash ~/.agents/skills/fedora-zram-config/scripts/setup.sh --size 'ram / 2' --algorithm zstd
```

Exit 3 → give the user the printed `sudo` command to run in their terminal. Exit 0 → continue.

### Step 4 — Reboot and verify

The user reboots (stop CRC first: `crc stop`). The agent MUST then re-run Step 1 and Step 2. Expected:
`zramctl` shows the new algorithm/size, and the dry-run prints `DRY_RUN_RESULT=CONVERGED` with no reboot-pending warning.

### Revert 🔒

After the user approves: run `setup.sh --revert --dry-run`, then `setup.sh --revert` (exit 3 → user runs
the printed command), then reboot, then Step 1.

## Output Contract

| Script | Exit | Signal line | Meaning |
|--------|------|-------------|---------|
| status.sh | 0 | `SUGGESTION=OK\|RESIZE\|GROW_BEYOND_ZRAM` | Report produced |
| status.sh | 1 | — | `/proc/meminfo` unreadable |
| setup.sh | 0 | `DRY_RUN_RESULT=CONVERGED\|PENDING` | Dry-run result |
| setup.sh | 0 | `APPLY_RESULT=OK` (+ `REBOOT_REQUIRED=yes` when written) | Converged or written |
| setup.sh | 1 | `❌ Apply failed` | sudo command failed |
| setup.sh | 2 | `❌ ...` | Bad argument, size expression or algorithm |
| setup.sh | 3 | `APPLY_RESULT=PRIVILEGE_REQUIRED` | User must run the printed sudo command |

## Error Handling

| Situation | Behaviour |
|-----------|-----------|
| Config already matches | No write; `CONVERGED` / `APPLY_RESULT=OK` (idempotent) |
| Config matches, live device differs | `CONVERGED` + `⚠️ reboot pending` |
| Existing different override | Backed up to `.bak.<ts>` before overwrite |
| Revert with no override | `CONVERGED`, nothing to do |
| No cached sudo | Exit 3 with exact command; nothing changed |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `zramctl --reset`: Device or resource busy | zram is active swap / held by systemd | Don't live-reset. Use setup.sh + reboot |
| zram returns as 8G lzo-rle after manual swapoff | `systemd-zram-setup@zram0` + `dev-zram0.swap` re-create it from config | Same. Config + reboot |
| New config not active after reboot | Drop-in in `zram-generator.conf.d/` overrides it, or `systemd.zram=0` on cmdline | status.sh lists both |
| Swap 100% full with 8 GiB zram, refault storm | Vendor cap `min(ram, 8192)` too small for VM overflow | Step 2–4 with `ram / 2` zstd |
| `swappiness` is 10 unexpectedly | tuned `throughput-performance` (Performance power profile) sets it | Only pin 60 in `/etc/sysctl.d/` if stutter appears |

## Gotchas

- zram allocates on demand. DISKSIZE is a ceiling on *uncompressed* data, not reserved RAM
  (fixed page-table overhead ≈ 0.5% of disksize).
- CRC guest RAM is shmem. Swapped guest pages don't show in qemu `VmSwap`; use zram `DATA`.
- To judge sizing after the fact, use the last-session swap peak. Current swap is 0 after a
  reboot or `crc stop`. A peak ≥ 90% of zram means the session nearly ran out of swap.
- Grow beyond ram/2 zram with a disk swapfile tier, not with a bigger zram.

## Tests

| ID | Command | Expected |
|----|---------|----------|
| T1 | `status.sh` | exit 0, one `SUGGESTION=` line |
| T2 | `setup.sh --size 'ram / 2' --algorithm zstd --dry-run` (configured host) | `DRY_RUN_RESULT=CONVERGED`, exit 0 |
| T3 | `setup.sh --size 8192 --dry-run` | `DRY_RUN_RESULT=PENDING`, exit 0 |
| T4 | `setup.sh --revert --dry-run` (override present) | `DRY_RUN_RESULT=PENDING`, exit 0 |
| T5 | `setup.sh --algorithm foo --dry-run` | exit 2 |
| T6 | `setup.sh --size __import__ --dry-run` | exit 2 |
| T7 | `setup.sh --size ram/2 --algorithm zstd` (configured host) | `APPLY_RESULT=OK`, no write, exit 0 |
| T8 | `status.sh` after a stopped CRC session (empty zram) | `Last CRC session (ended …): RAM peak …, swap peak …`; no `Compression ratio` line |

## References

- Knowledge bundle: `~/.agents/knowledge/crc-host-memory-zram/`. It covers fundamentals, sizing,
  swappiness/tuned, reconfig gotchas and the A/B test method.
- `man zram-generator.conf`, `man zramctl`
- Related skills: `crc-install`, `crc-status`, `fedora-dns-cache`

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
