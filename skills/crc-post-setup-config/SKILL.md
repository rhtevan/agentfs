---
name: crc-post-setup-config
description: >
  crc post setup, configure crc monitoring, crc tune
user-invocable: true
metadata:
  version: "1.7.0"
  model-tier: T3
  tags: [openshift, crc, monitoring, configuration, alerts]
---

# CRC Post-Setup Configuration

Apply post-setup configuration to an OpenShift Local (CRC) cluster. This skill combines all one-time tuning that must be re-applied after every `crc delete && crc start` cycle.

## What It Configures

| Area | What | Why |
|------|------|-----|
| **Cluster Monitoring** | Enables the monitoring stack with aggressive Prometheus retention (`24h` / `4GB`) | CRC disables monitoring by default; without retention limits Prometheus fills the VM disk |
| **System Reserved Resources** | Overrides kubelet `--system-reserved` to `memory=1Gi, cpu=500m, ephemeral-storage=1Gi` via a MachineConfig | CRC's default reservation (350Mi memory) is too low and triggers the `SystemMemoryExceedsReservation` alert |
| **User Workload Monitoring** | `enableUserWorkload` is always written. `ENABLE_UWM=true\|false` sets it; when unset, the live value is **preserved** | Needed for user PrometheusRules (e.g. `crc-coo-config incident-simulate`). Preserving it stops a re-run from silently turning UWM off |
| **Alert Silences** | Silences `AlertmanagerReceiversNotConfigured`, `HighOverallControlPlaneMemory` and `etcdDatabaseHighFragmentationRatio` for 1 year; applies AlertRelabelConfigs `sno-drop-high-overall-cp-memory` and `sno-drop-etcd-high-fragmentation` (drop those two before Alertmanager) and AlertingRule `sno-etcd-fragmentation-large` (`etcdDatabaseHighFragmentationLarge`: < 50% in use **and** DB file > 1 GiB, 10m) | No receivers on a dev cluster. `HighOverallControlPlaneMemory`'s 60% threshold assumes 3 control-plane nodes (N-1 headroom); CRC is single-node, so `ExtremelyHighIndividualControlPlaneMemory` (>90% for 45m) stays the real guard. Every CRC boot fragments etcd (write burst ~120 → 227 MiB, then compaction leaves the file < 50% in use) and the etcd operator does not defragment single-node clusters, so the stock alert fires after nearly every boot; the replacement still alerts on real waste, and `etcdDatabaseQuotaLowSpace` / `etcdExcessiveDatabaseGrowth` stay unchanged |
| **Console Banner** | Deletes the `security-notice` ConsoleNotification ("OpenShift Local cluster is for development and testing purposes…") | Every new CRC cluster ships it as a BannerTop; noise on a known dev cluster |

## Specification

| ID | Requirement | Verified by |
|----|-------------|-------------|
| S1 | Part 1: `crc config` `enable-cluster-monitoring=true`; ClusterVersion has no monitoring overrides; other overrides are kept | `--check` Part 1 lines |
| S2 | Part 1: `cluster-monitoring-config` sets Prometheus retention `24h` / `4GB`; Prometheus and `alertmanager-main-0` are Ready | `--check` retention line; apply `✅` lines |
| S3 | Part 1: `enableUserWorkload` is always written. `ENABLE_UWM=true\|false` sets it; when unset, the live value is preserved | `ENABLE_UWM=… --part 1 --check` |
| S4 | Part 2: MachineConfig `99-z-crc-system-reserved-override` exists (memory 1Gi, cpu 500m, ephemeral-storage 1Gi); MachineConfigPool `master` reaches `Updated=True` | `--check` Part 2 line; apply `✅ MachineConfigPool master updated` |
| S5 | Part 3: `AlertmanagerReceiversNotConfigured`, `HighOverallControlPlaneMemory` and `etcdDatabaseHighFragmentationRatio` have active silences; AlertRelabelConfigs `sno-drop-high-overall-cp-memory` and `sno-drop-etcd-high-fragmentation` and AlertingRule `sno-etcd-fragmentation-large` exist; a re-run creates no duplicate | `--check` Part 3 lines |
| S6 | Part 4: ConsoleNotification `security-notice` is absent | `--check` Part 4 line |
| S7 | `--check` changes nothing and prints `DRY_RUN_RESULT=CONVERGED\|PENDING`; after an apply it is CONVERGED | `--check` after apply |

## Rules

Do NOT fabricate or invent command output, status, or results.
Every report MUST come from actual script or command execution.
If a command fails, report the actual error — do not guess.

Do NOT skip steps or combine multiple operations into one step.
Execute each step in order and verify before proceeding.

Do NOT stop CRC (`crcstop`, `crc stop`) while Part 2 reboots the node.

## Workflow

Script: `bash ~/.agents/skills/crc-post-setup-config/scripts/setup.sh [--part N] [--check|--dry-run]`

### Step 1 — Dry-run

```bash
bash ~/.agents/skills/crc-post-setup-config/scripts/setup.sh --check
```

- `DRY_RUN_RESULT=CONVERGED` → report "already configured" and stop.
- `DRY_RUN_RESULT=PENDING` → copy the per-part lines into your reply. Go to Step 2.
- Any other output or a non-zero exit → STOP. Report the output.

### Step 2 — Apply

```bash
bash ~/.agents/skills/crc-post-setup-config/scripts/setup.sh
```

Use `--part N` to apply one part only. Set `ENABLE_UWM=true|false` only when
the user asks to change User Workload Monitoring.
Done when: exit 0 and `✅ Done. No manual restart needed …`. Part 2 can take
up to 20 minutes while the node reboots.

### Step 3 — Confirm convergence

```bash
bash ~/.agents/skills/crc-post-setup-config/scripts/setup.sh --check
```

Done when: `DRY_RUN_RESULT=CONVERGED`.

## Part Details (reference)

`setup.sh` performs every part. Do NOT run the parts by hand unless
`setup.sh` fails and the user asks.

| Part | What `setup.sh` does | Why / notes |
|------|----------------------|-------------|
| 1 — Monitoring | Sets `crc config enable-cluster-monitoring true`; removes **only** the two `unmanaged` ClusterVersion overrides (`Deployment cluster-monitoring-operator`, `ClusterOperator monitoring`) and keeps all others; applies `cluster-monitoring-config` (retention `24h` / `4GB`, small Prometheus/Alertmanager requests, `enableUserWorkload`); waits for the operator, Prometheus, `alertmanager-main-0` and, with UWM on, the user-workload Prometheus | The CRC flag survives `crc delete`; without retention limits Prometheus fills the VM disk |
| 2 — System reserved | Applies MachineConfig `99-z-crc-system-reserved-override` (memory 1Gi, cpu 500m, ephemeral-storage 1Gi; it sorts after CRC's `99-node-sizing-for-crc`); waits up to 20 min for MachineConfigPool `master` `Updated=True` | The MCD reboots the node by itself (verified on OCP 5.0). Do NOT stop CRC during the reboot: `crcstop` force-kills the VM after 420 s and the next start fails on a stale `docker.sock` |
| 3 — Silences | Applies `alert-relabel-configs.yaml` (AlertRelabelConfig drops for `HighOverallControlPlaneMemory` and `etcdDatabaseHighFragmentationRatio`; AlertingRule `sno-etcd-fragmentation-large`); creates 1-year silences for `AlertmanagerReceiversNotConfigured`, `HighOverallControlPlaneMemory` and `etcdDatabaseHighFragmentationRatio`; skips any already active | The drop stops notifications; Prometheus still evaluates the rule, so the silence marks it "Silenced" in the console. Silencing more alerts is a script change; ask the user first |
| 4 — Banner | Deletes ConsoleNotification `security-notice` if present | Every new CRC cluster ships it; re-run after `crc delete` + start |

## Verification

- [ ] `crc config view | grep enable-cluster-monitoring` shows `true`
- [ ] `oc get co monitoring` shows `Available=True` and `Degraded=False`
- [ ] `oc get pods -n openshift-monitoring` shows all pods Running/Ready
- [ ] `oc get prometheus k8s -n openshift-monitoring -o jsonpath='{.spec.retention}'` returns `24h`
- [ ] `oc get prometheus k8s -n openshift-monitoring -o jsonpath='{.spec.retentionSize}'` returns `4GB`
- [ ] `oc get mcp master` shows `UPDATED=True`; node allocatable memory/CPU is capacity − 1Gi / − 500m
- [ ] `SystemMemoryExceedsReservation` alert is `inactive`
- [ ] `oc get consolenotification security-notice` returns NotFound (no console banner)
- [ ] `oc get alertrelabelconfigs.monitoring.openshift.io -n openshift-monitoring` lists `sno-drop-high-overall-cp-memory` and `sno-drop-etcd-high-fragmentation`; `HighOverallControlPlaneMemory` and `etcdDatabaseHighFragmentationRatio` absent from Alertmanager `/api/v2/alerts`
- [ ] `oc get alertingrules.monitoring.openshift.io -n openshift-monitoring sno-etcd-fragmentation-large` exists; Prometheus `/api/v1/rules` lists `etcdDatabaseHighFragmentationLarge` (inactive while the DB file is < 1 GiB)
- [ ] `AlertmanagerReceiversNotConfigured`, `HighOverallControlPlaneMemory` and `etcdDatabaseHighFragmentationRatio` alerts are silenced:
      Active silence visible via `oc exec -n openshift-monitoring alertmanager-main-0 -c alertmanager -- curl -s 'http://localhost:9093/api/v2/silences'`

## Tests

| Test | Spec | Command (`setup.sh` = `bash ~/.agents/skills/crc-post-setup-config/scripts/setup.sh`) | Expected |
|:----:|:----:|---------|----------|
| T1 | S1, S2 | `setup.sh --part 1 --check` | `crc config … =true`, `no ClusterVersion monitoring overrides`, `retention 24h` |
| T2 | S3 | `setup.sh --part 1 --check` (ENABLE_UWM unset) | `User Workload Monitoring: <live value> (preserved …)` |
| T3 | S3 | `ENABLE_UWM=false setup.sh --part 1 --check` while UWM is on | Part 1 reports drift; `DRY_RUN_RESULT=PENDING`; nothing changed |
| T4 | S4 | `setup.sh --part 2 --check`; `oc get mcp master` | `MachineConfig 99-z-crc-system-reserved-override present`; `UPDATED=True` |
| T5 | S5 | `setup.sh --part 3` twice | second run creates no new silence; both ARCs and the AlertingRule `unchanged` |
| T6 | S6 | `setup.sh --part 4 --check` | `no security-notice banner` |
| T7 | S7 | `setup.sh --check` after apply | `DRY_RUN_RESULT=CONVERGED` |
| T8 | — | `setup.sh --part 9` | exit 2 (`Unknown part`) |

## Error Handling

| Situation | Script behaviour | Agent action |
|-----------|------------------|--------------|
| Cluster unreachable | exit 1 | Start CRC / log in; re-run |
| A part fails (patch, rollout, MCP timeout) | `❌` line, later parts still run, final `❌ One or more parts failed`, exit 1 | Report the `❌` lines verbatim. Re-run is safe |
| Part 3 before monitoring exists | `❌ alertmanager-main-0 not found — run Part 1 first` | Run Part 1 |
| Re-run of any part | Idempotent (`✅ no … to remove`, existing silence skipped) | None |
| Unknown option or part | exit 2 (usage) | Fix the command |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| Next `crc start` fails on a stale `~/.crc/machines/crc/docker.sock` | `crcstop` force-killed the VM during the Part 2 reboot | Do not stop CRC during Part 2; use crc-ctl to recover |
| `SystemMemoryExceedsReservation` firing | Part 2 not applied, or MCP `master` not yet updated | `setup.sh --part 2`; wait for `UPDATED=True` |
| User Workload Monitoring turned off after a re-run | Versions before 1.5.0 always wrote `false` | Since 1.5.0 the live value is kept; `ENABLE_UWM=true setup.sh --part 1` |
| Console banner back | New cluster after `crc delete` | `setup.sh --part 4` |
| Prometheus fills the VM disk | Retention config missing | `setup.sh --part 1`; check `retention 24h` |
| `etcdDatabaseHighFragmentationRatio` fires after each CRC start | Part 3 < 1.7.0, or a new cluster: boot write burst fragments etcd, no auto-defrag on single node | `setup.sh --part 3`. To reclaim the space anyway: manual defrag (knowledge `coo-ocp5-observability/coo/crc-baseline-alerts.md`) |
| `etcdDatabaseHighFragmentationLarge` fires | DB file > 1 GiB and < 50% in use: real waste | Manual defrag (same procedure); check what churns etcd if it returns quickly |

## Supporting Files

Skill directory: ~/.agents/skills/crc-post-setup-config

- scripts/setup.sh → entry point: Parts 1–4, `--part N`, `--check` / `--dry-run`
- apply-monitoring-config.sh → load_skill(name: "crc-post-setup-config/apply-monitoring-config.sh")
- apply-system-reserved.sh → load_skill(name: "crc-post-setup-config/apply-system-reserved.sh")
- silence-alerts.sh → load_skill(name: "crc-post-setup-config/silence-alerts.sh")
- alert-relabel-configs.yaml → AlertRelabelConfig drops + AlertingRule `sno-etcd-fragmentation-large` applied by Part 3
- scores.yaml → QOO scores (owned by skill-gen / skill-eval)


## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
