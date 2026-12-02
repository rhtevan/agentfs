---
name: crc-ols-agents-demo
description: >
  prep agentic ols, trigger agentic ols, review agentic ols,
  approve agentic ols, revise agentic ols, deny agentic ols,
  agentic ols status, reset agentic ols, teardown agentic ols
argument-hint: "<stage> [args] [--dry-run]"
compatibility: "CRC with OpenShift 5.0.x, lightspeed-operator v2.0.1, crc-ols chat configured with a google-anthropic provider"
metadata:
  author: agentfs
  version: "1.0.0"
  model-tier: T2
  tags: [openshift, crc, lightspeed, agentic, demo, approval]
user-invocable: true
disable-model-invocation: false
---

# CRC OLS Agentic Demo

Run the OpenShift Lightspeed autonomous-agents demo on CRC in short stages,
so a presenter spends time talking instead of typing. The demo logic lives
only in the public gist
[rhtevan/b17ecee75057f6bce03daf3fc78e5d3f](https://gist.github.com/rhtevan/b17ecee75057f6bce03daf3fc78e5d3f);
the stage wrapper fetches the **latest** gist revision on every call, so there
is no second copy of the scripts to maintain. Use it to prepare the cluster,
break a workload so an alert opens an AgenticRun, review the agent's options,
then approve, revise, or deny — and to reset or tear the demo down.

## Overview

| Property | Value |
|----------|-------|
| **Version** | 1.0.0 |
| **Trigger** | `hey <stage> agentic ols` (see Signal Routing) |
| **Dependencies** | `oc` (context `crc-admin`), `jq`, `curl`, optional `gh`; skill `crc-ols` (chat provider `google-anthropic`) |
| **Script** | `scripts/demo.sh <stage> [args] [--dry-run]` |

## Specification

| ID | Capability | Verifiable By |
|:--:|-----------|---------------|
| S1 | Fetch the latest gist revision; fall back to the cache when GitHub is unreachable; honour `DEMO_SRC` | Output line `source: gist revision <sha>` or `source: local directory` |
| S2 | `prep` applies steps 00-04 and waits for the alerts adapter | `PREP_RESULT=OK`; agents `default` and `smart` listed |
| S3 | `trigger` applies step 05 and waits for the alert-created run | `RUN=<name>` printed within `TRIGGER_TIMEOUT` |
| S4 | `review` waits for the current analysis and lists options with verification checks | Option list ending with the next-step menu |
| S5 | `approve N` records the Execution decision and waits for a terminal phase | Status output shows `Verified=True` or `Escalated=True` |
| S6 | `revise "TEXT"` sets `spec.revisionFeedback` and starts re-analysis | `generation now <n>`; next `review` shows a new AnalysisResult |
| S7 | `deny` records Execution `Denied` only with `CONFIRM=yes` | `Denied=True` in `status` |
| S8 | `status` shows conditions, approval, results, workload, alert | Status sections printed |
| S9 | `reset` / `teardown` list by default and delete only with `CONFIRM=yes` | `DRY_RUN_RESULT=` line, then deletion lines |
| S10 | Every cluster-changing stage supports `--dry-run` with a result signal | `DRY_RUN_RESULT=PENDING\|CONVERGED` |
| S11 | Never act on a cluster-version-operator (`ota-*`) run | exit 2 with a refusal message |

## Rules

Do NOT fabricate or invent command output, status, options, or results.
Every report MUST come from `demo.sh` output.
If information is unavailable, say so — do not guess.

1. Run every cluster-changing stage with `--dry-run` first. Apply only on `DRY_RUN_RESULT=PENDING`. Report "already done" on `CONVERGED`. Stop and show the output on any other result.
2. Run `approve`, `revise`, and `deny` only when the user gives that instruction for that run in the current turn. Never choose an option yourself.
3. Pass the user's revision text to `revise` word for word. Do NOT write, extend, or rephrase revision text.
4. Ask the user before adding `CONFIRM=yes` to `deny`, `reset`, or `teardown`. Each one deletes or ends something permanently.
5. Never approve, deny, or revise an `ota-*` run. It is the cluster-version-operator's update advisory (analysis only, no Execution step), not part of this demo.
6. Never modify the OLSConfig chat providers or default model. Only step 04 adds `alertsAdapter.configMapRef`.
7. Show the user the full option list from `review`, including every verification step, before any decision.

## Prerequisites

- CRC running, `oc` context `crc-admin` logged in as cluster-admin.
- OpenShift Lightspeed chat configured by the `crc-ols` skill with provider `google-anthropic` (Vertex AI, Anthropic). `prep` reuses its project, region, and key.
- The Vertex project allows `structured_outputs` for the agent model (org policy `constraints/vertexai.allowedPartnerModelFeatures`).
- Network access to `api.github.com` and `gist.githubusercontent.com` (or a cached revision).

## Signal Routing

| Signal | Command |
|--------|---------|
| `prep agentic ols` | `demo.sh prep --dry-run`, then `demo.sh prep` |
| `trigger agentic ols` | `demo.sh trigger --dry-run`, then `demo.sh trigger` |
| `review agentic ols [RUN]` | `demo.sh review [RUN]` |
| `approve agentic ols N [RUN]` | `demo.sh approve N [RUN] --dry-run`, then without `--dry-run` |
| `revise agentic ols "TEXT" [RUN]` | `demo.sh revise "TEXT" [RUN] --dry-run`, then without `--dry-run` |
| `deny agentic ols [RUN]` | `demo.sh deny [RUN] --dry-run`, then `CONFIRM=yes demo.sh deny [RUN]` after the user confirms |
| `agentic ols status [RUN]` | `demo.sh status [RUN]` |
| `reset agentic ols` | `demo.sh reset --dry-run`, then `CONFIRM=yes demo.sh reset` after the user confirms |
| `teardown agentic ols` | `demo.sh teardown --dry-run`, then `CONFIRM=yes demo.sh teardown` after the user confirms |

`demo.sh` = `bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh`. `RUN` defaults to the newest demo run.

## Workflow

The demo has one decision point: **review**. Its three outcomes are approve, revise, and deny.

```
prep → trigger → review ─┬─ approve N   → Completed | Escalated
                         ├─ revise "…"  → review (new options)
                         └─ deny        → Denied
reset    → back to the state after prep (then trigger again)
teardown → remove everything the demo added
```

### Step 1 — Prepare the cluster

Run the prep dry run.

```bash
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh prep --dry-run
```

Apply on `DRY_RUN_RESULT=PENDING`.

```bash
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh prep
```

Confirm `PREP_RESULT=OK` before the audience arrives.

### Step 2 — Trigger the incident

Run the trigger dry run. Run the trigger on `PENDING`.

```bash
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh trigger --dry-run
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh trigger
```

Report the `RUN=` name and the console link. The run appears 2-7 minutes after the trigger (`TRIGGER_TIMEOUT`, default 600 s).

### Step 3 — Review the options

```bash
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh review
```

Show the full option list. Point out each verification step. Offer the three outcomes: approve N, revise "TEXT", deny.
Tell the user that approve and deny also work in the console (run page link in the output). Revise works only through this skill.

### Step 4a — Approve

Run when the user says "approve N". Run the dry run first.

```bash
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh approve <N> --dry-run
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh approve <N>
```

Use the option number the user chose. Never pick a default option.

If the user already approved in the console, the dry run reports `CONVERGED`. Run `status` instead of approving again.

### Step 4b — Revise

Run when the user gives revision text. Run the dry run first. Apply. Return to Step 3.

```bash
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh revise "<user text>" --dry-run
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh revise "<user text>"
```

### Step 4c — Deny

Run the dry run. Ask the user to confirm. Deny with `CONFIRM=yes`.

```bash
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh deny --dry-run
CONFIRM=yes bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh deny
```

### Step 5 — Reset or tear down

Run `reset` between demo runs. Run `teardown` at the end. List first. Ask the user. Delete with `CONFIRM=yes`.

```bash
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh reset --dry-run
CONFIRM=yes bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh reset
```

## Output Contract

Every call starts with the source line, then stage output, then a signal:

```
ℹ️  source: gist revision e29d01eb (2026-12-01T02:58:31Z)
...
DRY_RUN_RESULT=PENDING | CONVERGED | UNKNOWN     (--dry-run, reset/teardown listing)
PREP_RESULT=OK                                   (prep)
RUN=<name>                                       (trigger)
Next — one of:  approve N | revise "TEXT" | deny (review)
```

Report to the user: stage, run name, gist revision, the signal, and the console link when present.

## Error Handling

| Stage | Idempotent | On Failure (exit 1) |
|-------|:----------:|---------------------|
| `prep` | ✅ | Show the ❌ lines. Match the Troubleshooting table. Re-run after the fix. |
| `trigger` | ✅ (re-apply is harmless) | Run `status`. If the alert is not firing, wait 2 minutes and run `trigger` again. |
| `review` | ✅ read-only | Run `status`. Report the `Analyzed=False` reason to the user. Offer `revise` or `reset`. |
| `approve` | ✅ (repeat → CONVERGED) | Show the output. Do NOT retry with another option without the user. |
| `revise` | ✅ (same text → CONVERGED) | Show the output. Ask the user how to proceed. |
| `deny` | ✅ (repeat → CONVERGED) | Show the output. |
| `status` | ✅ read-only | Show the output. |
| `reset` / `teardown` | ✅ | Show the output. Re-run the dry run to see what is left. |

A dry run refuses a fetched script that has no `--dry-run` support (`DRY_RUN_RESULT=UNKNOWN`, nothing runs). `deny`, `reset` and `teardown` refuse a script that has no `CONFIRM=yes` gate. Report the message to the user. Do NOT run the script directly.

Exit 2 = usage error or refused `ota-*` run: fix the invocation once, then ask the user.

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `PREREQ_RESULT=FAIL`, provider not in OLSConfig | crc-ols chat not configured | Run the `crc-ols` skill first |
| `Analyzed=False/ToolResultSafetyInspectionFailed` or `SandboxFailed` | Agent model fails structured output (seen with Haiku as `default`) | Keep `default` on `claude-opus-5-5`; `reset`, then `trigger` |
| Vertex 400 `structured_outputs` / org policy | Model not allowed the feature | Use an allowed model (`AGENT_MODEL`); Sonnet is blocked in the tested project |
| `trigger` times out, no run | Alert not firing yet, or adapter `postRunDelay` (1h per alert fingerprint) | Run `status`; run `reset` then `trigger` (new pod = new fingerprint) |
| `Escalated` after a successful fix | A model-written verification check was wrong | In `review`, revise wrong checks before approving |
| `Execution stage already recorded` | Decided already (console or CLI); decisions are final | Run `status`; `reset` for a new run |
| `⚠️ GitHub unreachable` | No network | The cached revision runs; check the revision shown is the expected one |

## Gotchas

- The console numbers plans from 1; `approve N` uses the 0-based option index. Console "plan 2" = `approve 1`. The review listing shows both. When the user names a console plan, subtract 1 and confirm the title.
- Revise has no console UI (plugin of lightspeed-operator v2.0.1). The built-in `agentic-run-approver` role cannot patch `agenticruns`, so only cluster-admin or edit can revise.
- A console click records the console user (e.g. `kubeadmin`) in `spec.approver`, not `crc-admin`.
- The cluster-version-operator re-creates its `ota-*` run while an update is available. It is analysis-only (an upgrade-readiness report; it cannot upgrade the cluster). It ends `WorkflowResolutionFailed` without Agents. Leave it alone: `reset` and `teardown` keep it (deleting it is pointless, the CVO re-creates it in about 4 minutes).
- Sandbox pods are named `ls-<step>-<run-uid>`; a re-analysis reuses the name. Track pods by UID when streaming logs.
- One Opus run costs about 140-200k input tokens; a revise round adds an analysis.
- Always-latest fetch: a gist edit changes the next stage's behaviour immediately. Check the revision line before a live demo.

## Tests

| Test | Spec | Command | Expected Result |
|:----:|:----:|---------|----------------|
| T1 | S1 | `demo.sh status` with and without `DEMO_SRC` | `source:` line names the gist revision or the local directory |
| T2 | S2, S10 | `demo.sh prep --dry-run` on a clean cluster, then `prep`, then `prep --dry-run` | `PENDING` → `PREP_RESULT=OK` → `CONVERGED` |
| T3 | S3 | `demo.sh trigger` | `RUN=<name>` |
| T4 | S4 | `demo.sh review` | Options with verification steps and the next-step menu |
| T5 | S6 | `demo.sh revise "<text>"`, then `review` | New AnalysisResult listed (`…-analysis-2`) |
| T6 | S5 | Approve in the console or `demo.sh approve N` | `Verified=True` or `Escalated=True` |
| T7 | S7 | `demo.sh deny` without `CONFIRM`, then with `CONFIRM=yes` | Dry run only, then `Denied=True` |
| T8 | S9 | `demo.sh reset` → `CONFIRM=yes … reset` → `reset --dry-run` | `PENDING` → deleted → `CONVERGED` |
| T9 | S11 | `demo.sh status ota-5-0-0-to-5-0-1` | exit 2, refusal message |
| T10 | S9 | `demo.sh teardown --dry-run` after teardown | `DRY_RUN_RESULT=CONVERGED` |

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
