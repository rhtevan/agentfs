---
type: Specification
title: Element Identity
description: Neo4j internal element IDs (elementId, deprecated id) are not properties and not stable — use a business key property protected by a constraint
tags: [neo4j, lpg, identity, elementid, uuid, constraints]
timestamp: 2026-12-21T22:55:00-05:00
---

# Element Identity

## No identity property — but an internal identity

Every node and relationship has a database-assigned identity that is **not a
property**: it does not appear in `keys(n)` or `properties(n)`. Labels have no
ID — a label is identified only by its name.

| Function | Returns | Status |
|---|---|---|
| `elementId(n)` / `elementId(r)` | String, e.g. `"4:a1b2…:42"` | Current (Neo4j 5+) |
| `id(n)` / `id(r)` | Integer | **Deprecated** |

```cypher
CREATE (n:Person {name: "Alice"}) RETURN elementId(n), keys(n)
// → "4:9f1c…:0", ["name"]
```

## Do not use it as a business key

- **Reused after deletion** — a new element may receive a deleted element's ID.
  `elementId` is only guaranteed stable **within a single transaction**.
- **Not portable** — dump/load, cross-database import or store migration may
  change IDs.
- **Not global** — meaningless outside the database (unlike an RDF IRI).

**Risk:** storing `elementId`/`id()` in external systems (caches, tickets, API
responses, ML dataset `node_id` columns) and looking elements up by it later
can **silently resolve to a different element** — corruption without error.

## Pattern: own identity property + constraint

```cypher
CREATE CONSTRAINT person_uid FOR (p:Person) REQUIRE p.uid IS UNIQUE;  -- or IS NODE KEY (Enterprise)

MERGE (p:Person {uid: $uid})
  ON CREATE SET p.name = $name;

CREATE (p:Person {uid: randomUUID(), name: "Alice"});
```

- Prefer a **natural key** where the domain has one (email, hostname, gNB-ID);
  otherwise a **UUID**.
- Use a **node key** constraint (Enterprise) to make it both required and
  unique — a uniqueness constraint alone permits the property to be absent.
- APOC's UUID feature can auto-assign UUIDs on create (availability varies by
  APOC edition/version).

## Related

- [LPG Core Model](./lpg-core-model.md)
- [Schema-Optional Constraints](../schema/schema-optional-constraints.md)
- [Property Updates](../properties/property-updates.md) — `SET n = {…}` can wipe the key
