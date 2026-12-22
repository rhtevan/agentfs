---
type: Reference
title: Property Updates
description: Updating node/relationship property maps in Cypher (SET, +=, =, REMOVE, MERGE) — what is mutable vs immutable, and the risks (replace-all wipe, constraints, lost updates, batching)
tags: [neo4j, lpg, properties, cypher, set, concurrency]
timestamp: 2026-12-21T22:55:00-05:00
---

# Property Updates

Property maps on **both nodes and relationships** are fully mutable.

## Operations (same syntax for node `n` and relationship `r`)

| Operation | Syntax | Effect |
|---|---|---|
| Set one key | `SET n.status = "degraded"` | add or overwrite |
| **Patch / merge** | `SET n += {status: "degraded", ts: datetime()}` | add/overwrite listed keys; **keep others** |
| **Replace all** | `SET n = {status: "degraded"}` | ⚠️ **deletes every key not listed** |
| Remove a key | `REMOVE n.status` or `SET n.status = null` | key removed |
| Clear all | `SET n = {}` | empty map |
| Copy | `SET a += properties(b)` | merge b's properties into a |
| Upsert | `MERGE (n:Router {uid:$id}) ON CREATE SET n.created = timestamp() ON MATCH SET n.seen = timestamp()` | different updates for new vs existing |
| Runtime key name | `SET n[$key] = $value` (newer 5.x) or `apoc.create.setProperty` | key from a parameter — verify version |

```cypher
MATCH (:Router {uid:"r1"})-[l:CONNECTS_TO]->(:Router {uid:"r2"})
SET l += {latency_ms: 12.4, util: 0.83}
```

## Mutable vs immutable

| | Node | Relationship |
|---|---|---|
| Properties | ✅ | ✅ |
| Labels / type | ✅ add/remove labels | ❌ type fixed |
| Endpoints / direction | — | ❌ fixed |
| `elementId` | ❌ | ❌ |

Changing a relationship's type or endpoints = delete + recreate. Helpers such
as `apoc.refactor.setType` / `apoc.refactor.from` do exactly that, yielding a
**new relationship with a new `elementId`**.

## Risks

- **`=` vs `+=`** — one character apart. `SET n = {…}` silently drops
  everything else, **including the identity key** (`uid`). An existence/node
  key constraint rejects the write; without one, the node silently loses its
  identity. Default to `+=`.
- **Constraints validate every update** — duplicate unique values, removing
  required keys, or wrong types roll back the transaction.
- **Lost updates** — Neo4j uses read-committed isolation. An increment inside
  one `SET` (`SET n.c = n.c + 1`) is safe; reading in one clause and writing in
  a later clause (e.g. across `WITH`) can overwrite a concurrent change. Take
  the write lock first (e.g. `SET n._lock = true`) or keep read+write in the
  same `SET`.
- **Large updates** — millions of updates in one transaction can exhaust
  memory; batch with `CALL { … } IN TRANSACTIONS OF 10000 ROWS`.

## Related

- [Property Value Types](./property-value-types.md)
- [Element Identity](../model/element-identity.md)
- [Schema-Optional Constraints](../schema/schema-optional-constraints.md)
