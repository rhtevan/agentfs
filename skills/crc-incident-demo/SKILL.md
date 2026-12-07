---
name: crc-incident-demo
description: >
  prep incident demo, trigger incident demo, fix incident demo,
  incident demo status, incident demo evidence, reset incident demo,
  teardown incident demo, walk incident demo, continue incident demo
argument-hint: "<stage> [--dry-run]"
compatibility: "CRC with OpenShift 5.0.x, COO v1.5.x (monitoring UIPlugin with clusterHealthAnalyzer, troubleshooting-panel), User Workload Monitoring, crc-logging-config v1.1+, crc-noo-config v2"
user-invocable: true
disable-model-invocation: false
metadata:
  author: agentfs
  version: "1.0.1"
  model-tier: T2
  tags: [openshift, crc, coo, incident-detection, troubleshooting-panel, korrel8r, netobserv, demo]
---

# CRC Incident Detection + Troubleshooting Panel Demo

A presenter walk-through on CRC. A bad config push breaks a two-tier app.
The steps are:

1. Two alerts fire.
2. The COO health analyzer groups them into **one incident** (Observe → Incidents).
3. The Troubleshooting Panel (korrel8r) walks from the alert to the pod, its
   logs (Loki), its network flows (NOO) and its metrics.
4. The fix restores the config, and the alerts resolve.

`walk` and `continue` drive the demo one safe step at a time. Each step
prints a talk-track card. The demo checks its prerequisites but never
installs them.

Verified on CRC 2.65.0 / OCP 5.0.0 with COO v1.5.5, NOO v2.0.1, logging 6.7.0
and UWM, in two full cycles (2026-12-07).

## Overview

| Property | Value |
|----------|-------|
| **Version** | 1.0.1 |
| **Trigger** | `hey <stage> incident demo` (see Signal Routing) |
| **Dependencies** | `oc` (context `crc-admin`, also the current context), `jq`, `curl`, `python3`; skills `crc-coo-config`, `crc-logging-config`, `crc-noo-config`, `crc-post-setup-config` (UWM) |
| **Script** | `scripts/demo.sh <stage> [--dry-run]` |
| **Namespace** | `incident-demo`: frontend and backend (pinned `ubi9/python-312-minimal`, code from `scripts/app/`), ServiceMonitor, PrometheusRule `incident-demo-alerts` |

## Specification

| ID | Capability | Verifiable By |
|:--:|-----------|---------------|
| S1 | `prep` checks the prerequisites: current context, UWM, the monitoring UIPlugin with clusterHealthAnalyzer, troubleshooting-panel + korrel8r, the CLF includes `incident-demo`, FlowCollector Ready. It installs none of them. | ✅/❌ lines; on ❌ it exits 1 (`--dry-run`: `DRY_RUN_RESULT=UNKNOWN`) |
| S2 | `prep` deploys the healthy app and the rules, runs crc-logging-config `loggen` (its own dry-run gate) and `verify` with the CLF's namespace list, then waits for both rollouts. A template code hash rolls a pod when its `scripts/app/*.py` changes | `PREP_RESULT=OK`; a second `prep --dry-run` gives `CONVERGED` |
| S3 | `trigger` sets a bad `DATABASE_URL` and restarts the backend (strategy Recreate), then waits until the backend restarts and is never ready and the frontend logs 502 | `✅ after Ns: backend restarting …` plus the backend ERROR and a frontend 502 line |
| S4 | Two warning alerts, both `for: 1m`: `IncidentDemoBackendCrashLooping` (restarts ≥2 and ready == 0) and `IncidentDemoFrontendErrors` (>50% of calls 502). The health analyzer groups them, layer/component `Others` | `incident map: … group=<id>` with both alerts |
| S5 | `CRITICAL=yes trigger` makes the crash alert critical, so the OLS alerts adapter opens an AgenticRun. `fix`/`reset` set warning again | dry run line `severity warning → critical`; `AgenticRuns from this demo:` |
| S6 | `fix` re-applies the healthy manifests, marks `fixed-at`, waits for frontend 200s | `✅ DATABASE_URL restored`; `fix --dry-run` = `CONVERGED` when healthy |
| S7 | `evidence` measures Loki backend ERROR lines, frontend 502 lines, and the korrel8r neighbours of the frontend pod (`log:` and `netflow:` required) | `EVIDENCE_RESULT=PASS` |
| S8 | `walk` is read-only: start card + card for the detected state | `WALK_STATE=<state>`; `--dry-run` adds `DRY_RUN_RESULT=CONVERGED` |
| S9 | `continue` runs the one safe step for the state, then prints the next card. Steps: prep, trigger, wait, fix. Stops at `resolved`. | `CONTINUE_ACTION=<action>\|none`, then `WALK_STATE=` |
| S10 | `reset` (healthy, marks cleared, alerts resolved, demo AgenticRuns deleted after the alerts resolve) and `teardown` (namespace; goose-loggen only if `ols-demo` is absent) list by default and refuse without `CONFIRM=yes` | `DRY_RUN_RESULT=PENDING`; `❌ … Re-run with CONFIRM=yes` |
| S11 | `status` is read-only: state, pods, URL, severity, alerts, incident map, AgenticRuns, goose-loggen | `STATE=<state>` |

## Rules

Do NOT fabricate command output, alert states, incident ids or evidence.
Every report MUST come from `demo.sh` output.

1. Run every cluster-changing stage with `--dry-run` first (AGENTS.md Rule 7). Apply only on `PENDING`. Report "already done" on `CONVERGED`. Stop and show the output on anything else.
2. Ask the user before adding `CONFIRM=yes` to `reset` or `teardown`. `walk` never resets (D-D4); a resolved run waits for the presenter.
3. Use `CRITICAL=yes` only when the user asks for it in the current turn. Name the side effect first: an AgenticRun in `openshift-lightspeed`, which `crc-ols-agents-demo` would also see as its newest alert run.
4. Never edit the ClusterLogForwarder, COO UIPlugins, the FlowCollector or the OLS config from this skill. On a ❌ prerequisite, name the owning skill and its command, and stop.
5. `continue` runs only the step `demo.sh` chooses (`CONTINUE_ACTION`). Copy walk/continue output into the reply exactly as printed. Reset and teardown wait for the presenter.
6. Never act on `ota-*` AgenticRuns. The demo only touches runs named `incidentdemo*`.

## Prerequisites

| Need | Owner skill | Check in `prep` |
|------|-------------|-----------------|
| User Workload Monitoring | `crc-post-setup-config` (`ENABLE_UWM=true … --part 1`) | cm `cluster-monitoring-config` + `thanos-ruler-user-workload-0` |
| UIPlugin `monitoring` with `clusterHealthAnalyzer`, UIPlugin `troubleshooting-panel` | `crc-coo-config plugins` | `health-analyzer` available, svc `korrel8r` |
| CLF `collector` includes `incident-demo` | `crc-logging-config` with `LOG_NAMESPACES="goose,incident-demo,ols-demo" … forwarder` | CLF includes list |
| FlowCollector `cluster` Ready | `crc-noo-config` | `Ready=True` |

## Signal Routing

| Signal | Command |
|--------|---------|
| `prep incident demo` | `demo.sh prep --dry-run`, then `demo.sh prep` on `PENDING` (shell timeout ≥ 600 s) |
| `trigger incident demo` | `demo.sh trigger --dry-run`, then `demo.sh trigger` |
| `fix incident demo` | `demo.sh fix --dry-run`, then `demo.sh fix` |
| `incident demo status` | `demo.sh status` |
| `incident demo evidence` | `demo.sh evidence` |
| `reset incident demo` | `demo.sh reset --dry-run`, then `CONFIRM=yes demo.sh reset` after the user confirms (timeout ≥ 700 s) |
| `teardown incident demo` | `demo.sh teardown --dry-run`, then `CONFIRM=yes demo.sh teardown` after the user confirms |
| `walk incident demo` | `demo.sh walk --dry-run` (read-only, `CONVERGED`); copy the output |
| `continue incident demo` | `demo.sh continue --dry-run`, then `demo.sh continue` on `PENDING` (timeout ≥ 700 s) |

`demo.sh` = `bash ~/.agents/skills/crc-incident-demo/scripts/demo.sh`.

## Workflow

```
prep → ready ─trigger→ triggered ─(alerts fire, grouped)→ incident ─fix→ fixing ─(alerts resolve)→ resolved
resolved → reset (asks) → ready      any → teardown (asks) → prep
```

| State | Meaning (from cluster state only) | `CONTINUE_ACTION` |
|-------|-----------------------------------|-------------------|
| prep | namespace or a demo object missing | `prep` |
| ready | healthy, no demo alert, no fix mark | `trigger` |
| triggered | bad URL; alerts not yet both firing **and** mapped | `wait-incident` (read-only, `INCIDENT_TIMEOUT` 600 s) |
| incident | bad URL; both alerts firing and in `cluster_health_components_map{src_namespace="incident-demo"}` | `fix` |
| fixing | URL restored; a demo alert still pending/firing | `wait-resolved` (read-only, `RESOLVE_TIMEOUT` 600 s) |
| resolved | URL restored, fix mark set, no demo alert | `none` (card: reset or teardown) |

### Step 1 — Walk and continue

```bash
bash ~/.agents/skills/crc-incident-demo/scripts/demo.sh walk --dry-run
bash ~/.agents/skills/crc-incident-demo/scripts/demo.sh continue --dry-run
bash ~/.agents/skills/crc-incident-demo/scripts/demo.sh continue      # on PENDING
```

Copy the whole output: the state line, the alerts, the incident map, the card, the console links. Then stop and wait for the next signal.

### Step 2 — Prove the evidence (optional, read-only)

```bash
bash ~/.agents/skills/crc-incident-demo/scripts/demo.sh evidence
```

Run it in state `incident`. It shows what the Troubleshooting Panel shows, from the same backends.

### Step 3 — Reset or tear down

```bash
bash ~/.agents/skills/crc-incident-demo/scripts/demo.sh reset --dry-run      # or: teardown --dry-run
CONFIRM=yes bash ~/.agents/skills/crc-incident-demo/scripts/demo.sh reset    # only after the user approves
```

Show the listing to the user. Apply only after the user approves. Teardown deletes the namespace; Loki then refuses queries for its logs.

## Output Contract

```
DRY_RUN_RESULT=PENDING | CONVERGED | UNKNOWN    (--dry-run; reset/teardown listing)
PREP_RESULT=OK                                  (prep)
TRIGGERED_AT=<ISO time>                         (trigger)
EVIDENCE_RESULT=PASS | FAIL                     (evidence)
STATE=<state> — <why>                           (status)
WALK_STATE=<state>                              (walk, continue)
CONTINUE_ACTION=<action>|none                   (continue)
```

Report the stage, the state, the alert/incident lines, the signal, and the console links.

## Measured (CRC, 2026-12-07)

- prep: 3m07s. Most of it is crc-logging-config `verify` waiting until goose-loggen is 3 min old.
- trigger → crash loop visible: 36 s. trigger → both alerts pending ~1 min, firing ~2 min, grouped (`incident`): **2m43s**.
- fix: ~7 s to frontend 200s. Alerts resolved 35–102 s after the fix.
- Evidence in state `incident`:
  - Loki: backend `ERROR invalid DATABASE_URL 'postgres//…'` and frontend `-> 502 backend unreachable: [Errno 111] Connection refused`.
  - korrel8r neighbours of the frontend pod: `log:application`, `netflow:network`, `metric:metric`, `alert:alert`, `k8s:Event.v1`. Both alerts also lead to Pod, logs and netflow.
  - Flows: frontend → `backend` Service :8080 carry only `SYN` during the outage.
- Both alerts: layer/component `Others`, one `group_id`. A rerun ~3 min after a resolve joined the same group.

## Tests

| Test | Spec | Command | Expected Result |
|:----:|:----:|---------|----------------|
| T1 | S8 | `demo.sh walk --dry-run` without the namespace | `WALK_STATE=prep`, `DRY_RUN_RESULT=CONVERGED`, nothing created |
| T2 | S1, S2 | `demo.sh continue --dry-run`, then `continue`, then `prep --dry-run` | `PENDING` → `PREP_RESULT=OK`, `WALK_STATE=ready` → `CONVERGED` |
| T3 | S3 | `demo.sh continue` in `ready` | `✅ after Ns: backend restarting`, `WALK_STATE=triggered` |
| T4 | S4, S9 | `demo.sh continue` in `triggered` | `✅ incident after Ns`, both alerts in the incident map with one group |
| T5 | S7 | `demo.sh evidence` in `incident` | `EVIDENCE_RESULT=PASS` |
| T6 | S6, S9 | `demo.sh continue` twice from `incident` | `fixing`, then `✅ resolved after Ns`, `WALK_STATE=resolved` |
| T7 | S9 | `demo.sh continue --dry-run` in `resolved` | `CONTINUE_ACTION=none`, `DRY_RUN_RESULT=CONVERGED` |
| T8 | S10 | `demo.sh reset` and `demo.sh teardown` without `CONFIRM` | listing, `❌ … Re-run with CONFIRM=yes`, exit 1, namespace kept |
| T9 | S10 | `CONFIRM=yes demo.sh reset` in `resolved` | `✅ reset done`, `walk` → `ready` |
| T10 | S5 | `CRITICAL=yes demo.sh trigger --dry-run` | line `severity warning → critical`, `PENDING` |
| T11 | S11 | `demo.sh status` | `STATE=ready` with pods, `DATABASE_URL … (good)`, `goose-loggen: 1/1` |

T1–T11 passed on CRC on 2026-12-07. The CRITICAL apply path was not run (it opens a real AgenticRun).

## Error Handling

| Stage | Idempotent | On failure |
|-------|:----------:|------------|
| `prep` | ✅ | ❌ prerequisite → name the owner skill (Prerequisites table), stop. `loggen dry run gave …` / `verify failed` → show the crc-logging-config output |
| `trigger` | ✅ (broken → `CONVERGED`) | `no crash loop after Ns` → run `status`; show the backend restarts/ready value |
| `fix` | ✅ | `backend not ready` → `status`; `oc -n incident-demo logs deploy/backend` |
| `walk` / `continue` | ✅ | `cluster not reachable` → check `crc status`; `cannot query thanos-querier` → route `thanos-querier` in `openshift-monitoring`; a `⚠️ not there after Ns` wait is not a failure, continue again |
| `evidence` | ✅ read-only | ❌ line names the missing signal; see Troubleshooting |
| `reset` / `teardown` | ✅ | show the output; run the dry run again to see what is left |

Exit 2 = usage error (unknown stage or argument).

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `IncidentDemoBackendCrashLooping` never fires | On OCP 5 the pod alternates `terminated/Error` and `waiting/CrashLoopBackOff`, and kube-state-metrics is scraped every 2 min, so `waiting_reason` series were never captured | The rule uses restarts ≥2 and ready == 0 (v1.0.0); do not switch back to `waiting_reason` |
| Alerts fire but the state stays `triggered` | Health analyzer not mapping (`health-analyzer` down) or lag | `oc -n openshift-cluster-observability-operator get deploy health-analyzer`; continue again |
| `evidence`: no Loki lines | CLF does not include `incident-demo`, or the namespace was recreated less than a minute ago | `prep` checks the CLF; wait a minute |
| `evidence`: no `netflow:` neighbours | FlowCollector not Ready or NOO NetworkPolicy blocks korrel8r | `crc-noo-config verify` |
| An AgenticRun appears | `CRITICAL=yes` was used, or someone set the rule critical | `reset` (deletes `incidentdemo*` runs after the alerts resolve) |
| Logs of an earlier `incident-demo` are gone after teardown | The Loki gateway authorises per existing namespace | Expected; reset keeps the namespace, so prefer reset between runs |

## Gotchas

- The demo runs crc-logging-config with `LOG_NAMESPACES` = the CLF's current list. With the default (`goose`), `verify` would flag `incident-demo` logs as unexpected.
- goose-loggen is shared with `crc-ols-demo`. Teardown removes it only when namespace `ols-demo` is absent (D-D5).
- The incident map can list an alert briefly after it resolved. The Incidents timeline keeps the history.
- Opening the Troubleshooting Panel from the masthead application launcher (Signal Correlation) comes from the COO docs. The demo verifies the data behind it (`evidence`), not the browser UI.

## Supporting Files

- scripts/demo.sh → stage runner: manifests, state detection, walk/continue, dry-run and CONFIRM gates
- scripts/app/backend.py → backend; validates `DATABASE_URL`, exits 1 on a bad value (mounted from ConfigMap `incident-demo-app`)
- scripts/app/frontend.py → frontend; calls the backend every second, logs 502s, serves `/metrics`
- scripts/evidence.py → Loki and korrel8r checks (called by `evidence`)
- references/talk-track.md → presenter cards per state (read by `walk` / `continue`)

## References

- [references/talk-track.md](references/talk-track.md): one `## <state>` card per demo state plus `## start`
- Knowledge: `~/.agents/knowledge/coo-ocp5-observability/coo/incident-detection.md`, `coo/network-observability.md`

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
