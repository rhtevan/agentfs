---
type: Reference
title: Incident Detection vs Troubleshooting Panel vs Lightspeed
description: How cluster-health-analyzer (Incident Detection), korrel8r (Troubleshooting Panel) and OpenShift Lightspeed relate, what each deploys, what metrics and MCP endpoints they expose, and how they differ.
tags: [coo, incident-detection, cluster-health-analyzer, korrel8r, troubleshooting-panel, lightspeed, mcp]
timestamp: 2026-12-08T01:45:00-05:00
---

# Incident Detection vs Troubleshooting Panel vs Lightspeed

These are three separate components. They can work together, but none
depends on another.

| Component | Enabled by | Deploys | Purpose |
|-----------|-----------|---------|---------|
| Incident Detection | Monitoring UIPlugin `clusterHealthAnalyzer.enabled` | `health-analyzer` Deployment (arg `serve`) | Groups firing alerts into incidents by component; UI at Observe → Alerting → Incidents |
| Troubleshooting Panel | TroubleshootingPanel UIPlugin | `korrel8r` service | Follows links between signals (alert → pod → logs → metrics → traces) |
| Lightspeed | OpenShift Lightspeed operator | OLS app server + openshift-mcp-server | Natural-language chat that calls tools; can render charts and call MCP servers |

Console location: **Observe → Alerting → Incidents tab** (URL `/monitoring/incidents`). The monitoring plugin registers it as a `console.tab` with `contextId: admin-alerts-nav` (the Alerting page, next to Alerts / Silences / Alerting rules), not as an Observe menu entry (plugin-manifest.json, COO v1.5.5, 2026-12-07).

## cluster-health-analyzer (openshift/cluster-health-analyzer)

- Metrics: `cluster_health_components_map` / `cluster:health:components:map`,
  `cluster_health_components`, `cluster:health:group_severity:count`, `component_health*`.
- **MCP mode is separate:** `cluster-health-analyzer mcp` (`cmd/mcp`,
  `manifests/mcp/`). It has one tool, `get_incidents`, which takes a time
  range in hours (max 360) and a minimum severity (info/warning/critical).
- **COO does NOT deploy the MCP mode.** The upstream manifest uses
  `quay.io/openshiftanalytics/cluster-health-analyzer:latest` with
  `imagePullPolicy: Always`, env `PROM_URL` / `ALERTMANAGER_URL`, in
  namespace `openshift-cluster-observability-operator`, container
  `cluster-health-mcp-server`. It is unsupported. Pin the image by digest.
- **Measured on CRC:** the *supported* COO image (the digest of COO's
  `health-analyzer` Deployment) also runs `mcp`. crc-coo-ai deploys it in
  its own namespace `observability-mcp`: TLS from a service-CA serving
  cert, TokenReview through a `system:auth-delegator` binding, and auth
  header `kubernetes-authorization: Bearer <token>`. A filter sidecar
  strips the `<INSTRUCTIONS>` block from `get_incidents`, because OLS
  tool-result inspection can reject it (see
  `../ai/observability-mcp-servers.md`).

## korrel8r

- MCP endpoint `/mcp` (streamable-http). Tools: `help`, `list_domains`,
  `list_domain_classes`, `create_neighbors_graph`, `create_goals_graph`,
  `get_objects`, `get_console`, `show_in_console`.
- korrel8r has an `incident` domain (it queries `cluster:health:components:map`)
  plus the rules `AlertToIncident` / `IncidentToAlert`. **COO's
  `korrel8r.yaml` does not configure an incident store.** It configures
  only k8s, alert, log, metric, netflow and trace. Editing the
  operator-managed config is likely reverted.
- Agent navigation (Dev Preview): create a reencrypt route to korrel8r,
  authenticate with the same user's bearer token (`oc whoami -t`), and
  register it as a streamable-http server in `mcp.json`.

### korrel8r store URLs are fixed (COO v1.5.5)

The operator-managed ConfigMap `korrel8r` points at fixed services:

| Domain | URL | Backend naming it implies |
|--------|-----|---------------------------|
| alert / metric | `thanos-querier.openshift-monitoring.svc:9091`, `alertmanager-main…:9094` | platform monitoring |
| log | `logging-loki-gateway-http.openshift-logging.svc:8080` | LokiStack `logging-loki` in `openshift-logging` |
| netflow | `loki-gateway-http.netobserv.svc:8080` | LokiStack `loki` in `netobserv` (tenancy `openshift-network`), created by crc-noo-config v2; verified `netflow:network` neighbours — see `network-observability.md` |
| trace | `tempo-platform-gateway.openshift-tracing.svc.cluster.local:8080/api/traces/v1/platform/tempo/api/search` | Tempo `platform` in `openshift-tracing`, gateway + tenant `platform` |

Name the backends to match these URLs. Do not edit the ConfigMap.

COO's health-analyzer image is the supported
`registry.redhat.io/cluster-observability-operator/cluster-health-analyzer-rhel9@sha256:…`.
**Verified (COO v1.5.5): that image has the `mcp` subcommand.** Its
subcommands are `serve`, `mcp` and `simulate`, and `mcp` takes `--prom-url`,
`--alertmanager-url`, `--tls-cert-file` and `--tls-private-key-file`. Use
it instead of the unsupported upstream `quay.io/...:latest` image.

## Is the korrel8r MCP the same as the Incident Detection MCP?

No. korrel8r MCP answers "what is related to this object?". The
cluster-health MCP answers "what incidents are active and how severe are
they?". An incident-analysis chain uses both: `get_incidents` →
`create_neighbors_graph` → `show_timeseries`.

Measured through OLS (Opus and Qwen): korrel8r `create_neighbors_graph`
from `k8s:Pod:{"namespace":"goose"}` at depth 1 returned metric 100,
log 100, Event 6, ReplicaSet 1, ServiceAccount 1. `get_incidents` (24 h)
returned 5 incidents at the default `min_severity=warning` and 6 with
`info`, including the simulated Goose incident.

Full investigation through OLS (Opus, natural prompt without tool names,
simulated incident active): every run found incident `cd8144a1` (both Goose
alerts) and the root cause (container `app` exits 1 with `ERROR connecting
to database db.goose.svc:5432`; no `db` Service in `goose`). Opus used
`create_goals_graph` (pod → logs/alerts: 14 log lines, 7 errors, 1 alert)
instead of `create_neighbors_graph`. korrel8r `show_in_console` fails
with `no console is connected` outside a browser session.

Simulated rules aggregate `max by (namespace, pod, container)` /
`max by (namespace, deployment)` (crc-coo-config 2.2.3). Without that, the
deployment alert carried the kube-state-metrics scrape labels
`container=kube-rbac-proxy-main` and `job=kube-state-metrics`, and Qwen
reported them as the failing workload.

## Silences and incident detection (measured)

`serve` queries Alertmanager (`--alertmanager-url`) and adds a
**`silenced` label** to every `cluster_health_components_map` series.
Silenced alerts **stay in the map** with `silenced="true"`. This was seen
for `AlertmanagerReceiversNotConfigured`, `ClusterNotUpgradeable` and
`UpdateAvailable`. A silence marks an alert; it does not remove it. Whether
the Incidents UI or the MCP `get_incidents` tool filters on that label must
be checked separately.

Other measured facts:

- Only **firing** alerts are mapped. A pending alert is absent.
- The series value encodes severity: 0 = info, 1 = warning
  (`Watchdog` = 1 with `src_severity=none`).
- Alerts with no namespace or an unknown namespace go to layer/component
  `Others`.
- On CRC with ODF and OTel installed, the noise alerts were:
  - `GoogleCloudExporterDeprecationWarning` (warning; fires whenever the
    OTel operator is installed);
  - `ODFNodeMTULessThan9000` (info);
  - `PodDisruptionBudgetAtLimit` for the CNPG primary PDB. noobaa-operator
    **silences that one itself** (until year 3000).
- The health-analyzer logs a WARN every 30 s because `monitoring-sa` cannot
  get `kubevirts.kubevirt.io`. It is harmless when CNV is absent.
- Platform alert rules such as `KubePodCrashLooping` only cover
  `openshift-.*|kube-.*|default` namespaces. A crash loop in a user
  namespace like `goose` raises no platform alert. A user namespace needs
  User Workload Monitoring and its own PrometheusRule.

## Simulated incident (measured, `crc-coo-config incident-simulate`)

- Setup: UWM enabled, plus a crash-looping Deployment in `goose`, plus a
  PrometheusRule in `goose` with two alerts:
  - `GooseCrashLooping` (warning) on
    `kube_pod_container_status_waiting_reason{reason="CrashLoopBackOff"}`;
  - `GooseDeploymentUnavailable` (critical) on
    `kube_deployment_status_replicas_unavailable`;
  - both with `for: 2m`.
- Thanos Ruler evaluates user rules, can query kube-state-metrics for the
  rule's namespace, and its `ALERTS` are visible in Thanos Querier.
  **The health analyzer maps these user-namespace alerts.**
- Both alerts fired and were mapped about 3–4 min after apply, into
  **one incident group** (same `group_id`, layer/component `Others`, mixed
  severity).
- korrel8r `neighbours` from `alert:alert:{"alertname":"GooseCrashLooping"}`
  at depth 2 returned Pod, Events, ReplicaSet, ServiceAccount, 101 metric
  series and 14 `log:application` records. This is the full
  alert → pod → logs/metrics chain that `get_incidents` →
  `create_neighbors_graph` needs.
- After the stage was cleared, the alerts resolved and the incident stayed
  in history.

## Crash-loop alerts on OCP 5 (measured 2026-12-07, `crc-incident-demo`)

- The platform scrapes kube-state-metrics every **2 min** (ServiceMonitor
  `kube-state-metrics`, `interval: 2m0s`).
- The crash-looping pod's container status alternates between
  `terminated/Error` and `waiting/CrashLoopBackOff`.
- Result: `kube_pod_container_status_waiting_reason{reason="CrashLoopBackOff"}`
  had **no series at all**, even with `max_over_time(...[10m])`, while the
  pod restarted 5 times. A rule on it never fired.
- Reliable instead, per pod:
  `restarts_total >= 2 and on (namespace, pod, container) ready == 0`.
  With `for: 1m` it fired about 2 min after the first crash, and it
  resolved 35–102 s after the fix (the old pod's series disappear).
- `GooseCrashLooping` in `crc-coo-config incident-simulate` used
  `waiting_reason`. It fired in an earlier run, but it was unreliable.
  crc-coo-config v2.2.6 switched it to restarts plus ready (validated
  server-side; not re-run live, because its critical sibling opens an
  AgenticRun).
- A rerun ~3 min after a resolve joined the **same** incident group
  (same `group_id`).

## App and network alerts in one incident (measured 2026-12-08, `crc-incident-demo` v1.1)

- Three warning alerts from one user namespace were grouped into **one**
  incident (one `group_id`, layer/component `Others`): the KSM crash-loop
  alert, the app 5xx alert (UWM metric), and a NetObserv network health
  alert (`netobserv: "true"`, evaluated by Thanos Ruler on
  `netobserv_workload_*` metrics).
- The extra label and annotation did not change the mapping, so a network
  alert is not split into a separate network component.
- The network alert fired first (~1m40s). The incident with all 3 mapped
  came at 3m34s; the KSM alert (scraped every 2 min) is the slowest
  input.
