# Agentic Runs

* [AgenticRun Lifecycle](agenticrun-lifecycle.md) - How an OpenShift Lightspeed AgenticRun moves through analysis, approval, execution and verification, and which resources and conditions record each step.
* [AgenticRun Approval and Deny](approval-and-deny.md) - Format of AgenticRunApproval stages, what console Approve/Deny actually write, and the RBAC roles that govern who can approve or revise.
* [AgenticRun Revise (revisionFeedback) Semantics](revise-semantics.md) - What patching spec.revisionFeedback does, why it regenerates the whole analysis, its cost and visibility gaps, and how to phrase safe revise text.
* [CVO Update-Advisory AgenticRuns (ota-*)](cvo-ota-advisories.md) - AgenticRuns created by the cluster-version-operator for available updates are analysis-only advisories that cannot upgrade the cluster; how to recognise and handle them.
