---
type: Specification
title: Schema-Optional Constraints
description: LPG is schema-optional, not schemaless — what each Neo4j index/constraint enforces, and what constraints never do (add properties, defaults, closed labels)
tags: [neo4j, lpg, schema, constraints, indexes, gql]
timestamp: 2026-12-21T22:55:00-05:00
---

# Schema-Optional Constraints

## Default: no schema

- Two `:Person` nodes may have entirely different keys.
- The same key may hold an integer on one node and a string on another.
- A missing property reads as `null`; setting a property to `null` removes it.
- **By default a label has no associated property.**

## Opt-in schema: rules scoped to label + property

Every index and constraint binds a **label (or relationship type)** to a
**property key**. A label is the *scope* of a rule, never the owner of
properties.

```cypher
CREATE CONSTRAINT person_email FOR (p:Person) REQUIRE p.email IS UNIQUE;
CREATE CONSTRAINT person_name  FOR (p:Person) REQUIRE p.name IS NOT NULL;     -- Enterprise
CREATE CONSTRAINT person_age   FOR (p:Person) REQUIRE p.age IS :: INTEGER;    -- Enterprise, 5.x
CREATE INDEX person_name_idx   FOR (p:Person) ON (p.name);
CREATE CONSTRAINT works_since  FOR ()-[r:WORKS_AT]-() REQUIRE r.since IS NOT NULL;
```

## What each schema object does

| Schema object | Requires the property? | Adds it / default? | Blocks other keys? |
|---|---|---|---|
| *(none — default)* | No | No | No |
| **Index** | No — performance only | No | No |
| **Uniqueness** | **No** — nodes without the key pass | No | No |
| **Property type** (`IS :: T`, incl. `LIST<FLOAT NOT NULL>`) | **No** — applies only if present | No | No |
| **Existence** (`IS NOT NULL`) | **Yes** | No | No |
| **Node / relationship key** | **Yes**, combination unique | No | No |

*Edition/version availability changes between releases — verify for the
deployed version.*

## Key facts

- **Only existence and key constraints make a property mandatory.** A
  uniqueness constraint alone permits absence — a frequent mistake.
- **No defaults.** A write that violates an existence constraint is rejected,
  not filled in. Defaults belong in the application or
  `MERGE … ON CREATE SET …`.
- **No closed labels.** Classic Neo4j cannot declare "`:Person` may only have
  these keys".
- **Properties belong to the element, not the label.** `REMOVE n:Person` keeps
  `n.name`; only the rules stop applying.
- **Constraints validate every update** — duplicates, removal of required keys
  and wrong types roll back the transaction.
- **No native "must have ≥1 label" constraint** — constraints are label-scoped
  and cannot see unlabelled nodes. See
  [Kind-Label Discipline](./kind-label-discipline.md).
- `db.schema.visualization()` / `apoc.meta.schema()` are **descriptive**
  (inferred from data), not prescriptive.

## Direction of travel: GQL graph types

ISO GQL (ISO/IEC 39075:2024) defines **graph types** — optional closed schema
declaring node/edge types. Newer Neo4j/Cypher releases are adding graph-type
support; syntax and edition availability are version-dependent. The trend is
*optional strict schema*, not schemalessness.

## Related

- [Labels and Relationship Types](../model/labels-and-types.md)
- [Element Identity](../model/element-identity.md)
- [Property Value Types](../properties/property-value-types.md)
- [Query Mechanics](../querying/query-mechanics.md) — indexes as query accelerators
