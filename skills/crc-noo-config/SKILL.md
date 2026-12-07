---
name: crc-noo-config
description: >
  install noo, configure noo, network observability, noo status, verify noo
user-invocable: true
metadata:
  version: "2.0.1"
  model-tier: T3
  tags: [openshift, crc, networking, observability, operator, ebpf, netobserv, lokistack, korrel8r]
---

# Network Observability Operator (NOO) on CRC, wired into COO

Install Network Observability Operator 2.x on single-node OpenShift Local
(CRC, OCP 5) and connect it to the Cluster Observability Operator (COO)
Troubleshooting Panel. Flows are stored in a LokiStack named `loki` in
namespace `netobserv`, backed by an MCG bucket. That naming is deliberate:
COO's operator-managed korrel8r ConfigMap hard-codes the netflow store
`https://loki-gateway-http.netobserv.svc:8080`, so only this layout lets the
Troubleshooting Panel (and Lightspeed via korrel8r) follow pod → network flows.

Verified on CRC 2.65.0 / OCP 5.0.0, network-observability-operator v2.0.1,
loki-operator v6.7.0, COO v1.5.5, ODF MCG 5.0.0-rhodf.

## Specification

| ID | Requirement | Verified by |
|----|-------------|-------------|
| S1 | `precheck` requires OVN-Kubernetes, MCG Ready, Loki Operator Succeeded with an all-namespaces OperatorGroup, memory requests ≤ `MAX_MEM_PCT` (75), ≥ 80 GB free disk | `precheck` ✅ lines |
| S2 | `install`: namespace `openshift-netobserv-operator` (suggested by the CSV), AllNamespaces OperatorGroup, Subscription `netobserv-operator` from `redhat-operators`/`stable`; CSV `Succeeded`; stops if a Subscription exists in another namespace (v1 used `openshift-operators`) | `install --dry-run` CONVERGED |
| S3 | `loki`: namespace `netobserv`, OBC `netobserv-loki-bucket` Bound, Secret `loki-s3`, CA ConfigMap `loki-s3-ca`, LokiStack `loki` (`1x.demo`, retention 2 d, tenants `openshift-network`) `Ready`, Service `loki-gateway-http` present | `✅ Gateway loki-gateway-http.netobserv.svc:8080` |
| S4 | `flowcollector`: FlowCollector `cluster` (`v1beta2`), `deploymentModel: Service`, `consumerReplicas: 1`, `loki.mode: LokiStack`, privileged eBPF agent, sampling 50, all GA features, NetworkPolicy admitting `openshift-cluster-observability-operator` and `openshift-lightspeed`; the dry run validates the spec server-side | `✅ FlowCollector cluster Ready` |
| S5 | `verify`: flows in Loki (tenant `network`, last 10 min) > 0; korrel8r neighbours of a running pod include `netflow:network`; memory requests ≤ `MAX_MEM_PCT`; reports AgenticRuns opened by NetObserv alerts | `✅ Network Observability verified` |
| S6 | Every apply stage supports `--dry-run` with `DRY_RUN_RESULT=CONVERGED\|PENDING`; `all --dry-run` is CONVERGED after apply | dry run after apply |
| S7 | `teardown` refuses (exit 1) without `CONFIRM=yes`; removes FlowCollector, LokiStack + PVCs, OBC (waits for Secret release), operator, both namespaces, Retained PVs; keeps CRDs | `teardown --dry-run` |
| S8 | `status` is read-only: operator, OBC, LokiStack, FlowCollector signature, eBPF agent, memory | `status` output |

## Rules

1. Run `--dry-run` before every apply stage (AGENTS.md Rule 7). Apply only on
   `DRY_RUN_RESULT=PENDING`; a `!` line means the apply will stop — report it.
2. Keep the names `netobserv` and `loki`. Do not edit the operator-managed
   korrel8r ConfigMap; it is reverted and its netflow URL is fixed.
3. The eBPF agent runs **privileged** (needed for PacketDrop/UDNMapping). Name
   this to the user before the first `flowcollector` apply on a new cluster.
4. Do NOT enable `NetworkEvents` (Technology Preview) or `EbpfManager`
   (unsupported) through `FEATURES` without explicit user approval.
5. `teardown` deletes all flow data and the bucket. Get explicit user
   approval, then run with `CONFIRM=yes`. Tear NOO down **before**
   `crc-odf-mcg-config teardown`.
6. Report script output verbatim. Do NOT invent flow counts, korrel8r
   classes or status values that the script did not print.

## Prerequisites

- `crc-odf-mcg-config` applied (MCG Ready).
- `crc-logging-config` `operators` stage applied (Loki Operator, all namespaces).
- `crc-coo-config` installed with the Troubleshooting Panel (korrel8r) for
  the netflow integration; NOO itself installs without COO.
- Sizing (measured): **+410m CPU / +364 Mi memory requests**; actual about
  +1.3 GiB (8-pod LokiStack ~0.5 GiB, eBPF agent ~185 Mi).

## Workflow

Script: `bash ~/.agents/skills/crc-noo-config/scripts/setup.sh <stage> [--dry-run]`

| Stage | Does |
|-------|------|
| `precheck` | Network type, MCG, Loki Operator scope, memory gate, free disk |
| `install` | Namespace, OperatorGroup, Subscription; waits for the CSV and CRD |
| `loki` | Namespace `netobserv`, OBC → S3 Secret + CA ConfigMap, LokiStack `loki` (~1–2 min) |
| `flowcollector` | FlowCollector `cluster`; waits Ready and the eBPF agent |
| `all` | install → loki → flowcollector |
| `verify` | Loki flow count, korrel8r netflow neighbours, memory gate, AgenticRun check |
| `status` | One-screen summary |
| `teardown` | Full removal (`CONFIRM=yes`) |

Environment overrides: `FEATURES` (comma list), `SAMPLING`, `CONSUMER_REPLICAS`,
`LOKI_SIZE`, `RETENTION_DAYS`, `NOO_CHANNEL`, `MAX_MEM_PCT`, `MIN_FREE_GB`,
`VERIFY_NS` (namespace of the pod used for the korrel8r check).

### Step 1 — Dry-run

```bash
bash ~/.agents/skills/crc-noo-config/scripts/setup.sh all --dry-run
```

- `DRY_RUN_RESULT=CONVERGED` → report "already configured". Go to Step 3.
- `DRY_RUN_RESULT=PENDING` → copy the `+`/`~` lines into your reply. Go to Step 2.
- A `!` line, other output or a non-zero exit → STOP. Report the output.

### Step 2 — Apply

```bash
bash ~/.agents/skills/crc-noo-config/scripts/setup.sh all
```

Done when: exit 0 with `✅ Gateway loki-gateway-http.netobserv.svc:8080`,
`✅ FlowCollector cluster Ready` and `✅ eBPF agent DaemonSet ready`.

### Step 3 — Verify the COO integration

Wait about 1 minute after Step 2 so flows reach Loki.

```bash
bash ~/.agents/skills/crc-noo-config/scripts/setup.sh verify
```

Done when: `✅ Network Observability verified (flows in Loki, korrel8r netflow, memory gate)`.

### Step 4 — Confirm convergence

```bash
bash ~/.agents/skills/crc-noo-config/scripts/setup.sh all --dry-run
```

Done when: `DRY_RUN_RESULT=CONVERGED`.

## Verification (console)

- **Observe → Network Traffic**: Overview, Traffic flows and Topology tabs show
  data; quick filters Applications / Infrastructure / Pods network.
- Troubleshooting Panel from a pod: the graph includes a **netflow** node.
- Lightspeed: the built-in `netobserv` toolset (`list_flows`, `export_flows`,
  `get_flow_metrics`) is hidden until a FlowCollector exists (target
  compatibility filter); no OLSConfig change is needed.

## Notes (measured 2026-12-07)

- Default alerts in v2.0.1 are **warning/info only** (DNSErrors*,
  IPsecErrors*, PacketDropsByDevice*, TLSInsecureVersion*, NetObservNoFlows,
  NetObservLokiError): 12 alert rules + 13 recording rules in
  PrometheusRule `flowlogs-pipeline-alert`. None route to Alertmanager
  receiver `Critical`, so none open a Lightspeed AgenticRun by default.
- `NetpolDenied` needs `NetworkEvents` (Tech Preview) and is not created.
- korrel8r from a console pod (depth 1): `netflow:network=23`, `metric=100`,
  plus k8s objects. `log:` appears only for namespaces collected by
  crc-logging-config (`LOG_NAMESPACES`).
- LokiStack `openshift-network` tenancy: query path
  `/api/logs/v1/network/loki/api/v1/...`; flows carry `app="netobserv-flowcollector"`.
- The operator creates `netobserv-privileged` for the eBPF agent.

## Tests

| Test | Spec | Command (`setup.sh` = `bash ~/.agents/skills/crc-noo-config/scripts/setup.sh`) | Expected |
|:----:|:----:|---------|----------|
| T1 | S1 | `setup.sh precheck`; `MAX_MEM_PCT=10 setup.sh precheck` | ✅ lines incl. `Memory requests N% (limit 75%)`; second: `❌ Memory requests …`, exit 1 |
| T2 | S2 | `setup.sh install --dry-run` after apply | `= CSV network-observability-operator.v2.0.1 Succeeded`, `DRY_RUN_RESULT=CONVERGED` |
| T3 | S3 | `setup.sh loki` | `✅ LokiStack loki Ready`, `✅ Gateway loki-gateway-http.netobserv.svc:8080 …` |
| T4 | S4 | `FEATURES=Bogus setup.sh flowcollector --dry-run` | `! FlowCollector rejected by the API server: …`, `DRY_RUN_RESULT=PENDING` |
| T5 | S4 | `setup.sh flowcollector` | `✅ FlowCollector cluster Ready`, `✅ eBPF agent DaemonSet ready in netobserv-privileged` |
| T6 | S5 | `setup.sh verify` | `✅ Flows in Loki …`, `✅ korrel8r neighbours … include netflow: … netflow:network=N` |
| T7 | S6 | `setup.sh all --dry-run` after apply | `DRY_RUN_RESULT=CONVERGED` |
| T8 | S7 | `setup.sh teardown` without `CONFIRM`; `setup.sh teardown --dry-run` | exit 1; plan lists FlowCollector, LokiStack, OBC, Subscription, namespaces |
| T9 | S8 | `setup.sh status` | Operator, LokiStack `1x.demo/2/openshift-network Ready=True`, FlowCollector `Ready=True` |

## Error Handling

| Situation | Script behaviour | Agent action |
|-----------|------------------|--------------|
| Not logged in, wrong network type, MCG/Loki Operator missing, memory or disk gate | exit 1 at `precheck` | Report it. Run the named prerequisite skill, or free resources |
| Loki Operator namespace-scoped | exit 1 | Ask the user before changing its OperatorGroup |
| `netobserv-operator` Subscription in another namespace | `!` in dry run; apply exits 1 | Show it; remove the old Subscription only with approval |
| CSV, LokiStack or FlowCollector timeout | exit 1 with the failing conditions | Report the `❌` and condition lines verbatim |
| `verify` finds no flows or no netflow neighbours | `❌ …`, exit 1 | Report the printed classes. See Troubleshooting |
| `teardown` without `CONFIRM=yes` | exit 1, nothing changed | Get approval. Re-run with `CONFIRM=yes` |
| Unknown stage or non-integer `SAMPLING`/`CONSUMER_REPLICAS`/`MAX_MEM_PCT` | exit 2 (usage) | Fix the command |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| korrel8r has no `netflow:` neighbours | NetworkPolicy blocks `openshift-cluster-observability-operator`, or the LokiStack is not named `loki` in `netobserv` | `flowcollector --dry-run` must show `=`; check `oc get netpol -n netobserv` |
| `No flows in Loki` right after apply | Agent → processor → Loki takes ~1 min | Wait, re-run `verify` |
| FlowCollector `Ready=False` mentioning Loki | LokiStack not Ready or wrong tenancy | `loki --dry-run`; tenancy must be `openshift-network` |
| No Network Traffic menu | Console plugin not yet loaded | Reload the console after the FlowCollector is Ready |
| Old v1 install (demo Loki, `openshift-operators`) | crc-noo-config < 2.0 | Remove the old FlowCollector and Subscription with approval, then Step 1 |

## Supporting Files

- scripts/setup.sh → stages `precheck`, `install`, `loki`, `flowcollector`, `all`, `verify`, `status`, `teardown` (apply stages support `--dry-run`)
- scripts/noo_verify.py → Loki flow count and korrel8r netflow check (called by `verify`)

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
