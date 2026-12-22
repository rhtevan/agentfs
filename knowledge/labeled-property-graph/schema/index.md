# Schema

LPG is schema-optional: rules are opt-in, scoped to label + property, and topology discipline is a convention.

* [Schema-Optional Constraints](schema-optional-constraints.md) - LPG is schema-optional, not schemaless — what each Neo4j index/constraint enforces, and what constraints never do (add properties, defaults, closed labels)
* [Kind-Label Discipline](kind-label-discipline.md) - Pseudo-schema for LPG topology — exactly one primary kind label per node plus tag labels, an allowed (kind)-[TYPE]->(kind) list, and how to enforce/audit it in Neo4j
