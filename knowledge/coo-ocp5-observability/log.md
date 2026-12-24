# Directory Update Log

<!-- Append-only. Newest entries at top. -->

## 2026-12-23 19:18
- Removed stale log.md.lock (locks now in /tmp/agentfs-locks-$UID, agentfs-setup f927358) (knowledge/coo-ocp5-observability/log.md.lock)

## 2026-12-09 14:53
- crc-baseline-alerts: boot write burst fragments etcd (cause isolated, Prometheus timeline); etcdDatabaseHighFragmentationRatio dropped + replaced by >1 GiB rule in crc-post-setup-config 1.7.0; defrag 2026-12-09 263→128 MB (knowledge/coo-ocp5-observability/coo/crc-baseline-alerts.md)

## 2026-12-08 22:20
- coo-ocp5-observability index: COO sub-bundle description covers alert tuning (knowledge/coo-ocp5-observability/index.md)
- coo/index.md: add sno-alert-tuning, refresh crc-baseline-alerts description (knowledge/coo-ocp5-observability/coo/index.md)

## 2026-12-08 22:19
- Update CRC baseline alerts: HighOverallControlPlaneMemory row, ODFCorePodRestarted now replaced, ARC/AlertingRule persistence, new-cluster re-run table, cnpg boot noise (knowledge/coo-ocp5-observability/coo/crc-baseline-alerts.md)
- New concept: tuning platform alerts on single-node OpenShift (HA thresholds, restart counters across boots, silence vs ARC vs AlertingRule, changes vs increase, Loki short-name clash) (knowledge/coo-ocp5-observability/coo/sno-alert-tuning.md)

## 2026-12-08 17:25
- crc-baseline-alerts: duplicate silences expired (knowledge/coo-ocp5-observability/coo/crc-baseline-alerts.md)

## 2026-12-08 17:23
- coo index: link crc-baseline-alerts (knowledge/coo-ocp5-observability/coo/index.md)
- coo-ocp5-observability: CRC baseline alerts and etcd defrag on single node (knowledge/coo-ocp5-observability/coo/crc-baseline-alerts.md)
- coo-ocp5-observability: CRC baseline alerts (who silences what, Alertmanager vs ALERTS triage) and measured etcd defrag on single node (knowledge/coo-ocp5-observability/coo/crc-baseline-alerts.md)

## 2026-12-08 17:22
- coo-ocp5-observability: CRC baseline alerts (who silences what, Alertmanager vs ALERTS triage) and measured etcd defrag on single node (knowledge/coo-ocp5-observability/coo/crc-baseline-alerts.md)

## 2026-12-07 22:29
- lightspeed-dashboards: confirmed an API-created empty dashboard makes Add to dashboard appear (crc-ols-demo v1.1.0 cycle) (knowledge/coo-ocp5-observability/ai/lightspeed-dashboards.md)

## 2026-12-07 22:12
- lightspeed-dashboards: Add to dashboard measured 2026-12-08 (needs an existing dashboard; saves via the Perses API, not CRs; Perses projects outlive namespaces; API commands) (knowledge/coo-ocp5-observability/ai/lightspeed-dashboards.md)

## 2026-12-07 20:38
- Custom NetObserv health alert from a user namespace; app + network alerts in one incident (crc-incident-demo v1.1) (knowledge/coo-ocp5-observability/coo/incident-detection.md)

## 2026-12-07 20:37
- Custom NetObserv health alert from a user namespace; app + network alerts in one incident (crc-incident-demo v1.1) (knowledge/coo-ocp5-observability/coo/network-observability.md)

## 2026-12-07 18:33
- Metrics target flow filter: filters-prom stage, measured Thanos scope (knowledge/coo-ocp5-observability/coo/network-observability.md)

## 2026-12-07 16:35
- NetObservNoFlows counts pre-filter ingest (corrected) (knowledge/coo-ocp5-observability/coo/network-observability.md)
- Limiting stored flows: processor.filters vs slicesConfig vs flowFilter, measured (knowledge/coo-ocp5-observability/coo/network-observability.md)

## 2026-12-07 16:13
- uiplugins: console path Observe → Alerting → Incidents (knowledge/coo-ocp5-observability/coo/uiplugins.md)

## 2026-12-07 16:12
- incident-detection: Incidents is a tab under Observe → Alerting (plugin manifest) (knowledge/coo-ocp5-observability/coo/incident-detection.md)

## 2026-12-07 15:29
- network-observability: two-LokiStack auto-detect pitfall (crc-coo-config v2.2.7) (knowledge/coo-ocp5-observability/coo/network-observability.md)

## 2026-12-07 15:15
- enhancement-plan: Phase 13 row (crc-ols-demo G13) (knowledge/coo-ocp5-observability/enhancement-plan.md)
- lightspeed-dashboards: measured OOM memory chart (sparse) from crc-ols-demo (knowledge/coo-ocp5-observability/ai/lightspeed-dashboards.md)

## 2026-12-07 14:52
- coo-ocp5-observability: GooseCrashLooping fixed in crc-coo-config 2.2.6 (knowledge/coo-ocp5-observability/coo/incident-detection.md)

## 2026-12-07 14:48
- coo-ocp5-observability: crash-loop alerting on OCP 5 (KSM 2m scrape, waiting_reason not captured; restarts+ready works) (knowledge/coo-ocp5-observability/coo/incident-detection.md)

## 2026-12-07 14:47
- coo-ocp5-observability: Phase 12 done (crc-incident-demo G12 results) (knowledge/coo-ocp5-observability/enhancement-plan.md)

## 2026-12-07 14:10
- Record Phase 11 result (knowledge/coo-ocp5-observability/enhancement-plan.md)

## 2026-12-07 14:09
- Toolsets are operator-managed; netobserv tools appear once a FlowCollector exists (measured) (knowledge/coo-ocp5-observability/ai/olsconfig-mcp-fields.md)
- netflow store row: LokiStack loki in netobserv, verified (knowledge/coo-ocp5-observability/coo/incident-detection.md)
- Index network-observability.md (knowledge/coo-ocp5-observability/coo/index.md)

## 2026-12-07 14:08
- Add NOO 2.0 integration reference: korrel8r netflow, incident detection, Lightspeed netobserv toolset (measured) (knowledge/coo-ocp5-observability/coo/network-observability.md)

## 2026-12-07 13:55
- Join Phase 10 row into the decision table (knowledge/coo-ocp5-observability/enhancement-plan.md)
- Record Phase 10 result (knowledge/coo-ocp5-observability/enhancement-plan.md)

## 2026-12-07 13:14
- Measured: deleted-namespace logs not queryable through the gateway (knowledge/coo-ocp5-observability/backends/loki-and-clf.md)
- Chosen setup: LOG_NAMESPACES includes demo namespaces (revised D2) (knowledge/coo-ocp5-observability/backends/loki-and-clf.md)

## 2026-12-07 13:13
- Record D-D6, D-R1 done, Phase 9 result and deleted-namespace finding (knowledge/coo-ocp5-observability/enhancement-plan.md)

## 2026-12-07 12:54
- Update enhancement-plan frontmatter tags and timestamp (knowledge/coo-ocp5-observability/enhancement-plan.md)
- Add NOO + demo skills extension: decisions, phases 8-14, gates G9-G14, Phase 8 findings (knowledge/coo-ocp5-observability/enhancement-plan.md)

## 2026-12-04 23:21
- incident detection: OLS investigation results, rule aggregation (knowledge/coo-ocp5-observability/coo/incident-detection.md)
- model choice: revised thresholds with measured results, test policy (knowledge/coo-ocp5-observability/ai/model-choice-for-tools.md)

## 2026-12-04 23:20
- dashboards: measured show_timeseries (Opus 5/5, Qwen smoke), byokRAGOnly not needed, Add to dashboard untested (knowledge/coo-ocp5-observability/ai/lightspeed-dashboards.md)

## 2026-12-04 22:49
- plan: D3/D4/Q4/model decisions revised (supported image + filter, kubernetes headers, no routes, tool_annotations, Opus default) (knowledge/coo-ocp5-observability/enhancement-plan.md)

## 2026-12-04 22:48
- incident detection: supported image mcp deploy facts, measured OLS results (knowledge/coo-ocp5-observability/coo/incident-detection.md)
- model choice: measured Qwen/glm/Opus results, revised decision Opus default (knowledge/coo-ocp5-observability/ai/model-choice-for-tools.md)

## 2026-12-04 22:47
- OLSConfig fields: header types corrected (kubernetes), approval default never + API decision endpoint, guardrails, responses API limit, 48 tools (knowledge/coo-ocp5-observability/ai/olsconfig-mcp-fields.md)
- MCP landscape: measured tools/annotations/headers, kubernetes header type, inspection vs INSTRUCTIONS, no routes (knowledge/coo-ocp5-observability/ai/observability-mcp-servers.md)

## 2026-12-04 21:45
- Simulated incident results (knowledge/coo-ocp5-observability/coo/incident-detection.md)

## 2026-12-04 21:27
- Phase 5 findings (knowledge/coo-ocp5-observability/ai/lightspeed-dashboards.md)
- Phase 5 findings (knowledge/coo-ocp5-observability/coo/incident-detection.md)

## 2026-12-04 21:18
- Phase 4 tracing findings (knowledge/coo-ocp5-observability/coo/uiplugins.md)
- Phase 4 tracing findings (knowledge/coo-ocp5-observability/backends/tracing-options.md)

## 2026-12-04 21:07
- ConsolePlugin names per UIPlugin (knowledge/coo-ocp5-observability/coo/uiplugins.md)

## 2026-12-04 21:06
- Measured Logging 6.7 results on CRC (knowledge/coo-ocp5-observability/backends/loki-and-clf.md)

## 2026-12-04 20:53
- coo-ocp5-observability: noobaa core HA standby and CNPG PDB alert notes (knowledge/coo-ocp5-observability/backends/object-store-on-crc.md)

## 2026-12-04 20:42
- coo-ocp5-observability: object-store-on-crc measured results, CSISnapshot blocker, OBC finalizer race, curl sigv4 403 (knowledge/coo-ocp5-observability/backends/object-store-on-crc.md)

## 2026-12-04 20:03
- coo-ocp5-observability: update coo/incident-detection.md with Phase 1 observations (Available before ready; korrel8r fixed store URLs) (knowledge/coo-ocp5-observability/coo/incident-detection.md)
- coo-ocp5-observability: update coo/uiplugins.md with Phase 1 observations (Available before ready; korrel8r fixed store URLs) (knowledge/coo-ocp5-observability/coo/uiplugins.md)

## 2026-12-04 19:54
- coo-ocp5-observability: coo index (knowledge/coo-ocp5-observability/coo/index.md)
- coo-ocp5-observability: backends index (knowledge/coo-ocp5-observability/backends/index.md)
- coo-ocp5-observability: ai index (knowledge/coo-ocp5-observability/ai/index.md)

## 2026-12-04 19:47
- coo-ocp5-observability: index audit (knowledge/coo-ocp5-observability/index.md)
- coo-ocp5-observability: indexes (knowledge/coo-ocp5-observability/index.md)
- **Creation**: Generated 11 concept docs from session context (0 updated).
- **Creation**: coo/ — coo-on-ocp5.md, uiplugins.md, incident-detection.md.
- **Creation**: ai/ — olsconfig-mcp-fields.md, lightspeed-dashboards.md, observability-mcp-servers.md, model-choice-for-tools.md.
- **Creation**: backends/ — loki-and-clf.md, tracing-options.md, object-store-on-crc.md.
- **Creation**: enhancement-plan.md (sub-bundle root).
- **Update**: Wrote index.md for coo-ocp5-observability/, coo/, ai/, backends/.

## 2026-12-04 19:46
- coo-ocp5-observability: add concept enhancement plan and decisions (knowledge/coo-ocp5-observability/enhancement-plan.md)
- coo-ocp5-observability: add concept object storage on CRC (MCG standalone) (knowledge/coo-ocp5-observability/backends/object-store-on-crc.md)
- coo-ocp5-observability: add concept tracing options on CRC (knowledge/coo-ocp5-observability/backends/tracing-options.md)

## 2026-12-04 19:45
- coo-ocp5-observability: add concept Loki and CLF behaviour (knowledge/coo-ocp5-observability/backends/loki-and-clf.md)
- coo-ocp5-observability: add concept model choice for OLS tool calls (knowledge/coo-ocp5-observability/ai/model-choice-for-tools.md)

## 2026-12-04 19:44
- coo-ocp5-observability: add concept OLSConfig 2.0.1 MCP and tool-control fields (knowledge/coo-ocp5-observability/ai/olsconfig-mcp-fields.md)
- coo-ocp5-observability: add concept uiplugins (knowledge/coo-ocp5-observability/coo/uiplugins.md)
- coo-ocp5-observability: add concept Observability MCP servers landscape (knowledge/coo-ocp5-observability/ai/observability-mcp-servers.md)
- coo-ocp5-observability: add concept Lightspeed show_timeseries Perses dashboard prerequisites (knowledge/coo-ocp5-observability/ai/lightspeed-dashboards.md)

## 2026-12-04 19:43
- coo-ocp5-observability: add concept Incident detection vs korrel8r vs Lightspeed (knowledge/coo-ocp5-observability/coo/incident-detection.md)
- coo-ocp5-observability: add concept COO UIPlugin types and fields (knowledge/coo-ocp5-observability/coo/uiplugins.md)
- coo-ocp5-observability: add concept COO 1.5.5 on OCP 5 install facts (knowledge/coo-ocp5-observability/coo/coo-on-ocp5.md)

## 2026-12-04 19:42

- Created OKF knowledge bundle structure.
