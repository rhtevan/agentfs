---
type: Decision
title: COO Observability Enhancement Plan for CRC (OCP 5)
description: Agreed decisions (D1–D8, Q1–Q8), the skill split, the phase order, and the validation gates for extending the crc-coo-config skill to monitoring, logging, tracing, troubleshooting, incident detection and Lightspeed/MCP integration.
tags: [coo, plan, decision, crc, skills, lightspeed, mcp, logging, tracing, netobserv, demo]
timestamp: 2026-12-07T15:20:00-05:00
---

# COO Observability Enhancement Plan for CRC (OCP 5)

## Scope

Monitoring (Perses + Incident Detection), Logging (full chain), Tracing,
Troubleshooting Panel, and Lightspeed integration (dashboard creation,
incident analysis through MCP).

## Skill split

| Skill | Owns |
|-------|------|
| `crc-coo-config` | COO install, UIPlugins (Logging/DistributedTracing only when a backend is detected), Perses global datasource, incident simulate/clear |
| `crc-odf-mcg-config` | MCG standalone, PV-pool backing store, ObjectBucketClaim |
| `crc-logging-config` | loki-operator + LokiStack, cluster-logging + ClusterLogForwarder, `goose-loggen` test workload |
| `crc-tracing-config` | OTel operator + collector, TempoMonolithic |
| `crc-coo-ai` | OLS introspection/featureGates/mcpServers/toolsApprovalConfig, cluster-health MCP deploy (+ filter sidecar). No Routes or goose snippets. **Never touches providers or models** |

## Decisions

| ID | Decision |
|----|----------|
| D2 | Full logging chain, collection limited to namespace `goose`; tracing via TempoMonolithic in memory |
| D3 | Deploy the cluster-health-analyzer MCP. **Revised:** use the supported COO image digest (it has `mcp`), not the upstream quay image; add a filter sidecar that strips `<INSTRUCTIONS>` (OLS tool-result inspection) |
| D4 | Register korrel8r + cluster-health MCP in OLS. **Revised:** header type `kubernetes` (`client` does not carry the console user's token); **no Routes or goose snippets**, as both servers stay inside CRC (user decision) |
| D5 | Skip the korrel8r incident domain (operator-managed config) |
| D6 | `enableAgentNavigation` is an optional flag, off by default |
| D7 | Retire the legacy `install-coo.sh` (needs explicit consent before deletion) |
| Q4 | **Revised:** `toolsApprovalConfig.approvalType: tool_annotations` (was `always`). Write/destructive tools and korrel8r (no annotations) still prompt; 31 read-only built-in tools and `get_incidents` do not |
| Q6 | Loki retention 2 days; PV-pool 25Gi; Tempo 2Gi; ≥ 80 GB free disk pre-check |
| Q7 | Report after each phase and wait; inside a phase, stop on a failed check, a second failure of the same approach, or an irreversible step |
| Model | **Revised:** the OLS default is now `claude-opus-5-5` (user decision after measured Qwen/glm/Opus results); Qwen is still tested explicitly (see `ai/model-choice-for-tools.md`) |

## Phase order

0. Baseline fixes to crc-coo-config (AllNamespaces OperatorGroup, CSV poll, condition waits)
1. COO + Monitoring/TroubleshootingPanel UIPlugins
2. MCG standalone
3. Logging (Loki + CLF + Logging UIPlugin)
4. Tracing (OTel + Tempo + DistributedTracing UIPlugin)
5. Perses global datasource + x509 restart workaround + incident simulation
6. Lightspeed (show_timeseries) + MCP servers + tool approval
7. Skill quality: spec tables, tests, skill-eval, CHANGELOG

## Validation gates

| Gate | Pass |
|------|------|
| G1 | `install --dry-run` reports PENDING, then CONVERGED after apply; CSV Succeeded |
| G2 | Every UIPlugin `Available=True`, `Degraded=False`; console plugin listed |
| G3 | Perses panel returns data through the global datasource with no x509 error |
| G4 | A simulated incident appears in `cluster:health:components:map` within 10 min; clear removes it |
| G5 | `show_timeseries` is in the OLS tool list; a PersesDashboard is saved |
| G6 | OLS lists the korrel8r + cluster-health tools; the 3-step chain completes |
| G7 | A second run of every stage reports CONVERGED |
| G8 | skill-eval ≥ quality 66.7 / observable 75 / build 100 |
| Extra | goose-loggen line count from `oc logs` matches LogQL `count_over_time`; before/after resource and disk snapshots for MCG |

## Extension (2026-12-07): Network Observability + two demo skills

Scope option B: upgrade `crc-noo-config` for OCP 5 and wire it into korrel8r
and Incident Detection, then add two walk-through demos (S2):
`crc-incident-demo` (Incident Detection + Troubleshooting Panel) and
`crc-ols-demo` (Lightspeed troubleshooting + NL dashboard creation).

| ID | Decision |
|----|----------|
| D2 | **Revised (L1):** `crc-logging-config` owns `LOG_NAMESPACES` (default `goose`); applied as `goose incident-demo ols-demo`. Demo `prep` checks it, never edits the forwarder |
| Loggen | Removed by hand 2026-12-05. Phase 9 adds `loggen-remove`. Both demos `prep` it (`loggen` → `verify` as a pipeline health check) and `teardown` it through `crc-logging-config` |
| D-N1 | NOO stores flows in LokiStack `loki` (1x.demo, tenant mode `openshift-network`) in `netobserv` on MCG, so the gateway is `loki-gateway-http.netobserv.svc:8080` (korrel8r's fixed netflow URL) |
| D-N2 | All GA eBPF features (PacketDrop needs `privileged: true`), sampling 50 |
| D-N3 | OLS `netobserv` toolset — Phase 8: already enabled in the operator-managed `openshift-mcp-server-config`; no OLSConfig change |
| D-L1 | Demo namespaces `incident-demo`, `ols-demo` |
| D-D1 | Demo scripts live in the skill (no gist) |
| D-D2 | Separate scenarios: crash-loop + 5xx (incident demo), OOMKilled memory leak (OLS demo) |
| D-D3 | `crc-ols-demo` has a `rehearse` stage (OLS API, costs Opus tokens) |
| D-D4 | `walk` asks before resetting a finished run |
| D-D5 | A demo `teardown` removes `goose-loggen` only when the other demo is not prepared |
| D-D6 | Demo alerts are `warning` by default (no AgenticRun); `trigger CRITICAL=yes` opts into the agentic tie-in |
| D-R1 | Done 2026-12-07: deleted the 2 leftover `goosedeploymentunavailable-goose-*` AgenticRuns; kept `webserverimagepullfailure-*` (agents demo) and `ota-*` |
| Phase 9 | Done 2026-12-07: crc-logging-config v1.1.0 — CLF includes `goose,incident-demo,ols-demo`; marker 5/5 in Loki; `loggen-remove` T10 pass; skill-check 20/0/0. Finding: logs of a **deleted** namespace are not queryable through the gateway (`You don't have permission to access this tenant`) → demos keep their namespace on `reset` |
| Phase 10 | Done 2026-12-07: crc-noo-config v2.0.0 — NOO v2.0.1 in `openshift-netobserv-operator`; LokiStack `loki` (openshift-network) on MCG; FlowCollector with all 7 GA features (NetworkEvents = TP, EbpfManager = unsupported: excluded); G10 pass (4170 flows/10 min, korrel8r `netflow:network=23`); G14 pass (58% requests, +364 Mi; actual 60%). Default NOO alerts are warning/info only → no AgenticRuns; `NetpolDenied` absent (needs NetworkEvents) |
| Phase 11 | Done 2026-12-07: G11 pass — DNS REFUSED trigger fired `DNSErrors_PerDstNamespaceWarning` + `DNSErrors_Warning` (+5:30), both in one incident group (`layer=Others`); openshift-mcp-server lists the 3 `netobserv_*` tools without restart; OLS (Opus) answered a flow question via `netobserv_list_flows` (1/1). Knowledge: `coo/network-observability.md` |
| Phase 12 | Done 2026-12-07: crc-incident-demo v1.0.0 — G12 pass: two full walk/continue cycles (prep 3m07s; trigger → incident 2m43s; fix ~7 s; resolved 35–102 s); both alerts in one group, layer `Others`; `evidence` PASS (Loki backend ERROR + frontend 502, korrel8r `log:application`, `netflow:network`, `metric:metric`, `alert:alert`); flows frontend → backend :8080 SYN-only during the outage; reset/teardown refuse without CONFIRM; skill-check 20/0/0; shellcheck 0. Finding: kube-state-metrics is scraped every 2 min and the pod alternates `terminated/Error` / `waiting/CrashLoopBackOff` → `waiting_reason` series not captured; crash alert uses restarts ≥2 and ready == 0 |
| Phase 13 | Done 2026-12-07: crc-ols-demo v1.0.0 — G13 pass: Act 1 rehearse (Opus, approvals denied) **3/3** root cause (`get_incidents` → pods/logs/events → korrel8r `create_goals_graph`; every answer named `CACHE_MAX_ENTRIES=0` → no eviction → OOMKilled at 128Mi; 27–38 s); Act 2 `show_timeseries` 1/1 (22 s; chart sparse); prep 11–34 s with goose-loggen running; trigger → first OOMKill 62 s → incident 3m56s (layer `Others`); fix ~20 s, resolved 18 s later; walk/continue through incident → act2 → dashboard-check (`NONE` without a browser click) → fix → resolved; reset/teardown refuse without CONFIRM; skill-check 20/0/0; shellcheck 0. Alert `OlsDemoCacheOOMKilled` = last_terminated_reason OOMKilled + restarts ≥2 (stable under the 2 min KSM scrape). Not run live: CRITICAL apply, Add to dashboard click, CONFIRM reset/teardown |

### Phases 8–14

8. NOO research (read-only) and resource projection
9. `crc-logging-config` v1.1.0: `LOG_NAMESPACES`, `loggen-remove`
10. `crc-noo-config` v2.0.0: staged script, LokiStack mode, apply
11. Integration: NOO alerts → incidents, OLS netobserv tools, knowledge bundle
12. `crc-incident-demo`
13. `crc-ols-demo`
14. skill-eval, shellcheck, README/index, `hey git`

| Gate | Pass |
|------|------|
| G9 | Forwarder inputs list the 3 namespaces; a marker line from a temp pod in `incident-demo` is in Loki |
| G10 | FlowCollector Ready; korrel8r `create_neighbors_graph` from a pod returns netflow objects |
| G11 | A NOO alert appears in `cluster_health_components_map`; OLS lists `list_flows` / `get_flow_metrics` |
| G12 | `crc-incident-demo` full walk/continue rehearsal; panel shows logs and netflow |
| G13 | `crc-ols-demo` root cause 3/3 via `rehearse`; chart renders; PersesDashboard after the user's click |
| G14 | Memory requests stay ≤ 75% after Phase 10 |

### Phase 8 findings (2026-12-07, read-only)

| Item | Finding |
|------|---------|
| NOO package | `stable` → v2.0.1; AllNamespaces only; suggested namespace `openshift-netobserv-operator`; CRDs FlowCollector `v1beta2`, FlowCollectorSlice/FlowMetric `v1alpha1` |
| FlowCollector example (2.0.1) | `deploymentModel: Service`, `processor.consumerReplicas: 3`, `networkPolicy.enable: true`, `loki.mode: Monolithic` (the old skill used `installDemoLoki`) |
| Loki Operator | v6.7.0, OperatorGroup without `targetNamespaces` (all namespaces); tenant modes include `openshift-network`; sizes include `1x.demo`; `spec.networkPolicies` exists |
| `1x.demo` cost | `logging-loki`: 8 pods, **0 resource requests**, ~650 Mi actual |
| NOO default health rules (upstream `docs/HealthRules.md`) | PacketDropsByDevice/Kernel, IPsecErrors, NetpolDenied, LatencyHighTrend, DNSErrors, DNSNxDomain, External{Egress,Ingress}HighTrend, Ingress5xxErrors, IngressHTTPLatencyTrend, TLSInsecureVersion; self-health NetObservNoFlows, NetObservLokiError. Rules have `mode: Alert|Recording` and critical thresholds |
| OLS netobserv toolset | In `toolsets` of `openshift-mcp-server-config`; tools `list_flows`, `export_flows`, `get_flow_metrics` are filtered out until a `FlowCollector` exists (`experimental_enable_target_compatibility_tool_filters = true`). OLSConfig cannot set toolsets (`mcpKubeServerConfig` has only `timeout`) |
| openshift-mcp-server upstream toolsets | also `incidents`, `korrel8r`, `alertmanagement`, `logs` — not enabled in the OLS config |
| Alerts adapter | `alerts-adapter-config` `allowedReceivers: [Critical]`; Alertmanager routes `severity = critical` → `Critical`. **Every critical alert creates an AgenticRun** (seen: `goosedeploymentunavailable-goose-*` from `incident-simulate`) |
