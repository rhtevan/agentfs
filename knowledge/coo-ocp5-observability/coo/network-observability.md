---
type: Reference
title: Network Observability (NOO 2.0) with COO Troubleshooting, Incident Detection and Lightspeed
description: How Network Observability Operator 2.0.1 connects to COO korrel8r (fixed netflow store), Incident Detection (NOO health alerts) and Lightspeed (built-in netobserv toolset) on OCP 5 / CRC, with measured results and pitfalls.
tags: [netobserv, noo, flowcollector, lokistack, korrel8r, incident-detection, lightspeed, ebpf, network-health, crc]
timestamp: 2026-12-08T01:45:00-05:00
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

## Limiting stored flows to some namespaces

Three FlowCollector 2.0.1 mechanisms exist. Only one fits "keep flows for a
few namespaces, per output (stored flows and/or `netobserv_*` metrics)":

| Mechanism | Namespace-aware | Scope of the cut | Verdict |
|-----------|:---------------:|------------------|---------|
| `spec.processor.filters[]` (`query`, `outputTarget`, `sampling`) | yes (FLP query language) | Only the chosen output (`Loki`, `Metrics`, `Exporters`, or all when empty) | **Used** (`crc-noo-config` `FLOW_NAMESPACES` v2.1.0, `FLOW_TARGETS` v2.2.0) |
| `spec.processor.slicesConfig` + FlowCollectorSlice (`v1alpha1`) | yes (`namespacesAllowList`) | Collection itself: metrics, alerts and overview shrink too | Rejected: alpha API |
| `spec.agent.ebpf.flowFilter` | no (CIDR, port, protocol) | Agent capture | Rejected |

Measured (2026-12-07) with `outputTarget: Loki` and the query
`SrcK8S_Namespace="goose" or DstK8S_Namespace="goose" or …`:

- The operator renders it as an FLP `keep_entry_query` stage `filters-loki`
  that sits on the Loki branch only: `grpc → enrich → subnets → filters-loki
  → loki`, while `prometheus` follows `subnets`. So the filter sees enriched
  namespaces, and NOO metrics, health alerts and the Network Traffic overview
  stay cluster-wide.
- The server dry run accepts the query; FLP restarts within seconds and logs
  no parse error.
- Loki ingest dropped from 6553 flows (303 namespace-pair series) in the
  2 min before the change to 0 outside the list after it.
- Side effects: korrel8r (Troubleshooting Panel) and the Lightspeed
  `netobserv` flow tools find no flows for pods outside the list.
  `NetObservNoFlows` (`sum(rate(netobserv_ingest_flows_processed[1m])) == 0`)
  counts ingest before the filter, so it does not fire because of it.
- Adding a second entry with `outputTarget: Metrics` and the same query
  (`crc-noo-config` 2.2.0, `FLOW_TARGETS=Loki,Metrics`) adds a stage
  `filters-prom` between `subnets` and `prometheus`. FLP logged
  `subnets --> filters-prom` and `filters-prom --> prometheus` at restart.
- Thanos `increase(netobserv_namespace_flows_total[2m]) > 0` went from 292
  namespace pairs (≈6.8k flows, all outside the list, no demo pod running)
  to 0 outside the list once the 2 min window had passed (~4 min after the
  apply, including the FLP rollout). `netobserv_node_*` and
  `netobserv_workload_*` series went empty too.
- `netobserv_ingest_flows_processed` kept ~55 flows/s (counted before the
  filter), so `NetObservNoFlows` does not fire. With `Metrics` filtered,
  Network Health, Overview/Topology, the node cards and the NetObserv health
  alerts (so Incident Detection) cover only traffic touching the listed
  namespaces. Platform metrics (kube-state-metrics, kubelet, node-exporter)
  are not affected.
- Query syntax: `=`, `!=`, `=~`, `!~`, `>`/`<`, `with()`/`without()`,
  `and`/`or` (case-insensitive), parentheses. Field names follow the flow
  format (`SrcK8S_Namespace`, `DstK8S_Namespace`, …).

## Custom Network Health alert from a user namespace (measured 2026-12-08)

`crc-incident-demo` v1.1 puts a NetObserv alert in its own namespace, so it
is evaluated by UWM's Thanos Ruler. It shows on Observe → Network Health and
also joins the app's incident.

- **Discovery.** The netobserv console plugin (bundle `exposed-networkHealth`)
  calls `/api/prometheus/api/v1/rules?type=alert&match[]={netobserv="true"}`.
  The console sends this to thanos-querier, whose rules API also returns
  Thanos Ruler groups from user namespaces. So the rule needs the label
  `netobserv: "true"`. The metadata label and the `netobserv.io/network-health`
  annotation are required for recording rules only.
- **Namespace enforcement is not a blocker.** UWM adds
  `namespace="<rule namespace>"` to every selector. NetObserv flow metrics
  carry a `namespace` label equal to the flow's namespace (e.g.
  `netobserv_workload_ingress_bytes_total{DstK8S_Namespace="incident-demo",namespace="incident-demo"}`),
  so the rule still sees its own namespace's flows.
- **Outage signature (frontend → backend Service, backend has no ready
  endpoint).**

  | Measure | Healthy | Outage |
  |---------|---------|--------|
  | Frontend egress to the backend **Service** (captured before DNAT) | 24.8 B/s | 3.3 B/s (SYNs) |
  | Frontend egress to the backend **Pod** | 29.1 B/s | 0 |
  | Backend-pod ingress from the frontend | 29.1 B/s | 0 |
  | Kernel drops | — | 4 packets in total; not a usable signal |

  A healthy client already has about 46 % of its egress typed as Service, so
  the share of Service traffic is not a signal. The working measure is
  `100 × clamp_min(1 − pod_ingress / service_egress, 0)`: 0 % healthy,
  100 % in the outage. `or 0 * service_egress` keeps it defined when the
  pod-ingress series is absent.
- **Annotation.** The rule uses
  `netobserv_io_network_health: {"namespaceLabels":["DstK8S_Namespace"],"threshold":"50","unit":"%","upperBound":"100","trafficLink":{"backAndForth":true}}`.
  The built-in rules use `alertThreshold` and the upstream doc uses
  `threshold`.
- **Timing (`for: 1m`, rate 2m).** Pending ~35 s and firing ~1m40s after
  the trigger, before the KSM-based crash-loop alert (~2m45s). It resolved
  in < 51 s after the fix.
- **Flow records.** `Flags` is a list (`["SYN"]`, `["ACK","FIN_ACK"]`, …).
  A healthy run also has some SYN-only records (8 vs 46 ACKed in 3 min),
  because a connection can be split across records. Compare SYN-only with
  ACKed; do not count SYN-only alone.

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
