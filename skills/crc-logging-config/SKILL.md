---
name: crc-logging-config
description: >
  install logging, configure logging, lokistack crc, log forwarding, openshift logging
user-invocable: true
metadata:
  version: "1.1.1"
  model-tier: T3
  tags: [openshift, crc, logging, loki, lokistack, clusterlogforwarder, vector, observability]
---

# OpenShift Logging (LokiStack + ClusterLogForwarder) on CRC

Install Red Hat OpenShift Logging 6.x on single-node OpenShift Local (CRC):
Loki Operator + Cluster Logging Operator, a `1x.demo` LokiStack backed by an
MCG ObjectBucketClaim, and a ClusterLogForwarder that collects **application
logs from selected namespaces only** (default `goose`). A numbered-line test
workload (`goose-loggen`) lets `verify` prove completeness (no gaps or
duplicates) and namespace isolation end to end.

The LokiStack is named `logging-loki` in `openshift-logging` on purpose: the
COO korrel8r ConfigMap hard-codes
`https://logging-loki-gateway-http.openshift-logging.svc:8080` as its log store,
and the COO Logging UIPlugin points at it.

Verified on CRC 2.65.0 / OCP 5.0.0, loki-operator v6.7.0, cluster-logging v6.7.0.

## Specification

| ID | Requirement | Verified by |
|----|-------------|-------------|
| S1 | `precheck` requires MCG (NooBaa) Ready and ≥ 80 GB free VM disk (skipped for `status`/`teardown`) | `precheck` output |
| S2 | loki-operator (AllNamespaces, `openshift-operators-redhat`) and cluster-logging (`openshift-logging`) install from **`redhat-operators`** `stable-6.7` (a community `loki-operator` with the same name exists, so the source is pinned); CSVs `Succeeded` | `operators --dry-run` CONVERGED |
| S3 | OBC `logging-loki-bucket` Bound; Secret `logging-loki-s3` (endpoint, bucketnames, keys, region); CA ConfigMap `logging-loki-s3-ca` filled by service-CA injection | `storage` output |
| S4 | LokiStack `logging-loki`: size `1x.demo`, schema v13, retention `RETENTION_DAYS` (2), tenants `openshift-logging`; condition `Ready=True` | `lokistack` output |
| S5 | CLF `collector` (SA `logcollector`) forwards **only** `application` logs from `LOG_NAMESPACES` (default `goose`; commas or spaces; invalid names → exit 2), rate limit `LOG_RATE` (100) records/s per container; `Ready=True`; collector DaemonSet rolled out | `forwarder` output |
| S6 | `goose-loggen` in `goose` emits one `seq=N` line per second (PSA restricted, 5m/16Mi); deployed on demand (demo `prep`, `verify`) | `loggen` output |
| S7 | `verify`: Loki has every seq in the window with 0 gaps / 0 duplicates, matches `oc logs`, and contains no namespace outside `LOG_NAMESPACES` | `verify` ✅ line |
| S8 | Every apply stage supports `--dry-run` with `DRY_RUN_RESULT=CONVERGED\|PENDING`; `all --dry-run` is CONVERGED after apply | dry-run after apply |
| S9 | `teardown` refuses (exit 1) without `CONFIRM=yes`; removes the UIPlugin, CLF, LokiStack, OBC (waits for Secret release), operators, namespaces and Retained PVs; keeps the `goose` namespace and CRDs | `teardown --dry-run` |
| S10 | `loggen-remove` deletes only Deployment `goose-loggen` and waits until its pods are gone; refuses (exit 1) without `CONFIRM=yes` when there is something to remove; `--dry-run` is CONVERGED when absent | `loggen-remove --dry-run` |

## Rules

1. Run `--dry-run` before every apply stage (AGENTS.md Rule 7).
2. `teardown` deletes all collected logs and the bucket. Get explicit user
   approval, then run with `CONFIRM=yes`. Tear logging down **before**
   `crc-odf-mcg-config teardown` (it refuses while OBCs exist).
3. Widening `LOG_NAMESPACES` (or adding infrastructure/audit inputs) raises
   Loki ingest and disk use: name the cost to the user first.
4. Do not edit the operator-managed korrel8r ConfigMap. Keep the LokiStack
   name and namespace.
5. Report script output verbatim. Do NOT invent log counts, gap numbers or
   status values that the script did not print.
6. `forwarder` and `all` re-apply `LOG_NAMESPACES` from the environment.
   The demo skills need `LOG_NAMESPACES=goose,incident-demo,ols-demo`;
   pass the same list on every run. A `~ ClusterLogForwarder` dry-run line
   that drops a namespace is a narrowing: show it to the user before applying.
7. `loggen-remove` deletes the test workload: get user approval (or a demo
   `teardown` the user ran), then use `CONFIRM=yes`.

## Prerequisites

- `crc-odf-mcg-config` applied (MCG Ready, StorageClass `openshift-storage.noobaa.io`).
- `crc-coo-config` installed. Run its `plugins` stage after `lokistack`. It
  auto-detects the LokiStack and adds the **Logging** UIPlugin
  (`logging-view-plugin`).
- Sizing (measured): **+0.6 core requests** for the full stack. Actual use is
  about 50m CPU / 580 MiB. Four Retained PVCs (compactor, index-gateway,
  ingester storage + WAL). hostpath does not enforce PVC sizes.

## Workflow

Script: `bash ~/.agents/skills/crc-logging-config/scripts/setup.sh <stage> [--dry-run]`

| Stage | Does |
|-------|------|
| `precheck` | Connectivity, MCG Ready, VM free disk |
| `operators` | Namespaces, OperatorGroups, Subscriptions (redhat-operators/stable-6.7); waits for CSVs |
| `storage` | OBC → S3 Secret + service-CA ConfigMap |
| `lokistack` | LokiStack `logging-loki`; waits `Ready` (~1–2 min) |
| `forwarder` | SA + ClusterRoleBindings + CLF; waits CLF `Ready` and collector rollout |
| `loggen` | Test Deployment `goose-loggen` in `goose` (on demand: demo `prep` and `verify` need it) |
| `loggen-remove` | Deletes only `goose-loggen`; namespace and stack kept (`CONFIRM=yes`) |
| `all` (default) | operators → storage → lokistack → forwarder → loggen |
| `verify` | Port-forwards the Loki gateway; completeness + isolation checks (waits until the loggen pod is ≥ 180 s old) |
| `status` | One-screen summary |
| `teardown` | Full removal (`CONFIRM=yes`) |

Environment overrides: `LOG_NAMESPACES` (comma or space list, CLF `includes` globs; demos: `goose,incident-demo,ols-demo`),
`LOG_RATE`, `RETENTION_DAYS`, `LOKI_SIZE`, `LOG_CHANNEL`, `LOKISTACK` (for crc-coo-config).

### Step 1 — Dry-run

```bash
bash ~/.agents/skills/crc-logging-config/scripts/setup.sh all --dry-run
```

- `DRY_RUN_RESULT=CONVERGED` → report "already configured". Go to Step 3.
- `DRY_RUN_RESULT=PENDING` → copy the `+` lines into your reply. Go to Step 2.
- Any other output or a non-zero exit → STOP. Report the output.

### Step 2 — Apply

```bash
bash ~/.agents/skills/crc-logging-config/scripts/setup.sh all
```

Done when: exit 0 with `✅ collector DaemonSet rolled out (namespaces: …)`
and `✅ goose-loggen running in goose`.

### Step 3 — Add the Logging UIPlugin

```bash
bash ~/.agents/skills/crc-coo-config/scripts/setup.sh plugins --dry-run
bash ~/.agents/skills/crc-coo-config/scripts/setup.sh plugins
```

Done when: `✅ logging Available`. Skip the apply when the dry-run is CONVERGED.

### Step 4 — Verify completeness and isolation

```bash
bash ~/.agents/skills/crc-logging-config/scripts/setup.sh verify
```

Done when: `✅ Loki completeness and namespace isolation verified`.

### Step 5 — Confirm convergence

```bash
bash ~/.agents/skills/crc-logging-config/scripts/setup.sh all --dry-run
```

Done when: `DRY_RUN_RESULT=CONVERGED`. After `loggen-remove` the only
pending line is `+ Deployment goose-loggen` — expected, not drift.

## Verification

- Console → **Observe → Logs** (Logging UIPlugin) shows `goose` application logs.
- Troubleshooting panel / korrel8r: neighbours of a `goose` Pod include
  `log:application`.
- Manual query (tenant path is required):
  `oc port-forward -n openshift-logging svc/logging-loki-gateway-http 18080:8080`, and query:
  `curl -sk -H "Authorization: Bearer $(oc whoami -t)" https://localhost:18080/api/logs/v1/application/loki/api/v1/labels`

## Notes

- **No CLF means nothing is collected.** An `application` input with empty
  `includes` means *all* application namespaces (`default`, `openshift*` and
  `kube*` are excluded). This skill always sets `includes`.
- Rate-limit drops are **silent**. If `verify` shows gaps, raise `LOG_RATE`
  first.
- **Logs of a deleted namespace cannot be queried** (measured 2026-12-07).
  The `openshift-logging` gateway authorizes per namespace; after the
  namespace is deleted, even kubeadmin gets `You don't have permission to
  access this tenant`, and broad queries omit it. The data stays until
  retention. Demos keep their namespace on `reset` for this reason, and the
  `verify` isolation check covers existing namespaces only.
- Loki stream labels include both the ViaQ (`kubernetes_namespace_name`,
  `kubernetes_pod_name`, `log_type`) and OTel-style (`k8s_namespace_name`,
  `k8s_pod_name`) keys. Line bodies are ViaQ JSON with the text in `message`.
- LokiStack shows `Warning=True InsufficientIngesterReplicas` on `1x.demo`.
  This is expected with one ingester and has no impact on CRC.
- `verify` queries a window that ends 60 s ago, so running it right after
  `loggen` returns no data. The stage now waits until the pod is 180 s old.
- The S3 endpoint `s3.openshift-storage.svc:443` uses the service CA. The CA
  ConfigMap uses `service.beta.openshift.io/inject-cabundle`, and the
  LokiStack reads key `service-ca.crt`.
- OBC removal: teardown deletes the OBC and waits for its Secret before it
  deletes the namespace. This avoids the orphaned `objectbucket.io/finalizer`
  race (see crc-odf-mcg-config).

## Tests

| Test | Spec | Command (`setup.sh` = `bash ~/.agents/skills/crc-logging-config/scripts/setup.sh`) | Expected |
|:----:|:----:|---------|----------|
| T1 | S1 | `setup.sh precheck` | `✅ MCG (NooBaa) Ready`, `✅ VM disk free: N GB` (N ≥ 80) |
| T2 | S2 | `setup.sh operators --dry-run` after apply | `=` Subscriptions with source `redhat-operators`, `DRY_RUN_RESULT=CONVERGED` |
| T3 | S3 | `setup.sh storage` | `✅ Secret logging-loki-s3 → https://s3.openshift-storage.svc:443 bucket …` |
| T4 | S4 | `setup.sh lokistack` | LokiStack `logging-loki` `Ready=True` |
| T5 | S5 | `LOG_NAMESPACES="goose incident-demo ols-demo" setup.sh forwarder`; `LOG_NAMESPACES=goose,Bad_NS setup.sh status` | `✅ collector DaemonSet rolled out (namespaces: goose,incident-demo,ols-demo)`; `Invalid namespace …` exit 2 |
| T6 | S6 | `setup.sh loggen` | `✅ goose-loggen running in goose` |
| T7 | S7 | `setup.sh verify` | `✅ Loki completeness and namespace isolation verified` |
| T8 | S8 | `setup.sh all --dry-run` after apply | `DRY_RUN_RESULT=CONVERGED` |
| T9 | S9 | `setup.sh teardown` without `CONFIRM`; `setup.sh teardown --dry-run` | exit 1; plan keeps namespace `goose` and CRDs |
| T10 | S10 | With loggen running: `setup.sh loggen-remove` (no `CONFIRM`), then `CONFIRM=yes setup.sh loggen-remove`, then `setup.sh loggen-remove --dry-run` | exit 1 `Re-run with CONFIRM=yes`; `✅ goose-loggen removed …`; `DRY_RUN_RESULT=CONVERGED` |
| T11 | S5 | Temp pod in `incident-demo` echoes a marker; LogQL `{kubernetes_namespace_name="incident-demo"} \|= "<marker>"` | All marker lines returned, `log_type=application` (measured 5/5) |

## Error Handling

| Situation | Script behaviour | Agent action |
|-----------|------------------|--------------|
| Not logged in, MCG not Ready, or < 80 GB free disk | exit 1 at `precheck` | Report it. Run crc-odf-mcg-config, or free disk |
| CSV, LokiStack, CLF or rollout timeout | exit 1 with the failing condition | Report the `❌` line verbatim |
| `verify` finds gaps, duplicates or foreign namespaces | `❌ Verification failed`, exit 1 | Report the counts it printed. See Troubleshooting |
| `teardown` or `loggen-remove` without `CONFIRM=yes` | exit 1, nothing changed | Get approval. Re-run with `CONFIRM=yes` |
| Invalid name in `LOG_NAMESPACES` | exit 2 before any stage | Fix the list (DNS labels, `*` globs) |
| Re-run of any apply stage | Idempotent (`=` lines, `DRY_RUN_RESULT=CONVERGED`) | None |
| Unknown stage | exit 2 (usage) | Fix the command |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `verify` reports gaps | The collector rate limit drops lines silently | Raise `LOG_RATE`, re-run `forwarder` → `verify` |
| `verify` returns no data right after `loggen` | The query window ends 60 s ago | The stage waits until the pod is 180 s old; re-run `verify` |
| LokiStack `Warning=True InsufficientIngesterReplicas` | `1x.demo` has one ingester | Expected on CRC |
| No **Observe → Logs** menu | `crc-coo-config plugins` ran before the LokiStack existed | Step 3 |
| Namespace stuck `Terminating` with `objectbucket.io/finalizer` on a Secret | The namespace was deleted before the OBC | `teardown` deletes the OBC first; see crc-odf-mcg-config |
| A non-Red Hat `loki-operator` appears | A community package has the same name | `operators` pins `redhat-operators`; delete the other Subscription only with approval |
| Demo logs missing in Observe → Logs / korrel8r | Its namespace is not in the CLF `includes` (a run without `LOG_NAMESPACES` narrowed it) | `LOG_NAMESPACES=goose,incident-demo,ols-demo setup.sh forwarder --dry-run`, then apply |
| `You don't have permission to access this tenant` for one namespace | The namespace no longer exists | Expected; recreate it to see retained logs |
| `verify`: `goose-loggen not deployed` | `loggen-remove` ran (or a demo teardown) | Run `loggen` → `verify` |

## Supporting Files

- scripts/setup.sh → stages `precheck`, `operators`, `storage`, `lokistack`, `forwarder`, `loggen`, `loggen-remove`, `all`, `verify`, `status`, `teardown` (apply stages support `--dry-run`)

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
