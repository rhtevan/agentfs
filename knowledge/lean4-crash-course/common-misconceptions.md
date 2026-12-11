---
type: Lesson
title: Common Lean Misconceptions
description: Frequent wrong beliefs about claims, theorems, proofs, tactics, the kernel, sorry, and verification guarantees, each with the correct statement
tags: [lean4, misconceptions, lesson, crash-course]
timestamp: 2026-12-11T16:55:00-05:00
---

# Common Lean Misconceptions

Each row states a plausible but wrong belief and the corrected understanding.

## Claims, theorems, proofs

| Misconception | Correction |
|---|---|
| A theorem is the same as a statement / specification / feature | A theorem = **name + statement + proof**. A statement alone is one spec item; a specification is a set of statements plus definitions; a feature maps to a file/namespace. |
| A theorem is, by definition, a proven claim | The `theorem` **keyword** declares claim + proof. *Proven* is a separate status: kernel accepts **and** only standard axioms are used. `theorem t : P := sorry` compiles but is not proven. |
| A theorem is an instance of a claim | The **proof** is the value (inhabitant) of the claim (type). The theorem is a named declaration binding a claim to one proof. (Avoid "instance"; it means type-class instance in Lean.) |
| A theorem passes iff the proof is true | Proofs are **valid** (well-typed) or not; claims are true or false. A theorem passes iff the kernel accepts the proof term at the claim's type. |
| Every claim is a type and every type is a claim | Every claim is a type; not every type is a claim (`Nat`, `String` hold data). |
| `Prop` is a claim | `Prop` is the type **of** all claims: `claim : Prop`, `proof : claim`. |

## Tactics and the kernel

| Misconception | Correction |
|---|---|
| A proof consists of a set of tactics | A proof is a **term** (a typed expression tree). Tactics are an ordered script that **generates** the term; terms can also be written directly. |
| The kernel runs tactics | The kernel **never sees tactics**. The untrusted elaborator runs them; the kernel checks only the final term. |
| The kernel evaluates the proof to true | The kernel **type-checks**: infers the term's type and checks it matches the claim, computing (unfolding, arithmetic) where needed. |
| The test runner is the whole Lean toolchain | Only the **kernel** is trusted; the elaborator and tactics are untrusted. |
| A proof is a standard set of terms | The **grammar** (about a dozen constructors) and typing rules are standard; each proof is a new term that may cite existing declarations. |

## `sorry` and guarantees

| Misconception | Correction |
|---|---|
| The kernel rejects `sorry` | `sorry` elaborates to the axiom `sorryAx`; the file compiles with a warning, and check marks appear even when dependencies use `sorry`. Use `#print axioms` / `lake check`. |
| "If Lean accepts it, it is proven" | Only if the axiom list is the standard three. |
| Lean gives zero-bias verification across all inputs | Across all inputs **of the statement as written**, relative to the trusted base. Wrong statements are proven just as happily. |
| Lean eliminates hallucinations | It eliminates invalid **proofs**, not wrong **theorems**. |
| A Lean spec can always be compiled into a runtime oracle | Only computable/decidable specs. Most `Prop`s quantify over infinite domains. `implemented_by` / `@[extern]` can make compiled code diverge from proven definitions. |
| Lean "usually doesn't run code" contradicts `by decide` | Both hold: proofs mostly reason symbolically; the kernel computes when needed (`decide`, `rfl`). |

## Specification, implementation, proof

| Misconception | Correction |
|---|---|
| The implementation is distilled into the proof | The implementation stays a `def` (or a Lean model of an external system). The proof is a **separate artifact** that connects implementation and claim. |
| The def is inside the claim | The claim **refers to** the def by name and type (interface) only. The spec predicate never mentions the implementation. Only the **proof** inspects the body. |
| The proof is built from the real bash/Python target | The proof is about the **Lean def only**. The link from def to the real target is a separate, non-kernel bridge. |
| Lean can read a bash script | It cannot. Scripts enter Lean only as hand-/LLM-built models or as structured trace data. |
| "No proof found" means the code is wrong | Three outcomes: proof found (PASS), negation proven (FAIL, so def or spec is wrong), neither (UNPROVEN, which says nothing about the code). |
| Formal verification makes spec review unnecessary | Review shifts from code to claims; claims still need human/SDM review. |
| Lean is fully white-box over the real system | White-box over the **Lean model**; blind to the real system unless the deployed code *is* the compiled Lean code. |

## Related

- [Terminology Glossary](./terminology-glossary.md)
- [Core Mental Model](./core-mental-model.md)
- [Verification Gaps](./verification-gaps.md)
