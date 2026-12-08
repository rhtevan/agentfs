# Talk track — `walk ols demo` / `continue ols demo`

<!-- Read by `demo.sh walk` and `demo.sh continue`. "## start" is printed by
     walk only (above the card). Every other "## <state>" section is printed
     verbatim as the presenter card for that state. Keep bullets short.
     Timings and tool lists come from the CRC rehearsal (OCP 5.0.0, COO 1.5.5,
     lightspeed-operator 2.0.1, default model claude-opus-5-5). -->

## start
**How this walk-through works**
- Story: a cache loses its size limit → OOMKilled again and again → incident → **Lightspeed** finds the root cause (Act 1) → Lightspeed charts it and you save the chart to a dashboard in plain language (Act 2) → fix
- Start: `hey walk ols demo` → this guide + where the demo is now (walk never changes anything)
- Advance: `hey continue ols demo` → runs the next safe step (dry run first), then shows the next card
- You type the prompts in the console's Lightspeed chat; tool approvals there are yours
- Optional dry rehearsal before an audience: `hey rehearse ols demo` (OLS API, costs Opus tokens)

## prep
**Step 0 · Not prepared**
- Say: Lightspeed 2.0 reaches observability data through MCP: `get_incidents` (COO health analyzer), korrel8r (logs, metrics, objects), `show_timeseries` (charts)
- Say: prep checks COO plugins (Incidents, Perses), UWM, log forwarding for `ols-demo`, the OLS MCP servers — it installs none of them
- Say: prep deploys a `cache` Deployment (limit 128Mi) + one alert rule, then proves the log pipeline (goose-loggen + verify)
- Watch out: first prep ~3 min (the log check waits until goose-loggen is 3 min old); ~30 s when goose-loggen already runs
- Next: `hey continue ols demo` (runs prep: dry run, then apply)

## ready
**Step 1 · Ready — healthy cache**
- Say: `cache` keeps at most `CACHE_MAX_ENTRIES` (32) 1 MiB entries — ConfigMap `cache-config`
- Say: trigger = a config change to `CACHE_MAX_ENTRIES=0` → eviction off → memory climbs to the limit → OOMKilled
- Say: alert `OlsDemoCacheOOMKilled` (warning): last termination OOMKilled + ≥2 restarts, `for: 1m`
- Watch out: `CRITICAL=yes` on trigger → OLS also opens an AgenticRun (only if asked)
- Next: `hey continue ols demo` (runs trigger, waits for the first OOMKill)

## triggered
**Step 2 · Broken — waiting for the alert and the incident**
- Show: Pods → `cache` restarts climbing, last state `OOMKilled`
- Show: pod logs: `WARN … eviction disabled, the cache grows without bound`, then `size=… MiB` climbing
- Watch out: the incident appears ~4 min after trigger (rehearsal: first OOMKill 62 s, alert firing ~3m40s, grouped 3m56s)
- Say: while waiting — nobody has opened Lightspeed yet; the alert and the incident exist on their own
- Next: `hey continue ols demo` (read-only wait until the alert fires and is grouped)

## incident
**Act 1 · Ask Lightspeed for the root cause**
- Show: Observe → Alerting → Incidents → the incident (layer/component `Others`)
- Show: open Lightspeed (✨ in the console header) and paste:
  ```
  Investigate the current incident in the ols-demo namespace: find the incident, correlate the related objects and logs, and tell me the likely root cause.
  ```
- Say: watch the tool calls: `get_incidents` → `get_alerts` → pods / `pods_log` / `events_list` → korrel8r `create_goals_graph` → answer (~30 s)
- Say: expected answer: OOMKilled at the 128Mi limit because `CACHE_MAX_ENTRIES=0` disables eviction (unbounded cache)
- Watch out: korrel8r `create_goals_graph` asks for approval (not annotated read-only) — your decision; approve it to show the correlation, the answer holds either way (rehearsal 3/3 with it denied)
- Next: `hey continue ols demo` (switches the card to Act 2 — changes nothing on the cluster)

## act2
**Act 2 · A dashboard in plain language**
- Show: in the same chat, paste:
  ```
  Chart the memory working set of the cache pod in namespace ols-demo over the last 30 minutes.
  ```
- Say: Lightspeed calls `show_timeseries` → an inline Perses chart: the OOM sawtooth (climb to 128Mi, drop, repeat)
- Watch out: the chart is sparse — 30–60 s samples miss most peaks, so it reads as a jagged climb, not a clean sawtooth
- Show: click **Add to dashboard** under the chart → pick **OLS demo** (`ols-demo-starter`, project `ols-demo`) → save
- Watch out: the button shows only once a dashboard exists — prep created the empty starter; if it is missing, create a dashboard in Observe → Dashboards (Perses), then reload the chat
- Show: Observe → Dashboards (Perses) at `/monitoring/v2/dashboards` → project `ols-demo` → the dashboard with the chart
- Watch out: the dashboard check finds only what the browser saved — no click, no dashboard
- Next: `hey continue ols demo` (read-only: asks the Perses API for dashboards saved since the trigger)
- Skip Act 2: `hey fix ols demo`

## saved
**Act 2 · Dashboard saved**
- Show: the dashboard check above — name, panels, query
- Say: from a question to a reusable dashboard without writing PromQL or YAML
- Say: fix = the change Lightspeed pointed to: `CACHE_MAX_ENTRIES` back to 32
- Next: `hey continue ols demo` (runs fix, waits for a steady pod)

## fixing
**Step 4 · Fixed — waiting for the alert to resolve**
- Show: pod logs `cache entries=32 size=32 MiB max_entries=32` — flat
- Show: the saved dashboard: the sawtooth stops, memory flat
- Optional: ask Lightspeed `Is the cache in ols-demo healthy now?`
- Watch out: the alert resolves once the old pod's series are gone — rehearsal 18 s, up to ~2 min (kube-state-metrics every 2 min)
- Next: `hey continue ols demo` (read-only wait until the alert resolves)

## resolved
**Step 5 · Resolved — demo complete**
- Say: alert → incident → Lightspeed root cause (MCP: incidents + korrel8r + logs) → chart → dashboard → fix
- Say: same incident, no Lightspeed → the Troubleshooting Panel (`crc-incident-demo`)
- Next — pick one (continue stops here; both ask before changing anything):
  - run again: `hey reset ols demo` (healthy cache; saved dashboards in Perses project `ols-demo` deleted, starter emptied; namespace kept) → `hey continue ols demo`
  - finish: `hey teardown ols demo` (deletes namespace `ols-demo`, then Perses project `ols-demo`; goose-loggen too unless `incident-demo` is prepared)
