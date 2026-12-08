---
type: Reference
title: COO UIPlugin Types and Fields
description: The four supported UIPlugin types in COO 1.5.x (Monitoring, Logging, DistributedTracing, TroubleshootingPanel), required names, config fields, and the deprecated Dashboards type.
tags: [coo, uiplugin, perses, monitoring-plugin, logging, tracing, troubleshooting-panel]
timestamp: 2026-12-07T16:15:00-05:00
---

# COO UIPlugin Types and Fields

`observability.openshift.io/v1alpha1`, kind `UIPlugin`, cluster-scoped.
**The metadata.name is fixed for each type.** All types accept
`spec.deployment.{nodeSelector,tolerations}`.

| Type | Required name | Config fields | What it adds |
|------|---------------|---------------|--------------|
| `Monitoring` | `monitoring` | `perses.enabled`, `clusterHealthAnalyzer.enabled`, `acm.{enabled,alertmanager,thanosQuerier}`, `incidents.enabled` (deprecated → clusterHealthAnalyzer) | Perses dashboards (`/monitoring/v2/dashboards`), Observe → Alerting → Incidents, ACM alerting; always appends the `mcp-overview` feature (observability landing page, PR #1186) |
| `Logging` | `logging` | `lokiStack.{name,namespace}` (required), `logsLimit`, `timeout`, `schema` (`viaq`/`otel`/`select`), `showTimezoneSelector` | Observe → Logs, pod Aggregated Logs tab; needs a LokiStack |
| `DistributedTracing` | `distributed-tracing` | `timeout` | Observe → Traces; needs a Tempo instance |
| `TroubleshootingPanel` | `troubleshooting-panel` | `timeout`, `enableAgentNavigation` (Dev Preview) | Deploys **korrel8r**, the correlation side panel, and optionally the `agent-navigation` feature |

`Dashboards` is deprecated. It is still in the v1.5.2 enum, but it has been
removed on `main` ("Existing CRs are auto-deleted on upgrade"). Do not
create it.

## Minimal Monitoring plugin

```yaml
apiVersion: observability.openshift.io/v1alpha1
kind: UIPlugin
metadata:
  name: monitoring
spec:
  type: Monitoring
  monitoring:
    perses:
      enabled: true
    clusterHealthAnalyzer:
      enabled: true
```

## Readiness

Wait with `oc wait uiplugin/<name> --for=condition=Available`. Then
check that `Degraded=False` and that the console plugin appears in
`consoles.operator.openshift.io cluster .spec.plugins`.

**Observed on COO v1.5.5 (CRC):** `Available=True` is reported *before*
the plugin's pods are Ready (`monitoring`, `health-analyzer` and `perses-0`
were still ContainerCreating). Also wait with `oc rollout status` on every
Deployment and StatefulSet in `openshift-cluster-observability-operator`.

Pods after Monitoring + TroubleshootingPanel: `observability-operator`,
`obo-prometheus-operator` (+2 admission webhooks), `perses-operator`,
`perses-0` (PVC `storage-perses-0`), `monitoring`, `health-analyzer`,
`troubleshooting-panel`, `korrel8r`. The cost was about +315m CPU and
+734Mi memory requests, and about +1.8Gi actual memory.

## Ordering rule

Create Logging or DistributedTracing plugins only after their backend
(LokiStack / Tempo) exists. Otherwise the plugin points at nothing.

## ConsolePlugin names (measured)

| UIPlugin | ConsolePlugin |
|----------|---------------|
| `monitoring` | `monitoring-console-plugin` |
| `troubleshooting-panel` | `troubleshooting-panel-console-plugin` |
| `logging` | `logging-view-plugin` |
| `distributed-tracing` | `distributed-tracing-console-plugin` (spec has only `timeout`; discovers Tempo instances itself) |

The names do not follow one pattern. To find the plugins a UIPlugin
created, look for ConsolePlugins whose `ownerReferences[0].kind ==
UIPlugin`.
