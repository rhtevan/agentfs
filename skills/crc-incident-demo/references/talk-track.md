# Talk track — `walk incident demo` / `continue incident demo`

<!-- Read by `demo.sh walk` and `demo.sh continue`. "## start" is printed by
     walk only (above the card). Every other "## <state>" section is printed
     verbatim as the presenter card for that state. Keep bullets short:
     reminders, not prose. Timings and evidence come from the CRC rehearsal
     (OCP 5.0.0, COO 1.5.5, NOO 2.0.1, logging 6.7, Tempo platform, 2026-12-08). -->

## start
**How this walk-through works**
- Story: a bad config push takes the backend down → frontend errors → 3 alerts (app + network) → **one incident** → find the cause with metrics, logs, traces and network flows
- Four showcases: ① metrics, logs, traces + incident capture · ② Troubleshooting Panel · ③ Network Traffic (NetObserv flows in Loki) · ④ Network Health (NetObserv metrics + alert)
- Start: `hey walk incident demo` → this guide + where the demo is now (walk never changes anything)
- Advance: `hey continue incident demo` → runs the next safe step (dry run first), then shows the next card
- Your calls — continue stops: at the end (reset or teardown, both ask first)
- Optional proof any time: `hey incident demo evidence` (logs, traces, flows, health alert, korrel8r — all measured)

## prep
**Step 0 · Not prepared**
- Say: one namespace `incident-demo`, every signal on: UWM metrics + Perses dashboard, logs (Loki), traces (OTLP → Tempo), network flows + flow metrics (NetObserv)
- Say: prep checks COO plugins (Incidents, Troubleshooting Panel, Perses), UWM, log forwarding, tracing, NetObserv flow filters — it installs none of them
- Say: prep deploys frontend + backend (traced), 3 alert rules, the dashboard, then proves the log pipeline end to end (goose-loggen + verify)
- Watch out: prep takes ~3 min the first time (the log check waits until goose-loggen is 3 min old)
- Next: `hey continue incident demo` (runs prep: dry run, then apply)

## ready
**Step 1 · Ready — healthy app, baseline**
- Say: frontend calls backend every second; backend needs `DATABASE_URL` from ConfigMap `backend-config`
- Show ① metrics: Observe → Dashboards (Perses) → project `incident-demo` → **Incident demo — app and network**: calls/s all `200`, 5xx 0 %, p95 latency, restarts 0, network "undelivered" 0 %
- Show ① traces: Observe → Traces → service `frontend` → a trace: `GET /api/orders` (frontend) → `GET /api/orders` (backend) → `SELECT orders`
- Show ③/④ baseline: Observe → Network Traffic → Topology, namespace `incident-demo` · Observe → Network Health → Namespaces: nothing for `incident-demo`
- Say: 3 alert rules (warning, `for: 1m`): crash loop (KSM), frontend 5xx > 50 % (app metric), **traffic undelivered to backend pods > 50 %** (NetObserv metric, label `netobserv="true"` → Network Health)
- Say: trigger = a bad config push (`postgres//…`, missing `:`), backend restarts with strategy Recreate → real outage
- Watch out: `CRITICAL=yes` on trigger makes the crash alert critical → OLS opens an AgenticRun (only if asked)
- Next: `hey continue incident demo` (runs trigger, waits for the crash loop)

## triggered
**Step 2 · Broken — waiting for the alerts and the incident**
- Say: no human opened a ticket: metrics + flow metrics → alert rules → health analyzer
- Show: Pods → backend `Error` / `CrashLoopBackOff`, restarts climbing · dashboard: 502 line up, undelivered → 100 %
- Show: Observe → Alerting → Alerts → filter `IncidentDemo` → Pending → Firing
- Watch out: measured order: network + 5xx alerts pending ~35 s, firing ~1m40s; crash loop firing ~2m45s (kube-state-metrics scraped every 2 min); incident at **~3.5 min** (214 s); `since trigger` above shows the clock
- Say: while waiting — the network alert sees the outage first: the flows show the frontend's SYNs reach no backend pod
- Next: `hey continue incident demo` (read-only wait until all 3 alerts fire and are grouped)

## incident
**Step 3 · Incident detected — walk the four showcases**
- ① Show incident: Observe → Alerting → Incidents → one incident, **3 alerts**: crash loop + frontend 5xx + traffic undelivered (layer/component `Others`)
- ① Show metrics: Perses dashboard — calls/s `502` only, 5xx 100 %, backend restarts climbing, bytes "received by pods" → 0
- ① Show logs: Observe → Logs, namespace `incident-demo`: backend `ERROR invalid DATABASE_URL 'postgres//…'` (**root cause**) · frontend `502 backend unreachable … trace_id=…` (symptom)
- ① Show traces: Observe → Traces → service `frontend`, status error → red `GET /api/orders`, **no backend child span** (request never arrived) · service `backend` → `startup: connect orders database` error: invalid DATABASE_URL
- ② Show Troubleshooting Panel: open an alert → masthead app launcher → Signal Correlation → alert → Pod → Log, **Trace**, Netflow, Metric, Event; follow Pod → Log (root cause) and Pod → Trace
- ③ Show Network Traffic: Observe → Network Traffic → Traffic flows, namespace `incident-demo` → frontend → backend :8080 records with TCP flags `SYN` only, no `SYN_ACK`; Topology: edge frontend → backend Service, nothing reaches the backend pod
- ④ Show Network Health: Observe → Network Health → Namespaces → `incident-demo`: **Frontend traffic to the backend Service reaches no backend pod — 100 %** (custom NetObserv rule, same alert as in the incident)
- Say: one console, four views, one answer: "this config value is wrong" — no SSH, no grep
- Watch out: only demo namespaces appear in Network Traffic/Health (crc-noo-config flow filter goose,incident-demo,ols-demo) — that is the demo focus, not a bug
- Next: `hey continue incident demo` (runs fix: restores `DATABASE_URL`, waits for 200s)

## fixing
**Step 4 · Fixed — waiting for the alerts to resolve**
- Say: fix = restore the ConfigMap value + restart backend (in real life: revert the config push)
- Show: frontend logs `-> 200 x10 in the last 10s` · dashboard: 200s back, undelivered → 0 % · Traces: backend spans return
- Show: Observe → Alerting → Incidents — incident still listed; its alerts move to resolved
- Watch out: measured: network + 5xx alerts resolve in < 1 min, crash loop ~1.5 min (all resolved 84 s after the fix); the incident map can list an alert a little longer
- Next: `hey continue incident demo` (read-only wait until the alerts resolve)

## resolved
**Step 5 · Resolved — demo complete**
- Say: detect (app + network alerts) → group (one incident) → explain (metrics, logs, traces, flows, health) → fix → verify (alerts resolved)
- Show: Observe → Alerting → Incidents → timeline: the incident with start and end · Network Health: `incident-demo` healthy again
- Say: same evidence via Lightspeed chat → `crc-ols-demo`
- Next — pick one (continue stops here; both ask before changing anything):
  - run again: `hey reset incident demo` (healthy app, namespace kept) → `hey continue incident demo`
  - finish: `hey teardown incident demo` (deletes namespace `incident-demo`, then its leftover Perses project; goose-loggen too unless `ols-demo` is prepared)
