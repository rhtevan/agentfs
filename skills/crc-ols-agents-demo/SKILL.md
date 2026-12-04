---
name: crc-ols-agents-demo
description: >
  prep agentic ols, trigger agentic ols, review agentic ols,
  approve agentic ols, revise agentic ols, deny agentic ols,
  agentic ols status, reset agentic ols, teardown agentic ols,
  walk agentic ols, continue agentic ols
argument-hint: "<stage> [args] [--dry-run]"
compatibility: "CRC with OpenShift 5.0.x, lightspeed-operator v2.0.1, crc-ols chat configured with a google-anthropic provider"
metadata:
  author: agentfs
  version: "1.2.1"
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
| **Version** | 1.2.0 |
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
| S12 | `walk` resets a finished earlier run or leftovers (step 98, prep stays), then prints the start guide plus the current state's talk-track card; a run in progress is never reset | `--dry-run` lists the reset (`PENDING`) or prints the card (`CONVERGED`); then `WALK_STATE=<state>` |
| S13 | `continue` runs the one safe next step for the current state (prep, trigger, review, or a read-only wait), then prints the next card; it stops at the decision point, at end states and at leftovers | `CONTINUE_ACTION=<action>\|none`, then `WALK_STATE=<state>`; never approves, revises, denies, resets or tears down |

## Rules

Do NOT fabricate or invent command output, status, options, or results.
Every report MUST come from `demo.sh` output.
If information is unavailable, say so — do not guess.

1. Run every cluster-changing stage with `--dry-run` first. Apply only on `DRY_RUN_RESULT=PENDING`. Report "already done" on `CONVERGED`. Stop and show the output on any other result.
2. Run `approve`, `revise`, and `deny` only when the user gives that instruction for that run in the current turn. Never choose an option yourself.
3. Pass the user's revision text to `revise` word for word. Do NOT write, extend, or rephrase revision text. A card text (talk-track) counts as user text only when the user sends it in `hey revise agentic ols "…"`.
4. Ask the user before adding `CONFIRM=yes` to `deny`, `reset`, or `teardown`. Each one deletes or ends something permanently. Exception — `[OVERRIDE]` by the user, 2026-12-03: `walk` resets a finished earlier demo run or leftovers without asking (prep stays). It never resets a run in progress.
5. Never approve, deny, or revise an `ota-*` run. It is the cluster-version-operator's update advisory (analysis only, no Execution step), not part of this demo.
6. Never modify the OLSConfig chat providers or default model. Only step 04 adds `alertsAdapter.configMapRef`.
7. Show the user the full option list from `review`, including every verification step, before any decision.
8. `walk` runs only its built-in reset; `continue` runs only the step `demo.sh` chooses (`CONTINUE_ACTION`). Copy their output into the reply exactly as printed. Never run any other signal from a card yourself — approve, revise, deny, reset and teardown wait for the presenter.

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
| `reset agentic ols` | `demo.sh reset --dry-run`, then `CONFIRM=yes demo.sh reset` after the user confirms (shell timeout ≥ 600 s — reset waits for an active alert to resolve) |
| `teardown agentic ols` | `demo.sh teardown --dry-run`, then `CONFIRM=yes demo.sh teardown` after the user confirms |
| `walk agentic ols` | `demo.sh walk --dry-run`; on `PENDING` run `demo.sh walk` (resets the earlier run — Rule 4 exception; shell timeout ≥ 600 s); on `CONVERGED` copy the card |
| `continue agentic ols` | `demo.sh continue --dry-run`, then `demo.sh continue` on `PENDING` (shell timeout ≥ 1000 s) |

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

### Walk me through (any time)

Two signals guide the presenter. `walk` starts (fresh); `continue` advances.

**`walk agentic ols`** — start of a demo:

```bash
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh walk --dry-run
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh walk
```

A finished earlier run (completed, denied, escalated, failed) or leftovers from one → the dry run lists the reset (`PENDING`); run `walk` to reset (prep stays) — no question, per the Rule 4 exception. Otherwise the dry run already prints the card (`CONVERGED`); do not run it again. A run in progress is never reset, so mid-run `walk` only shows where the demo is. Copy the whole output into the reply: the reset lines, the start guide, the state line, the card, and the console link. Then stop.

**`continue agentic ols`** — runs the one safe step for the current state, then prints the next card:

```bash
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh continue --dry-run
bash ~/.agents/skills/crc-ols-agents-demo/scripts/demo.sh continue
```

| State | `CONTINUE_ACTION` |
|-------|-------------------|
| prep | `prep` (its dry run is the continue dry run) |
| ready | `trigger` (waits for the alert-created run) |
| waiting | `wait-run` (read-only; no re-trigger) |
| analysing, reanalysing, decision | `review` (waits for the analysis, lists every option and check) |
| executing | `wait-end` (read-only; waits until the run ends) |
| completed, denied, escalated, failed | `none` (prints that end card, then stops) |
| leftovers | `none` (card says: send `walk`) |

Read the dry-run signal. `PENDING` → run `continue` without `--dry-run` and copy the output. `CONVERGED` (`CONTINUE_ACTION=none`) → do not apply; copy the card and the stop line, then wait. At the decision point and at end states the presenter decides: approve / revise / deny, or the other path (`walk` resets → continue) / teardown. Do not pick one.

States: (earlier run / `leftovers` → `walk` resets) → `prep` → `ready` → `waiting` → `analysing` → `decision` (⇄ `reanalysing`) → `executing` → `completed` | `escalated`; `decision` → `denied`; any → `failed`.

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
WALK_STATE=<state>                               (walk — no source line, no gist fetch)
CONTINUE_ACTION=<action>|none, then WALK_STATE=  (continue; --dry-run ends with DRY_RUN_RESULT)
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
| `walk` | ✅ (resets only a finished run) | `reset failed` → show the output; run `walk` again or teardown. `cluster not reachable` → check `crc status` / the oc context; report, do not guess the state. `no card for state` → the talk track lacks that section. |
| `continue` | ✅ (one step, then re-detects) | `❌ continue: <action> failed` → show the output; the new card shows where the demo is. A `⚠️` wait timeout is not a failure — the presenter can continue again. |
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
| Run ends failed with `Verified=False/VerificationFailed` + `Escalated=False/ToolResultSafetyInspectionFailed` | The escalation agent's tool-output safety classifier (same model as the agent) flagged a tool result as instruction-like, or failed 3×; the operator treats it as a system failure. The sandbox log is deleted with the pod. Seen after a revise text addressed to the agent ("not you", "do not create") | Revise with plain data only (the card's aim-Escalated text); `walk` → new run |
| `Execution stage already recorded` | Decided already (console or CLI); decisions are final | Run `status`; `reset` for a new run |
| `⚠️ GitHub unreachable` | No network | The cached revision runs; check the revision shown is the expected one |
| A run re-appears right after a reset, ends `Analyzed=True/NoActionRequired` (card: failed) | Reset deleted the alert rule while the alert was active (after a deny or a failed run); a deleted rule never resolves, the alert stays active ~4 min, the adapter re-creates the run within 30 s | Gist revision with the reset that waits for the alert (`⏳ alert … active`) prevents it. Older revision: wait ~5 min after a deny before `walk` / `reset`; if it happened, `walk` again once the alert is gone |

## Gotchas

- The console numbers plans from 1; `approve N` uses the 0-based option index. Console "plan 2" = `approve 1`. The review listing shows both. When the user names a console plan, subtract 1 and confirm the title.
- Revise has no console UI (plugin of lightspeed-operator v2.0.1). The built-in `agentic-run-approver` role cannot patch `agenticruns`, so only cluster-admin or edit can revise.
- A console click records the console user (e.g. `kubeadmin`) in `spec.approver`, not `crc-admin`.
- The cluster-version-operator re-creates its `ota-*` run while an update is available. It is analysis-only (an upgrade-readiness report; it cannot upgrade the cluster). It ends `WorkflowResolutionFailed` without Agents. Leave it alone: `reset` and `teardown` keep it (deleting it is pointless, the CVO re-creates it in about 4 minutes).
- Reset (and so `walk`) waits for an active demo alert to resolve before it deletes the rule and the runs — expect a short pause after a deny or a failed run (`ALERT_WAIT`, default 360 s). The adapter re-creates any run whose alert is still active.
- Sandbox pods are named `ls-<step>-<run-uid>`; a re-analysis reuses the name. Track pods by UID when streaming logs.
- One Opus run costs about 140-200k input tokens; a revise round adds an analysis. The escalation path with one revise measured about 300k input.
- Escalation runs on the analysis agent (`default`) unless the approval's `escalation.agent` is set. Every tool result in every step passes a safety classifier on that same model; it fails closed. Keep revise text plain data — no sentences addressed to the agent.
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
| T11 | S12 | `demo.sh walk --dry-run` on a torn-down cluster | `WALK_STATE=prep`, `DRY_RUN_RESULT=CONVERGED`, object resourceVersions unchanged |
| T12 | S12 | `bash tests/walk-continue-harness.sh` — `demo.sh walk` against a fake `oc` for every state (prep … failed, leftovers, ota-only, unreachable) | Each scenario maps to its state; end states / leftovers → dry run lists the reset (`PENDING`, nothing deleted), apply resets then shows the new card; a run in progress is not reset; unreachable exits 1 |
| T13 | S13 | `bash tests/walk-continue-harness.sh` — `demo.sh continue --dry-run` against a fake `oc` for every state | Action per the table above; `none` → `DRY_RUN_RESULT=CONVERGED` with the card; read-only actions → `PENDING`; prep/trigger → the stage's own dry run; never resets |
| T14 | S13 | `demo.sh continue` live from `ready` | Trigger runs, then the next card (`analysing` or `decision`) prints |

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
