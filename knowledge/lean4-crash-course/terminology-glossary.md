---
type: Reference
title: Lean Terminology Glossary
description: Precise definitions of Lean vocabulary (claim, proposition, term, proof, theorem, tactic, kernel, axiom, sorry and more), with cardinalities and terminology traps
tags: [lean4, glossary, terminology, crash-course]
timestamp: 2026-12-11T16:55:00-05:00
---

# Lean Terminology Glossary

## Core vocabulary

| Term | Definition | Keyword? |
|---|---|---|
| **Claim / proposition / statement** | Something that may be true or false. In Lean, a type whose type is `Prop`. Synonyms. | no (`Prop` is the type of all claims) |
| **`Prop`** | The type of all claims (a "sort"). `P : Prop` means P is a claim. | yes |
| **Type** | Classifies values. Every claim is a type; not every type is a claim (`Nat`, `String` hold data). | — |
| **Term** | Any expression: data (`42`), programs (`fun x => x + 1`), or proofs (`rfl`). A tree built from a small grammar. | — |
| **Proof** | A term whose type is a claim. One proof = one term. | — |
| **Theorem** | Named declaration of a claim plus a proof: `theorem name : Claim := proof`. | `theorem` |
| **Lemma** | A helper theorem (same mechanics; Mathlib provides `lemma` as an alias). | `lemma` (Mathlib) |
| **Example** | An anonymous theorem: `example : 2 + 2 = 4 := rfl`. | `example` |
| **Definition** | A named function or value, including the implementation under verification and spec predicates. | `def` |
| **Structure / inductive** | User-defined data types (records, enums, trees): the domain vocabulary. | `structure`, `inductive` |
| **Goal** | The claim still to be proven at the current point of a tactic proof, shown as `⊢ …`. | — |
| **Hypothesis** | A named assumption in the context (`h : n ≥ 2`); corresponds to a precondition. | — |
| **Tactic** | A command that transforms the goal and generates part of the proof term (`intro`, `simp`, `omega`, `decide`, `grind`). Untrusted. | used inside `by` |
| **Elaborator** | Turns source (notation, tactics) into kernel terms. Large and untrusted. | — |
| **Kernel** | Small trusted checker; type-checks final proof terms. Never sees tactics. | — |
| **Environment** | All declarations accepted so far (defs, theorems, axioms); proofs may cite them by name. | — |
| **Axiom** | A claim assumed without proof. Three standard axioms are accepted by convention. | `axiom` |
| **`sorry`** | Placeholder meaning "proof pending". Elaborates to the axiom `sorryAx`; compiles with a warning. | `sorry` |
| **Conjecture** | A claim with no genuine proof (in Lean: a theorem whose proof is `sorry`). | no |
| **Proven** | Kernel accepts the proof **and** `#print axioms` lists only standard axioms. | no |
| **Decidable** | A claim Lean knows how to compute as true/false; bridges `Prop` and `Bool`. | `Decidable` class |
| **Definitional equality** | Two terms equal after computation/unfolding; the kernel checks this when matching types. | — |
| **Proof irrelevance** | All proofs of the same claim are treated as equal; which proof does not matter. | — |
| **Curry–Howard** | The correspondence between claims and types, proofs and programs. | — |
| **Proof by reflection** | Prove once that a checker program is correct; afterwards each instance is proven by running the checker in the kernel. | — |
| **`native_decide`** | Fast decision by compiled code; trusts the compiler and adds an axiom (flagged by `lake check`). | tactic |
| **Comparator** | Judge for untrusted proofs: same statement as a frozen challenge, permitted axioms only, kernel accepts. | `lake comparator` |
| **lake / elan** | Build tool (like cargo) / toolchain manager (like rustup). | CLI |
| **Mathlib** | Large mathematics library; usually unnecessary for software/policy verification. | — |
| **Plausible** | Property-based testing inside Lean (QuickCheck-style) to falsify claims before proving. | library |

## Cardinalities

| Relationship | Cardinality | Reason |
|---|---|---|
| Theorem → proof | 1 : 1 | each declaration carries exactly one proof term |
| Theorem → claim | N : 1 | several theorems may state the same claim |
| Claim → proof | 1 : 0..∞ | zero = conjecture or false; many proofs possible, interchangeable |
| Proof → other theorems | 1 : N | proofs cite other theorems like functions call functions |
| Proof → term | identity | a proof *is* a term |

## Terminology traps

| Trap | Clarification |
|---|---|
| "Claim" is not a keyword | It is informal for proposition. |
| "Theorem" keyword ≠ "proven" status | `theorem t : P := sorry` is accepted but not proven. |
| "Instance" | In Lean, `instance` means a type-class instance. Say *value*, *term*, or *inhabitant* for "a proof of a claim". |
| "Implementation" (two meanings) | The proof implements the *claim* (a type); the `def` implements *behaviour*. The claim talks about the `def`. |
| "True proof" | Proofs are **valid** (well-typed) or invalid. Claims are true or false. |
| "Spec" vs "claim" | The spec predicate states intent without mentioning the implementation; the conformance claim joins spec and implementation. |

## Related

- [Core Mental Model](./core-mental-model.md)
- [Proof Terms and the Kernel](./proof-terms-and-kernel.md)
- [Common Misconceptions](./common-misconceptions.md)
