---
name: crc-tracing-config
description: >
  install tracing, configure tracing, tempo crc, opentelemetry collector, distributed tracing
user-invocable: true
metadata:
  version: "1.1.1"
  model-tier: T3
  tags: [openshift, crc, tracing, tempo, tempomonolithic, opentelemetry, otel, observability]
---

# Distributed Tracing (Tempo + OpenTelemetry) on CRC

Install distributed tracing on single-node OpenShift Local (CRC) with no
object storage:
- the Tempo Operator, running a multitenant **TempoMonolithic** on a PV;
- the Red Hat build of OpenTelemetry, running a collector that receives
  OTLP, tags spans with Kubernetes attributes and forwards them to the
  Tempo gateway.

`verify` sends test traces from a one-shot pod and reads them back.

The names are fixed on purpose. TempoMonolithic `platform` in
`openshift-tracing` with tenant `platform` creates Service
`tempo-platform-gateway:8080`. That is exactly the trace store URL hard-coded
in the COO korrel8r ConfigMap, so the Troubleshooting panel links pods to
traces without extra configuration.

Verified on CRC 2.65.0 / OCP 5.0.0, tempo-operator v0.22.0-6,
opentelemetry-operator v0.158.0.

## Specification

| ID | Requirement | Verified by |
|----|-------------|-------------|
| S1 | `precheck` requires ≥ 80 GB free VM disk (skipped for `status`/`teardown`) | `precheck` output |
| S2 | `tempo-product` and `opentelemetry-product` install with AllNamespaces OperatorGroups (the only mode supported) from `redhat-operators/stable`; CSVs `Succeeded` | `operators --dry-run` CONVERGED |
| S3 | TempoMonolithic `platform`: PV backend `TEMPO_SIZE` (2Gi), block retention `TEMPO_RETENTION` (48h), multitenancy `openshift` with tenant `platform`; `Ready=True` | `tempo` output |
| S4 | `tempo` fails if Service `tempo-platform-gateway` lacks port 8080 (korrel8r URL would break) | `tempo` ✅ Service line |
| S5 | Collector `otel` (Service `otel-collector:4317/4318`) exports to the gateway `otlp-grpc` port with the SA token + `X-Scope-OrgID: platform`; RBAC = trace writer (create on `platform/traces`) + k8s_attributes reader; rollout complete | `collector` output |
| S6 | `verify`: all test traces return by ID with every span, all are found through `/api/search` (the korrel8r path), and spans carry `k8s.pod.name`; the test pod and ConfigMap are removed | `verify` ✅ line |
| S7 | Every apply stage supports `--dry-run` (`+` missing, `=` same, `~` drift via `oc diff`) with `DRY_RUN_RESULT=CONVERGED\|PENDING`; `all --dry-run` CONVERGED after apply | dry-run after apply |
| S7a | `operators` creates an idempotent 1-year Alertmanager silence for `GoogleCloudExporterDeprecationWarning` (`createdBy: crc-tracing-config`); `teardown` expires only its own silence | `operators --dry-run` `= silence` line |
| S8 | `teardown` refuses (exit 1) without `CONFIRM=yes`; removes the UIPlugin, collector, RBAC, TempoMonolithic, PVC, namespaces and Retained PV; keeps CRDs | `teardown --dry-run` |

## Rules

1. Run `--dry-run` before every apply stage (AGENTS.md Rule 7).
2. `teardown` deletes all stored traces. Get explicit user approval, then
   run with `CONFIRM=yes`.
3. Do not rename the TempoMonolithic, namespace or tenant. Do not edit the
   operator-managed korrel8r ConfigMap.
4. Granting trace read access beyond cluster-admin (a `get` ClusterRole on
   `tempo.grafana.com/platform/traces`) exposes all traces in the tenant.
   Name that to the user first.
5. Report script output verbatim. Do NOT invent trace IDs, span counts or
   status values that the script did not print.

## Prerequisites

- CRC running, logged in as `kubeadmin`.
- `crc-coo-config` installed. Run its `plugins` stage after `tempo`. It
  auto-detects the TempoMonolithic and adds the **DistributedTracing**
  UIPlugin (`distributed-tracing-console-plugin`, Observe → Traces).
- Sizing (measured): **about +0.4 core requests**. Actual use is about
  7m CPU / 160 MiB. One Retained PVC (hostpath does not enforce the 2Gi).

## Workflow

Script: `bash ~/.agents/skills/crc-tracing-config/scripts/setup.sh <stage> [--dry-run]`

| Stage | Does |
|-------|------|
| `precheck` | Connectivity, VM free disk |
| `operators` | Namespaces, OperatorGroups, Subscriptions; waits for CSVs (~1–2 min) |
| `tempo` | Namespace `openshift-tracing`, TempoMonolithic `platform`; waits until it is up, then verifies the gateway Service ports |
| `collector` | RBAC + OpenTelemetryCollector `otel`; waits ready + rollout |
| `all` (default) | operators → tempo → collector |
| `verify` | One-shot `goose-tracegen` pod (`scripts/tracegen.py`, stdlib OTLP/HTTP JSON) in `VERIFY_NS`; read-back by ID and search; korrel8r neighbours (informational) |
| `status` | One-screen summary |
| `teardown` | Full removal (`CONFIRM=yes`) |

### Step 1 — Dry-run

```bash
bash ~/.agents/skills/crc-tracing-config/scripts/setup.sh all --dry-run
```

- `DRY_RUN_RESULT=CONVERGED` → report "already configured". Go to Step 3.
- `DRY_RUN_RESULT=PENDING` → copy the plan lines into your reply. Go to Step 2.
- Any other output or a non-zero exit → STOP. Report the output.

### Step 2 — Apply

```bash
bash ~/.agents/skills/crc-tracing-config/scripts/setup.sh all
```

Done when: exit 0 with `✅ Service tempo-platform-gateway ports: …` and the
collector rollout complete.

### Step 3 — Add the Distributed Tracing UIPlugin

```bash
bash ~/.agents/skills/crc-coo-config/scripts/setup.sh plugins --dry-run
bash ~/.agents/skills/crc-coo-config/scripts/setup.sh plugins
```

Done when: `✅ distributed-tracing Available`. Skip the apply when the dry-run is CONVERGED.

### Step 4 — Verify traces end to end

```bash
bash ~/.agents/skills/crc-tracing-config/scripts/setup.sh verify
```

Done when: `✅ Traces stored and queryable through the Tempo gateway`.

### Step 5 — Confirm convergence

```bash
bash ~/.agents/skills/crc-tracing-config/scripts/setup.sh all --dry-run
```

Done when: `DRY_RUN_RESULT=CONVERGED`.

Sending traces from an app: OTLP gRPC `otel-collector.openshift-tracing.svc:4317`
or HTTP `http://otel-collector.openshift-tracing.svc:4318`, with no auth.
The collector adds the tenant and the token.

Environment overrides: `TEMPO_SIZE`, `TEMPO_RETENTION`, `VERIFY_NS`, `TRACES`,
`TRACING_CHANNEL`, `TRACEGEN_IMAGE`.

Exit codes: 0 success / converged · 1 failure or refusal · 2 usage error.

## Notes

- TempoMonolithic has no retention field. It is set through
  `extraConfig.tempo.compactor.compaction.block_retention`, which makes the
  webhook print "overriding Tempo configuration could potentially break the
  deployment". That warning is expected.
- The gateway gRPC port is named `otlp-grpc`. The HTTP query port is
  `public=8080`, at path `/api/traces/v1/platform/tempo/api/...`.
- Collector 0.158 deprecates the `otlp` exporter and `k8sattributes`
  processor aliases. The skill uses `otlp_grpc/tempo` and `k8s_attributes`.
- The OTel operator's PrometheusRule `GoogleCloudExporterDeprecationWarning`
  **fires permanently** while the operator is installed (expression:
  `csv_succeeded > 0`). It is noise for incident detection.
  The `operators` stage silences it. The alert still appears in
  `cluster_health_components_map`, but with `silenced="true"`.
- A transient `KubePodNotScheduled` (pending) can appear when Tempo
  recreates its pod (bind conflict on UID change). It clears on its own.
- Pod↔trace links in korrel8r depend on `k8s.pod.name` from the
  k8s_attributes processor. The processor associates by source IP, so
  traffic must reach the collector directly, not through another proxy.

## Tests

| Test | Spec | Command (`setup.sh` = `bash ~/.agents/skills/crc-tracing-config/scripts/setup.sh`) | Expected |
|:----:|:----:|---------|----------|
| T1 | S1 | `setup.sh precheck` | `✅ VM disk free: N GB` (N ≥ 80) |
| T2 | S2, S7a | `setup.sh operators --dry-run` after apply | `=` Subscriptions, `= silence GoogleCloudExporterDeprecationWarning`, `DRY_RUN_RESULT=CONVERGED` |
| T3 | S3, S4 | `setup.sh tempo` | TempoMonolithic `platform` Ready, `✅ Service tempo-platform-gateway ports: …8080…` |
| T4 | S5 | `setup.sh collector` | Collector `otel` ready, rollout complete |
| T5 | S6 | `setup.sh verify` | `✅ SENT_OK traces=N spans=M`, `✅ Traces stored and queryable through the Tempo gateway` |
| T6 | S7 | `setup.sh all --dry-run` after apply | `DRY_RUN_RESULT=CONVERGED` |
| T7 | S8 | `setup.sh teardown` without `CONFIRM`; `setup.sh teardown --dry-run` | exit 1; plan expires only the skill's own silence and keeps CRDs |

## Error Handling

| Situation | Script behaviour | Agent action |
|-----------|------------------|--------------|
| Not logged in or < 80 GB free disk | exit 1 at `precheck` | Report it |
| CSV, TempoMonolithic or collector timeout | exit 1 with the failing condition | Report the `❌` line verbatim |
| Gateway Service lacks port 8080 | `tempo` exits 1 | Report it; korrel8r trace links would break |
| Alertmanager unreachable while silencing | `⚠️ could not create silence …`, stage continues | Report the warning; re-run `operators` later |
| `verify` misses a trace or span | `❌ Verification failed`, exit 1 | Report what it printed. See Troubleshooting |
| `teardown` without `CONFIRM=yes` | exit 1, nothing changed | Get approval. Re-run with `CONFIRM=yes` |
| Re-run of any apply stage | Idempotent (`=` lines, `DRY_RUN_RESULT=CONVERGED`) | None |
| Unknown stage | exit 2 (usage) | Fix the command |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| Webhook warning `overriding Tempo configuration could potentially break the deployment` | Retention goes through `extraConfig` (no retention field) | Expected |
| Spans lack `k8s.pod.name` | Traffic reached the collector through a proxy; `k8s_attributes` matches by source IP | Send OTLP directly to `otel-collector.openshift-tracing.svc` |
| `GoogleCloudExporterDeprecationWarning` firing | The operator rule is `csv_succeeded > 0` | `operators` silences it; re-run `operators` |
| Transient `KubePodNotScheduled` | Tempo recreated its pod (bind conflict on UID change) | Clears on its own |
| Collector logs deprecation warnings for `otlp` / `k8sattributes` | Old component aliases | The skill already uses `otlp_grpc` and `k8s_attributes` |
| No **Observe → Traces** menu | `crc-coo-config plugins` ran before Tempo existed | Step 3 |

## Supporting Files

- scripts/setup.sh → stages `precheck`, `operators`, `tempo`, `collector`, `all`, `verify`, `status`, `teardown` (apply stages support `--dry-run`)
- scripts/tracegen.py → stdlib OTLP/HTTP JSON trace generator used by `verify` (prints `TRACE_ID=…` and `SENT_OK …`)

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
