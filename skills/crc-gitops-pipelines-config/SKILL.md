---
name: crc-gitops-pipelines-config
description: >
  install gitops crc, install pipelines crc, gitops pipelines status, gitops pipelines infra placement, revert gitops pipelines placement
argument-hint: "[--check] [--infra-placement|--revert-placement]"
compatibility: "CRC (OpenShift Local) 5.0 single node, jq, ~45 free pod slots"
metadata:
  author: agentfs
  version: "1.1.0"
  model-tier: T3
  tags: [openshift, crc, gitops, argocd, pipelines, tekton, console-plugin, placement]
user-invocable: true
disable-model-invocation: false
---

# CRC GitOps + Pipelines Configuration

Install Red Hat OpenShift GitOps (Argo CD) and Red Hat OpenShift Pipelines (Tekton) on a
single-node CRC cluster with Automatic approval, and turn on their console plugins so the
**GitOps** and **Pipelines** menus appear. Optionally pin operator and operand pods to infra
nodes the way the 6-node SOP does (PL-08 GitopsService `runOnInfra`, PL-09 TektonConfig
nodeSelector). Use it for a working CI/CD stack on CRC or to test those placement settings.
The skill exists because a CLI install (Subscription YAML) never enables console plugins, the
Pipelines operator must reuse the single OperatorGroup in `openshift-operators`, and a server
dry-run fails until the GitOps operator namespace exists.

## Overview

| Property | Value |
|----------|-------|
| **Version** | 1.0.0 |
| **Trigger** | `hey install gitops crc`, `hey install pipelines crc`, `hey gitops pipelines status` |
| **Dependencies** | `jq`; `oc` logged in as kubeadmin; optional `crc-acm-config` shares the infra node label |
| **Footprint** | ~30 pods (8 openshift-gitops, 18 openshift-pipelines, operators) |

## Specification

| ID | Capability | Verifiable By |
|:--:|-----------|---------------|
| S1 | GitOps: namespace `openshift-gitops-operator`, AllNamespaces OperatorGroup only when none exists, Subscription (package default channel or `GITOPS_CHANNEL`), Automatic; CSV Succeeded (found by OLM label) | `--check` `GitOps CSV … Succeeded` |
| S2 | Pipelines: Subscription in `openshift-operators` using its single existing OperatorGroup (never adds one); CSV Succeeded; TektonConfig `config` Ready | `--check` `Pipelines CSV … Succeeded`, `TektonConfig config Ready` |
| S3 | Console plugins `gitops-plugin` and `pipelines-console-plugin` are in `consoles.operator.openshift.io` `spec.plugins`, appended with a JSON patch (other plugins untouched) | `--check` `console plugin … enabled` |
| S4 | `--infra-placement`: node label, both Subscriptions with infra nodeSelector + tolerations, GitopsService `runOnInfra` + infra nodeSelector (reaches `gitops-plugin`, R13) + tolerations, TektonConfig nodeSelector + tolerations; audit shows no gaps | `--check --infra-placement` → CONVERGED |
| S5 | `--revert-placement`: removes S4; removes the node label only when no live pod selects it | `--check --revert-placement` → CONVERGED; ⚠️ line names the namespaces that keep the label |
| S6 | `--check` changes nothing and prints `DRY_RUN_RESULT=CONVERGED\|PENDING` | exit 0 + result line |

## Rules

Do NOT fabricate command output, status, or results. Every report MUST come from script output.

Do NOT run `crcstart`, `crcstop`, `crc start/stop` or virsh. When CRC must start or stop, ask the user.

Do NOT create an OperatorGroup in `openshift-operators`.

Do NOT edit `spec.plugins` with a merge patch. A merge patch replaces the whole list and disables every other plugin.

Do NOT remove the infra node label by hand. Use `--revert-placement`.

## Prerequisites

- CRC running and `oc` logged in as kubeadmin.
- ~45 free pod slots (`oc get node crc -o jsonpath='{.status.allocatable.pods}'` minus running pods). Raise maxPods with `crc-post-setup-config` if needed.

## Workflow

Script: `bash ~/.agents/skills/crc-gitops-pipelines-config/scripts/setup.sh [--check|--dry-run] [--infra-placement|--revert-placement]`

### Step 1 — Dry-run

Pass the same placement flag you will use in Step 2.

```bash
bash ~/.agents/skills/crc-gitops-pipelines-config/scripts/setup.sh --check
```

- `DRY_RUN_RESULT=CONVERGED` → report "already configured" and stop.
- `DRY_RUN_RESULT=PENDING` → copy the ⏳ lines into your reply. Go to Step 2.
- Any other output or a non-zero exit → STOP. Report the output.

### Step 2 — Apply

```bash
bash ~/.agents/skills/crc-gitops-pipelines-config/scripts/setup.sh [--infra-placement|--revert-placement]
```

- Expect 5–10 min for a fresh install.
- Expect ~2 min for a placement change.
- Exit 1 → match the `❌` line in Troubleshooting. If nothing matches, report the output verbatim.
- Output line `console plugins enabled` → tell the user to reload the console in the browser.

### Step 3 — Confirm

```bash
bash ~/.agents/skills/crc-gitops-pipelines-config/scripts/setup.sh --check [--infra-placement|--revert-placement]
```

Done when: `DRY_RUN_RESULT=CONVERGED`.

## Output Contract

Section headers `=== Operators | Operands | Console plugins | Placement ===`, one `✅` / `⏳` /
`❌` / `⚠️` / `ℹ️` line per object, then `✅ Done.` or `❌ Not complete …`. `--check` ends with
`DRY_RUN_RESULT=CONVERGED|PENDING`. Audit gaps print as
`<ns>  <Kind>/<owner>  sel=Y|n  tol-master=Y|n  tol-cp=Y|n  <phase>`.

## Gotchas

- **No console menu after a CLI install:** OLM never enables plugins. The OperatorHub page does so only when the installer leaves "Console plugin: Enable" on. The CSVs declare the plugins in the `console.openshift.io/plugins` annotation.
- **OperatorGroup in `openshift-operators`:** the namespace already has `global-operators`. A second OperatorGroup causes `TooManyOperatorGroups` and stops every CSV there (Skupper, Pipelines, …).
- **Server dry-run of the Subscription fails** with `namespaces "openshift-gitops-operator" not found` until the namespace exists; the script creates it first.
- **Operator pods vs operands:** GitopsService/TektonConfig place only operands. The operator pods (`openshift-gitops-operator-controller-manager`, `openshift-pipelines-operator`, `tekton-operator-webhook`) follow the Subscription `config.nodeSelector`.
- **Shared node label:** `crc-acm-config --infra-placement` uses the same `node-role.kubernetes.io/infra` label. Revert removes it only after both skills' pods stop selecting it.

## Error Handling

| Script | Idempotent | On Failure |
|--------|:----------:|------------|
| `scripts/setup.sh` | ✅ | Safe to re-run. The script creates objects only when absent and appends plugins only when missing |
| `scripts/setup.sh --check` | ✅ (read-only) | Never modifies state |
| `scripts/placement-audit.sh` | ✅ (read-only) | Exit 1 only when `oc`/`jq` fail |

| Step | On exit 1 |
|:----:|-----------|
| Operators | OperatorGroup count error → ask the user; CSV timeout → `oc get csv,installplan -n <ns>` and report |
| Operands | `TektonConfig config not Ready` → report the `status` of `oc get tektonconfig config -o yaml` |
| Console plugins | `ConsolePlugin … not created` → `oc get consoleplugins` and report |
| Placement | Gap lines → report them; do not patch pods by hand |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| No GitOps / Pipelines menu | Plugin not in `spec.plugins`, or browser not reloaded | `setup.sh`; reload the browser |
| `❌ openshift-operators has N OperatorGroups` | Extra OperatorGroup added by hand | Ask the user; keep only `global-operators` |
| Pods Pending `Too many pods` | Node at maxPods | `crc-post-setup-config` `setup.sh --part 2 [--max-pods N]` |
| `⚠️ node label … kept` after revert | ACM (or other) pods still select infra | `crc-acm-config --revert-placement`, then re-run |
| Pods Pending `didn't match Pod's node affinity/selector` | Infra label removed while placement is on | Re-run `setup.sh --infra-placement` (re-labels) or revert placement first |

## Tests

| Test | Spec | Command (`setup.sh` = `bash ~/.agents/skills/crc-gitops-pipelines-config/scripts/setup.sh`) | Expected |
|:----:|:----:|---------|----------|
| T1 | S1–S3, S6 | `setup.sh --check` on an installed stack | five ✅ install lines, `DRY_RUN_RESULT=CONVERGED` |
| T2 | S4 | `setup.sh --check --infra-placement` before / after `setup.sh --infra-placement` | PENDING (Subscription nodeSelector + operator pod gaps) → CONVERGED, `no gaps` |
| T3 | S5 | `setup.sh --check --revert-placement` while infra is on | PENDING; ℹ️ line lists the namespaces selecting the label |
| T4 | — | `setup.sh --x` | exit 2 |
| T5 | S5 | `setup.sh --revert-placement`, then `--check --revert-placement` | CONVERGED. Not yet run live on CRC (the user keeps infra placement on) |
| T6 | S3 | Fresh cluster without the plugins: `setup.sh` | `console plugins enabled: gitops-plugin, pipelines-console-plugin`. The same JSON patch ran live on CRC on 2026-12-15 (15 → 17 plugins) |

## Related Skills

- `crc-acm-config` — ACM/MCE with the same `--infra-placement` model and node label.
- `crc-post-setup-config` — maxPods.
- `crc-status` — overall cluster health.

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
