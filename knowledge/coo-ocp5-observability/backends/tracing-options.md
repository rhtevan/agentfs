---
type: Reference
title: Tracing Options on CRC (OTel + Tempo)
description: COO ObservabilityInstaller vs a manual OpenTelemetry + TempoMonolithic install, what each requires (object storage, TechPreview), Tempo sizing, and the choice for single-node CRC.
tags: [tracing, tempo, opentelemetry, observabilityinstaller, coo, crc]
timestamp: 2026-12-04T21:25:00-05:00
---

# Tracing Options on CRC (OTel + Tempo)

## COO ObservabilityInstaller (TechPreview)

`observability.openshift.io/v1alpha1 ObservabilityInstaller`. Its only
capability is **tracing**. It:

- subscribes `opentelemetry-product` and `tempo-product` from `redhat-operators`;
- creates an `OpenTelemetryCollector` (otlp/jaeger/zipkin → Tempo);
- creates a `TempoStack` (gateway enabled, openshift multitenancy, single tenant `application`);
- creates the `distributed-tracing` UIPlugin.

A CEL rule makes **object storage required** (s3, s3STS, s3CCO, azure,
azureWIF, gcs, gcsWIF). So COO *can* install the OTel operator, but only
through this TechPreview path.

## Manual path (chosen for CRC)

| Component | Package / CR | Notes |
|-----------|--------------|-------|
| OTel operator | `opentelemetry-product` (stable, v0.158.x) | Plus an `OpenTelemetryCollector` |
| Tempo operator | `tempo-product` (stable, v0.22.x) | |
| Tempo | `TempoMonolithic` | Single pod. Default backend is memory (2Gi; 10Gi when PV-backed). No object storage |
| UI | UIPlugin `distributed-tracing` | Create it after Tempo is ready |

TempoStack sizes for comparison: `1x.demo` (no resources), `1x.pico`,
`1x.extra-small`, `1x.small`, `1x.medium`. All need object storage.

## Trade-off

In-memory TempoMonolithic **loses traces when the pod restarts**. That is
acceptable for a demo, but not for retention testing.

## Measured on CRC (OCP 5.0.0, tempo 0.22.0-6, OTel 0.158.0)

Skill: `crc-tracing-config`. Both operators support **AllNamespaces only**
(suggested namespaces `openshift-tempo-operator` and
`openshift-opentelemetry-operator`).

- **korrel8r compatibility.** TempoMonolithic `platform` in
  `openshift-tracing` with `multitenancy: {enabled: true, mode: openshift,
  authentication: [{tenantName: platform, tenantId: <uuid>}]}` creates
  Service **`tempo-platform-gateway`** with ports `public=8080 internal=8081
  http=3200 otlp-grpc=4317`. That matches the COO korrel8r URL
  `https://tempo-platform-gateway.openshift-tracing.svc.cluster.local:8080/api/traces/v1/platform/tempo/api/search`,
  so no TempoStack (and no object storage) is needed.
- **Storage and retention.** `storage.traces: {backend: pv, size: 2Gi}`
  survives restarts. There is no retention field. Use
  `extraConfig.tempo.compactor.compaction.block_retention: 48h`. The
  webhook then warns "overriding Tempo configuration could potentially
  break the deployment". This is expected.
- **Gateway gRPC port name** is `otlp-grpc`, not `grpc`.
- **Collector config (0.158).** The `otlp` exporter and `k8sattributes`
  processor aliases are deprecated. Use `otlp_grpc/<name>` and
  `k8s_attributes`. The operator creates SA and Service
  `<name>-collector` (4317/4318).
- **Write auth.** The SA token goes through the `bearertokenauth`
  extension, with header `X-Scope-OrgID: platform` and `ca_file` set to the
  SA `service-ca.crt`. A ClusterRole with `apiGroups: [tempo.grafana.com],
  resources: [platform], resourceNames: [traces], verbs: [create]` is bound
  to the collector SA. Readers need `verbs: [get]` (cluster-admin already
  has it).
- **Test without extra images.** A stdlib Python OTLP/HTTP **JSON** POST
  to `:4318/v1/traces` (ubi9/python-312) sent 5 traces / 15 spans. All
  were returned by ID (`/api/traces/v1/platform/tempo/api/traces/<id>`) and
  by search (`/api/search?tags=service.name=...`) about 20 s later.
- **k8s_attributes** (with explicit pods/namespaces/replicasets RBAC)
  tagged the spans with `k8s.pod.name`. korrel8r neighbours of the sender
  Pod then returned `trace:span` (15). Pod↔trace correlation works.
- **Cost.** About +0.4 core in requests. Actual use is about 7m CPU /
  160 MiB. One Retained PVC.
- **Alert noise.** The OTel operator ships `GoogleCloudExporterDeprecationWarning`
  (`csv_succeeded{name=~"opentelemetry-operator.*"} > 0`). It **fires for
  as long as the operator is installed**, whether or not the exporter is
  used. A transient `KubePodNotScheduled` (pending) can follow a Tempo pod
  bind conflict when the pod is recreated.
