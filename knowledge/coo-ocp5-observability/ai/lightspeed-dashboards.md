---
type: Procedure
title: Lightspeed Dashboard Creation via show_timeseries and Perses
description: Prerequisites and pitfalls for OpenShift Lightspeed rendering inline Perses charts (show_timeseries) and saving them to a Perses dashboard through the COO monitoring plugin.
tags: [openshift-lightspeed, perses, show_timeseries, coo, dashboards, x509]
timestamp: 2026-12-07T22:20:00-05:00
---

# Lightspeed Dashboard Creation via show_timeseries and Perses

Source: `lightspeed-console .ai/spec/what/coo-integration.md`,
kubernetes-mcp-server PR #1514.

## Flow

In Troubleshooting mode, OLS calls `show_timeseries` (served by
openshift-mcp-server). The chart renders inline through the
monitoring-console-plugin `ols.tool-ui` extension. **Add to dashboard**
saves the panel into a Perses dashboard at `/monitoring/v2/dashboards`.

## Prerequisites

1. COO installed through OLM (OperatorGroup + Subscription).
2. UIPlugin `monitoring` with `perses.enabled: true`.
   `show_timeseries` is registered only when a `perses.dev/v1alpha2` Perses
   instance exists.
3. A default `PersesGlobalDatasource`:

   ```yaml
   apiVersion: perses.dev/v1alpha2
   kind: PersesGlobalDatasource
   metadata:
     name: thanos-querier-datasource
   spec:
     config:
       default: true
       plugin:
         kind: PrometheusDatasource
         spec:
           proxy:
             kind: HTTPProxy
             spec:
               url: https://thanos-querier.openshift-monitoring.svc.cluster.local:9091
               secret: thanos-querier-datasource-secret
     client:
       tls:
         enable: true
         caCert:
           type: file
           certPath: /ca/service-ca.crt
   ```

   **Verified on COO v1.5.5:** the schema applies as shown and the
   datasource becomes `Available` within seconds. `proxy.spec.secret` is a
   Perses-internal secret that perses-operator generates from `client.tls`,
   not a Kubernetes Secret. The COO-shipped
   `accelerators-thanos-querier-datasource` is a *project* datasource and
   does not satisfy this prerequisite. The skill stage is
   `crc-coo-config datasource`.
   To test it, port-forward `svc/perses 8080` (HTTPS) and send a bearer token to
   `/proxy/globaldatasources/thanos-querier-datasource/api/v1/query?query=vector(1)`.
4. `ols.introspectionEnabled: true` (the default when absent).
5. `ols.byokRAGOnly: true` is what the lightspeed-console spec uses (test
   clusters only). **Measured: not needed for `show_timeseries`.** The tool
   was called with OKP still on, so leave it unset (it disables OKP for all users).
6. A capable LLM. The spec notes that small models may answer in text
   instead of calling the tool, and that "gpt-5.4-mini was inconsistent".

## Pitfalls

| Symptom | Cause | Fix |
|---------|-------|-----|
| Every query fails with `x509: certificate signed by unknown authority` | The perses pod mounted the service CA before it was populated; this lasts for the pod's lifetime | Wait for the CA material, then `oc rollout restart statefulset/perses` |
| `No datasource found for kind 'PrometheusDatasource' and name 'undefined'` | No default global datasource | Create the datasource from step 3 |
| No Perses dashboards entry in the nav | The i18n key is missing in GA | Go to `/monitoring/v2/dashboards` directly |
| No **Add to dashboard** button under the chart | No dashboard exists that the user can pick (measured 2026-12-08, see below) | Create a dashboard in Observe → Dashboards (Perses), or one via the Perses API; reload the chat |
| A saved dashboard is missing from `oc get persesdashboards -A` | Console and Add-to-dashboard saves go to the Perses database, not to CRs | List them through the Perses API (below) |

## Test prompt

"visualize CPU consumption in the openshift-monitoring namespace in last
2 hours" → expect a `show_timeseries` call and an inline chart. Then click
**Add to dashboard** and confirm through the Perses API (`GET /api/v1/dashboards`)
that the dashboard has the panel. No `PersesDashboard` CR is created.

## Measured (CRC, OLS 2.0.1, 2026-12-04)

Prompt "Chart the CPU usage of the pods in namespace goose over the last
hour" via the OLS API (crc-coo-ai `olstest.py`):

| Model | `show_timeseries` called | Tools | Time |
|-------|--------------------------|-------|------|
| claude-opus-5-5 | 5/5 | `list_metrics` → `execute_range_query`/`execute_instant_query` → `show_timeseries` | 12–15 s |
| Qwen3.8-27B-FP8 | 1/1 (smoke) | `list_metrics`, `get_label_values`, `show_timeseries`, `execute_instant_query` | 84 s |

All of these tools declare `readOnlyHint`, so `tool_annotations` approval
does not prompt.

## Measured: memory chart of an OOM loop (crc-ols-demo, 2026-12-07)

Prompt "Chart the memory working set of the cache pod in namespace ols-demo
over the last 30 minutes" (Opus, OLS API): 1/1, 22 s, tools `list_metrics`,
`pods_list_in_namespace`, `show_timeseries`, `execute_range_query`,
`pods_get`. A container that climbs to its 128Mi limit in ~30 s and is
OOMKilled renders as a **sparse, jagged** line, not a clean sawtooth: the
30–60 s samples miss most peaks, and there are no series while the container
is in back-off. Lightspeed said so in its answer. For a demo, present the
chart as "memory climbs to the limit, then resets", not as exact peaks.
Add to dashboard is a browser-only step; see the next section.

## Measured: Add to dashboard (CRC, monitoring-console-plugin 1.0.0, 2026-12-08)

The chart comes from the `ols.tool-ui` extension `mcp-obs/show-timeseries`
(component `ols-tool-ui.ShowTimeseries`). The call came from MCP server
`openshift`, the built-in introspection server.

1. **The button needs an existing dashboard.** With only the COO dashboards in
   project `openshift-cluster-observability-operator`, the button did not show.
   After the user created a dashboard in the console, it appeared. The console
   created Perses project `ols-demo` in the same second as that dashboard.
   **Confirmed the same night:** an empty dashboard created through the Perses
   API (crc-ols-demo v1.1.0 `prep`: project `ols-demo`, dashboard
   `ols-demo-starter`, `panels: {}`, `layouts: []`) is enough. The button
   appeared, and the save landed in that dashboard (version 0 → 1, 1 panel).
2. **Saves are not CRs.** The saved dashboard `ols-demo/demo` (1 panel) existed
   only in the Perses API. `oc get persesdashboards -A` did not list it. CR
   dashboards are synced into the API, so the API is the full list.
3. **Perses projects outlive namespaces.** perses-operator creates a project per
   namespace with CR dashboards. Deleting the namespace removes the CR dashboard
   but leaves the project. API-created projects and dashboards also survive
   namespace deletion. Demo teardowns must delete them through the API.

Perses API (HTTPS, self-signed, bearer token):

```bash
oc -n openshift-cluster-observability-operator port-forward svc/perses 19466:8080 &
T=$(oc whoami -t); P=https://localhost:19466/api/v1
curl -sk -H "Authorization: Bearer $T" $P/projects | jq -r '.[].metadata.name'
curl -sk -H "Authorization: Bearer $T" $P/dashboards \
  | jq -r '.[] | "\(.metadata.project)/\(.metadata.name) panels=\(.spec.panels|length) updated=\(.metadata.updatedAt)"'
curl -sk -X DELETE -H "Authorization: Bearer $T" $P/projects/<project>   # HTTP 204; deletes its dashboards too
```

Each item has `metadata.{project,name,createdAt,updatedAt,version}` and
`spec.{display,duration,layouts,panels,variables}`. When scripting, start the
forward with plain `oc ... &`. A backgrounded shell function makes `$!` the
subshell, and killing that leaves `oc` running.
