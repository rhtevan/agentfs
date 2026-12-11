---
type: Concept
title: Core Mental Model of Lean
description: The essential ideas of Lean in one consistent model, from claims-as-types and proofs-as-values to the untrusted tactics, trusted kernel pipeline
tags: [lean4, mental-model, propositions-as-types, kernel, tactics, crash-course]
timestamp: 2026-12-11T16:55:00-05:00
---

# Core Mental Model of Lean

## The essential ideas

1. **One language for programs and proofs.** Ordinary functions (`def`) and
   claims about them (`theorem`) live in the same file and are checked by the
   same tool.
2. **A claim is a type; a proof is a value of that type.** This is
   *propositions as types* (the Curry–Howard correspondence). Type-checking a
   proof *is* proof-checking. Details: [Propositions as Types](./propositions-as-types.md).
3. **Small trusted kernel; everything else untrusted.** Humans, tactics,
   automation, and LLMs may produce proofs; the kernel re-checks every one.
   Analogy: signature verification. The producer does not matter, only the check.
4. **Tactics build proofs.** `intro`, `simp`, `omega`, `decide`, `grind` are
   commands that transform the current *goal* and, behind the scenes, assemble
   a proof term. Tactics are untrusted generators.
5. **Decidable claims can be computed.** Some claims can be evaluated to
   true/false (`decide`). These double as runtime checks and can be compiled
   into fast binaries.
6. **`sorry` and axioms are loopholes.** `sorry` (pending) compiles with only
   a warning; a custom `axiom` can "prove" anything. Always check which axioms
   a proof depends on. See [Axioms and Trust](./axioms-and-trust.md).
7. **Lean checks proofs, not intent.** It guarantees the proof matches the
   statement *as written*, never that the statement is the right one.

## The one consistent model

```
Prop                                   ← the type of ALL claims
 └─ Claim  P : Prop                    ← statement / proposition / spec item (itself a type)
     └─ proof  p : P                   ← a VALUE of that type; a term (data); 0..∞ per claim

theorem name : P := p                  ← named declaration: 1 name · 1 claim · 1 proof

tactics ──(elaborator, UNTRUSTED)──▶ proof term ──(kernel, TRUSTED)──▶ accepted
                                                                         │
                                         "genuinely proven" only if ─────┘
                                         #print axioms ⊆ {propext, Quot.sound, Classical.choice}
```

## Three layers when verifying software

| Layer | Lean construct | Mentions the implementation? |
|---|---|---|
| **Spec** (formalized intent) | `def Spec : In → Out → Prop` | never |
| **Implementation** | `def impl : In → Out := <body>` | is the implementation |
| **Conformance claim** | `theorem ok : ∀ x, Spec x (impl x)` | name and type only (interface) |

- The **claim is black-box** (refers to the implementation's interface).
- The **proof is white-box** (unfolds the implementation's body).
- Changing the implementation body leaves spec and claim unchanged; only the
  proof may need regeneration.

## The one-sentence summary

> A Lean theorem is a Gherkin Scenario Outline whose Examples table is
> infinite, whose step definitions are pure functions, and whose test run is
> replaced by a proof the kernel checks. It is exactly as good as the
> statement written, no better.

## Related

- [Terminology Glossary](./terminology-glossary.md)
- [Proof Terms and the Kernel](./proof-terms-and-kernel.md)
- [TDD and Gherkin Analogies](./tdd-gherkin-analogies.md)
- [Common Misconceptions](./common-misconceptions.md)
