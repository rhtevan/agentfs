# Properties

What a property map can hold, and how to change it safely.

* [Property Value Types](property-value-types.md) - Storable Neo4j property values (scalars, temporal, spatial, bytes, homogeneous lists, vectors) vs non-storable (maps, nested/mixed lists, null) and workarounds for nested data
* [Property Updates](property-updates.md) - Updating node/relationship property maps in Cypher (SET, +=, =, REMOVE, MERGE) — what is mutable vs immutable, and the risks (replace-all wipe, constraints, lost updates, batching)
