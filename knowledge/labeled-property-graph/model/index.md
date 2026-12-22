# Model

What nodes and relationships are made of, and how labels, types and identity work.

* [LPG Core Model](lpg-core-model.md) - Anatomy of the Labeled Property Graph (Neo4j) — nodes and relationships HAVE identity, labels/type and a property map; fixed structure vs free-form content
* [Labels and Relationship Types](labels-and-types.md) - Node labels vs relationship types — syntax, cardinality, independence from properties, no hierarchy, no reserved labels, tool-convention collisions
* [Element Identity](element-identity.md) - Neo4j internal element IDs (elementId, deprecated id) are not properties and not stable — use a business key property protected by a constraint
