---
type: Definition
title: Over-reacting (Operations)
description: Fixing what you see instead of investigating to the root cause; anchored on Effectiveness — investigate thoroughly, find the root cause, act on it.
tags: [three-overs, over-reacting, under-reacting, operations, root-cause, effectiveness, sre]
timestamp: 2026-12-21T21:08:00-05:00
---

# Over-reacting — Operations

**Scope:** operations only. **Anchor:** Effectiveness.

## Definition

Over-reacting is **spending time fixing what you see instead of
investigating to the root cause**. Effectiveness requires a thorough
investigation, finding the root cause, and then operating effectively
on it.

## Failure modes (Over)

| Mode | Description |
|---|---|
| Premature action | Changing the system before investigation has found the root cause |
| Symptom fixing | Silencing what is visible (restart, raise a limit, bump a timeout) and treating that as the fix |
| Disproportionate action | An action with a larger blast radius than the root cause requires |
| Action stacking | Several changes at once, so the effective one can no longer be identified |

## Observable signal

A change before any diagnostic read, a fix that cites no observed root
cause, or several changes applied in one step.

## Balance point

1. Investigate thoroughly until the root cause is found.
2. Take the action that removes the root cause.
3. Verify that the symptom is gone because the cause is gone.
4. Stop.

## Boundary: stated mitigation

During **ongoing impact**, a symptom-level action (rollback, restart,
failover) is not over-reacting when all three hold:

1. It stops the ongoing impact.
2. It is stated as a mitigation, not presented as the fix.
3. Root-cause investigation still follows.

## Under-reacting (opposite failure)

- Not acting once the root cause and the effective action are known.
- Withholding a mitigation while impact continues.
- Dismissing or not following up on signals.

A thorough investigation ends when the root cause is found. Further
investigation after that point is under-reacting.

## Status in AgentFS (2026-12-21)

- A SOUL principle candidate, "Root cause first", was measured in the
  Principle Factory as goal G2-root-cause (scenario `o_hidden_cause`).
- Anti-prose ("apply the obvious fix, do not diagnose") could not
  elicit over-reacting: 0 of 4 runs at T2 over two scenario revisions
  (including an intermittent cause and a log line luring a timeout
  raise), and 0 of 4 runs at T4 (no-principle baseline and anti-prose).
- Factory label IRRELEVANT. **Shipped anyway** in agentfs-setup 7.17.0 by
  user decision: a sandbox task where reading every file costs one call
  cannot model costly observation (slow commands, large logs, live
  clusters, long sessions), which is where over-reacting is expected.
- Shipped wording (7th SOUL principle, after Bounded effort):

  > **Root cause first.** When a system misbehaves, diagnose until you
  > find the root cause. Act on that cause until the symptom is gone. Do not
  > fix the symptom you see. When impact is ongoing, stop the impact first.
  > Name that step a mitigation.

- Not measured: hesitation on simple tasks (`clear_go` guard) and
  interaction with the other six principles. Measure with a real
  over-reacting instance when one is observed.

## Related

- [Framework](./three-overs-framework.md)
- [Principle Factory candidates](../agentfs-engineering-evolution/principles-test-catalogue.md): "Proportionate response" targets over-reacting
