---
type: Reference
title: Boundary Events on Tasks
description: What an event attached to a task boundary means — catching only, active while the activity runs, interrupting (solid) vs non-interrupting (dashed), which triggers support which mode, and how it differs from an event sub-process.
tags: [bpmn, boundary-event, interrupting, non-interrupting, exception-flow, event-subprocess, compensation]
timestamp: 2026-12-07T12:05:00-05:00
---

# Boundary Events on Tasks

## Meaning

A boundary event is a **catching** intermediate event attached to an
activity's border. It **listens only while the activity is active**.
When triggered, it emits a token on its own outgoing **exception flow**.

The exception flow leaves the *event*, not the task, so the task keeps
its single normal outgoing flow. See
[Task 1-in / 1-out](./task-one-in-one-out.md).

## Interrupting vs non-interrupting

| Mode | Border | `cancelActivity` | Effect |
|------|--------|------------------|--------|
| Interrupting | **Solid** double circle | `true` | Activity is terminated; token continues on the exception flow only |
| Non-interrupting | **Dashed** double circle | `false` | Activity keeps running; a **parallel** token starts on the exception flow |

A non-interrupting path is a second live token. The spec warns that
"care MUST be taken when this flow is merged into the main flow" —
typically end it with its own End Event (§10.5.6).

## Trigger support (Table 10.90)

| Trigger | Interrupting | Non-interrupting | Notes |
|---------|:---:|:---:|-------|
| Message | ✅ | ✅ | |
| Timer | ✅ | ✅ | SLA / reminder |
| Escalation | ✅ | ✅ | Spec: "by default is assumed to not abort the Activity" |
| Conditional | ✅ | ✅ | Fires when a data condition becomes true |
| Signal | ✅ | ✅ | Broadcast, wider scope than Error |
| Multiple | ✅ | ✅ | Any one of several triggers |
| Parallel Multiple | ✅ | ✅ | All triggers required |
| Error | ✅ only | ❌ | Boundary-only; never in normal flow |
| Cancel | ✅ only | ❌ | Only on a **Transaction** sub-process |
| Compensation | n/a | n/a | Triggered only *after* the activity completes; linked by an **association** (not a sequence flow) to a compensation activity; border always solid |

Spec inconsistency: §10.5.6 says non-interrupting handling exists
"only for Message, Signal, Timer and Conditional Events". Table 10.90
also gives Escalation, Multiple and Parallel Multiple a non-interrupting
form. Table 10.90 is the per-trigger reference.

## Common uses

```
          ┌──────────────┐
          │  Wait for    │──▶ normal path
          │  approval    │
          └──◷────◷╌╌────┘
             │    ╎
  interrupting    non-interrupting
  timer 48h       timer 24h
             │    ╎
     [Escalate]  [Send reminder] ──▶ ◯ end
```

## Boundary event vs event sub-process

| | Boundary event | Event sub-process |
|---|---|---|
| Scope | One activity | Whole enclosing process / sub-process |
| Drawn as | Event on the activity border | Dotted-border sub-process inside the scope, with a start event |
| Sequence flows | Exception flow out of the event | None in or out |
| Typical use | Timeout / error of one step | Cancellation or global handler for every step |

A whole-scope cancellation (e.g. a cancellation token) is cleaner as an
interrupting event sub-process than as a boundary event on every task.

## Task type markers (not events)

Icons in the task's top-left corner are task types, not boundary events:
send (filled envelope), receive (unfilled envelope), user, service,
script, manual, business rule.

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — §10.5.4 Table 10.90 (Intermediate Event types attached to an Activity boundary), Table 10.91 (Boundary Event attributes), §10.5.6 (Handling Events; interrupting and non-interrupting semantics; Figure 10.100 event sub-processes)
