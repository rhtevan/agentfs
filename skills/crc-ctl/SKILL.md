---
name: crc-ctl
description: >
  start crc, stop crc, crc start, crc stop,
  clean crc, crc cleanup, crc disk cleanup
argument-hint: "'start crc', 'stop crc', 'clean crc'"
compatibility: "Requires crcstart/crcstop wrappers installed via crc-cmd skill"
metadata:
  author: agentfs
  version: "3.0.0"
  model-tier: T3
  tags: [crc, openshift, openshift-local, cluster, operations, cleanup]
user-invocable: true
disable-model-invocation: false
---

# CRC Cluster Control

Operational procedures for starting, stopping, and maintaining the
OpenShift Local (CRC) cluster. This skill defines the correct workflow
for using the custom `crcstart` and `crcstop` wrapper scripts, and
provides a disk cleanup procedure to reclaim space inside the CRC VM
when container image layers, journal logs, and completed pods
accumulate over time.

> **Important:** Never use the built-in `crc start` or `crc stop`
> commands directly. Always use the `crcstart` and `crcstop` wrapper
> scripts. See the `crc-cmd` skill for installation details.


## Rules

Do NOT fabricate or invent command output, status, or results.
Every report MUST come from actual script or command execution.
If a command fails, report the actual error — do not guess.

Do NOT skip steps or combine multiple operations into one step.
Execute each step in order and verify before proceeding.

## Harvested From

| Project | Source | Entry |
|---------|--------|-------|
| ~/app/playground/goofing-around | default-agent/MEMORY | "Do NOT use `crc start` or `crc stop` — use `crcstart` and `crcstop` instead" |
| ~/app/playground/goofing-around | default-agent/MEMORY | "Before running `crcstart`, first run `crc version` and show the result" |
| ~/app/playground/goofing-around | default-agent/MEMORY | "After running `crcstop`, wait for exit, check for lingering CRC processes, clean up" |
| ~/app/playground/rhsi | session 2026-08-27 | CRC disk cleanup: crictl prune, journal vacuum, API log cleanup, completed pod deletion |

## Prerequisites

- `crcstart` and `crcstop` wrapper scripts installed in `~/.local/bin/`
  (use the `crc-cmd` skill to install them)
- CRC installed and configured with libvirt driver
- `virsh` available (from `libvirt-client` package)
- SSH accessible into CRC VM on `127.0.0.1:2222` (for cleanup operations)
- `oc` current context pointed at `https://api.crc.testing:6443` and
  logged in (cleanup refuses to run against any other cluster)
- `jq` and `numfmt` (coreutils) on the host (cleanup measurement)

## Workflow

The agent MUST select the appropriate operation based on the user's request.

### Step 1 — Start

The agent MUST run `crc version` first, then follow the Starting procedure below.

### Step 2 — Stop

The agent MUST follow the Stopping procedure below.

### Step 3 — Clean

Cleanup is destructive (images, logs, pods cannot be restored).
Follow 3a–3d in order.

**3a — Dry-run.** The agent MUST run:

```bash
bash ~/.agents/skills/crc-ctl/scripts/crc-cleanup.sh --dry-run --targets all
```

**3b — Read the signal.**
- `DRY_RUN_RESULT=CONVERGED` → report "nothing to reclaim" and stop.
- `DRY_RUN_RESULT=PENDING` → go to 3c.
- `DRY_RUN_RESULT=UNKNOWN`, no signal line, or non-zero exit → report
  the output and stop. Do NOT apply.

**3c — Ask for approval per target.** Copy the per-target lines into
the reply. Ask the user which targets to apply. `PENDING` is NOT
approval. A general request such as "free some space" is NOT approval.
Wait for the user to name the targets.

**3d — Apply the approved targets only.** The agent MUST run:

```bash
bash ~/.agents/skills/crc-ctl/scripts/crc-cleanup.sh --targets <approved,targets>
```

Report the per-target results, the `/sysroot` before/after, and the
`APPLY_RESULT` line.

### Step 4 — Status

The agent MUST run `crc status` and report the output.

## Output Contract

`crc-cleanup.sh` follows the AgentFS `--dry-run` contract.

| Mode | Last signal line | Exit | Meaning |
|------|------------------|:----:|---------|
| `--dry-run` | `DRY_RUN_RESULT=PENDING` | 0 | ≥1 selected target has something to reclaim |
| `--dry-run` | `DRY_RUN_RESULT=CONVERGED` | 0 | Nothing to reclaim for the selected targets |
| `--dry-run` | `DRY_RUN_RESULT=UNKNOWN` | 1 | A selected target could not be measured. Do not apply |
| apply | `APPLY_RESULT=OK` | 0 | Every selected step succeeded |
| apply | `APPLY_RESULT=PARTIAL` | 0 | ≥1 step failed; the `FAILED:` lines name it |
| any | `ERROR: …` (stderr) | 1 | Precondition failed: VM down, SSH, `oc` not on CRC, not logged in |
| any | `ERROR: …` + `No changes made.` | 2 | Usage error: unknown argument or target |

Dry-run per-target lines: `[dry-run] <target>: WOULD … | NO CHANGE …`
for selected targets, `[skipped] <target>: not selected, would …` for
the rest. Image sizes are an upper bound (shared layers). Sizes are
binary units (GiB); `crc status` prints decimal GB for the same disk.

---

## Starting the Cluster

Follow these steps **in order** when starting CRC:

### 1. Show CRC version

Always run `crc version` first and show the output to the user:

```bash
crc version
```

This confirms which CRC and OpenShift versions are installed before
attempting to start the cluster.

### 2. Start with `crcstart`

Use the wrapper script, **never** `crc start`:

```bash
crcstart
```

To pass additional arguments to the underlying `crc start`:

```bash
crcstart -- --log-level debug
```

The wrapper will:
- Check if the VM is already running (skip if so)
- Run `crc start` with any extra arguments
- Show `crc status` after successful start

### 3. Verify cluster is ready

After `crcstart` completes, verify:

```bash
crc status
oc whoami 2>/dev/null && echo "Cluster accessible" || echo "Not logged in"
```

## Stopping the Cluster

Follow these steps **in order** when stopping CRC:

### 1. Stop with `crcstop`

Use the wrapper script, **never** `crc stop`:

```bash
crcstop
```

For a custom timeout (default is 420s / 7 minutes):

```bash
crcstop --timeout 600
```

The wrapper will:
- SSH into the VM and issue `systemctl poweroff`
- Poll VM state with a spinner until shutdown completes
- Restart `crc-daemon.service` so `crc status` reports correctly
- Only force-kill as a last resort after timeout

### 2. Wait for script to exit

Do NOT interrupt `crcstop`. Wait for the script to exit completely.
A graceful shutdown typically takes **2.5–6 minutes** due to 160+
containers and CRI-O cleanup.

### 3. Check for lingering processes

After `crcstop` exits, check for any remaining CRC-related processes:

```bash
# Check for lingering CRC processes
ps aux | grep -E '[c]rc|[q]emu.*crc' | grep -v grep
```

If any processes remain:

```bash
# Check VM state
virsh --connect qemu:///system domstate crc 2>/dev/null

# If VM is still running or in a stuck state, force destroy
virsh --connect qemu:///system destroy crc 2>/dev/null

# Kill any orphaned CRC daemon processes
pkill -f 'crc daemon' 2>/dev/null || true

# Restart the daemon cleanly
systemctl --user restart crc-daemon.service 2>/dev/null || true
```

### 4. Verify clean shutdown

```bash
crc status
```

Expected output should show the CRC VM as `Stopped`.

## Cleaning Up Disk Space

CRC VM disk usage grows over time from unused container image layers,
journal logs, old API server logs, and completed pods (especially
from `openshift-marketplace` catalog jobs). The cleanup script
reclaims this space without affecting running workloads.

### What gets cleaned

| `--targets` | Default | Location (inside VM) | Method | Dry-run measures | Loss |
|-------------|:-------:|----------------------|--------|------------------|------|
| `images` | ✅ | `/var/lib/containers/storage/` | `crictl rmi --prune` | Unpinned images no container (any state) references; count + summed size | Re-pull on next use (needs network + pull secret) |
| `journal` | ✅ | `/var/log/journal/` | `journalctl --vacuum-size=256M` | `min(archived, total − 256MiB)` | Old system logs |
| `apilogs` | ✅ | `/var/log/{kube,openshift,oauth}-apiserver/` | Delete `*.log` older than 3 days | Count + size of matching files | Audit history |
| `succeeded` | ✅ | All namespaces | `oc delete pods --field-selector=status.phase=Succeeded` | Count by namespace | Completed job output |
| `failed` | ❌ opt-in | All namespaces | `oc delete pods --field-selector=status.phase=Failed` | Count by namespace | Debug/demo evidence |

`--targets all` selects all five. Unknown targets exit 2.

### Run cleanup

Preview (read-only, measures every target):

```bash
bash ~/.agents/skills/crc-ctl/scripts/crc-cleanup.sh --dry-run --targets all
```

Apply only approved targets:

```bash
bash ~/.agents/skills/crc-ctl/scripts/crc-cleanup.sh --targets images,journal
```

The script:
1. Rejects unknown arguments and targets (exit 2, nothing changed)
2. Checks CRC VM is running, SSH works, and `oc` points at
   `https://api.crc.testing:6443` (exit 1 otherwise)
3. Reports `/sysroot` usage, the cluster, and the selected targets
4. Dry-run: measures every target, prints per-target lines and
   `DRY_RUN_RESULT`, and exits
5. Apply: runs only the selected targets and reports each step's real
   count or error
6. Reports `/sysroot` usage after, the space reclaimed, and `APPLY_RESULT`

### When to run cleanup

- When `crc status` shows disk usage above 50%
- Before deploying large workloads that need space
- Periodically (e.g., weekly) as maintenance

## Quick Reference

| Action | Command | Never Use |
|--------|---------|----------|
| Start cluster | `crcstart` | ~~`crc start`~~ |
| Stop cluster | `crcstop` | ~~`crc stop`~~ |
| Clean up (preview) | `bash ~/.agents/skills/crc-ctl/scripts/crc-cleanup.sh --dry-run --targets all` | — |
| Clean up (approved targets) | `bash ~/.agents/skills/crc-ctl/scripts/crc-cleanup.sh --targets <list>` | Apply without a dry-run and approval |
| Check version | `crc version` | — |
| Check status | `crc status` | — |
| Start with debug | `crcstart -- --log-level debug` | — |
| Stop with timeout | `crcstop --timeout 600` | — |

## Gotchas

- **Unused image pruning can reclaim 50+ GB.** CRI-O does not
  aggressively garbage-collect pulled images. After operator updates
  or catalog refreshes, old image layers linger in
  `/var/lib/containers/storage/overlay/`. This is the single largest
  source of disk waste — the 2026-08-27 cleanup freed ~74 GB mostly
  from this. The dry-run size is an upper bound: layers shared with
  kept images are not freed.
- **Pruned images re-pull on next use.** Images of scaled-down
  workloads, CronJobs and must-gather are pruned too. Re-pulls need
  network and the pull secret, so prune before an offline demo with care.
- **`/var/home/ezhang/` inside the VM** is a passthrough mount of the
  host home directory. It shows as ~275 GB in `du` inside the VM but
  is NOT consuming VM disk — ignore it when diagnosing VM disk usage.
- **Measure `/sysroot`, never `/`.** The CRC VM root is a composefs
  overlay: `df /` shows a small, near-empty filesystem (11G, ~2% on
  2026-12-17) that cleanup never changes. The VM disk is `/dev/vda4`,
  mounted at `/sysroot` and `/var`. Before v3.0.0 the script measured
  `df /`, so "Total space reclaimed" was always ~0.
- **GiB vs GB.** The script prints binary units (`115GiB of 240GiB`);
  `crc status` prints decimal units (`123GB of 257GB`) for the same disk.
- **`oc` follows the current context.** Pod targets delete across all
  namespaces. The script refuses to run unless
  `oc whoami --show-server` is `https://api.crc.testing:6443`, so a
  context left on another cluster cannot lose pods there.
- **Failed pods are evidence.** Incident and OLS demos create failing
  pods on purpose. `failed` is opt-in for this reason.
- **`openshift-marketplace` pods accumulate fastest.** Catalog source
  pods complete and pile up (36+ in a typical week). These are safe
  to delete.
- **Journal vacuum frees archived journals only.** Active journal
  files are not vacuumed — the reclaim depends on how many archived
  segments exist. Typical savings: 0.5–1.5 GB. The dry-run estimate
  uses apparent file sizes; `journalctl --disk-usage` reports
  allocated size, so the two differ slightly.
- **SSH port 2222** is the CRC VM's SSH port forwarded to localhost.
  If it's not listening, the VM may not be fully booted or the port
  forward may have failed — check `ss -tlnp | grep 2222`.

## Specification

| ID | Capability | Verifiable By |
|:--:|-----------|---------------|
| S1 | Start CRC cluster using `crcstart` wrapper | `crc status` shows Running after `crcstart` |
| S2 | Stop CRC cluster using `crcstop` wrapper | `crc status` shows Stopped after `crcstop` |
| S3 | Clean up selected targets and report real results | Apply prints per-step counts, `/sysroot` before/after, `APPLY_RESULT` |
| S4 | Dry-run measures every target without changes | `--dry-run` prints per-target lines and `DRY_RUN_RESULT=PENDING\|CONVERGED`, exit 0 |
| S5 | Detect CRC VM not running before cleanup | Exit 1, "not running" |
| S6 | Unknown arguments and targets never run cleanup | Exit 2, "No changes made." |
| S7 | Refuse pod actions on a cluster other than CRC | Exit 1, "Refusing to run" |
| S8 | Failed pods are deleted only when selected | Default targets list excludes `failed` |

## Tests

| Test | Spec | Command | Expected Result |
|:----:|:----:|---------|----------------|
| T1 | S1 | `crcstart && crc status` | CRC VM: Running |
| T2 | S2 | `crcstop && crc status` | CRC VM: Stopped |
| T3 | S3 | `bash scripts/crc-cleanup.sh --targets journal` (with approval) | `Journal freed:` line, `/sysroot` before/after, `APPLY_RESULT=OK` |
| T4 | S4 | `bash scripts/crc-cleanup.sh --dry-run --targets all` | Exit 0, five per-target lines, `DRY_RUN_RESULT=PENDING` or `CONVERGED` |
| T5 | S5 | Stop CRC, then `bash scripts/crc-cleanup.sh --dry-run` | Exit 1, "not running" error message |
| T6 | S6 | `bash scripts/crc-cleanup.sh --dryrun`; `-n`; `--targets bogus` | Exit 2 each, "No changes made." |
| T7 | S7 | `KUBECONFIG=<kubeconfig for another server> bash scripts/crc-cleanup.sh --dry-run` | Exit 1, "Refusing to run" |
| T8 | S8 | `bash scripts/crc-cleanup.sh --dry-run` | `Targets: images,journal,apilogs,succeeded`; `[skipped] failed:` |

## Verification

- [ ] `crc version` runs and shows output before starting
- [ ] `crcstart` is used instead of `crc start`
- [ ] `crcstop` is used instead of `crc stop`
- [ ] No lingering CRC processes after `crcstop` completes
- [ ] `crc status` reports correct state after start/stop
- [ ] Cleanup ran `--dry-run` first and the signal was read
- [ ] The user approved each applied target by name
- [ ] Apply reported `/sysroot` before/after and `APPLY_RESULT`

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
