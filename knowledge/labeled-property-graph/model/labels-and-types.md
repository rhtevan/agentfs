---
type: Specification
title: Labels and Relationship Types
description: Node labels vs relationship types — syntax, cardinality, independence from properties, no hierarchy, no reserved labels, tool-convention collisions
tags: [neo4j, lpg, labels, relationship-type, cypher, modeling]
timestamp: 2026-12-21T22:55:00-05:00
---

# Labels and Relationship Types

## Node label vs relationship type

| | Node | Relationship |
|---|---|---|
| Neo4j term | **Label** | **Relationship type** |
| Cardinality | 0..n | **exactly 1, mandatory** |
| Mutable | yes (`SET n:X`, `REMOVE n:X`) | **no** (delete + recreate) |
| Syntax | `(n:Person:Employee)` | `-[r:WORKS_AT]->` |
| Multiple at once | `:A:B` on create; `:A&B`, `:A\|B`, `:!A`, `%` (any) in MATCH (Neo4j 5) | ❌ on create; `[:A\|B]` in MATCH means **either** |

- In abstract ISO GQL, edges carry a *label set*; Neo4j / openCypher restrict
  edges to one *type*. Say "type" when describing Neo4j.
- Identifiers with hyphens or special characters need backticks:
  `` :`LABEL-NAME` ``.
- Conventions: **PascalCase** labels (`:NetworkFunction`),
  **UPPER_SNAKE_CASE** types (`:CONNECTS_TO`).
- Labels are **case-sensitive**: `:Person` ≠ `:person`.

## Label ↔ property map: independent

A label does not define, require or imply any property.

```cypher
CREATE (:Person {name: "Alice", email: "alice@example.com"})
CREATE (:Person {sku: 42, color: "red"})   -- valid
CREATE ({name: "Bob"})                     -- valid, no label
```

| | Label | Property |
|---|---|---|
| Carries | name only (present/absent) | key **with a value** |
| Read via | `labels(n)`, `n:Person` | `n.name`, `keys(n)`, `properties(n)` |
| Lookup | built-in token lookup index | needs an explicit index, else scan |
| Typical use | category, role, filterable state | data, attributes |

- **Property keys are global tokens**, not scoped per label — `name` on
  `:Person` and `name` on `:Company` are the same key.
- The **only coupling** is through schema objects declared as
  *label + property key* (indexes, constraints). See
  [Schema-Optional Constraints](../schema/schema-optional-constraints.md).
- Consequences: adding a label can fail (the node violates that label's
  constraints); removing a label silently drops its rules (properties remain);
  property lookups without a label cannot use indexes.

### Label or property?

| Use a **label** when… | Use a **property** when… |
|---|---|
| Small fixed set of categories | Many distinct values (`email`, `ip`) |
| Queries start from / filter on it often | The actual value is needed (compare, sort, aggregate) |
| Constraints/indexes should be scoped to it | It is a plain attribute |
| Yes/no state (`:Suspended`, `:Degraded`) | Multi-valued state (`status: "pending"/"retrying"/…`) |

## No hierarchy

Labels and relationship types are **flat**. No subtyping, inheritance, or
"label A implies label B".

```cypher
CREATE (e:Employee {name: "Alice"})
MATCH (p:Person) RETURN p     -- Alice NOT returned
```

**Workarounds:**

| Approach | How | Trade-off |
|---|---|---|
| Flattened multi-label | `(:Person:Employee:Manager)` | App must keep parent labels consistent; classic Neo4j cannot enforce it. A missing parent label silently drops the node from parent queries and constraints. |
| Type alternation (edges) | `-[:FRIEND_OF\|COLLEAGUE_OF]->` | Every query must list the types |
| Generic type + property | `-[:KNOWS {kind:"friend"}]->` | Simpler; property filtering is slower than type filtering |
| Hierarchy as data | `(:OntClass)-[:SUBCLASS_OF]->(:OntClass)`, `(n)-[:INSTANCE_OF]->(:OntClass)`; query with `[:SUBCLASS_OF*0..]` | Flexible; "is-a" becomes a traversal |
| neosemantics (n10s) | Import RDFS/OWL; inference procedures over `subClassOf` | Plugin dependency |
| GQL graph types | Newer Cypher/Neo4j (Enterprise) declared node types, some with "implied labels" | Version-dependent — verify |

## No reserved or default labels

- A node has no label unless one is given (`CREATE ()`).
- No label (`:Class`, `:Node`, `:Type`, …) has built-in meaning.
- System metadata (users, roles, databases) lives in the separate `system`
  database, managed via `SHOW …` / `CREATE USER …`, not as labelled nodes.

### Tool conventions can collide

Nothing is reserved, but plugins and libraries create labels by convention
(names vary by version):

| Tool | Typical labels |
|---|---|
| neosemantics (n10s) | `:Resource`, `:_GraphConfig`, `:_NsPrefDef`; ontology import may create `:Class`, `:Relationship` |
| Neo4j GraphRAG / LLM Graph Builder / LangChain | `:Document`, `:Chunk`, `:__Entity__`, `:__KGBuilder__` |
| neo4j-migrations | `:__Neo4jMigration` |
| Spring Data Neo4j / OGMs | Class names (sometimes with parent-class labels) |

**Mitigations:** prefix project labels or use specific names (`:OntClass`),
inspect `CALL db.labels()` before adopting a tool, treat `_` / `__`-prefixed
labels as tool-owned.

## Related

- [LPG Core Model](./lpg-core-model.md)
- [Kind-Label Discipline](../schema/kind-label-discipline.md)
- [Query Mechanics](../querying/query-mechanics.md)
- [LPG vs RDF](../lpg-vs-rdf.md)
