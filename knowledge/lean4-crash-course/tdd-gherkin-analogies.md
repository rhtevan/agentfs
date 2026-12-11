---
type: Reference
title: Lean through TDD, SDD, Cucumber and Gherkin
description: Mapping of Lean concepts onto TDD, spec-driven development, Cucumber and Gherkin, with a side-by-side example, an assurance ladder, and shared spec smells
tags: [lean4, analogy, tdd, gherkin, cucumber, sdd, crash-course]
timestamp: 2026-12-11T16:55:00-05:00
---

# Lean through TDD, SDD, Cucumber and Gherkin

## Mapping table

| Familiar concept | Lean equivalent | Note |
|---|---|---|
| **Feature** | a file or `namespace` | groups properties of one module |
| **Scenario** (one concrete case) | `example : f 3 = false := by decide` | a concrete fact checked by computation (a unit test); `example` is an anonymous theorem |
| **Scenario Outline + Examples** | `theorem t (n : Nat) : …` with `∀` | the Examples table becomes **every possible value** |
| **Given** | hypotheses `(h : n ≥ 2)` | preconditions |
| **When** | function application `retryAllowed n` | action under test |
| **Then** | the conclusion after `:` | expected property |
| **Step definitions** | `def`s that give words meaning (`compliant`, `isSorted`) | same trust gap: a name can lie about what it does |
| **Production code** | `def` | compiles to native code |
| **Assertion** | a `Bool` check | computable |
| **Test runner** | elaborator + **kernel** (only the kernel is trusted) | — |
| red / green | error / "no goals" | — |
| **Pending / undefined step** | `sorry` | build stays green with a warning |
| `cucumber --strict` | `lake check` / `#print axioms` | fails on pending or assumed items |
| **Always-green stub/mock** | `axiom` | assumed without proof; dangerous |
| **Shared helper step** | `lemma` | reusable helper theorem |
| **Property-based test** (QuickCheck, Hypothesis) | `plausible` | try to falsify before proving |
| *(no equivalent)* | **proof / tactics** | evidence for all inputs, checked by the kernel |

## Side-by-side example: bounded retries

```gherkin
Feature: Bounded effort
  Scenario Outline: stop after two failures
    Given an approach has failed <n> times
    When the agent considers retrying
    Then retry is not allowed
    Examples:
      | n  |
      | 2  |
      | 3  |
      | 10 |
```

```lean
namespace BoundedEffort                                -- Feature
def retryAllowed (failures : Nat) : Bool := failures < 2   -- production code

example : retryAllowed 2 = false := by decide          -- Scenario row
example : retryAllowed 10 = false := by decide         -- Scenario row

theorem no_third_try (n : Nat) (h : n ≥ 2) :           -- Given (for ALL n)
    retryAllowed n = false := by                       -- When / Then (the STATEMENT)
  unfold retryAllowed; simp; omega                     -- the PROOF
end BoundedEffort
```
*(Compiled with Lean 4.36.0.)* Gherkin checks 3 rows; the theorem covers every
natural number.

## Test vs proof

| | Test | Proof |
|---|---|---|
| Evidence | worked on these inputs (∃) | works on all inputs (∀) |
| Mechanism | run the code | check the argument (with computation where needed) |
| Flaky | possible | never (deterministic) |
| Wrong spec | passes wrongly | passes wrongly (same weakness) |

**Assurance ladder:** example test → scenario outline → property-based test
(random sample of ∀) → theorem (all of ∀).

## TDD cycle in Lean

1. Red: `theorem t : Claim := sorry` (compiles; pending)
2. Green: write the `def`, then the proof; kernel accepts
3. Refactor: change the `def`; re-check; regenerate the proof if it breaks
4. Strict: `lake check` confirms no `sorry`, only standard axioms

## Shared spec smells

| SDD / TDD smell | Lean form |
|---|---|
| test re-implements the code | spec = "output equals mergeSort(input)"; state *what* (sorted ∧ permutation), not *how* |
| test without assertion | conclusion `True` or too weak ("output is sorted" admits `[]`) |
| scenario whose Given can never hold | contradictory hypotheses make the theorem vacuously true |
| step definition not matching its text | `def` whose meaning differs from its name (spec-fidelity gap) |
| skipped test hidden in CI | `sorry`; catch with `lake check` |

## Key shift in practice

Human review moves from **code** to **claims**. Proofs are machine-checked
artifacts nobody needs to read; claims must be reviewed because the kernel
cannot judge whether they express the right intent.

## Related

- [Core Mental Model](./core-mental-model.md)
- [Lean-Driven Development](./lean-driven-development.md)
- [Common Misconceptions](./common-misconceptions.md)
