---
name: crc-post-setup-config
description: >
  crc post setup, configure crc monitoring, crc tune, crc max pods
user-invocable: true
metadata:
  version: "1.9.1"
  model-tier: T3
  tags: [openshift, crc, monitoring, configuration, alerts, kubelet]
---

# CRC Post-Setup Configuration

Apply post-setup configuration to an OpenShift Local (CRC) cluster. This skill combines all one-time tuning that must be re-applied after every `crc delete && crc start` cycle.

## What It Configures

| Area | What | Why |
|------|------|-----|
| **Cluster Monitoring** | Enables the monitoring stack with aggressive Prometheus retention (`24h` / `4GB`) | CRC disables monitoring by default; without retention limits Prometheus fills the VM disk |
| **System Reserved Resources** | Overrides kubelet `--system-reserved` to `memory=2Gi, cpu=500m, ephemeral-storage=1Gi` via a MachineConfig (`--system-reserved-memory NGi`, 1–8Gi) | CRC's default reservation (350Mi memory) is too low and triggers the `SystemMemoryExceedsReservation` alert. 1Gi was enough at ~150 pods; at ~270 pods kubelet + crio + ovs use ~1.1 GiB and the alert fires again (seen 2026-12-15) |
| **Kubelet maxPods** | KubeletConfig `crc-max-pods` sets `maxPods` to **350** (`--max-pods N`, 100–500). Applied in Part 2 together with the system-reserved MachineConfig while the `master` pool is paused, so both share **one** reboot | The kubelet default is 250 and `crc config` has no maxPods setting. A loaded CRC (monitoring, logging, ODF/MCG, GitOps, Pipelines…) sits near 250 pods; ACM + MCE add ~60, and new pods fail with `Too many pods` |
| **User Workload Monitoring** | `enableUserWorkload` is always written. `ENABLE_UWM=true\|false` sets it; when unset, the live value is **preserved** | Needed for user PrometheusRules (e.g. `crc-coo-config incident-simulate`). Preserving it stops a re-run from silently turning UWM off |
| **Alert Silences** | Silences `AlertmanagerReceiversNotConfigured`, `HighOverallControlPlaneMemory` and `etcdDatabaseHighFragmentationRatio` for 1 year; applies AlertRelabelConfigs `sno-drop-high-overall-cp-memory` and `sno-drop-etcd-high-fragmentation` (drop those two before Alertmanager) and AlertingRule `sno-etcd-fragmentation-large` (`etcdDatabaseHighFragmentationLarge`: < 50% in use **and** DB file > 1 GiB, 10m) | No receivers on a dev cluster. `HighOverallControlPlaneMemory`'s 60% threshold assumes 3 control-plane nodes (N-1 headroom); CRC is single-node, so `ExtremelyHighIndividualControlPlaneMemory` (>90% for 45m) stays the real guard. Every CRC boot fragments etcd (write burst ~120 → 227 MiB, then compaction leaves the file < 50% in use) and the etcd operator does not defragment single-node clusters, so the stock alert fires after nearly every boot; the replacement still alerts on real waste, and `etcdDatabaseQuotaLowSpace` / `etcdExcessiveDatabaseGrowth` stay unchanged |
| **Console Banner** | Deletes the `security-notice` ConsoleNotification ("OpenShift Local cluster is for development and testing purposes…") | Every new CRC cluster ships it as a BannerTop; noise on a known dev cluster |

## Specification

| ID | Requirement | Verified by |
|----|-------------|-------------|
| S1 | Part 1: `crc config` `enable-cluster-monitoring=true`; ClusterVersion has no monitoring overrides; other overrides are kept | `--check` Part 1 lines |
| S2 | Part 1: `cluster-monitoring-config` sets Prometheus retention `24h` / `4GB`; Prometheus and `alertmanager-main-0` are Ready | `--check` retention line; apply `✅` lines |
| S3 | Part 1: `enableUserWorkload` is always written. `ENABLE_UWM=true\|false` sets it; when unset, the live value is preserved | `ENABLE_UWM=… --part 1 --check` |
| S4 | Part 2: MachineConfig `99-z-crc-system-reserved-override` exists (memory N, default 2Gi; cpu 500m; ephemeral-storage 1Gi), the running kubelet reports that memory (configz), and MachineConfigPool `master` reaches `Updated=True` | `--check` Part 2 lines; apply `✅ MachineConfigPool master updated` |
| S8 | Part 2: KubeletConfig `crc-max-pods` has `maxPods` = N (default 350) and the running kubelet reports it (`/api/v1/nodes/<node>/proxy/configz`) | `--check` Part 2 lines |
| S9 | Part 2: when a change is needed, the `master` pool is paused, both objects applied, the pool unpaused once the rendered config holds both → one reboot. A pool paused by someone else is not touched; the pool is unpaused on any failure | apply output; `oc get mcp master -o jsonpath='{.spec.paused}'` = `false` |
| S10 | Part 2: if the API stays down ≥ 5 min after the reboot, exit 3 with an instruction for the **user** to run `crcstop && crcstart`; parts 3–4 are skipped. A maxPods below the node's pod count + 20 is refused, and so is a systemReserved memory that leaves pod memory requests above 95% of the new allocatable | exit code 3; `--max-pods 120` → `❌ maxPods … < … pods`; `❌ memory requests …` |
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

Do NOT run `crcstart`, `crcstop`, `crc start/stop` or virsh yourself. When the
script exits 3 (API down after the reboot), stop and ask the user to run
`crcstop` then `crcstart` by hand (a plain `crc start` does nothing on a running
VM); re-run `setup.sh --part 2` after they confirm.

## Workflow

Script: `bash ~/.agents/skills/crc-post-setup-config/scripts/setup.sh [--part N] [--max-pods N] [--system-reserved-memory NGi] [--check|--dry-run]`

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
the user asks to change User Workload Monitoring. Use `--max-pods N` only when
the user asks for a different pod limit (default 350).
Done when: exit 0 and `✅ Done.` Part 2 can take up to 20 minutes while the
node reboots; run it with a long tool timeout.

- Exit 3 (`⏸️ Waiting for the user: run crcstop && crcstart`) → STOP. Ask the user to run
  `crcstop` then `crcstart`. After they confirm, run `setup.sh --part 2` (it applies nothing
  and only confirms the pool), then `setup.sh --part 3` and `--part 4`.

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
| 2 — Kubelet (system reserved + maxPods) | Refuses a maxPods below the node's pod count + 20, and a systemReserved memory that would push pod memory requests above 95% of allocatable. If MachineConfig `99-z-crc-system-reserved-override` (memory 2Gi or `--system-reserved-memory`, cpu 500m, ephemeral-storage 1Gi; sorts after CRC's `99-node-sizing-for-crc`) and KubeletConfig `crc-max-pods` already match: no change, no reboot. Otherwise pauses pool `master`, runs `apply-system-reserved.sh` and `apply-max-pods.sh`, waits for a **new** rendered config that lists both (the KubeletConfig becomes `99-master-generated-kubelet`), unpauses, and waits up to 20 min for `Updated=True` | The MCD reboots the node once. **kubelet and crio are disabled at boot on this CRC image** (only `crc start` starts them), so the API may stay down after the reboot: after 5 min of downtime the script exits 3 and the user runs `crcstart` (it reconciles through `crc start`). Do NOT stop CRC during the reboot: `crcstop` force-kills the VM after 420 s and the next start fails on a stale `docker.sock` |
| 3 — Silences | Applies `alert-relabel-configs.yaml` (AlertRelabelConfig drops for `HighOverallControlPlaneMemory` and `etcdDatabaseHighFragmentationRatio`; AlertingRule `sno-etcd-fragmentation-large`); creates 1-year silences for `AlertmanagerReceiversNotConfigured`, `HighOverallControlPlaneMemory` and `etcdDatabaseHighFragmentationRatio`; skips any already active | The drop stops notifications; Prometheus still evaluates the rule, so the silence marks it "Silenced" in the console. Silencing more alerts is a script change; ask the user first |
| 4 — Banner | Deletes ConsoleNotification `security-notice` if present | Every new CRC cluster ships it; re-run after `crc delete` + start |

## Verification

- [ ] `crc config view | grep enable-cluster-monitoring` shows `true`
- [ ] `oc get co monitoring` shows `Available=True` and `Degraded=False`
- [ ] `oc get pods -n openshift-monitoring` shows all pods Running/Ready
- [ ] `oc get prometheus k8s -n openshift-monitoring -o jsonpath='{.spec.retention}'` returns `24h`
- [ ] `oc get prometheus k8s -n openshift-monitoring -o jsonpath='{.spec.retentionSize}'` returns `4GB`
- [ ] `oc get mcp master` shows `UPDATED=True` and `spec.paused` is `false`; node allocatable memory/CPU is capacity − (2Gi + 100Mi eviction) / − 500m
- [ ] `oc get --raw /api/v1/nodes/crc/proxy/configz | jq .kubeletconfig.maxPods` returns `350` (or the `--max-pods` value); `oc get node crc -o jsonpath='{.status.allocatable.pods}'` matches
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
| T9 | S8 | `setup.sh --part 2 --check`; then `setup.sh --part 2` | `KubeletConfig crc-max-pods maxPods 350`, `kubelet configz maxPods 350`; apply prints `already as desired (no reboot)` and the rendered config name is unchanged |
| T10 | S10 | `setup.sh --part 2 --max-pods 120`; `setup.sh --max-pods 600 --check` | `❌ maxPods 120 < … pods` exit 1, pool never paused; `Invalid --max-pods` exit 2 |
| T11 | S9, S10 | fake `oc` (API down after unpause, `API_DOWN_MAX=6`); fake `oc apply` failure | exit 3 with the `crcstop && crcstart` instruction, pool unpaused; on apply failure the pool is unpaused and exit 1 |
| T12 | S4, S10 | `setup.sh --part 2 --check` (2Gi default); `--system-reserved-memory 8Gi --check`; `--system-reserved-memory 9Gi --check` | `kubelet configz systemReserved memory 2Gi` and the `ℹ️ memory requests …Mi fit` line; `⚠️ … exceed 95%` if 8Gi does not fit; `Invalid --system-reserved-memory` exit 2 |

## Error Handling

| Situation | Script behaviour | Agent action |
|-----------|------------------|--------------|
| Cluster unreachable | exit 1 | Start CRC / log in; re-run |
| A part fails (patch, rollout, MCP timeout) | `❌` line, later parts still run, final `❌ One or more parts failed`, exit 1 | Report the `❌` lines verbatim. Re-run is safe |
| Part 3 before monitoring exists | `❌ alertmanager-main-0 not found — run Part 1 first` | Run Part 1 |
| Re-run of any part | Idempotent (`✅ no … to remove`, existing silence skipped) | None |
| Unknown option or part, `--max-pods` outside 100–500, `--system-reserved-memory` outside 1Gi–8Gi | exit 2 (usage) | Fix the command |
| systemReserved memory leaves pod requests > 95% of allocatable | `❌ memory requests …Mi > 95% of allocatable …Mi`, exit 1, nothing changed | Use a smaller `--system-reserved-memory` or remove workloads |
| API down ≥ 5 min after the Part 2 reboot | `❌ API down …`, `⏸️ Waiting for the user`, exit 3; parts 3–4 skipped | Ask the user to run `crcstop` then `crcstart`; then `setup.sh --part 2`, `--part 3`, `--part 4` |
| `--max-pods` below pods on the node + 20 | `❌ maxPods … would stay Pending`, exit 1, nothing changed | Use a larger value |
| Pool `master` already paused by someone else | `❌ … already paused (not by this skill)`, exit 1 | Ask the user why it is paused; unpause only with their OK |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| Next `crc start` fails on a stale `~/.crc/machines/crc/docker.sock` | `crcstop` force-killed the VM during the Part 2 reboot | Do not stop CRC during Part 2; use crc-ctl to recover |
| API down after a MachineConfig reboot (`crc status`: `Unreachable`; SSH shows kubelet/crio `inactive`, `disabled`) | This CRC image starts kubelet/crio only on a cold `crc start`; an MCD reboot does not, and `crc start` does nothing on a running VM (`crc status` still exits 0) | Ask the user to run `crcstop` then `crcstart` (seen 2026-12-16). Never `systemctl start` by hand, never restart at VM level |
| Pods Pending with `0/1 nodes are available: 1 Too many pods` | Node at the kubelet pod limit (default 250) | `setup.sh --part 2` (maxPods 350) or `--max-pods N`; check with `oc get node crc -o jsonpath='{.status.allocatable.pods}'` |
| `SystemMemoryExceedsReservation` firing | Part 2 not applied, MCP `master` not yet updated, or the reservation is too small for the pod count (`system.slice` RSS > 95% of capacity − allocatable; kubelet + crio grow with pods) | `setup.sh --part 2 --check` shows the live systemReserved memory. Below 2Gi → `setup.sh --part 2` (one reboot; the user runs `crcstart` if the API stays down). Still firing at 2Gi → `--system-reserved-memory 3Gi` |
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
- apply-max-pods.sh → KubeletConfig `crc-max-pods` (maxPods, default 350), called by Part 2
- silence-alerts.sh → load_skill(name: "crc-post-setup-config/silence-alerts.sh")
- alert-relabel-configs.yaml → AlertRelabelConfig drops + AlertingRule `sno-etcd-fragmentation-large` applied by Part 3
- scores.yaml → QOO scores (owned by skill-gen / skill-eval)


## Related Skills

- `crc-cmd` — installs the user's `crcstart` / `crcstop` wrappers. The user runs them; agents do not.
- `crc-ctl` — CRC start/stop/cleanup reference (user-run).
- `crc-status` — cluster health after Part 2.

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
