---
type: Procedure
title: Lean-Driven Development (LDD)
description: The LDD cycle (formalize, validate spec, implement, prove, check, bridge), its three artifacts and reviewers, a prose-to-claim recipe, and a worked AgentFS Rule 7 example
tags: [lean4, ldd, spec-driven, procedure, mutation-testing, crash-course]
timestamp: 2026-12-11T16:55:00-05:00
---

# Lean-Driven Development (LDD)

## Three artifacts, three owners

| Artifact | Form | Author | Reviewer |
|---|---|---|---|
| **Spec** (claim) | spec predicate + conformance claim | frontier LLM drafts from prose | **humans / SDM** (where review effort goes) |
| **Implementation** | `def impl : In → Out` (or a Lean model of an external system) | anyone | normal code review |
| **Proof** | term linking implementation to claim | frontier LLM / tactics / automation | **nobody**: the kernel checks it; regenerable like a build artifact |

## The cycle

```
0. Prose requirement
1. RED       Formalize: types → signature → spec predicate → claim := sorry
1b. VALIDATE  Spec checks: examples, plausible, "would a dumb implementation pass?"
2. BUILD     Implement: def in Lean, or a Lean model of the external system
3. GREEN     Prove: tactics / automation / LLM generate the proof term
4. CHECK     Kernel + axiom check (lake check / lake comparator)
5. BRIDGE    Ship compiled Lean code, or check that the real system conforms to the model
   REFACTOR  Change the def → re-run 3–4; spec and claim stay frozen
```

## Recipe: prose to claim

| Step | From prose | Lean construct | Gherkin analogy |
|---|---|---|---|
| a | nouns (signal, outcome, action) | `inductive` / `structure` | domain model |
| b | the system / verb | signature `def gate : Outcome → Action` | step under test |
| c | rules (must, never, only if) | `def Spec : Outcome → Action → Prop` | Then clauses |
| d | scope (always, every run) | `theorem : ∀ o, Spec o (gate o)` | infinite Examples table |
| e | sanity checks | `example`s, `plausible`, mutation probe | scenario review |

Write the spec as a **separate predicate** stating *what*, never *how*. Make
the separation explicit with a predicate over implementations:

```lean
-- shape only; the full, compiled version is in the worked example below
def ConformsToRule7 (f : Outcome → Action) : Prop := ∀ o, Rule7Spec o (f o)
theorem gate_ok : ConformsToRule7 gate := by sorry
```
One frozen spec can then check several implementations (a model of a bash
script, a compiled Lean core, an agent-proposed alternative).

## Worked example: AgentFS Rule 7 (Dry-Run Gate)

*(Compiled with Lean 4.36.0. The blocks run in order: the second
`Rule7Spec` replaces the first, and `ConformsToRule7` is the definition
from the previous section. `gate_ok` depends only on `propext`.)*
Prose: CONVERGED → skip apply; PENDING → apply;
any other value, no signal line, or non-zero exit → STOP.

**Formalize, first attempt**
```lean
inductive Signal where | converged | pending | unknown
  deriving DecidableEq, Repr
inductive Action where | skipApply | apply | stop
  deriving DecidableEq, Repr
structure Outcome where
  exitCode : Nat
  signal   : Option Signal          -- none = no signal line
  deriving DecidableEq, Repr

def Rule7Spec (o : Outcome) (a : Action) : Prop :=
  (a = .apply     → o.exitCode = 0 ∧ o.signal = some .pending) ∧
  (a = .skipApply → o.exitCode = 0 ∧ o.signal = some .converged)
```

**Validate: mutation probe finds the spec too weak.** `def gate _ := .stop`
satisfies it: both clauses are one-way implications that `.stop` never
triggers. An agent that never applies anything would be "compliant".
The probe can itself be a theorem; this one compiles:

```lean
theorem always_stop_passes_weak : ∀ o, Rule7Spec o .stop := by
  intro o; simp [Rule7Spec]
```

A spec you can prove for a do-nothing implementation is too weak.

**Fix with two-way rules**
```lean
def Rule7Spec (o : Outcome) (a : Action) : Prop :=
  (a = .apply     ↔ o.exitCode = 0 ∧ o.signal = some .pending) ∧
  (a = .skipApply ↔ o.exitCode = 0 ∧ o.signal = some .converged)
-- after `gate` is defined (next block):
-- example : gate ⟨0, some .pending⟩ = .apply := by decide
```

**Implement**
```lean
def gate (o : Outcome) : Action :=
  if o.exitCode ≠ 0 then .stop else
  match o.signal with
  | some .converged => .skipApply
  | some .pending   => .apply
  | _               => .stop

example : gate ⟨0, some .pending⟩ = .apply := by decide   -- scenario row
```

**Prove** (exhaustive case analysis)
```lean
theorem gate_ok : ConformsToRule7 gate := by
  unfold ConformsToRule7
  intro o
  obtain ⟨rc, sig⟩ := o
  by_cases h : rc = 0
  · cases sig with
    | none   => simp [Rule7Spec, gate, h]
    | some s => cases s <;> simp [Rule7Spec, gate, h]
  · simp [Rule7Spec, gate, h]
```

**Check:** `lake check`. **Bridge:** compile `gate` into the binary the hook or
skill calls.

### Lessons

- Most value appeared at the **spec-validation** step, before any proof.
- For tiny decision tables the spec is nearly as long as the implementation;
  LDD pays off when the implementation is complex and the spec stays short.
- The weakening risk applies to the conformance claim too: an added hypothesis
  such as `o.exitCode = 0 → …` silently drops failure cases. Freeze both spec
  and claim before proof search.

## Equivalence claims (the exception)

`∀ x, newImpl x = oldImpl x` uses an old implementation as the spec. Useful for
refactoring and translation checks; proves sameness, not correctness. Use
alongside a real spec.

## Related

- [Bash to Lean Translation](./bash-to-lean-translation.md)
- [Verification Gaps](./verification-gaps.md)
- [Proof Terms and the Kernel](./proof-terms-and-kernel.md)
- [TDD and Gherkin Analogies](./tdd-gherkin-analogies.md)
