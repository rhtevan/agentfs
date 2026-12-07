---
type: Pattern
title: Event-as-State BPMN Modelling
description: Model a re-entrant or reconciling state machine in BPMN by using intermediate events as durable states and tasks as command handlers, with explicit priority dispatch, reload loops, and yield/resume as message end/start events.
tags: [bpmn, state-machine, event-sourcing, command-handler, re-entrant, reconciliation, oi-kit, agenticrun, pattern]
timestamp: 2026-12-07T12:05:00-05:00
---

# Event-as-State BPMN Modelling

UML state diagrams show states and transitions, but they hide **who
performs** a transition and **what gets persisted**. This pattern uses
BPMN so that both are visible:

- **Intermediate events = durable states.** Each one names the last
  persisted fact (e.g. `ToolCallRequested`, `ErrorAppended`). BPMN
  defines the None Intermediate Event as a way "to indicate some change
  of state in the Process" (Table 10.89).
- **Tasks = command handlers.** A task reads the current state, decides
  whether it applies, and appends the next fact.

It fits systems that rebuild their position from a persisted log on
every pass: re-entrant agent loops, Kubernetes controllers, and
event-sourced aggregates.

## Mapping

| Runtime concept | BPMN element | Notation |
|-----------------|--------------|----------|
| Persisted fact / state | Intermediate **throw None** event | Double circle, past-tense name |
| Handler / operation | Task, strictly 1 in / 1 out | Numbered by priority (①②③…) |
| Handler "not applicable" | Outgoing ✕ branch | **Dashed** flow labelled `n/a` |
| Handler "applied" → re-dispatch | Flow back to the dispatch merge | **Green** flow labelled `reload` |
| Handler outcome choice | Explicit ✕ gateway after the task | Outcome labels (`Allow` / `Deny` / `Ask`) |
| Yield to host (wait for human) | **Message end** event | One process instance = one `run()` |
| Resume after yield | **Message start** event | Re-enters at the dispatch merge |
| External state change (reconciler) | **Conditional catch** event | `status.x = true` |
| Wait for one of several external changes | **Event-based gateway** + conditional catch events | Deferred choice |
| Cancellation of any step | Interrupting **event sub-process** (signal start) | Not boundary events on every task |
| Non-state notifications (live stream) | Text annotation | Kept out of the state chain |

## Rules

1. **Priority, not pub/sub.** On each pass the handlers are tried in a
   fixed order and the first applicable one wins. Draw the order with
   circled numbers and `n/a` pass-through flows. Otherwise readers
   assume every handler subscribes to every event.
2. **Single token.** Exactly one handler runs per pass, so every merge
   can be an **XOR merge**. This avoids OR-join loop problems; see
   [Gateway Pairing Pitfalls](./gateway-pairing-pitfalls.md).
3. **Tasks stay 1:1.** All branching uses explicit ✕ gateways
   ([Task 1-in / 1-out](./task-one-in-one-out.md)). A task with two
   plain outgoing flows would mean a parallel split, which is wrong for
   a state machine.
4. **Every state event has exactly one incoming flow.** Put a ✕ join in
   front of a state that several handlers can produce.
5. **Name collisions.** If the runtime has its own "events" (e.g. a
   streaming `AgentEvent`), state in a note that those are not BPMN
   events.

## Manifestations

### oi-kit `StateMachine` (goose re-entrant agent loop)

![oi-kit StateMachine as event-as-state BPMN](./assets/oikit.bpmn.png)

- Each pass: load the session, try the steps in order (compaction →
  exit-on-error → tool approval → tool execution → unhandled tool calls
  → stop hook → max turns → inference), and apply the first operation
  that returns `applied`. Then persist its effects and **restart from
  the top**.
- States: `UserMessageAppended`, `ToolCallRequested`, `ToolCallAllowed`,
  `ToolResponseAppended`, `AssistantAnswerAppended`, `ErrorAppended`,
  `HistoryReplaced`, `ConfirmationRequested`.
- `yielded_with(ConfirmationRequested)` → message end. A later host
  call carrying the human approval decision → message start
  `ConfirmationResponseRecorded`.
- Cancellation token → interrupting event sub-process that answers
  interrupted tool calls, then ends.

### OpenShift Lightspeed `AgenticRun` (Kubernetes reconciler)

![AgenticRun lifecycle with event-based gateway and conditional catch events](./assets/agenticrun.bpmn.png)

- A hybrid use of the pattern. Work phases are tasks (`Resolve workflow
  + agent`, `Analyze`, `Execute option N`, `Verify`, `Escalate`) with
  boundary timer and error events. The human-decision point is modeled
  event-as-state.
- `Proposed` is an intermediate throw event (a persisted state:
  options + checks). It is followed by an **event-based gateway** that
  waits for the first of the conditional catch events
  `Execution approved`, `Execution denied` and `revisionFeedback set`.
  That is the operator reconciling on object state, drawn as a deferred
  choice.
- Start events are conditional too (`Alert firing`, `Run is Proposed`,
  `AgenticOLSConfig suspended = true`). Terminal states are end events
  (`Completed`, `Denied`, `Failed`, `Escalated`, `EmergencyStopped`).
  See
  [AgenticRun Lifecycle](../ols-agentic-runs/agentic-runs/agenticrun-lifecycle.md).

## Derived From

| Source | Entry |
|--------|-------|
| Diagram | `context-eng/docs/oikit.bpmn.drawio` — oi-kit StateMachine state-transition view (generator `oikit.bpmn.gen.py`) |
| Diagram | `context-eng/docs/agenticrun.bpmn.drawio` — AgenticRun lifecycle with conditional catch events |
| Source | oi-kit-agent README step placement rules (aaif-goose/goose `crates/oi-kit-agent`) |
| Blog | "Agentic State Machines", Douwe Osinga, goose blog, 2026-09-16 |

## Implications

- Use this pattern when the system's truth is a **persisted log or
  status**, and handlers are idempotent functions of it.
- Use a plain orchestration BPMN (tasks as work steps, events as
  triggers) when one long-lived instance holds the state in memory.
- When a diagram is generated from code, add a lint gate: tasks 1:1,
  states with one incoming flow, no conditions on task outflows.

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — Table 10.89 (None Intermediate Event as change of state), §10.5.6 (event sub-processes), §10.6.6 (Event-Based Gateway)
[2] [Agentic State Machines — goose blog](https://goose-docs.ai/blog/2026/09/16/agentic-state-machines) — re-entrant state machine rationale
[3] [aaif-goose/goose — crates/oi-kit-agent](https://github.com/aaif-goose/goose) — `StateMachine`, `Operation` results (`not_applicable` / `applied` / `yielded` / `yielded_with`)
