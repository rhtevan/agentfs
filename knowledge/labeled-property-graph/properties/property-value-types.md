---
type: Reference
title: Property Value Types
description: Storable Neo4j property values (scalars, temporal, spatial, bytes, homogeneous lists, vectors) vs non-storable (maps, nested/mixed lists, null) and workarounds for nested data
tags: [neo4j, lpg, properties, data-types, lists, json]
timestamp: 2026-12-21T22:55:00-05:00
---

# Property Value Types

**Rule:** scalars plus **homogeneous lists** of scalars. No maps/dictionaries,
nested lists, mixed-type lists or nulls as stored values.

## Storable (Neo4j 5)

| Category | Types | Example |
|---|---|---|
| Scalars | `INTEGER` (64-bit signed), `FLOAT` (64-bit IEEE 754), `STRING`, `BOOLEAN` | `{port: 443, util: 0.83, name: "r1", up: true}` |
| Temporal | `DATE`, `LOCAL TIME`, `ZONED TIME`, `LOCAL DATETIME`, `ZONED DATETIME`, `DURATION` | `{since: date("2021-03-01"), ts: datetime(), ttl: duration("PT5M")}` |
| Spatial | `POINT` (2D/3D; Cartesian or WGS-84) | `{loc: point({latitude: 45.5, longitude: -73.6})}` |
| Bytes | byte array | no Cypher literal; set via driver (Python `bytes`) |
| Lists | list of **one** type above | `{tags: ["core","edge"], feats: [0.1, 0.7, 0.2]}` |
| Vector *(newer releases)* | native vector type for embeddings | otherwise `LIST<FLOAT>` + vector index — verify version |

## Not storable

| Value | Example | Result |
|---|---|---|
| Map / dictionary | `SET n.addr = {city: "MTL"}` | ❌ error |
| Nested list | `[[1,2],[3,4]]` | ❌ |
| Mixed-type list | `[1, "a", true]` | ❌ |
| Null | `SET n.x = null` | removes the key |
| Null inside list | `[1, null, 3]` | ❌ |
| Node / relationship / path | `SET n.peer = m` | ❌ — use a relationship |

Maps, nested lists, nodes and paths exist at **query runtime** (parameters,
intermediate values, results) but cannot be **stored**.

## Workarounds for nested / dictionary data

| Approach | How | Trade-off |
|---|---|---|
| Flatten keys | `addr_city`, `addr_zip` | Each key indexable/constrainable; messy when deep |
| Model as nodes *(graph-native)* | `(n)-[:HAS_ADDRESS]->(:Address {city, zip})` | Queryable, indexable, shareable; extra hop |
| JSON string | `apoc.convert.toJson($map)` / `apoc.convert.fromJsonMap(n.cfg)` | Stores anything; **opaque** — no index, constraint or type check on contents |
| Parallel lists | `keys: [...], vals: [...]` | Fragile — avoid |

Rule of thumb: if the inside of a dictionary will be queried or filtered,
make it a node or flatten it. JSON only for data the database never inspects.

## Gotchas

- **Lists are atomic values** — changing one element rewrites the list; list
  elements are not individually indexable (except vector/full-text uses), and
  `'x' IN n.tags` membership generally cannot use an index.
- **JavaScript driver** — 64-bit `INTEGER` exceeds JS's 2⁵³ safe range; the
  driver returns `Integer` objects; careless conversion corrupts large IDs.
- **Python driver** — passing a `dict` as a property value fails; flatten or
  serialize first.
- **Type drift** — the same key may hold different types on different nodes
  unless a property type constraint exists (e.g.
  `REQUIRE n.feats IS :: LIST<FLOAT NOT NULL>`).

## Related

- [Property Updates](./property-updates.md)
- [Schema-Optional Constraints](../schema/schema-optional-constraints.md)
- [Kind-Label Discipline](../schema/kind-label-discipline.md) — feature vectors for GNN export
