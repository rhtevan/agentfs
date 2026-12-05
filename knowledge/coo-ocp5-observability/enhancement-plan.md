---
type: Decision
title: COO Observability Enhancement Plan for CRC (OCP 5)
description: Agreed decisions (D1–D8, Q1–Q8), the skill split, the phase order, and the validation gates for extending the crc-coo-config skill to monitoring, logging, tracing, troubleshooting, incident detection and Lightspeed/MCP integration.
tags: [coo, plan, decision, crc, skills, lightspeed, mcp, logging, tracing]
timestamp: 2026-12-04T22:50:00-05:00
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
