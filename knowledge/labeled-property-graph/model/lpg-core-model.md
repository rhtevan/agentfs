---
type: Specification
title: LPG Core Model
description: Anatomy of the Labeled Property Graph (Neo4j) — nodes and relationships HAVE identity, labels/type and a property map; fixed structure vs free-form content
tags: [neo4j, lpg, property-graph, graph-model, cypher]
timestamp: 2026-12-21T22:55:00-05:00
---

# LPG Core Model

Neo4j implements the **Labeled Property Graph (LPG)** model. Four building
blocks: **nodes**, **relationships**, **labels / relationship types**, and
**properties**.

## Element anatomy

| | Node | Relationship (edge) |
|---|---|---|
| Identity | ✅ internal (`elementId`) | ✅ internal (`elementId`) |
| Labels / type | **0..n labels**, mutable | **exactly 1 type**, immutable |
| Direction | — | always stored directed (queries may ignore it) |
| Endpoints | — | exactly one start node + one end node |
| Property map | ✅ dynamic key → value | ✅ dynamic key → value |

```cypher
(alice:Person:Employee {name: "Alice", age: 34})
  -[:WORKS_AT {since: date("2021-03-01"), role: "SRE"}]->
(acme:Company {name: "Acme"})
```

## Nodes and edges HAVE a property map — they are not one

A common simplification is "a node/edge is just a property set". It is
wrong in four ways:

| Lost by "just a property set" | Why it matters |
|---|---|
| **Identity** | Two nodes with identical properties are two distinct nodes |
| **Labels / type** | Stored separately from the map; drive indexes, constraints, scans |
| **Endpoints + direction** | The topology itself — an edge exists to connect two nodes |
| Map vs set | Keys are unique and carry values → a **map** |

**Test:** `(a:Router)-[:CONNECTS_TO]->(b:Router)` and
`(c:Router)-[:CONNECTS_TO]->(d:Router)` with no properties. As pure property
maps all six elements are `{}` and indistinguishable — yet the graph is valid
and meaningful. Strip the structure out and what remains is a document store,
not a graph.

## Fixed structure vs free-form content

| Layer | Fixed by the model | Free-form |
|---|---|---|
| **Topology** | Node identity; edge identity, direction, exactly 2 endpoints | Which nodes connect to which |
| **Labels / types** | Cardinality: nodes 0..n, edges exactly 1 | Names; node labels changeable at runtime; no hierarchy |
| **Properties** | One key→value map per element, simple-type values | Keys, values, value types |

Labels are **not** the "fixed structure" — their *cardinality* is fixed, their
*content* is free. The fixed part is the **shape of every element**.

**Summary formula:**

> **Labeled Property Graph = graph topology (nodes + directed edges) + labels/types (free-form tags) + properties (schema-free key-value maps)**

The "Labeled" in LPG names the middle layer. Implementations differ: Neo4j
allows 0..n node labels with no default; Apache TinkerPop (Gremlin) gives each
vertex exactly one label, defaulting to `"vertex"`.

## Other structural rules

- **No dangling edges** — a node with relationships cannot be deleted unless
  `DETACH DELETE` is used.
- **Multigraph** — any number of relationships, including the same type, may
  link the same two nodes.
- **No hyperedges** — an edge connects exactly two nodes. N-ary facts ("Alice
  bought X from store Y") are modeled by promoting the event to a node
  (`(:Purchase)` linked to all participants).

## What Neo4j adds on top of the model

- **Native storage with index-free adjacency** — each node points directly to
  its relationships; a hop costs the same regardless of graph size.
- **Cypher** — ASCII-art pattern queries, e.g. `MATCH (a)-[:KNOWS*1..3]->(b)`.
- ACID transactions, Bolt protocol, clustering (Enterprise), GDS algorithms
  library (PageRank, community detection, node embeddings).
- ISO **GQL** (ISO/IEC 39075:2024) is the standard graph query language and
  defines optional *graph types* (closed schema).

## Related

- [Labels and Relationship Types](./labels-and-types.md)
- [Element Identity](./element-identity.md)
- [Schema-Optional Constraints](../schema/schema-optional-constraints.md)
- [LPG vs RDF](../lpg-vs-rdf.md)
