# Talk track — `walk incident demo` / `continue incident demo`

<!-- Read by `demo.sh walk` and `demo.sh continue`. "## start" is printed by
     walk only (above the card). Every other "## <state>" section is printed
     verbatim as the presenter card for that state. Keep bullets short:
     reminders, not prose. Timings and evidence come from the CRC rehearsal
     (OCP 5.0.0, COO 1.5.5, NOO 2.0.1, logging 6.7). -->

## start
**How this walk-through works**
- Story: a bad config push takes the backend down → frontend errors → alerts → **one incident** → Troubleshooting Panel finds the cause across metrics, logs and network flows
- Start: `hey walk incident demo` → this guide + where the demo is now (walk never changes anything)
- Advance: `hey continue incident demo` → runs the next safe step (dry run first), then shows the next card
- Your calls — continue stops: at the end (reset or teardown, both ask first)
- Optional proof any time: `hey incident demo evidence` (Loki lines + korrel8r neighbours, measured)

## prep
**Step 0 · Not prepared**
- Say: Incident Detection = COO health analyzer: groups firing alerts into incidents (Observe → Incidents)
- Say: Troubleshooting Panel = korrel8r: follows links alert → pod → logs → network flows → metrics
- Say: prep checks COO plugins, User Workload Monitoring, log forwarding for `incident-demo`, NOO — it installs none of them
- Say: prep deploys frontend + backend + 2 alert rules, then proves the log pipeline end to end (goose-loggen + verify)
- Watch out: prep takes ~3 min (the log check waits until goose-loggen is 3 min old)
- Next: `hey continue incident demo` (runs prep: dry run, then apply)

## ready
**Step 1 · Ready — healthy app, no incident**
- Say: frontend calls backend every second; backend needs `DATABASE_URL` from ConfigMap `backend-config`
- Say: two alert rules (warning, `for: 1m`): `IncidentDemoBackendCrashLooping` (≥2 restarts, never ready), `IncidentDemoFrontendErrors` (>50% of calls 502)
- Show: Observe → Incidents — nothing for `incident-demo` yet · Workloads → Pods in `incident-demo`: 2 Running
- Say: trigger = a bad config push (`postgres//…`, missing `:`), backend restarts with strategy Recreate → real outage
- Watch out: `CRITICAL=yes` on trigger makes the crash alert critical → OLS opens an AgenticRun (only if asked)
- Next: `hey continue incident demo` (runs trigger, waits for the crash loop)

## triggered
**Step 2 · Broken — waiting for the alerts and the incident**
- Say: no human opened a ticket: metrics → alert rules → health analyzer
- Show: Pods → backend `Error` / `CrashLoopBackOff`, restarts climbing · frontend logs `-> 502 backend unreachable: Connection refused`
- Show: Observe → Alerts → filter `IncidentDemo` → Pending → Firing (rules wait 1 min)
- Watch out: the incident appears ~3 min after trigger (measured 2m43s: pending ~1 min, firing ~2 min, grouped ~15 s later); `since trigger` above shows the clock
- Say: while waiting — both alerts land in **one** incident because they fire together in one namespace
- Next: `hey continue incident demo` (read-only wait until both alerts fire and are grouped)

## incident
**Step 3 · Incident detected — investigate**
- Show: Observe → Incidents → the new incident: both alerts, **layer/component `Others`** (user namespaces are not a platform component)
- Show: open an alert → Troubleshooting Panel (masthead app launcher → Signal Correlation) → graph: alert → Pod → Log, Netflow, Metric, Event
- Show: Logs: backend `ERROR invalid DATABASE_URL 'postgres//…'` = the root cause · frontend `502 backend unreachable` = the symptom
- Show: Network: Observe → Network Traffic → namespace `incident-demo` — frontend → `backend` Service :8080 flows carry only `SYN` (no `SYN_ACK`) while backend is down
- Show: Metrics: `incident_demo_frontend_requests_total` by `code` — 200 drops, 502 climbs
- Say: one place from "something is wrong" to "this config value is wrong" — no SSH, no grep
- Watch out: a rerun soon after a resolve joins the same incident (same group id); the timeline keeps the history after the fix
- Next: `hey continue incident demo` (runs fix: restores `DATABASE_URL`, waits for 200s)

## fixing
**Step 4 · Fixed — waiting for the alerts to resolve**
- Say: fix = restore the ConfigMap value + restart backend (in real life: revert the config push)
- Show: frontend logs `-> 200 x10 in the last 10s` · Pods: backend Running 1/1
- Show: Observe → Incidents — incident still listed; its alerts move to resolved
- Watch out: alerts resolve ~0.5–2 min after the fix (measured 35–102 s; kube-state-metrics is scraped every 2 min); the incident map can list an alert a little longer
- Next: `hey continue incident demo` (read-only wait until the alerts resolve)

## resolved
**Step 5 · Resolved — demo complete**
- Say: detect (alerts) → group (incident) → explain (panel: logs + flows + metrics) → fix → verify (alerts resolved)
- Show: Observe → Incidents → timeline: the incident with start and end
- Say: same evidence via Lightspeed chat → `crc-ols-demo`
- Next — pick one (continue stops here; both ask before changing anything):
  - run again: `hey reset incident demo` (healthy app, namespace kept) → `hey continue incident demo`
  - finish: `hey teardown incident demo` (deletes namespace `incident-demo`; goose-loggen too unless `ols-demo` is prepared)
