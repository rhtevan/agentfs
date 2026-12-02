---
type: Reference
title: AgenticRun Approval and Deny
description: Format of AgenticRunApproval stages, what console Approve/Deny actually write, and the RBAC roles that govern who can approve or revise.
tags: [openshift-lightspeed, agenticrun, approval, rbac, console]
timestamp: 2026-12-01T18:50:00-05:00
---

# AgenticRun Approval and Deny

Human decisions on an [AgenticRun](./agenticrun-lifecycle.md) are recorded
in a sibling `AgenticRunApproval` resource that has the same name as the run.

## Stage format

`spec.stages[]` is a discriminated union keyed by `type`
(`Analysis | Execution | Verification | Escalation`). A stage's presence
means it is approved. Its absence means the stage is waiting, or the
`ApprovalPolicy` decides.

```yaml
# approve remediation option 0 (0-based index into AnalysisResult status.options[])
- type: Execution
  decision: Approved
  execution: {option: 0}        # optional: agent: <override execution agent>

# deny — terminates the whole run, irreversible
- type: Execution
  decision: Denied
  execution: {}
```

CLI equivalent (append one stage):

```bash
oc -n openshift-lightspeed patch agenticrunapproval "$RUN" --type=json \
  -p '[{"op":"add","path":"/spec/stages/-","value":{"type":"Execution","decision":"Approved","execution":{"option":0}}}]'
```

- `decision: Denied` on any stage ends the entire run, even if earlier stages
  were approved. A Denied decision can never be changed.
- The run then shows `Denied=True`, reason `UserDenied`, message
  "Execution denied by user", and `terminalTime` is set.

## What the console writes

| Console action | Resulting stage | Identity |
|----------------|-----------------|----------|
| Execute remediation (plan N) | `{type: Execution, decision: Approved, execution: {option: N-1}}` | `spec.approver {username, uid, approvedAt}` |
| Deny | `{type: Execution, decision: Denied, execution: {}}`, the same as the CLI | `spec.approver`. `approvedAt` is reused as the deny timestamp. |

`spec.approver` is set by a mutating admission webhook, and client-supplied
values are overwritten. It records only the **last** modifier, not a history.

## RBAC

| ClusterRole | Grants | Can revise? |
|-------------|--------|-------------|
| `agentic-run-approver` | get/list/watch/patch on `agenticrunapprovals`; get/list/watch on `agenticruns` | **No.** Revise needs a patch on the AgenticRun itself. |
| `agenticruns...-edit` (aggregated edit role) | create/update/patch/delete on `agenticruns` | Yes |

Result: a user scoped to approvals can approve or deny but cannot request
changes (see [revise semantics](./revise-semantics.md)).

## Related

- [AgenticRun lifecycle](./agenticrun-lifecycle.md)
- [Revise semantics](./revise-semantics.md)
