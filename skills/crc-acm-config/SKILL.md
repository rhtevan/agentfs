---
name: crc-acm-config
description: >
  install acm crc, configure acm crc, acm crc status, acm infra placement, revert acm placement, fix acm addon csr
argument-hint: "[--check] [--infra-placement|--revert-placement] [--wait-secs N]"
compatibility: "CRC (OpenShift Local) 5.0 single node, maxPods ≥ 310, jq, ~8 GiB guest RAM headroom"
metadata:
  author: agentfs
  version: "1.2.0"
  model-tier: T3
  tags: [openshift, crc, acm, mce, hypershift, search, placement]
user-invocable: true
disable-model-invocation: false
---

# CRC ACM Configuration

Install Red Hat Advanced Cluster Management (ACM) with its multicluster engine (MCE) on a
single-node CRC cluster, and optionally pin every ACM/MCE/addon pod to infra nodes the way the
6-node SOP does. Use it to get a working ACM hub on CRC (console, Search, policies, HyperShift
APIs) or as a test bed for placement settings before they go to real hardware. The skill exists
because a plain install on CRC hits four non-obvious traps: the 250-pod kubelet limit, a
channel name that changed with OCP 5.0, Search running on `emptyDir`, and local-cluster addon
agents that ignore the MultiClusterHub (MCH) tolerations. It also carries the validated fix for the addon CSR-cap
deadlock that an MCE auto-upgrade can cause (hypershift-addon agent stuck in `ContainerCreating`).

## Overview

| Property | Value |
|----------|-------|
| **Version** | 1.2.0 |
| **Trigger** | `hey install acm crc`, `hey acm crc status`, `hey acm infra placement`, `hey fix acm addon csr` |
| **Dependencies** | `crc-post-setup-config` ≥ 1.8.0 (maxPods 350); `jq`; `oc` logged in as kubeadmin |
| **Footprint** | ~60 pods (ACM + MCE, `availabilityConfig: Basic`), ~6–8 GiB guest RAM |

## Specification

| ID | Capability | Verifiable By |
|:--:|-----------|---------------|
| S1 | Subscription `advanced-cluster-management` (channel = package default, or `ACM_CHANNEL`), Automatic; OperatorGroup created only when the namespace has none; CSV found by OLM label | `--check` `ACM CSV … Succeeded` |
| S2 | MultiClusterHub `multiclusterhub` (Basic, master/control-plane/infra tolerations) reaches `Running` | `--check` `MultiClusterHub Running` |
| S3 | Search DB on a PVC of the default StorageClass (`<sc>-search`, `SEARCH_SIZE` 10Gi), Bound | `--check` `Search DB on PVC … (Bound)` |
| S4 | Preflight refuses to install with pod headroom < `MIN_FREE_PODS` (70) or a tripped host memory guard (PSI full avg60 > 10 %, zram data > 25 GiB); nothing changes | `PSI_MAX=0 setup.sh` → `❌ host memory guard tripped`, exit 1 |
| S5 | `--infra-placement`: node label, Subscription + MCH nodeSelector, hypershift ADC nodePlacement, ADC `crc-infra-placement` referenced by every local-cluster addon except hypershift-addon; namespace `multicluster-engine` node-selector `node-role.kubernetes.io/infra=` (unset or empty only) + `hcp-cli-download` pod recycled; audit shows no unexpected gaps | `--check --infra-placement` → CONVERGED |
| S6 | `--revert-placement`: removes S5 in reverse order; removes the node label only when no live pod selects it | `--check --revert-placement` → CONVERGED; ⚠️ line names the namespaces that keep the label |
| S7 | `--check` changes nothing and prints `DRY_RUN_RESULT=CONVERGED\|PENDING` | exit 0 + result line |
| S8 | `fix-addon-csr.sh --check` classifies an addon as healthy (CONVERGED), CSR-cap deadlock (PENDING) or other fault (UNKNOWN, exit 1) and changes nothing | `scripts/tests/fix-addon-csr.test.sh` S1, S3, S6 |
| S9 | `fix-addon-csr.sh` deletes the addon's CSRs only for a deadlock with exactly one hub manager running, then waits for Secret + `ClusterCertificateRotated=True` + agent rollout | test S1, S2, S4; live 2026-12-21 |

## Rules

Do NOT fabricate command output, status, or results. Every report MUST come from script output.

Do NOT run `crcstart`, `crcstop`, `crc start/stop` or virsh. When CRC must start or stop, ask the user.

Do NOT delete the MultiClusterHub or the ACM Subscription without the user's explicit approval for that action.

Do NOT create a second OperatorGroup in `open-cluster-management`.

Do NOT remove the infra node label by hand. Use `--revert-placement`.

Do NOT delete CSRs by hand. Run `fix-addon-csr.sh` without `--check` only after `--check` prints `DRY_RUN_RESULT=PENDING` and the user approves the CSR delete.

## Prerequisites

- CRC running and `oc` logged in as kubeadmin.
- maxPods ≥ 310: run `crc-post-setup-config` (`setup.sh --part 2`, default 350) first.
- Default StorageClass present (`crc-csi-hostpath-provisioner` on CRC).

## Workflow

Script: `bash ~/.agents/skills/crc-acm-config/scripts/setup.sh [--check|--dry-run] [--infra-placement|--revert-placement] [--wait-secs N]`

### Step 1 — Dry-run

Pass the same placement flag you will use in Step 2.

```bash
bash ~/.agents/skills/crc-acm-config/scripts/setup.sh --check
```

- `DRY_RUN_RESULT=CONVERGED` → report "already configured" and stop.
- `DRY_RUN_RESULT=PENDING` → copy the ⏳ lines into your reply. Go to Step 2.
- Any other output or a non-zero exit → STOP. Report the output.

### Step 2 — Apply

```bash
bash ~/.agents/skills/crc-acm-config/scripts/setup.sh [--infra-placement|--revert-placement]
```

- A fresh install takes 15–25 min. If your tool call limit is shorter, pass `--wait-secs 100` and re-run until `✅ Done.`
- Exit 1 with `⏳ IN PROGRESS` → re-run the same command. It is idempotent.
- Exit 1 with `❌` → match the line in Troubleshooting. If nothing matches, report the output verbatim.

### Step 3 — Confirm

```bash
bash ~/.agents/skills/crc-acm-config/scripts/setup.sh --check [--infra-placement|--revert-placement]
```

Done when: `DRY_RUN_RESULT=CONVERGED`.

### Addon CSR deadlock (addon agent stuck in `ContainerCreating`)

Use when an addon agent pod waits on a missing `<addon>-hub-kubeconfig` Secret, typically right after an
ACM/MCE auto-upgrade. Root cause and evidence: [references/addon-csr-deadlock.md](references/addon-csr-deadlock.md).
Also run the `--check` after every CRC start and every ACM/MCE upgrade. The user keeps OLM auto-upgrade on.

1. Diagnose: `bash ~/.agents/skills/crc-acm-config/scripts/fix-addon-csr.sh --check [--addon NAME]` (default `hypershift-addon`).
   - `DRY_RUN_RESULT=CONVERGED` → report healthy. Copy any `⚠️ close to the cap` line into your reply and stop.
   - `DRY_RUN_RESULT=PENDING` with `⏳ CSR-cap deadlock` → copy the lines into your reply. Ask the user to approve the CSR delete.
   - `⏳ N …-manager pods running` → an upgrade rollout is in progress. Wait 1–2 min and repeat step 1.
   - `DRY_RUN_RESULT=UNKNOWN` → a different fault. Report the output and the suggested `oc logs` line. Do not delete anything.
2. Fix (after approval): `bash ~/.agents/skills/crc-acm-config/scripts/fix-addon-csr.sh [--addon NAME]`.
3. Done when the script prints `✅ Done.` and a repeat `--check` prints `DRY_RUN_RESULT=CONVERGED`.

## Output Contract

Section headers `=== Preflight | Operator | MultiClusterHub | Search DB | Infra placement | Node label ===`,
one `✅` / `⏳` / `❌` / `⚠️` / `ℹ️` line per object, then `✅ Done.` or `❌ Not complete …`.
`--check` ends with `DRY_RUN_RESULT=CONVERGED|PENDING`. Placement audit gaps print as
`<ns>  <Kind>/<owner>  sel=Y|n  tol-master=Y|n  tol-cp=Y|n  <phase>`.
`fix-addon-csr.sh` prints `=== ACM addon CSR check: <cluster>/<addon> ===`, one ℹ️ line (namespace, agent ID, CSR count/cap),
✅/❌/⏳ lines for Secret and agent Deployments, a classification line, then `DRY_RUN_RESULT=…` (`--check`) or `✅ Done.`.

## Gotchas

- **Channel:** the OCP 5.0 catalog names ACM channels after the platform (`release-5.0`); `release-2.16` does not exist there. The script uses the package default channel.
- **Pod limit:** ACM + MCE Basic adds ~60 pods. At the default maxPods 250, MCH stays `Installing` with `0/1 nodes are available: 1 Too many pods`.
- **MCH phase lags:** the MCH operator re-evaluates every 5 min. After a nodeSelector change MCH shows `Pending` with all 24 components healthy until the next reconcile.
- **Search on emptyDir:** the default Search DB loses its index on every pod restart. The PVC switch wipes the current index once; collectors rebuild it in minutes.
- **hostpath PV is `Retain`:** deleting the `<sc>-search` PVC leaves the PV and its data on the CRC disk.
- **Local-cluster addons:** application-manager, cert-policy-controller, cluster-proxy, config-policy-controller, governance-policy-framework, work-manager get the infra nodeSelector from the ManagedCluster but only `infra`/`dedicated` tolerations; managed-serviceaccount gets neither. On hardware with tainted masters they would stay Pending or land on workers. The ADC referenced from each ManagedClusterAddOn fixes both; it survives MCH reconciles.
- **Expected audit exceptions:** Jobs only. `multicluster-engine-operator` gets the MCH nodeSelector through the MCE Subscription, but only on the MCH 5-min reconcile, so an audit right after the MCH patch can show it briefly. `hcp-cli-download` has no placement API; the `multicluster-engine` namespace node-selector covers it (R11, 2026-12-16).
- **Search placement:** the Search CR inherits nodeSelector and tolerations from MCH; no Search patch is needed.
- **hypershift-addon CSRs:** the hub manager picks a random agent ID on every start, so each CRC start adds one CSR. An MCE upgrade briefly runs two managers that flip the ID, adding several more. At 10 CSRs the klusterlet stops requesting certificates and the agent Secret is never rewritten. Fix with `fix-addon-csr.sh` (2026-12-21).

## Error Handling

| Script | Idempotent | On Failure |
|--------|:----------:|------------|
| `scripts/setup.sh` | ✅ | Safe to re-run. The script creates each object only when absent and patches it only when different |
| `scripts/setup.sh --check` | ✅ (read-only) | Never modifies state |
| `scripts/placement-audit.sh` | ✅ (read-only) | Exit 1 only when `oc`/`jq` fail |
| `scripts/fix-addon-csr.sh` | ✅ | Deletes CSRs only for the deadlock with one manager running. Re-run after `⏳`; `❌ Not converged` → report the klusterlet log |
| `scripts/tests/fix-addon-csr.test.sh` | ✅ (offline) | Fake `oc`; never touches the cluster |

| Step | On exit 1 |
|:----:|-----------|
| Preflight | Fix the named limit (maxPods, host memory); re-run |
| Operator | `TooManyOperatorGroups` → ask the user which OperatorGroup to delete; CSV timeout → `oc get csv,installplan -n open-cluster-management` and report |
| MultiClusterHub | `⏳ IN PROGRESS` → re-run; memory guard tripped → stop and report |
| Search DB | `PVC … absent` → `oc get pvc,events -n open-cluster-management` and report |
| Infra placement | Gap lines → report them; do not patch pods by hand |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `❌ pod headroom … < 70` | maxPods 250 or a full node | `crc-post-setup-config`: `setup.sh --part 2 [--max-pods N]` (one reboot) |
| `❌ host memory guard tripped` | Host PSI full > 10 % or zram data > 25 GiB | Close host apps; wait; re-run. Do not raise the thresholds without the user's OK |
| MCH `Installing`, events `Too many pods` | Node at maxPods | Same as the first row |
| MCH `Pending`, all components healthy | 5-min reconcile lag after a change | Wait ≤ 5 min; re-run `--check` |
| `⚠️ addon X already references '…'` | Another ADC on that addon | Ask the user; the script leaves it unchanged |
| `⚠️ node label … kept` after revert | GitOps/Pipelines (or other) pods still select infra | Revert their placement first (`crc-gitops-pipelines-config --revert-placement`), then re-run |
| Search empty right after the PVC switch | Index rebuilding | Wait a few minutes |
| Addon agent `ContainerCreating`, `secret "<addon>-hub-kubeconfig" not found`, `too many csr` | CSR-cap deadlock after an MCE upgrade | Workflow → Addon CSR deadlock (`fix-addon-csr.sh`) |

## Teardown (reference, user-approved only)

Not scripted and not tested on CRC. Ask the user before each delete. Deleting the MCH takes
10+ minutes (finalizers remove MCE, hub components and the local-cluster).

```bash
oc delete mch multiclusterhub -n open-cluster-management --wait=false
oc get mch -n open-cluster-management -w            # until gone
oc delete sub advanced-cluster-management -n open-cluster-management
oc delete csv -n open-cluster-management -l operators.coreos.com/advanced-cluster-management.open-cluster-management
oc delete pvc crc-csi-hostpath-provisioner-search -n open-cluster-management   # PV stays (Retain)
```

## Tests

| Test | Spec | Command (`setup.sh` = `bash ~/.agents/skills/crc-acm-config/scripts/setup.sh`) | Expected |
|:----:|:----:|---------|----------|
| T1 | S1–S3, S7 | `setup.sh --check` on an installed hub | three ✅ install lines, `DRY_RUN_RESULT=CONVERGED` |
| T2 | S5 | `setup.sh --infra-placement --check` before / after `setup.sh --infra-placement` | PENDING with ⏳ per missing object → CONVERGED, `no unexpected gaps` |
| T3 | S4 | `PSI_MAX=0 ZRAM_MAX_GIB=1 setup.sh` | `❌ host memory guard tripped`, exit 1, nothing changed |
| T4 | S6 | `setup.sh --check --revert-placement` while infra is on | PENDING; ℹ️ line lists namespaces that select the label |
| T5 | — | `setup.sh --bogus`; `setup.sh --wait-secs x` | exit 2 |
| T6 | S6 | `setup.sh --revert-placement`, then `--check --revert-placement` | CONVERGED. Not yet run live on CRC (the user keeps infra placement on) |
| T7 | S8, S9 | `bash ~/.agents/skills/crc-acm-config/scripts/tests/fix-addon-csr.test.sh` | `9 passed, 0 failed` (2026-12-21) |
| T8 | S8, S9 | Live: `fix-addon-csr.sh --check` on a deadlocked addon → apply → `--check` | PENDING → `✅ Done.` → CONVERGED. Fix confirmed on CRC 2026-12-21 with the same `oc delete csr -l …`. Script `--check` CONVERGED on the healed cluster |

## Related Skills

- `crc-post-setup-config` — maxPods (Part 2) before the first install.
- `crc-gitops-pipelines-config` — GitOps and Pipelines, same `--infra-placement` model and node label.
- `crc-status` — overall cluster health.

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
