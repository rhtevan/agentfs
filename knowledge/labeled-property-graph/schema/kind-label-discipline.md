---
type: Convention
title: Kind-Label Discipline
description: Pseudo-schema for LPG topology — exactly one primary kind label per node plus tag labels, an allowed (kind)-[TYPE]->(kind) list, and how to enforce/audit it in Neo4j
tags: [neo4j, lpg, schema, labels, topology, gnn, pyg, heterodata]
timestamp: 2026-12-21T22:55:00-05:00
---

# Kind-Label Discipline

Requiring every node to carry labels turns labels into a **pseudo-schema for
the graph topology**. Neo4j does not enforce any of this natively.

## The convention

1. **Exactly one primary "kind" label** per node, drawn from a closed
   vocabulary (`:gNB`, `:Router`, `:CoreNF`). This is the node's topology type.
2. **0..n tag labels** for roles or states (`:Active`, `:Degraded`,
   `:Maintenance`). Tags never participate in topology rules.
3. **An allowed-pattern list** of `(kind)-[TYPE]->(kind)` triples:

```
(:gNB)-[:BACKHAUL_TO]->(:Router)
(:Router)-[:CONNECTS_TO]->(:Router)
(:Router)-[:SERVES]->(:CoreNF)
```

Why "exactly one kind" rather than "1..n equal labels": with
`:Router:Edge:Cisco` it is ambiguous which pattern rules apply.

## Enforcement options

| Option | How | Strength |
|---|---|---|
| Controlled write path | All writes through one service/DAL/OGM that always sets a kind label | Preventive; discipline-dependent |
| APOC trigger | `before`-phase trigger rejects transactions leaving unlabelled nodes | Preventive, in-database; requires APOC triggers enabled |
| Periodic audit | Scheduled queries + alerting | Detective backstop |
| GQL graph types | Declared node types (newer Neo4j, Enterprise) | Native, version-dependent — verify |

### Audit: unlabelled nodes

```cypher
MATCH (n) WHERE n:!% RETURN count(n) AS unlabelled;   -- Neo4j 5; expect 0
// older: MATCH (n) WHERE size(labels(n)) = 0 RETURN count(n)
```

### Trigger sketch (APOC 5.x — verify signature for the installed version)

```cypher
CALL apoc.trigger.install('neo4j', 'require_label',
  'UNWIND $createdNodes AS n
   CALL apoc.util.validate(size(labels(n)) = 0, "Node must have >= 1 label", [0])
   RETURN 1',
  {phase: 'before'});
```

A complete trigger must also inspect `$removedLabels` — otherwise removing a
node's only label slips through.

**Leak paths for unlabelled nodes:** `CREATE ()`, `MERGE ({uid:$x})` without a
label, removing the last label, bulk imports/tools that omit labels.

### Audit: disallowed topology

```cypher
MATCH (a)-[r]->(b)
WITH [l IN labels(a) WHERE l IN $kinds][0] AS src, type(r) AS rel,
     [l IN labels(b) WHERE l IN $kinds][0] AS dst, count(*) AS n
WHERE NOT [src, rel, dst] IN $allowedTriples
RETURN src, rel, dst, n;
```

Do not use `head(labels(n))` to find the kind label — label order is not
guaranteed. Intersect with the closed kind vocabulary instead (as above).

## Mapping to GNN training data

"One kind label per node + allowed `(kind, TYPE, kind)` triples" maps 1:1 onto
**PyTorch Geometric `HeteroData`**: each node has exactly one node type; edge
types are `(src_type, relation, dst_type)` triples. Node/edge features stored
as `LIST<FLOAT>` properties export to `x` / `edge_attr` tensors — keep each
kind's vector the same length and order (type constraint + length audit; Neo4j
does not check length).

## Related

- [Labels and Relationship Types](../model/labels-and-types.md)
- [Schema-Optional Constraints](./schema-optional-constraints.md)
- [Property Value Types](../properties/property-value-types.md)
- [Telecom GNN RCA Labeled Dataset](../../rca-labeled-dataset/index.md)
