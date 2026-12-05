---
name: crc-coo-ai
description: >
  configure coo ai, coo lightspeed mcp, incident mcp, korrel8r mcp, coo ai status
user-invocable: true
metadata:
  version: "0.4.2"
  model-tier: T3
  tags: [openshift, crc, coo, lightspeed, mcp, korrel8r, incident-detection, cluster-health-analyzer]
---

# COO AI Integration on CRC: Lightspeed and Observability MCP Servers

Connect OpenShift Lightspeed (OLS) 2.0 to the observability data that the
Cluster Observability Operator (COO) provides:

- **korrel8r MCP**: correlation graph (alerts, logs, metrics, traces,
  k8s objects). It ships with the COO Troubleshooting Panel; this skill
  only registers it.
- **cluster-health MCP (Incident Detection)**: `get_incidents` over the
  COO cluster-health-analyzer. This skill deploys it from the supported
  COO image in `mcp` mode, with a filter sidecar.
- **OLSConfig wiring**: `featureGates: [MCPServer]`, `mcpServers` that use
  the chatting user's token, and `toolsApprovalConfig`.

Both servers stay **inside the cluster** (ClusterIP, no Routes). OLS
reaches them through in-cluster service URLs.

Verified on CRC 2.65.0 / OCP 5.0.0, COO v1.5.5, lightspeed-operator v2.0.1.

## Specification

| ID | Requirement | Verified by |
|----|-------------|-------------|
| S1 | `cluster-health-mcp` runs in namespace `observability-mcp` (PSA `restricted`) from the **same digest** as COO's `health-analyzer`, serving TLS with a service-CA cert; TokenReview auth through a `system:auth-delegator` binding | `status` → `1/1 ready`, both images `@sha256` |
| S2 | A `filter` sidecar (`scripts/mcp-filter.py`, digest-pinned UBI Python) removes `<INSTRUCTIONS>…</INSTRUCTIONS>` from every MCP result; the Service targets the filter only | `probe` → `<INSTRUCTIONS> stripped`; `status` → strip count |
| S3 | `probe` lists the korrel8r (8) and cluster-health (1) tools and runs one `get_incidents` through the Service | `probe` exit 0 |
| S4 | `olsconfig` merge-patches only `featureGates`, `mcpServers` (ours, by name), `ols.introspectionEnabled`, `ols.toolsApprovalConfig.approvalType` (+ `byokRAGOnly` only if `BYOK_RAG_ONLY=true`); providers and models are never touched | `olsconfig --dry-run` spec diff |
| S5 | MCP headers use `valueFrom.type: kubernetes` (OLS substitutes `Bearer <user token>`). korrel8r uses `Authorization`, cluster-health uses `kubernetes-authorization` | rendered `olsconfig` ConfigMap |
| S6 | Apply of `olsconfig` requires `CONFIRM=yes` and records the previous values in annotation `crc.agentfs/coo-ai-previous` | refusal without CONFIRM; annotation present |
| S7 | OLS answers an incident question through `get_incidents` with tool-result inspection `benign`, for both Opus and Qwen | `olstest.py` 3/3 per model |
| S8 | Every apply stage supports `--dry-run` with `DRY_RUN_RESULT=CONVERGED\|PENDING`; a second run is CONVERGED | dry-run after apply |
| S9 | `teardown` (CONFIRM=yes) restores the recorded OLSConfig values and deletes the namespace and ClusterRoleBinding | `teardown --dry-run` inverse diff; refusal exit 1 |
| S10 | A chart prompt makes OLS call `show_timeseries` (built-in server) in ≥ 4/5 runs, without `byokRAGOnly` | `olstest.py --runs 5 --expect show_timeseries` |
| S11 | Incident investigation: `get_incidents`, then a **successful** korrel8r graph tool (`create_neighbors_graph` or `create_goals_graph`), then `show_timeseries`, and the answer names the root cause. Tool count and time are reported, not graded | `olstest.py` T12 on a simulated incident |

## Rules

1. **Global blast radius.** `olsconfig` and `teardown` change OLS for every
   user. Show the user the `--dry-run` spec diff and get approval before
   `CONFIRM=yes`.
2. **Never change providers or models here.** That is crc-ols
   (`switch-provider.sh`, `add-provider.sh`).
3. **Never disable `spec.ols.guardrails.toolResultInspection`** to make a
   tool work. Fix the tool output instead (see S2). Disabling it removes
   prompt-injection protection for every tool, including `pods_log`.
4. **No Routes.** Do not expose either MCP server outside the cluster
   unless the user asks for it. If they do, add a delete path.
5. `BYOK_RAG_ONLY=true` disables OKP (built-in OCP docs RAG) for **all**
   users. Use it only with explicit consent.
6. Do not fabricate results. Every claim comes from script output.

## Prerequisites

- crc-coo-config applied: COO v1.5.5, UIPlugin `monitoring` with
  `clusterHealthAnalyzer`, UIPlugin `troubleshooting-panel` (korrel8r).
- crc-ols applied: OLSConfig `cluster` Ready.
- User Workload Monitoring is optional. It is needed only to see user-namespace
  incidents (crc-post-setup-config `ENABLE_UWM=true`).

## Workflow

Script: `bash ~/.agents/skills/crc-coo-ai/scripts/setup.sh <stage> [--dry-run]`

| Stage | What it does |
|-------|--------------|
| `mcp-servers` | Namespace, SA + `system:auth-delegator` CRB, ConfigMap `cluster-health-mcp-filter`, Service `:8443` (serving cert), Deployment (`mcp` + `filter`) |
| `probe` | Port-forwards korrel8r and cluster-health, MCP `initialize` + `tools/list`, one `get_incidents` |
| `olsconfig` | Merge patch (S4/S5), waits for the `lightspeed-app-server` rollout |
| `status` | Read-only: images, strip count, OLS gates/servers/approval |
| `teardown` | Restores OLSConfig keys, deletes namespace and CRB (CONFIRM=yes) |

Environment: `APPROVAL=tool_annotations` (never\|always\|tool_annotations),
`BYOK_RAG_ONLY=false`, `TOOL_FILTERING=false`, `INCIDENT_HOURS=24`,
`CHM_IMAGE` / `FILTER_IMAGE` (digest-pinned overrides), `CONFIRM=yes`.

### Step 1 — Dry-run the MCP servers

```bash
bash ~/.agents/skills/crc-coo-ai/scripts/setup.sh mcp-servers --dry-run
```

- `DRY_RUN_RESULT=CONVERGED` → go to Step 3.
- `DRY_RUN_RESULT=PENDING` → go to Step 2.
- Any other output or a non-zero exit → STOP. Report the output.

### Step 2 — Deploy the MCP servers

```bash
bash ~/.agents/skills/crc-coo-ai/scripts/setup.sh mcp-servers
```

Done when: exit 0 and the line `✅ cluster-health-mcp running`.

### Step 3 — Probe both servers

```bash
bash ~/.agents/skills/crc-coo-ai/scripts/setup.sh probe
```

Done when: exit 0 with the korrel8r tool list, the cluster-health tool list
and `get_incidents (…, <INSTRUCTIONS> stripped)`. Non-zero exit → STOP.

### Step 4 — Show the OLSConfig diff

```bash
bash ~/.agents/skills/crc-coo-ai/scripts/setup.sh olsconfig --dry-run
```

- `DRY_RUN_RESULT=CONVERGED` → go to Step 6.
- `DRY_RUN_RESULT=PENDING` → copy the spec diff into your reply. Ask the
  user for approval (Rule 1). Wait for the answer.
- Any other output or a non-zero exit → STOP. Report the output.

### Step 5 — Apply the OLSConfig (after approval)

```bash
CONFIRM=yes bash ~/.agents/skills/crc-coo-ai/scripts/setup.sh olsconfig
```

Done when: exit 0 and the line `✅ lightspeed-app-server rolled out`.

### Step 6 — Confirm convergence

```bash
bash ~/.agents/skills/crc-coo-ai/scripts/setup.sh mcp-servers --dry-run
bash ~/.agents/skills/crc-coo-ai/scripts/setup.sh olsconfig --dry-run
bash ~/.agents/skills/crc-coo-ai/scripts/setup.sh status
```

Done when: both dry-runs print `DRY_RUN_RESULT=CONVERGED` and `status`
shows `1/1 ready`. To test OLS end to end, run T6, T11 and T12 (see Tests).

### Testing OLS without the console

`scripts/olstest.py` drives `/v1/streaming_query`. It answers
`approval_required` events through `POST /v1/tool-approvals/decision`, so
approval prompts do not block automated runs, and it grades the tool
sequence.

```bash
oc -n openshift-lightspeed port-forward svc/lightspeed-app-server 19450:8443 &
OLS_TOKEN=$(oc whoami -t) OLS_INSECURE=1 python3 ~/.agents/skills/crc-coo-ai/scripts/olstest.py --runs 3 \
  --query "Use the get_incidents tool to list cluster incidents from the last 24 hours." \
  --expect get_incidents [--provider corp-models --model Qwen3.8-27B-FP8] [--show-answer]
```

Gate options: `--expect a,b|c,d` (ordered; `b|c` = either tool),
`--require-success 'a|b'` (at least one call returned a non-error
result), `--answer-regex RE`, `--max-tools K`, `--deny`.

Inspection verdicts are in the app-server log (OTel span
`tool_result.inspection`, attribute `inspection.outcome`).

## Verification

| Check | Expected |
|-------|----------|
| `setup.sh status` | `1/1 ready`, two `@sha256` images, mcpServers `['korrel8r', 'cluster-health']` |
| `setup.sh probe` | korrel8r 8 tools, cluster-health `get_incidents`, `<INSTRUCTIONS> stripped` |
| `olstest.py` incident query | `RESULT pass=3/3` |
| `mcp-servers --dry-run`, `olsconfig --dry-run` | `DRY_RUN_RESULT=CONVERGED` |

## Notes

### Header types (OLS 2.0.1 `ols/utils/mcp_utils.py`)
- `kubernetes`: OLS replaces the value with `Bearer <chatting user's token>`.
  The built-in openshift-mcp-server uses the same type. **This is the type to use.**
- `client`: the *client* must send the value in `mcp_headers` on each
  request. The console does not, so the server gets no token.
- `secret`: a static token from a Secret.

### cluster-health-analyzer `mcp` facts
- The supported image `cluster-health-analyzer-rhel9` has the `mcp`
  subcommand, so the upstream quay image is not needed. Flags:
  `--prom-url`, `--alertmanager-url`, `--tls-cert-file`,
  `--tls-private-key-file`. It listens on `:8085` and the path is `/mcp`.
- Auth reads header **`kubernetes-authorization: Bearer <token>`**, not
  `Authorization`. A missing header logs `Prefix Bearer not found`.
- `get_incidents` arguments: `time_range` in **hours** (1–360, default
  360) and `min_severity` (info|warning|critical, default warning).
- Silenced alerts are **returned**, with `"silenced":"true"`. Ask the model
  to discount them.

### Why the filter sidecar exists
`get_incidents` appends an `<INSTRUCTIONS>` block written for the LLM.
OLS 2.0 tool-result inspection asks the **active chat model** to classify
tool output and stops the query on `instruction_override`. Measured
before the filter:

| Model | Blocked |
|-------|---------|
| Qwen3.8-27B-FP8 | 3/3 in OLS, 5/5 in a classifier replay |
| glm-5-3 | 1/5 (replay only; see below) |
| claude-opus-5-5 | 0/3 |

After the filter: Qwen 3/3 and Opus 3/3 pass, inspection `benign` each time.
The filter also drops the analyzer's summary hints ("incident ≠ alert",
"one-line summary per incident ID"). Put those in the prompt when you need them.

### Tool approval (`toolsApprovalConfig.approvalType`)
- **Unset means `never`** (app-server default).
- `tool_annotations` prompts unless the tool declares `readOnlyHint: true`.
  Measured: 31 of 39 built-in tools are read-only, and the 8 write/destructive
  tools prompt. `get_incidents` is read-only. **None of korrel8r's 8 tools
  declares annotations, so all of them prompt.**
- `always` prompts for every call.

### Models
- OLS `openai` providers call the **Responses API** (`/v1/responses`). The
  corp broker supports it for Qwen but not for `glm-5-3` (404
  `unsupported_path`). The app-server option `use_responses_api: false`
  is not exposed by the OLSConfig CRD, so glm-5-3 cannot be used in OLS here.
- Qwen made factual slips in incident summaries: it took the
  kube-state-metrics scrape labels `container`/`job` for the failing
  workload. Opus did not.

### Measured OLS behaviour (2026-12-04)
| Test | Opus (default) | Qwen |
|------|----------------|------|
| Chart prompt → `show_timeseries` | 5/5, 12–15 s, `list_metrics` → `execute_*_query` → `show_timeseries`, no approvals | 1/1 smoke, 84 s |
| Incident investigation (natural prompt, simulated incident) | 3/3 by S11; root cause right every time; 10–14 tool calls, 38–41 s, 1–3 approvals | smoke: not blocked, root cause right, but its korrel8r call failed (`class not found: k8s: deployment`); 134 s |

- Opus prefers `create_goals_graph`; both korrel8r graph tools are valid.
  Both models sometimes get the korrel8r query syntax wrong. Opus retries
  correctly; Qwen falls back to the built-in tools. Approval prompts come
  only from the korrel8r tools (no annotations).
- **Not tested:** the console's "Add to dashboard" button (UI only, no API).
- Details: knowledge bundle `coo-ocp5-observability` (`ai/lightspeed-dashboards.md`, `coo/incident-detection.md`).

- **Reachability:** the OLS CA bundle (`/etc/certs/cert-bundle/ols.pem`) trusts the service CA and
  the app-server has no egress NetworkPolicy, so in-cluster MCP URLs need no CA changes.

## Tests

| Test | Spec | Command | Expected |
|:----:|:----:|---------|----------|
| T1 | S1, S2 | `setup.sh mcp-servers` then `setup.sh status` | `1/1 ready`, `mcp` + `filter` images `@sha256` |
| T2 | S2, S3 | `setup.sh probe` | korrel8r 8 tools, `get_incidents`, `<INSTRUCTIONS> stripped`, exit 0 |
| T3 | S4 | `setup.sh olsconfig --dry-run` (before apply) | spec diff with featureGates/mcpServers/approval only; `PENDING` |
| T4 | S6 | `APPROVAL=always setup.sh olsconfig` without CONFIRM (a pending change) | exit 1, OLSConfig generation unchanged. When already converged it exits 0 with `already configured` |
| T5 | S5 | `oc get cm olsconfig -n openshift-lightspeed -o jsonpath='{.data.olsconfig\.yaml}'` | `Authorization: kubernetes` (korrel8r), `kubernetes-authorization: kubernetes` (cluster-health) |
| T6 | S7 | `olstest.py --runs 3 --expect get_incidents` (default model) | `RESULT pass=3/3` |
| T7 | S7 | same with `--provider corp-models --model Qwen3.8-27B-FP8` | `RESULT pass=3/3` |
| T8 | S8 | `setup.sh mcp-servers --dry-run`; `setup.sh olsconfig --dry-run` | both `CONVERGED` |
| T9 | S9 | `setup.sh teardown --dry-run` | inverse spec diff, `- namespace`, `- ClusterRoleBinding` |
| T10 | S9 | `setup.sh teardown` without CONFIRM | exit 1 |
| T11 | S10 | `olstest.py --runs 5 --query "Chart the CPU usage of the pods in namespace goose over the last hour." --expect show_timeseries` | `RESULT pass≥4/5` (measured 5/5) |
| T12 | S11 | `CONFIRM=yes crc-coo-config/scripts/setup.sh incident-simulate`, then `olstest.py --runs 3 --query "Investigate the current incident in the goose namespace: find the incident, correlate the related objects and logs, chart the most relevant metric, and tell me the likely root cause." --expect "get_incidents,create_neighbors_graph\|create_goals_graph,show_timeseries" --require-success "create_neighbors_graph\|create_goals_graph" --answer-regex "db\.goose\.svc\|exit"`, then `incident-clear` | `RESULT pass=3/3` (Opus) |
| T13 | S7, S11 | T11/T12 with `--runs 1 --provider corp-models --model Qwen3.8-27B-FP8` | no `safety inspection` / HTTP errors (smoke; quality not graded) |

The S11 gate was revised after the first measurement. "Exactly
`create_neighbors_graph` within 5 tool calls" was too narrow: with 48 tools
both models investigate in 10–14 calls and reach the correct root cause.

## Error Handling

| Situation | Script behaviour | Agent action |
|-----------|------------------|--------------|
| Not logged in, or COO health-analyzer / korrel8r missing | exit 1 at the pre-check | Report it. Run crc-coo-config first |
| `olsconfig` before crc-ols (`OLSConfig 'cluster' not found`) | exit 1, nothing changed | Run crc-ols first |
| `olsconfig` / `teardown` with a pending change and no `CONFIRM=yes` | exit 1, OLSConfig generation unchanged | Show the dry-run diff. Get approval. Re-run with `CONFIRM=yes` |
| Re-run of any apply stage | Idempotent. Converged stages print `DRY_RUN_RESULT=CONVERGED` or `already configured` | None |
| `probe` sees `<INSTRUCTIONS>` in a result | exit 1 | The filter is not in the path. Run `status`, then re-run `mcp-servers` |
| Unknown stage or option | exit 2 (usage) | Fix the command |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `HTTP 401 on initialize`; pod log `Prefix Bearer not found` | Token sent in `Authorization` instead of `kubernetes-authorization` | `setup.sh` uses the right header. For manual `mcpprobe.py` calls set `MCP_AUTH_HEADER=kubernetes-authorization` |
| OLS answers `Lightspeed stopped the operation because a tool result failed the safety inspection.` | The chat model classified the analyzer's `<INSTRUCTIONS>` block as `instruction_override` (filter bypassed) | `status` → `filter` container and strip count; re-run `mcp-servers`. Never disable inspection (Rule 3) |
| korrel8r `show_in_console` → `404 no console is connected` | The tool needs a browser with the Troubleshooting Panel open | Expected in headless tests |
| korrel8r `400 class not found: k8s: deployment` | The model passed an invalid class name (Qwen) | Expected model slip; the model can call `list_domain_classes` |
| HTTP 422 `is not a valid model for provider` | The model is not listed under the OLSConfig provider | Use crc-ols; this skill never edits providers (Rule 2) |
| `An error occurred during LLM invocation`, log `unsupported_path … /v1/responses` | The `openai` provider uses the Responses API; the broker model only serves chat/completions | Choose another model. The CRD cannot switch the API |
| Console approval prompt expires | `approvalTimeout` 600 s | Approve within 10 minutes; `olstest.py` approves automatically |

## Supporting Files

- scripts/setup.sh → stages `mcp-servers`, `probe`, `olsconfig`, `status`, `teardown` (all with `--dry-run`)
- scripts/mcp-filter.py → TLS sidecar that strips `<INSTRUCTIONS>` from cluster-health MCP results (shipped as a ConfigMap)
- scripts/mcpprobe.py → stdlib streamable-HTTP MCP client (`list`, `call`) used by `probe`
- scripts/olsconfig.py → computes the OLSConfig merge patch and the restore patch
- scripts/olstest.py → OLS `/v1/streaming_query` test harness with auto-approval and tool-sequence grading

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
