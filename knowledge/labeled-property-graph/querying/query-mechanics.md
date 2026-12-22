---
type: Reference
title: Query Mechanics — Labels, Types and Properties
description: How labels, relationship types and (indexed) properties accelerate Neo4j queries across the anchor / expand / filter stages, index types, and common performance pitfalls
tags: [neo4j, lpg, cypher, indexes, query-planning, performance]
timestamp: 2026-12-21T22:55:00-05:00
---

# Query Mechanics — Labels, Types and Properties

**Labels and relationship types narrow *where to look*; indexed properties
pinpoint *exactly which* elements; relationship types decide *which edges to
follow*.**

## Three stages

```cypher
MATCH (r:Router {uid: "r1"})-[:CONNECTS_TO]->(n:Router:Degraded)
WHERE n.util > 0.8
RETURN n.uid, n.util
```

| Stage | Action | Accelerated by |
|---|---|---|
| 1. Anchor | find starting nodes | label + indexed property |
| 2. Expand | follow relationships | relationship type (+ direction) |
| 3. Filter | check reached elements | labels (cheap) → properties (costlier) |

## Stage 1 — Anchor

| Pattern | `PROFILE` operator | Cost |
|---|---|---|
| `MATCH (n {uid:"r1"})` — no label | `AllNodesScan` + `Filter` | 🔴 every node |
| `MATCH (n:Router)` — label only | `NodeByLabelScan` (built-in token lookup index) | 🟡 every `:Router` |
| `MATCH (n:Router {uid:"r1"})` + range index | `NodeIndexSeek` | 🟢 direct |
| …with uniqueness constraint | `NodeUniqueIndexSeek` | 🟢 ≤ 1 row |

**Property indexes are always label + property** — a property without a label
cannot use any index. Labels are what make property indexes usable.

| Index | Accelerates |
|---|---|
| Range (default) | `=`, `<`, `>`, `IN [...]`, `STARTS WITH`, `IS NOT NULL` |
| Text | `CONTAINS`, `ENDS WITH` |
| Point | distance, bounding box |
| Full-text (Lucene) | fuzzy/keyword search across labels and properties |
| Vector | nearest-neighbour similarity on embeddings |
| Composite | multiple properties, e.g. `(n.site, n.role)` |
| Relationship property | `MATCH ()-[l:CONNECTS_TO {link_id:$id}]->()` — anchor on an edge |

The planner keeps **statistics per label and per label + relationship type**
and uses them to pick the most selective anchor.

## Stage 2 — Expand

- Nodes point directly to their relationships; dense nodes **group
  relationships by type and direction**, so `-[:CONNECTS_TO]->` skips other
  types without reading them.
- Filtering on a relationship **property** (`-[l {kind:"backhaul"}]->`) loads
  and checks every relationship.
- ➡️ Encode traversal discriminators in the **type** (`:BACKHAUL_TO`), not a
  property.

## Stage 3 — Filter

- Labels live **inline in the node record** — `n:Degraded` is nearly free.
- Properties live in a separate store — `n.util > 0.8` requires a read.
- Neo4j 5 label expressions: `(n:Router|Switch)`, `(n:Router&!Maintenance)`.
- A frequently-filtered yes/no state is better as a **label**, which can also
  serve as the anchor (`MATCH (n:Degraded)`).

## Design guide

| Goal | Use |
|---|---|
| Start queries from a category | Label |
| Find one specific element | Label + unique/indexed property |
| Frequent yes/no filter | Label |
| Range / many-valued filter | Indexed property |
| Choose edges to traverse | Relationship type |
| Attributes only returned | Plain property, no index |

## Pitfalls

- **No label = full scan.** `MATCH (n {uid:$x})` scans the whole database —
  the most common Neo4j performance bug.
- **Type mismatch returns nothing silently.** `{port: "443"}` ≠ `{port: 443}`;
  no error. Prevent with a property type constraint.
- **Functions defeat indexes.** `WHERE toLower(n.name) = "r1"` cannot seek on
  `n.name`; store a normalized copy (`n.name_lc`).
- **No high-cardinality labels.** A label per customer/ticket bloats the token
  set and hurts plan reuse — use a property.
- **List membership** (`'core' IN n.tags`) generally cannot use an index —
  promote to a label or node if queried often.
- **Verify with `EXPLAIN` / `PROFILE`.** `AllNodesScan` or a large
  `NodeByLabelScan` where `NodeIndexSeek` was expected means a missing label or
  index.

## Related

- [Labels and Relationship Types](../model/labels-and-types.md)
- [Schema-Optional Constraints](../schema/schema-optional-constraints.md)
- [Property Value Types](../properties/property-value-types.md)
