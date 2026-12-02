---
type: Troubleshooting
title: Agentic Demo Script Troubleshooting
description: Failure modes found while scripting an OLS agentic remediation demo (dry runs, teardown ordering, leftover checks) and their fixes.
tags: [openshift-lightspeed, agenticrun, demo, dry-run, troubleshooting]
timestamp: 2026-12-01T18:50:00-05:00
---

# Agentic Demo Script Troubleshooting

These pitfalls apply to shell-scripted demos that set up agents, trigger an
alert-driven [AgenticRun](../agentic-runs/agenticrun-lifecycle.md), approve
it, and tear down.

| Symptom | Cause | Fix |
|---------|-------|-----|
| `oc diff` dry run fails with `namespaces "web-app" not found` (rc=2) | Server-side diff needs the target namespace to exist | When the namespace is absent, fall back to client-side validation (`oc apply --dry-run=client`) and report "would create". |
| `--dry-run` silently applies for real | Older script versions ignored the flag | Before invoking, a wrapper should grep the fetched script for its dry-run signal (e.g. `DRY_RUN_RESULT`). If the signal is missing, refuse and report `UNKNOWN`. Likewise, require a `CONFIRM=yes` gate in destructive scripts. |
| A run reappears seconds after teardown | Adapter active and alert still firing | Stop the adapter, then the workload and rule, and only then delete runs (see [alerts adapter behaviour](./alerts-adapter-behavior.md)). |
| Prereq check reports "1 AgenticRun(s) present" on a clean cluster | A CVO update advisory (`ota-*`) is counted as a leftover | Filter with `-l 'agentic.openshift.io/source!=cluster-version-operator'` (see [CVO advisories](../agentic-runs/cvo-ota-advisories.md)). |
| Trigger "times out" but a run appears later | Alert pipeline latency of 2–7 min | Use a ≥600 s wait. |
| Approved the wrong option | Console plan numbers are 1-based, API options 0-based | Subtract 1 from the console plan number and confirm the option title before approving. |
| Dry-run of approve for a nonexistent run exits with no result signal | `set -e` aborts on the NotFound error before the signal is printed | Check that the run exists before calling the approve script. |

## Dry-run result contract

Scripts that change state should support `--dry-run` and print exactly one
line:

```text
DRY_RUN_RESULT=PENDING     # changes would be applied
DRY_RUN_RESULT=CONVERGED   # nothing to do
DRY_RUN_RESULT=UNKNOWN     # could not determine — do not apply
```

Exit code 0 from a dry run means only that the dry run itself worked.
The decision comes from the signal line.

## Related

- [Token usage](./token-usage.md)
- [Approval and deny](../agentic-runs/approval-and-deny.md)
