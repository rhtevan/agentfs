---
type: Reference
title: Event-Based Gateway (Deferred Choice)
description: Icon variants, configuration rules and race semantics of the BPMN Event-Based Gateway, including the instantiating exclusive and parallel variants.
tags: [bpmn, gateway, event-based, deferred-choice, race, instantiate, wcp16]
timestamp: 2026-12-22T12:35:00-05:00
---

# Event-Based Gateway (Deferred Choice)

## Purpose

It routes on **which event happens first**, "rather than the evaluation
of Expressions using Process data (as with an Exclusive or Inclusive
Gateway)". Typically another participant makes the decision, using
data the process can't see (§10.6.6). Workflow pattern: Deferred Choice
(WCP-16).

## Icon variants

| Variant | Marker inside the diamond | Looks like | Incoming flows |
|---------|---------------------------|------------|----------------|
| Exclusive (normal) | **Double** thin circle + outlined **pentagon** | Catch Multiple Intermediate Event | ≥ 1 |
| Instantiating, exclusive | **Single** circle + outlined pentagon | Multiple Start Event | **None** |
| Instantiating, parallel | **Single** circle + outlined **plus** | Parallel Multiple Start Event | **None** |

Spec wording: "The marker for the Event Gateway MUST look like a catch
Multiple Intermediate Event" (Figure 10.115). The diamond is drawn with
a single thin line.

```
        ◇              ◇              ◇
       ◎⬠             ○⬠             ○✚
   normal (mid-     instantiating   instantiating
   process)         exclusive       parallel
```

## Configuration rules

- **Two or more** outgoing sequence flows, **no** `conditionExpression`.
- Each target is an **intermediate catch event** or a **Receive Task**:
  - valid triggers: Message, Signal, Timer, Conditional, Multiple
    (of those);
  - invalid: Error, Cancel, Compensation, Link;
  - don't mix Message events and Receive Tasks in one configuration;
  - Receive Tasks used here must not have boundary events.
- Targets must have **no other incoming** sequence flows.
- It can also merge. The spec gives it "pass-through semantics for a
  set of incoming branches (merging behavior)" (§13.4.4, Figure 13.6).
  It always has ≥ 2 outgoing flows, so with several incoming flows it
  is a Mixed gateway. A separate ✕ merge in front of it is clearer
  *(judgement)*.

## Execution semantics

| Variant | Behavior |
|---------|----------|
| Exclusive | Race: the **first** triggered event wins and gets the token; all other paths become invalid. Never throws an exception (Table 13.4) |
| Instantiating exclusive | First event **creates** the process instance, then behaves as above |
| Instantiating parallel | First event creates the instance; the **other events stay active** and are expected before normal completion; messages must share **correlation** information; message triggers only |

A non-instantiating event gateway **must be Exclusive**. For parallel
waiting mid-process, use a Parallel gateway followed by catch events.

## Typical use: approval wait with timeout

```
 [Propose] ──▶ ◇◎⬠ ──▶ (✉ approved)   ──▶ [Execute]
                  ├──▶ (✉ denied)     ──▶ end
                  └──▶ (◷ 72h)        ──▶ [Expire]
```

Kubernetes-style status reconciliation can be modeled with
**conditional** catch events as targets ("status.approved = true"). The
AgenticRun model in
[AgenticRun Lifecycle](../ols-agentic-runs/agentic-runs/agenticrun-lifecycle.md)
uses this.

Related: [Gateway Direction](./gateway-direction.md),
[Notation Cheat Sheet](./notation-cheatsheet.md).

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — §10.6.6 Event-Based Gateway (Figures 10.115–10.119, Table 10.127), §13.4.4 and Table 13.4 (execution semantics, pass-through merging)
