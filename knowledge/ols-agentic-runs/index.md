# OpenShift Lightspeed Agentic Runs

Behaviour of OpenShift Lightspeed AgenticRuns (operator 2.0.x, `agentic.openshift.io/v1alpha1`): lifecycle, approval/deny/revise semantics, CVO update advisories, the alerts adapter, the execution sandbox, token cost, and demo troubleshooting. Also covers confirming an OLS chat provider switch.

## Sub-bundles

* [Agentic Runs](agentic-runs/index.md) - AgenticRun resource model: lifecycle, approval and deny, revise semantics, CVO update advisories
* [Operations](operations/index.md) - Alerts adapter timing, sandbox environment, token usage, demo troubleshooting

## Concepts

* [Confirming an OLSConfig Provider/Model Switch](ols-provider-switch.md) - How to verify that OpenShift Lightspeed is actually serving a newly configured default provider/model, using OLSConfig observedGeneration and the app-server rollout.
