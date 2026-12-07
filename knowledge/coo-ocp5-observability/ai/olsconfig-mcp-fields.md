---
type: Reference
title: OLSConfig 2.0.1 Fields for MCP and Tool Control
description: OpenShift Lightspeed 2.0.1 OLSConfig fields relevant to observability integration — mcpServers, featureGates, introspection, tool approval, tool filtering — plus the built-in openshift-mcp-server configuration and its hazards.
tags: [openshift-lightspeed, olsconfig, mcp, featuregates, toolsapproval, openshift-mcp-server]
timestamp: 2026-12-04T22:50:00-05:00
---

# OLSConfig 2.0.1 Fields for MCP and Tool Control

`ols.openshift.io/v1alpha1` `OLSConfig cluster`, lightspeed-operator 2.0.1.

## Top-level spec

`agenticOLS`, `audit`, `featureGates` (enum `MCPServer`, `ToolFiltering`),
`llm`, `mcpServers`, `ols`, `olsDataCollector`.

### mcpServers items

| Field | Notes |
|-------|-------|
| `name`, `url` | HTTP/HTTPS only; at most 20 servers |
| `timeout` | per server |
| `headers[].name` | Header name sent to the server, e.g. `Authorization`; cluster-health-analyzer needs `kubernetes-authorization` |
| `headers[].valueFrom.type` | `kubernetes` → OLS sends `Bearer <chatting user's token>` (use this; the built-in server uses it too). `client` → the API caller must send the value in `mcp_headers` per request; the console does not. `secret` → static token from `secretRef` |

Requires `featureGates: [MCPServer]`.

## ols.* fields that matter here

| Field | Default | Notes |
|-------|---------|-------|
| `introspectionEnabled` | true when absent | Enables the built-in openshift-mcp-server tools |
| `byokRAGOnly` | unset | `true` disables OKP (RHOKP sidecar, built-in OCP docs) for all users. The lightspeed-console spec uses it for dashboard creation; not yet tested whether it is required |
| `maxIterations` | 5 | Tool-call loop budget |
| `toolsApprovalConfig.approvalType` | **`never`** (app-server default when unset) | `never` / `always` / `tool_annotations` (prompt unless the tool declares `readOnlyHint: true`); `approvalTimeout` default 600 s (added by the CRD default). **Global:** affects every OLS user. Approvals can be answered through the API: `POST /v1/tool-approvals/decision {approval_id, approved}` after an `approval_required` stream event |
| `guardrails.toolResultInspection.enabled` | true | The active chat model classifies every tool result; a positive verdict stops the query. All-or-nothing, with no per-tool exemption |
| `toolFilteringConfig` | alpha 0.8, threshold 0.01, topK 10 | Used with the `ToolFiltering` gate to cut the number of tool definitions sent |
| `mcpKubeServerConfig.timeout` | 60 | |

## Built-in openshift-mcp-server (ConfigMap `openshift-mcp-server-config`)

Verified on cluster:

```toml
read_only = false
disable_destructive = false
toolsets = ["core", "config", "helm", "observability/metrics", "observability/traces", "kubevirt", "netobserv"]
# denied_resources: Secret + rbac; guardrails = "!tsdb"
```

Prometheus: `thanos-querier.openshift-monitoring.svc:9091`; Alertmanager:
`alertmanager-main.openshift-monitoring.svc:9094`. There is **no**
`observability/logs` toolset.

The ConfigMap is operator-managed, and OLSConfig cannot change toolsets
(`mcpKubeServerConfig` has only `timeout`).
`experimental_enable_target_compatibility_tool_filters = true` hides tools
whose backend is absent: the `netobserv` tools (`netobserv_list_flows`,
`netobserv_export_flows`, `netobserv_get_flow_metrics`) appeared only after
a FlowCollector existed, without a restart (measured 2026-12-07; see
`../coo/network-observability.md`). Upstream openshift-mcp-server also has
`incidents`, `korrel8r`, `alertmanagement` and `logs` toolsets, which OLS
2.0.1 does not enable.

## Hazards

- The built-in server is **writable and destructive-capable**
  (`read_only=false`, `disable_destructive=false`).
- `kubernetes` headers forward the chatting user's token to added MCP
  servers. On CRC that token is kubeadmin's.
- Model entries have no `options` field in the CRD, so the app-server
  option `use_responses_api: false` cannot be set. `openai` providers
  always call `/v1/responses`, and models the endpoint serves only via
  chat/completions fail with 404 (seen: glm-5-3 on the corp broker).
- Tool definitions are sent with every request: 39 built-in tools on
  OLS 2.0.1, plus korrel8r (8) and cluster-health (1) = 48 (measured in
  the app-server log: `Loaded 39/8/1 tools`).
