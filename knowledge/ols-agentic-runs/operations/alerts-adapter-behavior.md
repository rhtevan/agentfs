---
type: Reference
title: Alerts Adapter Behaviour
description: Timing, naming and de-duplication of AgenticRuns created from Alertmanager alerts, and the teardown race this causes.
tags: [openshift-lightspeed, agenticrun, alertmanager, adapter, timing]
timestamp: 2026-12-01T18:50:00-05:00
---

# Alerts Adapter Behaviour

The Lightspeed alerts adapter turns a firing Alertmanager alert into an
[AgenticRun](../agentic-runs/agenticrun-lifecycle.md).

## Naming and labels

| Property | Value |
|----------|-------|
| Name | `<alertname-lowercased>-<namespace>-<hash>`, e.g. `webserverimagepullfailure-web-app-c3a5a70d` |
| Label | `agentic.openshift.io/source=alertmanager` |
| Hash | Derived from the alert fingerprint (alert labels, including the pod) |

## Timing

- Time from fault injection to run creation: **121–393 s** observed. That is
  the alert `for:` window (1 min), plus Alertmanager grouping, plus the
  adapter's poll.
- Allow at least 600 s before declaring that a trigger failed. A complete
  reset → new run cycle can take up to ~7 min.

## De-duplication

- A `postRunDelay` (1 h) suppresses a new run for the same fingerprint.
- Recreating the faulty workload produces a new pod, hence a new fingerprint,
  hence a new run name. That re-arms the demo immediately, without waiting
  out the delay.

## Teardown race

While the adapter is active **and** the alert is still firing, a deleted run
is recreated within seconds. Tear down in this order:

1. Alerts adapter (stop the source)
2. Faulty workload and its PrometheusRule (stop the alert)
3. AgenticRuns
4. ApprovalPolicy
5. RBAC
6. Agents, LLMProviders, secrets

After teardown, watch for ~2 min to confirm no run reappears. The same order
(workload/rule first, then runs) applies to a reset.

## Related

- [Demo troubleshooting](./demo-troubleshooting.md)
- [Revise semantics](../agentic-runs/revise-semantics.md), which covers reset as an alternative to revise
