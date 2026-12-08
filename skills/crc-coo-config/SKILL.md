---
name: crc-coo-config
description: >
  install coo, configure coo, cluster observability
user-invocable: true
metadata:
  version: "2.2.8"
  model-tier: T3
  tags: [openshift, crc, observability, operator, perses, uiplugin, korrel8r, incident-detection]
---

# Install and Configure COO on CRC

Install the Red Hat OpenShift Cluster Observability Operator (COO) on an
OpenShift Local (CRC) cluster and enable its UIPlugins: Monitoring (Perses
dashboards + Incident Detection), Troubleshooting Panel (korrel8r), and —
when their backends exist — Logging and Distributed Tracing.

Verified on CRC 2.65.0 / OCP 5.0.0 with COO v1.5.5.

## Specification

| ID | Requirement | Verified by |
|----|-------------|-------------|
| S1 | Operator installs with an **AllNamespaces** OperatorGroup (COO v1.5.5 supports no other mode) | `setup.sh status` → `targetNamespaces: ''`, CSV `Succeeded` |
| S2 | Namespace `openshift-cluster-observability-operator` carries `openshift.io/cluster-monitoring=true` | `setup.sh status` |
| S3 | UIPlugin `monitoring` has `perses.enabled` and `clusterHealthAnalyzer.enabled` true | `plugins --dry-run` shows `=` |
| S4 | UIPlugin `troubleshooting-panel` exists unless `--no-troubleshooting`; `enableAgentNavigation` is false unless `--agent-navigation` | `plugins --dry-run` |
| S5 | `plugins` creates the `logging` / `distributed-tracing` plugins **only** when a LokiStack / Tempo instance exists | dry-run "skipped" lines |
| S6 | Every plugin is `Available=True`, `Degraded=False`, and every Deployment/StatefulSet in the namespace has rolled out | apply output |
| S7 | Every stage supports `--dry-run` and prints `DRY_RUN_RESULT=CONVERGED\|PENDING`; a second apply run is CONVERGED | dry-run after apply |
| S8 | `teardown` refuses to run without `CONFIRM=yes`, deletes the Retained Perses PV and the cluster-scoped PersesGlobalDatasource, keeps CRDs | `teardown --dry-run` |
| S9 | `datasource` creates the default PersesGlobalDatasource `thanos-querier-datasource` (`Available=True`) and proves a query through `/proxy/globaldatasources/…`; on `x509` it restarts `statefulset/perses` once | `datasource` output |
| S10 | `incident-simulate` (needs `CONFIRM=yes` and User Workload Monitoring) creates a crash-looping Deployment and a user PrometheusRule in `INCIDENT_NS`; both alerts fire and appear in `cluster_health_components_map` (one incident group) | `incident-simulate` ✅ line |
| S11 | `incident-clear` (needs `CONFIRM=yes`) deletes only objects labelled `crc.agentfs/purpose=incident-simulation`; a second run is CONVERGED | `incident-clear --dry-run` |

## Rules

1. Run `--dry-run` before every apply stage (AGENTS.md Rule 7). Stop on any
   output other than `CONVERGED` / `PENDING`.
2. `teardown` is irreversible (Perses dashboards are lost). Get explicit user
   approval, then run it with `CONFIRM=yes`.
3. Do not edit the operator-managed `korrel8r` ConfigMap; COO reconciles it.
4. `incident-simulate` creates real firing alerts, one of them critical.
   Get user approval, run it with `CONFIRM=yes`, and run `incident-clear`
   when you are done.
5. Report script output verbatim. Do NOT invent status values or results
   that the script did not print.

## Prerequisites

- The CRC cluster runs and you are logged in as `kubeadmin`.
- **Cluster monitoring must be enabled.** If it is not, use the
  `crc-post-setup-config` skill first.
- For the Logging plugin: `crc-logging-config` (LokiStack). For the
  Distributed Tracing plugin: `crc-tracing-config` (Tempo).

## Workflow

Script: `bash ~/.agents/skills/crc-coo-config/scripts/setup.sh <stage> [--dry-run] [options]`

| Stage | Does |
|-------|------|
| `install` | Namespace, AllNamespaces OperatorGroup, Subscription (`redhat-operators/stable`), waits for the CSV |
| `plugins` | Monitoring + TroubleshootingPanel; Logging/DistributedTracing if their backends are found; waits for Available and pod rollout |
| `datasource` | Default PersesGlobalDatasource → platform Thanos Querier; Perses proxy query check (+ one-time perses restart on x509) |
| `all` | `install` → `plugins` → `datasource` (default) |
| `status` | Read-only state report (`--check` is an alias) |
| `teardown` | Deletes plugins, operator, namespace, Retained PVs (needs `CONFIRM=yes`) |
| `incident-simulate` | `goose-crashloop` Deployment + PrometheusRule `goose-incident-test` (`GooseCrashLooping` warning, `GooseDeploymentUnavailable` critical, `for: 2m`); waits until both fire and are mapped by the health analyzer (~3–4 min); prints korrel8r neighbours (needs `CONFIRM=yes`). `GooseCrashLooping` = restarts ≥2 and never ready (v2.2.6: on OCP 5 kube-state-metrics is scraped every 2 min and `waiting_reason` CrashLoopBackOff is not captured). The rules aggregate `max by (namespace, pod, container)` / `max by (namespace, deployment)`, so the alerts do not carry kube-state-metrics scrape labels (`job`, `container=kube-rbac-proxy-main`), which an LLM read as the failing workload |
| `incident-clear` | Deletes the simulation objects (needs `CONFIRM=yes`) |

| Option / env | Effect |
|--------------|--------|
| `--no-troubleshooting` | Skip the troubleshooting-panel plugin |
| `--agent-navigation` | `enableAgentNavigation: true` (Dev Preview) |
| `LOKISTACK=<ns>/<name>` | Override LokiStack auto-detection |

### Step 1 — Dry-run

```bash
bash ~/.agents/skills/crc-coo-config/scripts/setup.sh all --dry-run
```

- `DRY_RUN_RESULT=CONVERGED` → report "already configured" and stop.
- `DRY_RUN_RESULT=PENDING` → continue to Step 2.
- Anything else or a non-zero exit → STOP and report.

### Step 2 — Apply

```bash
bash ~/.agents/skills/crc-coo-config/scripts/setup.sh all
```

Done when: exit 0, a `✅ <plugin> Available` line per UIPlugin,
`✅ All workloads … rolled out` and `✅ Query vector(1) through /proxy/globaldatasources/… succeeded`.
Non-zero exit → STOP. Report the `❌` line.

### Step 3 — Confirm convergence

```bash
bash ~/.agents/skills/crc-coo-config/scripts/setup.sh all --dry-run
bash ~/.agents/skills/crc-coo-config/scripts/setup.sh status
```

Done when: the dry-run prints `DRY_RUN_RESULT=CONVERGED`.
Re-run `plugins` after installing Loki or Tempo to add their plugins.

## Verification

- [ ] `setup.sh all --dry-run` prints `DRY_RUN_RESULT=CONVERGED`
- [ ] Pods Running in `openshift-cluster-observability-operator`: `observability-operator`, `obo-prometheus-operator` (+2 webhook), `perses-operator`, `perses-0`, `monitoring`, `health-analyzer`, `troubleshooting-panel`, `korrel8r`
- [ ] `oc get consoleplugin` lists `monitoring-console-plugin` and `troubleshooting-panel-console-plugin`
- [ ] Web console shows **Observe → Alerting → Incidents** (timeline data after ~5 min)
- [ ] Perses dashboards open at `/monitoring/v2/dashboards`
- [ ] The Troubleshooting panel opens from the console masthead / alert details

## Notes

- **UIPlugin `Available=True` precedes pod readiness** (observed on v1.5.5):
  the script therefore also waits for every workload rollout.
- **korrel8r store URLs are fixed** in the operator-managed config. For
  correlation to work without edits:
  - logs: LokiStack `logging-loki` in `openshift-logging`
    (`logging-loki-gateway-http.openshift-logging.svc:8080`);
  - traces: Tempo `platform` in `openshift-tracing` with gateway and tenant
    `platform` (`tempo-platform-gateway.openshift-tracing.svc:8080`).
  - There is no `incident` store (incidents are reached via alerts).
- Perses uses PVC `storage-perses-0` on the hostpath StorageClass
  (`Retain`, size not enforced). `teardown` deletes the PV; hostpath data may
  remain on the VM disk.
- The COO-shipped health analyzer image is
  `registry.redhat.io/cluster-observability-operator/cluster-health-analyzer-rhel9` (digest-pinned).
- **Default global datasource** (`datasource` stage): Lightspeed
  `show_timeseries` and new Perses dashboards need a *default*
  `PersesGlobalDatasource` (cluster-scoped). The COO-shipped
  `accelerators-thanos-querier-datasource` is a *project* datasource only.
  `spec.plugin.spec.proxy.spec.secret` names a **Perses-internal** secret that
  perses-operator generates from `client.tls` (`<name>-secret`). It is not a
  Kubernetes Secret, and it is normal that no such Secret exists.
- Perses uses Kubernetes auth: a user bearer token works against
  `svc/perses:8080` (HTTPS), e.g.
  `/proxy/globaldatasources/thanos-querier-datasource/api/v1/query?query=…`.
- **Incident detection and silences**: silenced alerts stay in
  `cluster_health_components_map` with label `silenced="true"`. A
  silence marks the alert but does not remove it.
- The health-analyzer logs a WARN every 30 s: `monitoring-sa` cannot get
  `kubevirts.kubevirt.io` (CNV is not installed). It is harmless, and the
  RBAC is operator-managed.
- **Incident simulation needs User Workload Monitoring.** Platform rules such
  as `KubePodCrashLooping` only cover `openshift-.*|kube-.*|default`, so a
  crash loop in `goose` raises nothing on its own. Enable UWM with
  `ENABLE_UWM=true bash ~/.agents/skills/crc-post-setup-config/scripts/setup.sh --part 1`.
  Thanos Ruler evaluates user rules and can query kube-state-metrics
  for the namespace. The health analyzer **does** map those alerts.
- Measured on CRC: both test alerts landed in **one incident group**
  (layer/component `Others`). korrel8r neighbours of the alert at depth 2
  returned Pod, Events, ReplicaSet, 101 metric series and 14
  `log:application` lines (the crash output in Loki).
- The supported health-analyzer image also has the `mcp` subcommand
  (`cluster-health-analyzer mcp --prom-url … --alertmanager-url …`).
- When new plugins appear the web console reloads automatically; refresh if
  menu items are missing.
- Incident detection starts correlating ~5 minutes after enablement and only
  analyses alerts firing after enablement.
- v1.2.0 removed the legacy `install-coo.sh`; `scripts/setup.sh` is the only entry point.

## Tests

| Test | Spec | Command (`setup.sh` = `bash ~/.agents/skills/crc-coo-config/scripts/setup.sh`) | Expected |
|:----:|:----:|---------|----------|
| T1 | S1, S2 | `setup.sh status` | OperatorGroup `targetNamespaces: ''`, CSV `Succeeded`, namespace label `openshift.io/cluster-monitoring=true` |
| T2 | S3, S4, S5 | `setup.sh plugins --dry-run` | `=` for `monitoring` and `troubleshooting-panel`; `logging` / `distributed-tracing` listed only when LokiStack / Tempo exist |
| T3 | S6 | `setup.sh plugins` | `✅ <plugin> Available` per plugin, `✅ All workloads … rolled out`, exit 0 |
| T4 | S7 | `setup.sh all --dry-run` after apply | `DRY_RUN_RESULT=CONVERGED` |
| T5 | S8 | `setup.sh teardown` without `CONFIRM`; `setup.sh teardown --dry-run` | exit 1; plan lists the Perses PV and the PersesGlobalDatasource, keeps CRDs |
| T6 | S9 | `setup.sh datasource` | `✅ PersesGlobalDatasource thanos-querier-datasource Available (default)` and the proxy query `✅` |
| T7 | S10 | `CONFIRM=yes setup.sh incident-simulate` (UWM on) | `✅ Simulated incident detected by the health analyzer` |
| T8 | S11 | `CONFIRM=yes setup.sh incident-clear`, then `setup.sh incident-clear --dry-run` | `✅ deleted …` lines, then `DRY_RUN_RESULT=CONVERGED` |

## Error Handling

| Situation | Script behaviour | Agent action |
|-----------|------------------|--------------|
| `oc whoami` fails, or cluster monitoring not Available | exit 1 (`❌` line) | Start / log in to CRC; run crc-post-setup-config |
| Another OperatorGroup in the namespace | exit 1, nothing created | Show it to the user. Remove it only with approval |
| CSV, UIPlugin or rollout timeout | exit 1 with an `Inspect:` command | Run the printed command. Report its output |
| `teardown`, `incident-simulate`, `incident-clear` without `CONFIRM=yes` | exit 1, nothing changed | Get approval. Re-run with `CONFIRM=yes` |
| Re-run of any apply stage | Idempotent (`=` lines, `DRY_RUN_RESULT=CONVERGED`) | None |
| Unknown stage or option | exit 2 (usage) | Fix the command |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| No **Observe → Logs** / **Traces** menu | `plugins` ran before the LokiStack / Tempo existed | Re-run `plugins` |
| `plugins --dry-run` wants to change UIPlugin `logging` to `netobserv/loki` (before v2.2.7) | Auto-detect took the first LokiStack; NOO's flow store sorts first | v2.2.7 prefers `openshift-logging` and skips `netobserv`; or set `LOKISTACK=openshift-logging/logging-loki` |
| `datasource` query fails with `x509` | Perses cached the old service CA | The stage restarts `perses` once; re-run `datasource` |
| `incident-simulate`: `Alerts did not fire within …` | User Workload Monitoring is off | `ENABLE_UWM=true bash ~/.agents/skills/crc-post-setup-config/scripts/setup.sh --part 1` |
| **Observe → Alerting → Incidents** is empty | Correlation starts ~5 min after enablement and covers only alerts that fire later | Wait, or run `incident-simulate` |
| health-analyzer WARN `kubevirts.kubevirt.io` forbidden every 30 s | CNV is not installed | Harmless; RBAC is operator-managed |
| An LLM blames `kube-rbac-proxy-main` for the simulated incident | Rules from before v2.2.3 kept kube-state-metrics scrape labels | Run `incident-clear`, then `incident-simulate` again |

## Supporting Files

- scripts/setup.sh → stages `install`, `plugins`, `datasource`, `all`, `status`, `teardown`, `incident-simulate`, `incident-clear` (all with `--dry-run`)
- scores.yaml → QOO scores (owned by skill-gen / skill-eval)

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
