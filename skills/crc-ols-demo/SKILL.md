---
name: crc-ols-demo
description: >
  prep ols demo, trigger ols demo, act2 ols demo, dashboard check ols demo,
  fix ols demo, rehearse ols demo, ols demo status, reset ols demo,
  teardown ols demo, walk ols demo, continue ols demo
argument-hint: "<stage> [--dry-run]"
compatibility: "CRC with OpenShift 5.0.x, COO v1.5.x (monitoring UIPlugin with clusterHealthAnalyzer + perses, korrel8r), OpenShift Lightspeed 2.0 with the MCPServer feature gate (korrel8r + cluster-health MCP servers), User Workload Monitoring, crc-logging-config v1.1+"
user-invocable: true
disable-model-invocation: false
metadata:
  author: agentfs
  version: "1.1.0"
  model-tier: T2
  tags: [openshift, crc, lightspeed, ols, mcp, incident-detection, korrel8r, perses, dashboards, demo]
---

# CRC Lightspeed Troubleshooting + Dashboard Demo

A presenter walk-through on CRC. A config change removes a cache's size limit,
and the pod is OOMKilled again and again. The story:

1. Alert `OlsDemoCacheOOMKilled` fires. The COO health analyzer groups it into
   an incident (Observe → Alerting → Incidents).
2. **Act 1**: the presenter asks OpenShift Lightspeed for the root cause. It calls
   `get_incidents` (cluster-health MCP), the pod/log/event tools and korrel8r,
   and names the cause: `CACHE_MAX_ENTRIES=0` disables eviction.
3. **Act 2**: the presenter asks for a chart in plain language. Lightspeed calls
   `show_timeseries` (inline Perses chart), and **Add to dashboard** saves it
   to a Perses dashboard. The console stores it through the Perses API, not as
   a PersesDashboard CR. The button appears only once a dashboard exists, so
   `prep` creates Perses project `ols-demo` with an empty starter dashboard.
4. The fix restores the limit, and the alert resolves.

`walk` and `continue` drive the demo one safe step at a time. Each step prints a
talk-track card. The presenter types the prompts in the console and owns every
tool approval. The demo checks its prerequisites but never installs them.

Verified on CRC 2.65.0 / OCP 5.0.0 with COO v1.5.5, lightspeed-operator 2.0.1
(default model `claude-opus-5-5`), logging 6.7.0 and UWM (2026-12-07).

## Overview

| Property | Value |
|----------|-------|
| **Version** | 1.1.0 |
| **Trigger** | `hey <stage> ols demo` (see Signal Routing) |
| **Dependencies** | `oc` (context `crc-admin`, also the current context), `jq`, `curl`, `python3`; skills `crc-coo-config`, `crc-coo-ai` (OLS MCP servers, `olstest.py`), `crc-logging-config`, `crc-post-setup-config` (UWM), `crc-ols` |
| **Script** | `scripts/demo.sh <stage> [--dry-run]` |
| **Namespace** | `ols-demo`: Deployment `cache` (pinned `ubi9/python-312-minimal`, limit 128Mi, code from `scripts/app/cache.py`), ConfigMaps `ols-demo-app` + `cache-config`, PrometheusRule `ols-demo-alerts` |

## Specification

| ID | Capability | Verifiable By |
|:--:|-----------|---------------|
| S1 | `prep` checks the prerequisites: current context, UWM, the monitoring UIPlugin with `clusterHealthAnalyzer` and `perses` + a PersesGlobalDatasource, the CLF includes `ols-demo`, OLSConfig MCP servers `korrel8r` + `cluster-health` with deploy `cluster-health-mcp` available, `lightspeed-app-server` available. It installs none of them. | ✅/❌ lines; on ❌ exit 1 (`--dry-run`: `DRY_RUN_RESULT=UNKNOWN`) |
| S2 | `prep` deploys the healthy cache (`CACHE_MAX_ENTRIES=32`) and the rule, creates Perses project `ols-demo` with the empty dashboard `ols-demo-starter` (Perses API) when missing, runs crc-logging-config `loggen` (its own dry-run gate) and `verify` with the CLF's namespace list, then waits for the rollout. A template code hash rolls the pod when `cache.py` changes. | `PREP_RESULT=OK`; a second `prep --dry-run` gives `CONVERGED` |
| S3 | `trigger` sets `CACHE_MAX_ENTRIES=0` and restarts the cache (strategy Recreate), then waits for the first OOMKill | `TRIGGERED_AT=`; the cache log climbing toward 128 MiB |
| S4 | One warning alert, `for: 1m`: `OlsDemoCacheOOMKilled` = last termination OOMKilled and restarts ≥2. The health analyzer maps it, layer/component `Others` | `incident map: OlsDemoCacheOOMKilled(… group=<id>)` |
| S5 | `CRITICAL=yes trigger` makes the alert critical, so the OLS alerts adapter opens an AgenticRun. `fix`/`reset` set warning again | dry run line `severity warning → critical`; `AgenticRuns from this demo:` |
| S6 | `act2` sets only the act mark (annotation) and switches the card to the dashboard act | state `act2` |
| S7 | `dashboard-check` (read-only) asks the Perses API (port-forward `svc/perses`) for dashboards with ≥1 panel, in project `ols-demo` or with queries that mention it, updated since the trigger. A save into `ols-demo-starter` counts. | `DASHBOARD_RESULT=FOUND\|NONE`; FOUND → state `saved` |
| S8 | `fix` re-applies the healthy manifests, marks `fixed-at`, waits for the rollout | `✅ CACHE_MAX_ENTRIES=32 restored`; `fix --dry-run` = `CONVERGED` when healthy |
| S9 | `rehearse` (needs state incident/act2/saved) sends the Act 1 and Act 2 prompts to the OLS API through a port-forward with `olstest.py --deny`. Act 1 must call `get_incidents` and name OOM + eviction; Act 2 must call `show_timeseries`. `RUNS=n` (Act 1), `ACT=1\|2`, `SHOW=1` prints the answers | `RESULT pass=x/N` per act; `REHEARSE_RESULT=PASS\|FAIL` |
| S10 | `walk` is read-only: start card + card for the detected state | `WALK_STATE=<state>`; `--dry-run` adds `DRY_RUN_RESULT=CONVERGED` |
| S11 | `continue` runs the one safe step for the state, then prints the next card. Steps: prep, trigger, wait, act2 mark, dashboard check, fix. Stops at `resolved`. It never resets, deletes, rehearses or touches OLS. | `CONTINUE_ACTION=<action>\|none`, then `WALK_STATE=` |
| S12 | `reset` (healthy, marks cleared, alert resolved, saved dashboards in Perses project `ols-demo` deleted and `ols-demo-starter` emptied, `olsdemo*` AgenticRuns deleted) and `teardown` (namespace, then Perses project `ols-demo` with its dashboards; goose-loggen only if `incident-demo` is absent) list by default and refuse without `CONFIRM=yes`. Dashboards in other Perses projects are listed as kept, never deleted. A `!` check line stops both. | `DRY_RUN_RESULT=PENDING`; `❌ … Re-run with CONFIRM=yes`, exit 1 |
| S13 | `status` is read-only: state, pod, restarts/last termination, severity, alert, incident map, Perses project `ols-demo` dashboards (name + panel count), AgenticRuns, goose-loggen | `STATE=<state> — <why>` |

## Rules

Do NOT fabricate command output, alert states, incident ids, tool lists or Lightspeed answers.
Every report MUST come from `demo.sh` output.

1. Run every cluster-changing stage with `--dry-run` first (AGENTS.md Rule 7). Apply only on `PENDING`. Report "already done" on `CONVERGED`. Stop and show the output on anything else.
2. Ask the user before adding `CONFIRM=yes` to `reset` or `teardown`. `walk` never resets (D-D4); a resolved run waits for the presenter.
3. Use `CRITICAL=yes` only when the user asks for it in the current turn. Name the side effect first: an AgenticRun in `openshift-lightspeed`, which `crc-ols-agents-demo` would also see as its newest alert run.
4. Never edit the OLSConfig, its providers, models or MCP servers, the ClusterLogForwarder or the COO UIPlugins from this skill. On a ❌ prerequisite, name the owning skill and its command, and stop.
5. Never approve Lightspeed tool calls on the user's behalf. `rehearse` denies every approval request (`--deny`); in the console the presenter decides.
6. Run `rehearse` only when the user asks for it: each run costs Opus tokens (Act 1 ~30 s, Act 2 ~20 s).
7. `continue` runs only the step `demo.sh` chooses (`CONTINUE_ACTION`). Copy walk/continue output into the reply exactly as printed.
8. Never act on `ota-*` AgenticRuns. The demo only touches runs named `olsdemo*`.

## Prerequisites

| Need | Owner skill | Check in `prep` |
|------|-------------|-----------------|
| User Workload Monitoring | `crc-post-setup-config` (`ENABLE_UWM=true … --part 1`) | cm `cluster-monitoring-config` + `thanos-ruler-user-workload-0` |
| UIPlugin `monitoring` with `clusterHealthAnalyzer` + `perses`, a PersesGlobalDatasource | `crc-coo-config plugins` | `true/true`, datasource listed |
| OLSConfig MCP servers `korrel8r` + `cluster-health`, deploy `cluster-health-mcp` | `crc-coo-ai` | both servers in `spec.mcpServers`, deploy available |
| Lightspeed app server | `crc-ols` | deploy `lightspeed-app-server` available |
| CLF `collector` includes `ols-demo` | `crc-logging-config` with `LOG_NAMESPACES="goose,incident-demo,ols-demo" … forwarder` | CLF includes list |

## Signal Routing

| Signal | Command |
|--------|---------|
| `prep ols demo` | `demo.sh prep --dry-run`, then `demo.sh prep` on `PENDING` (shell timeout ≥ 600 s) |
| `trigger ols demo` | `demo.sh trigger --dry-run`, then `demo.sh trigger` |
| `act2 ols demo` | `demo.sh act2 --dry-run`, then `demo.sh act2` |
| `dashboard check ols demo` | `demo.sh dashboard-check` (read-only) |
| `fix ols demo` | `demo.sh fix --dry-run`, then `demo.sh fix` |
| `rehearse ols demo` | `demo.sh rehearse` (read-only on the cluster; costs tokens; `RUNS=3 SHOW=1` for a gate run; timeout ≥ 300 s) |
| `ols demo status` | `demo.sh status` |
| `reset ols demo` | `demo.sh reset --dry-run`, then `CONFIRM=yes demo.sh reset` after the user confirms (timeout ≥ 700 s) |
| `teardown ols demo` | `demo.sh teardown --dry-run`, then `CONFIRM=yes demo.sh teardown` after the user confirms |
| `walk ols demo` | `demo.sh walk --dry-run` (read-only, `CONVERGED`); copy the output |
| `continue ols demo` | `demo.sh continue --dry-run`, then `demo.sh continue` on `PENDING` (timeout ≥ 700 s) |

`demo.sh` = `bash ~/.agents/skills/crc-ols-demo/scripts/demo.sh`.

## Workflow

```
prep → ready ─trigger→ triggered ─(alert fires, grouped)→ incident ─act2→ act2 ─(Add to dashboard)→ saved ─fix→ fixing ─(alert resolves)→ resolved
act2 ─fix (skip the dashboard)→ fixing      resolved → reset (asks) → ready      any → teardown (asks) → prep
```

| State | Meaning (from cluster state only) | `CONTINUE_ACTION` |
|-------|-----------------------------------|-------------------|
| prep | namespace or a demo object missing | `prep` |
| ready | healthy, no demo alert, no fix mark | `trigger` |
| triggered | `CACHE_MAX_ENTRIES=0`; alert not yet firing **and** mapped | `wait-incident` (read-only, `INCIDENT_TIMEOUT` 600 s) |
| incident | unbounded; alert firing and in `cluster_health_components_map{src_namespace="ols-demo"}` | `act2` (annotation only) |
| act2 | act mark 2, no demo dashboard since the trigger | `dashboard-check` (read-only) |
| saved | a Perses dashboard (API) with panels, in project `ols-demo` or mentioning it, updated since the trigger | `fix` |
| fixing | limit restored; the alert still pending/firing | `wait-resolved` (read-only, `RESOLVE_TIMEOUT` 600 s) |
| resolved | limit restored, fix mark set, no demo alert | `none` (card: reset or teardown) |

### Step 1 — Walk and continue

```bash
bash ~/.agents/skills/crc-ols-demo/scripts/demo.sh walk --dry-run
bash ~/.agents/skills/crc-ols-demo/scripts/demo.sh continue --dry-run
bash ~/.agents/skills/crc-ols-demo/scripts/demo.sh continue      # on PENDING
```

Copy the whole output: the state line, the alert, the incident map, the card, the console links. Then stop and wait for the next signal. In state `act2`, `continue` waits for a saved dashboard. To skip Act 2, use `hey fix ols demo`.

### Step 2 — Rehearse (optional, only when asked)

```bash
RUNS=3 SHOW=1 bash ~/.agents/skills/crc-ols-demo/scripts/demo.sh rehearse
```

Run it in state `incident`, `act2` or `saved`. It grades the presenter's two prompts against the live incident.

### Step 3 — Reset or tear down

```bash
bash ~/.agents/skills/crc-ols-demo/scripts/demo.sh reset --dry-run      # or: teardown --dry-run
CONFIRM=yes bash ~/.agents/skills/crc-ols-demo/scripts/demo.sh reset    # only after the user approves
```

Show the listing to the user. Apply only after the user approves. Reset deletes the dashboards saved in Perses project `ols-demo` and empties the starter. Teardown deletes the namespace, then the Perses project; Loki then refuses queries for its logs.

## Output Contract

```
DRY_RUN_RESULT=PENDING | CONVERGED | UNKNOWN    (--dry-run; reset/teardown listing)
PREP_RESULT=OK                                  (prep)
TRIGGERED_AT=<ISO time>                         (trigger)
DASHBOARD_RESULT=FOUND | NONE                   (dashboard-check)
RESULT pass=x/N                                 (rehearse, per act, from olstest.py)
REHEARSE_RESULT=PASS | FAIL                     (rehearse)
STATE=<state> — <why>                           (status)
WALK_STATE=<state>                              (walk, continue)
CONTINUE_ACTION=<action>|none                   (continue)
```

Report the stage, the state, the alert/incident lines, the signal, and the console links.

## Measured (CRC, 2026-12-07/08)

- prep: 11–34 s when goose-loggen already runs (`verify` passed, 592–593 lines, namespaces goose, incident-demo, ols-demo). A first prep takes ~3 min (`verify` waits until goose-loggen is 3 min old).
- trigger → first OOMKill: 62 s (memory ~4 MiB/s to 128Mi). Alert firing ~3m40s, grouped (`incident`): **3m56s**, group layer/component `Others`.
- Act 1 rehearse (`RUNS=3`): **pass=3/3**, 27–38 s per run. Tools: `get_incidents`, `get_alerts`, `pods_list_in_namespace`, `pods_get`, `pods_log`, `events_list`, `resources_get`, `create_goals_graph` (approval requested, denied in 2 runs), `search_openshift_documentation`. Every answer named `CACHE_MAX_ENTRIES` 32 → 0 disabling eviction → OOMKilled at 128Mi.
- Act 2 rehearse: **pass=1/1**, 22 s. Tools: `list_metrics`, `pods_list_in_namespace`, `show_timeseries`, `execute_range_query`, `pods_get`. The chart is sparse: 30–60 s samples miss most peaks.
- Add to dashboard (browser, 2026-12-08): the button was missing until a dashboard existed. After the user created one in the console it appeared, and the save landed in the Perses API as `ols-demo/demo` (1 panel). `oc get persesdashboards -A` did not list it. The Lightspeed logs showed `show_timeseries` from MCP server `openshift`. The COO dashboards in project `openshift-cluster-observability-operator` did not make the button appear.
- v1.1.0 cycle (2026-12-08): prep 3m07s created Perses project `ols-demo` + the empty `ols-demo-starter` through the API, and **the button appeared** in the browser. The user saved the Act 2 chart into the starter: 1 panel, query `container_memory_working_set_bytes{namespace="ols-demo", pod=~"cache-.*"}`, still no CR → `DASHBOARD_RESULT=FOUND`, state `saved`. Trigger → incident 229 s. Reset: alert resolved in 20 s, starter emptied. Teardown: namespace, Perses project `ols-demo` and goose-loggen gone; only project `openshift-cluster-observability-operator` left.
- fix: ~20 s to a steady pod. Alert resolved 18 s later (up to ~2 min with the 2 min kube-state-metrics scrape).

## Tests

| Test | Spec | Command | Expected Result |
|:----:|:----:|---------|----------------|
| T1 | S1, S2 | `demo.sh continue --dry-run`, `continue`, then `prep --dry-run` | `PENDING` → `PREP_RESULT=OK`, `WALK_STATE=ready` → `CONVERGED` |
| T2 | S3, S11 | `demo.sh continue` in `ready` | first OOMKill, `WALK_STATE=triggered` |
| T3 | S4, S11 | `demo.sh continue` in `triggered` | `✅ incident after Ns`, the alert in the incident map with a group |
| T4 | S9 | `RUNS=3 SHOW=1 demo.sh rehearse` in `incident` | Act 1 `pass=3/3`, Act 2 `pass=1/1`, `REHEARSE_RESULT=PASS` |
| T5 | S6, S7, S11 | `demo.sh continue` twice from `incident` | `CONTINUE_ACTION=act2` → `WALK_STATE=act2`; then `DASHBOARD_RESULT=NONE` (no browser click), still `act2` |
| T12 | S2 | `demo.sh prep` on a cluster without Perses project `ols-demo`, then `prep --dry-run` | `✅ Perses project ols-demo created`, `✅ Perses dashboard ols-demo/ols-demo-starter created (empty)`; then `= Perses project ols-demo with dashboard ols-demo-starter`, `CONVERGED` |
| T13 | S7 | in `act2`, add a panel to `ols-demo-starter` through the Perses API (stand-in for the browser click), then `demo.sh dashboard-check` | `✅ ols-demo/ols-demo-starter — … panels 1`, `DASHBOARD_RESULT=FOUND`, `WALK_STATE=saved` |
| T14 | S12 | `CONFIRM=yes demo.sh reset` after T13, then `CONFIRM=yes demo.sh teardown` | reset: `~ … ols-demo-starter emptied (panels 1 → 0)`; teardown: `✅ Perses project ols-demo deleted`, no project `ols-demo` in `GET /api/v1/projects` |
| T6 | S8, S11 | `demo.sh fix`, then `continue` | `✅ CACHE_MAX_ENTRIES=32 restored`; `✅ resolved after Ns`, `WALK_STATE=resolved` |
| T7 | S11 | `demo.sh continue --dry-run` in `resolved` | `CONTINUE_ACTION=none`, `DRY_RUN_RESULT=CONVERGED` |
| T8 | S12 | `demo.sh reset` and `demo.sh teardown` without `CONFIRM` | listing, `❌ … Re-run with CONFIRM=yes`, exit 1, namespace kept |
| T9 | S5 | `CRITICAL=yes demo.sh trigger --dry-run` | line `severity warning → critical`, `PENDING` |
| T10 | S13 | `demo.sh status` | `STATE=…`, pod, `restarts/last termination`, `goose-loggen: 1/1` |
| T11 | S10 | `demo.sh walk --dry-run` | `WALK_STATE=<state>`, `DRY_RUN_RESULT=CONVERGED`, nothing changed |

T1–T11 passed on CRC on 2026-12-07; T12–T14 on 2026-12-08 (T13 with the real browser click instead of the API stand-in). Not run live: the `CRITICAL=yes` apply (it opens a real AgenticRun).

## Error Handling

| Stage | Idempotent | On failure |
|-------|:----------:|------------|
| `prep` | ✅ | ❌ prerequisite → name the owner skill (Prerequisites table), stop. `loggen dry run gave …` / `verify failed` → show the crc-logging-config output |
| `trigger` | ✅ (unbounded → `CONVERGED`) | no OOMKill within `TRIGGER_TIMEOUT` (180 s) → `status`; `oc -n ols-demo logs deploy/cache` |
| `fix` | ✅ | rollout not done → `status`; `oc -n ols-demo describe pod -l app=cache` |
| `rehearse` | ✅ read-only | `needs the incident` → trigger first; `olstest.py not found` → `crc-coo-ai`; FAIL → rerun with `SHOW=1` and show the tool list and answer |
| `walk` / `continue` | ✅ | `cluster not reachable` → `crc status`; `cannot query thanos-querier` → route `thanos-querier` in `openshift-monitoring`; a `⚠️ not there after Ns` wait is not a failure, continue again |
| `reset` / `teardown` | ✅ | show the output; run the dry run again to see what is left |

Exit 2 = usage error (unknown stage or argument).

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| Alert never fires though the pod is OOMKilled | kube-state-metrics is scraped every 2 min; `waiting_reason` series are not captured on OCP 5 | The rule uses `last_terminated_reason` (persists while the pod lives) and restarts ≥2; do not switch to `waiting_reason` |
| Alert fires but the state stays `triggered` | `health-analyzer` down or lag | `oc -n openshift-cluster-observability-operator get deploy health-analyzer`; continue again |
| Act 1 answer misses the cause or `get_incidents` is absent | cluster-health MCP server down, or OLS did not load it | `oc -n observability-mcp get deploy cluster-health-mcp`; `crc-coo-ai` status |
| Lightspeed asks to approve `create_goals_graph` | korrel8r tools are not annotated read-only (`approvalType: tool_annotations`) | Presenter's choice; the answer holds without it |
| No **Add to dashboard** button | No Perses dashboard exists for the user to pick (measured 2026-12-08; the API-created starter fixes it), or monitoring UIPlugin `perses` off / no datasource | `status` (Perses project line); `reset` or `prep` recreates `ols-demo-starter`; else create a dashboard in Observe → Dashboards (Perses), reload the chat; else `crc-coo-config plugins` |
| `DASHBOARD_RESULT=NONE` after saving | Saved before the trigger, or into another Perses project with no `ols-demo` in its queries | Save from the Act 2 chart of this run into `ols-demo-starter` (or any dashboard in project `ols-demo`) |
| `cannot reach the Perses API` | `svc/perses` in `openshift-cluster-observability-operator` down, or local port 19466 taken | `oc -n openshift-cluster-observability-operator get pods -l app.kubernetes.io/name=perses`; `PPORT=<free port>` |
| An AgenticRun appears | `CRITICAL=yes` was used | `reset` (deletes `olsdemo*` runs after the alert resolves) |

## Gotchas

- The demo runs crc-logging-config with `LOG_NAMESPACES` = the CLF's current list. With the default (`goose`), `verify` would flag `ols-demo` logs as unexpected.
- goose-loggen is shared with `crc-incident-demo`. Teardown removes it only when namespace `incident-demo` is absent (D-D5).
- `rehearse` reads `ACT=1|2` at startup; the cluster's act mark does not change which acts it runs.
- The chat prompts are in the talk-track cards; the presenter pastes them, and the demo cannot see the console chat. Only `rehearse` checks the answers.
- Console and Lightspeed dashboard saves live only in the Perses database: `oc get persesdashboards -A` does not show them. A Perses project outlives its namespace. For both reasons, reset and teardown clean up through the Perses API.
- The incident map can list the alert briefly after it resolved. A rerun soon after can join the same `group_id`.

## Supporting Files

- scripts/demo.sh → stage runner: manifests, state detection, walk/continue, rehearse, dry-run and CONFIRM gates
- scripts/app/cache.py → cache workload; `CACHE_MAX_ENTRIES=0` disables eviction → OOMKilled at 128Mi (mounted from ConfigMap `ols-demo-app`)
- references/talk-track.md → presenter cards per state with the Act 1 and Act 2 prompts (read by `walk` / `continue`)

## References

- [references/talk-track.md](references/talk-track.md): one `## <state>` card per demo state plus `## start`
- `~/.agents/skills/crc-coo-ai/scripts/olstest.py`: OLS API test client used by `rehearse`
- Knowledge: `~/.agents/knowledge/coo-ocp5-observability/coo/incident-detection.md`, `ai/lightspeed-dashboards.md`, `ai/observability-mcp-servers.md`

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
