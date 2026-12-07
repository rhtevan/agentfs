---
type: Reference
title: Loki and ClusterLogForwarder Behaviour (Logging 6.x)
description: Why LokiStack needs object storage, LokiStack size costs, how duplicate log lines are handled, and how ClusterLogForwarder 6.x scopes collection by namespace, container or label (and what an empty input means).
tags: [logging, loki, lokistack, clusterlogforwarder, vector, object-storage, openshift-logging]
timestamp: 2026-12-04T21:10:00-05:00
---

# Loki and ClusterLogForwarder Behaviour (Logging 6.x)

## Loki basics

Loki is "like Prometheus, but for logs". It indexes labels only, stores
compressed chunks, and is queried with LogQL. Grafana and the OpenShift
console Logging plugin both use it as the logs backend.

**LokiStack (loki-operator) requires object storage.** The supported
secret types are `azure`, `gcs`, `s3`, `swift` and `alibabacloud`. There
is no filesystem mode. Only upstream single-binary Loki can use a
filesystem.

| Size | Pods | Requests | Replication |
|------|------|----------|-------------|
| `1x.demo` | 9 (gateway ×2) | ~0.6 CPU on CRC (measured) | RF=1; 4 PVCs (compactor, index-gateway, ingester + WAL) |
| `1x.pico` | ~16 | ~7.8 CPU / ~18Gi | RF=2 |
| `1x.extra-small` | — | ~15 CPU / ~35Gi | RF=2 |

The sizes are defined in `openshift/loki-operator internal/manifests/internal/sizes.go`.

## Catalog trap on OCP 5.0

`loki-operator` exists twice: `redhat-operators` (v6.7.0, `stable-6.7`)
and `community-operators` (v0.12.0, `alpha`). `oc get packagemanifest
loki-operator` returned the community one. **Always set `source:
redhat-operators` and `channel: stable-6.7`.** `cluster-logging` v6.7.0
is on `stable-6.7`.

## Duplicates

- The distributor writes to RF ingesters. Flushed chunks are hashed by
  tenant + labels + content, so identical chunks are stored once. A
  failed replica write can produce differing chunks, and the querier
  deduplicates those.
- An exact duplicate line (same stream, timestamp and content) is ignored.
- Vector is at-least-once delivery, so retries can resend a line.
- Real duplicates come from **overlapping CLF inputs/pipelines** that
  send the same stream twice.
- The node keeps `/var/log/pods/...` files (rotated). `oc logs` reads those
  files, not Loki.

## ClusterLogForwarder scoping (`observability.openshift.io/v1`)

| Need | Field |
|------|-------|
| Namespaces / containers | `application.includes` / `excludes` `[{namespace, container}]` globs. Applied as Vector path globs at the source, so excluded logs are never read |
| A deployment | `application.selector` (pod label selector → Vector `extra_label_selector`). There is no deployment field |
| Rate limits | input `tuning.rateLimitPerContainer.maxRecordsPerSecond`; output `rateLimit.maxRecordsPerSecond`. Excess records are **dropped silently** |
| Infrastructure | `sources: [container, node]` (empty = both) |
| Filters | `detectMultilineException`, `drop`, `kubeAPIAudit`, `openshiftLabels`, `parse`, `prune` |

### Empty input: ALL or NONE?

- An application input with no includes collects **ALL** application
  namespaces. `default`, `openshift*` and `kube*` are hard-excluded unless
  you include them explicitly. The logging stack's own
  loki/gateway/opa containers and `*.tmp` files are also excluded.
- **No ClusterLogForwarder at all means nothing is collected.**

## Chosen CRC setup

Collect only from selected namespaces: `goose` plus the demo namespaces
`incident-demo` and `ols-demo` (`LOG_NAMESPACES`, revised D2, 2026-12-07),
with no infra/audit inputs, one pipeline per input, a per-container rate
limit, LokiStack `1x.demo`, and 2-day retention. The skill is
`crc-logging-config`.

## Measured on CRC (OCP 5.0.0, Logging 6.7.0)

- The LokiStack is backed by an MCG OBC. The S3 Secret uses `endpoint:
  https://s3.openshift-storage.svc:443`. `tls.caName` points at a
  ConfigMap with service-CA injection (key `service-ca.crt`).
  LokiStack was Ready about 1 min after it was created.
- `1x.demo` reports `Warning=True InsufficientIngesterReplicas`. This is
  expected with one ingester.
- The stream labels carry both the ViaQ keys (`kubernetes_namespace_name`,
  `kubernetes_pod_name`, `log_type`, `openshift_log_type`) and the OTel-style
  keys (`k8s_namespace_name`, `k8s_pod_name`, `k8s_container_name`,
  `k8s_node_name`). The line body is ViaQ JSON with the text in `message`.
- Query path: `/api/logs/v1/<tenant>/loki/api/v1/...` on
  `logging-loki-gateway-http:8080`, using a bearer token (kubeadmin works).
- Completeness test: a seq-numbered 1 line/s generator gave 116/116 lines,
  0 gaps, 0 duplicates, matching `oc logs`. Only `goose` appeared in Loki
  over 1 h, which confirms `includes` isolation.
- Ingest-latency trap: a query window that ends 60 s ago and starts at
  pod start is empty for the first ~1–2 min. Wait ≥ 180 s before
  asserting.
- **Deleted namespace = invisible logs** (2026-12-07). The gateway
  (`openshift-logging` tenancy) authorizes per namespace. After a namespace
  is deleted, a query that names it returns `You don't have permission to
  access this tenant` even for kubeadmin, and broad queries omit it. The
  data stays until retention. Keep demo namespaces on reset.
- korrel8r (COO) resolved `log:application` from a goose Pod as soon as
  `logging-loki` existed, with no extra configuration.
- The COO Logging UIPlugin creates ConsolePlugin `logging-view-plugin`, not
  `logging-console-plugin`. Select ConsolePlugins by the UIPlugin
  ownerReference.
