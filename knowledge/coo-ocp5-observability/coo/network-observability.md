---
type: Reference
title: Network Observability (NOO 2.0) with COO Troubleshooting, Incident Detection and Lightspeed
description: How Network Observability Operator 2.0.1 connects to COO korrel8r (fixed netflow store), Incident Detection (NOO health alerts) and Lightspeed (built-in netobserv toolset) on OCP 5 / CRC, with measured results and pitfalls.
tags: [netobserv, noo, flowcollector, lokistack, korrel8r, incident-detection, lightspeed, ebpf, crc]
timestamp: 2026-12-07T15:40:00-05:00
---

# Network Observability (NOO 2.0) with COO

Measured on CRC 2.65.0 / OCP 5.0.0 with network-observability-operator
v2.0.1, loki-operator v6.7.0, COO v1.5.5 and OLS 2.0.1 (2026-12-07). The
skill is `crc-noo-config` v2.0.0.

## The three integration points

| Consumer | How it reaches NOO | Requirement |
|----------|-------------------|-------------|
| Troubleshooting Panel (korrel8r) | Fixed netflow store `https://loki-gateway-http.netobserv.svc:8080` in the operator-managed korrel8r ConfigMap | LokiStack named **`loki`** in namespace **`netobserv`**, tenancy `openshift-network`; NOO's NetworkPolicy must admit `openshift-cluster-observability-operator` |
| Incident Detection (cluster-health-analyzer) | NOO health alerts (platform PrometheusRule `flowlogs-pipeline-alert`) | The alert must **fire** (pending is not mapped) |
| Lightspeed | Built-in openshift-mcp-server toolset `netobserv` (`netobserv_list_flows`, `netobserv_export_flows`, `netobserv_get_flow_metrics`) | A FlowCollector must exist; the tools are hidden until then (target compatibility filter). No OLSConfig change; no restart was needed |

The demo-Loki (`installDemoLoki`, Monolithic) layout of crc-noo-config v1
does not create `loki-gateway-http`, so korrel8r netflow links fail with it.

## Install facts (v2.0.1)

- `stable` channel → v2.0.1; AllNamespaces only; suggested namespace
  `openshift-netobserv-operator`. CRDs: FlowCollector `v1beta2`,
  FlowCollectorSlice and FlowMetric `v1alpha1`.
- 2.0.1 defaults: `deploymentModel: Service`, `processor.consumerReplicas: 3`
  (set 1 on CRC), `networkPolicy.enable: true`.
- eBPF features: PacketDrop, DNSTracking, FlowRTT, PacketTranslation,
  UDNMapping, IPSec, TLSTracking are GA. **NetworkEvents is Technology
  Preview; EbpfManager is unsupported.** PacketDrop, UDNMapping and
  NetworkEvents need `privileged: true`.
- The operator creates `netobserv-privileged` for the agent DaemonSet.
- The Loki Operator must watch all namespaces (OperatorGroup without
  `targetNamespaces`) so a second LokiStack in `netobserv` is reconciled.
- Cost on CRC: +410m CPU / +364 Mi memory requests; about +1.3 GiB actual.
  A `1x.demo` LokiStack sets **no resource requests**.
- **Two LokiStacks break "first LokiStack" auto-detection.** `netobserv/loki`
  sorts before `openshift-logging/logging-loki`, so a tool that picks
  `items[0]` points the COO Logging UIPlugin at the flow store (tenant
  `network`) and breaks Observe → Logs. Found by a `plugins --dry-run` that
  wanted to change the live plugin, 2026-12-07. crc-coo-config v2.2.7
  prefers `openshift-logging` and skips `netobserv`.

## Measured integration results

- **korrel8r:** neighbours of a console pod (depth 1) returned
  `netflow:network=23` next to metric and k8s objects; 4170 flows in Loki
  over 10 min (tenant path `/api/logs/v1/network/loki/api/v1`, label
  `app="netobserv-flowcollector"`).
- **Incident Detection:** a pod sending ~11 DNS queries/s to an
  authoritative-only server (rcode 5, REFUSED) fired
  `DNSErrors_PerDstNamespaceWarning` (namespace = the client namespace) and
  the cluster-wide `DNSErrors_Warning` after `for: 5m` (pending at +0:20,
  firing at +5:30). Both landed in **one incident group** in
  `cluster_health_components_map`, `layer=Others component=Others`,
  value 1 (warning).
- **Lightspeed (Opus):** "what DNS response codes are pods in namespace X
  receiving…" → `netobserv_get_flow_metrics` + `netobserv_list_flows`,
  0 approvals, 28 s; the answer named the pod, the external server IP and
  `Refused`, and explained the cause. The flow metrics tool returned no DNS
  series; the answer came from Loki flow records.

## Alerts and Lightspeed AgenticRuns

- Default health rules in v2.0.1 create 12 alert rules + 13 recording rules.
  Alerts: DNSErrors*, IPsecErrors*, PacketDropsByDevice*,
  TLSInsecureVersion*, NetObservNoFlows, NetObservLokiError — all
  **warning or info**. Other templates (PacketDropsByKernel, LatencyHighTrend,
  Ingress5xxErrors, …) run in Recording mode.
- `NetpolDenied` is not created without NetworkEvents (Tech Preview).
- The OLS alerts adapter only accepts receiver `Critical`
  (`severity = critical`), so default NOO alerts open **no** AgenticRun.
- `DNSErrors` excludes `NoError` and `NXDomain`: only SERVFAIL, REFUSED,
  FORMERR and similar count. A missing Service name (NXDOMAIN) does not fire it.
