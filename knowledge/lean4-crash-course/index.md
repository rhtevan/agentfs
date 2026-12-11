# Lean 4 Crash Course

A crash course on Lean 4 for veteran software engineers who know TDD,
Spec-Driven Development, Cucumber and Gherkin. It covers core concepts,
precise terms and analogies: claims as types, proofs as terms, the
trusted kernel and its axioms, and the three layers (spec, `def`,
conformance claim). It also covers Lean-Driven Development, turning
bash into Lean, the verification gaps, the AI prover landscape and a
critical assessment for AgentFS. The Lean code has been compiled with
Lean 4.36.0, except for blocks labelled as sketches. Compiling it
exposed a real silent bug, described in
[Bash to Lean Translation](bash-to-lean-translation.md).

## Reading path

1. [What Lean 4 Is](lean-overview.md): orientation
2. [Core Mental Model](core-mental-model.md): claim, `def`, proof, kernel
3. [Terminology Glossary](terminology-glossary.md): keep it open while reading
4. [Propositions as Types](propositions-as-types.md): why a proof is a value
5. [Proof Terms and the Kernel](proof-terms-and-kernel.md): what is actually checked
6. [Axioms and Trust](axioms-and-trust.md): what "accepted" really means
7. [TDD / Gherkin Analogies](tdd-gherkin-analogies.md): map Lean onto what you know
8. [Common Misconceptions](common-misconceptions.md): self-test
9. [Lean-Driven Development](lean-driven-development.md): the workflow
10. [Bash to Lean Translation](bash-to-lean-translation.md): real code to `def`
11. [Verification Gaps](verification-gaps.md): where it can still go wrong
12. [AI Provers and Tooling](ai-provers-and-tooling.md): who writes proofs, with what
13. [AgentFS Integration Assessment](agentfs-integration-assessment.md): should we use it?

## Concepts

| Concept | Type | Description |
|---------|------|-------------|
| [What Lean 4 Is](lean-overview.md) | Reference | Origins, Lean FRO, dependent type theory, v4.35 `lake check` / `lake comparator`, AI relevance |
| [Core Mental Model of Lean](core-mental-model.md) | Concept | Claim : Prop, proof : claim, theorem = name + claim + proof; three layers: spec, `def`, conformance claim |
| [Lean Terminology Glossary](terminology-glossary.md) | Reference | Precise definitions of claim, theorem, proof, term, tactic, kernel, elaborator, `sorry`, axiom and more |
| [Propositions as Types (Curry–Howard)](propositions-as-types.md) | Concept | →, ∀, ∧, ∨, ∃, =, True, False read as types; how proofs become ordinary values |
| [Proof Terms and the Kernel](proof-terms-and-kernel.md) | Concept | Expr grammar, kernel check (infer + isDefEq), three views of a proof, five ways to generate one |
| [Axioms, Trust, and Validating Proofs](axioms-and-trust.md) | Reference | Three standard axioms, `#print axioms`, reward-hacking surface, validation ladder up to `--paranoid` |
| [Lean through TDD, SDD, Cucumber and Gherkin](tdd-gherkin-analogies.md) | Reference | Feature/Scenario/Outline/Given/When/Then mapped to Lean; the assurance ladder from example to theorem |
| [Common Lean Misconceptions](common-misconceptions.md) | Lesson | Wrong beliefs (e.g. "proof is built from tactics the kernel runs") with corrections |
| [Lean-Driven Development (LDD)](lean-driven-development.md) | Procedure | Formalize, validate spec, implement, prove, check, bridge, refactor |
| [Translating Bash Scripts into Lean Definitions](bash-to-lean-translation.md) | Procedure | Functional core / imperative shell, approaches A–D, differential testing |
| [Verification Gaps (G0–G4)](verification-gaps.md) | Concept | Intent→prose→claim→proof→deployed; silent vs loud gaps; PASS / FAIL / UNPROVEN / ERROR |
| [AI Provers and Lean Tooling](ai-provers-and-tooling.md) | Reference | PutnamBench progression, harness over model, toolchain, `lean-lsp-mcp`, Cedar, Veil |
| [AgentFS Integration Assessment](agentfs-integration-assessment.md) | Decision | Narrow-value criteria, candidate fit, tier roles, LLM no-go list, experiment with kill criteria |

Related bundles: [Executable Specification First](../executable-specification-first/index.md), [AgentFS Engineering Evolution](../agentfs-engineering-evolution/index.md)
