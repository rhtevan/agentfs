---
type: Concept
title: Propositions as Types (Curry–Howard)
description: How the shape of a claim determines the shape of its proof, why an empty False type makes proofs trustworthy, and how Bool, Prop and Decidable relate
tags: [lean4, curry-howard, propositions-as-types, decidable, crash-course]
timestamp: 2026-12-11T16:55:00-05:00
---

# Propositions as Types (Curry–Howard)

## The idea in programmer terms

```text
theorem noThirdTry : <claim> := <proof>        -- schematic, not Lean syntax
```
reads like
```kotlin
val noThirdTry: <Type> = <value>
```

The claim **is a type**; the proof **is a value** of that type. "Does the
compiler accept this value at this type?" is the same question as "is this a
valid proof of this claim?". A proof is an **implementation of the claim**,
one of possibly many ways to satisfy the goal.

## Claim shape determines proof shape

| Claim shape | Analogous type | A proof is… | Example proof term |
|---|---|---|---|
| `A → B` | function `A → B` | a function from proofs of A to proofs of B | `fun ha => …` |
| `∀ n, P n` | generic / dependent function | a function returning a proof of `P n` for any `n` | `fun n => …` |
| `A ∧ B` | pair / struct | a pair of proofs | `⟨pa, pb⟩` |
| `A ∨ B` | tagged union / enum | one side's proof, tagged | `Or.inl pa` |
| `∃ x, P x` | pair (witness, evidence) | a concrete value plus a proof about it | `⟨3, p3⟩` |
| `a = b` | — | `rfl` when both sides compute to the same value | `rfl` |
| `True` | unit type | the trivial value | `trivial` |
| `False` | **empty type** | impossible without a bad axiom | — |
| `¬ A` | `A → False` | a function deriving a contradiction from A | `fun ha => …` |

## Why a valid proof means the claim is true

`False` has **no values**. If the logic is consistent and no unsound axioms are
added, no well-typed proof of a false claim can exist. Therefore "a
well-typed proof exists" means "the claim holds" relative to the trusted base
(logic + three standard axioms). See [Axioms and Trust](./axioms-and-trust.md).

## `Bool` vs `Prop` vs `Decidable`

| Concept | What it is | Can run at runtime? | Can be proven? |
|---|---|---|---|
| `Bool` | computed `true`/`false`; like an assertion | yes (`#eval`, compiled) | facts about it, yes |
| `Prop` | logical statement; may quantify over infinite domains | not in general | yes |
| `Decidable P` | evidence that `P` can be computed as a `Bool` | yes | yes (`decide`) |

Practical rule: **policy checks intended for runtime enforcement should be
decidable**, so the same definition serves as a compiled checker and as a
provable claim.

## Concrete example: bounded retries

*(Compiled with Lean 4.36.0; `#print axioms no_third_try` reports `[propext]`.)*

```lean
def retryAllowed (failures : Nat) : Bool := failures < 2      -- program

theorem no_third_try : ∀ n, n ≥ 2 → retryAllowed n = false := by
  intro n h
  unfold retryAllowed
  simp
  omega                                                        -- arithmetic solver

#eval retryAllowed 1   -- true (running it as a program)
```

A test covers the inputs tried; the theorem covers every natural number.

## Related

- [Proof Terms and the Kernel](./proof-terms-and-kernel.md)
- [Terminology Glossary](./terminology-glossary.md)
