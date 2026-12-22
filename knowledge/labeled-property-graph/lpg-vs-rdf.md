---
type: Reference
title: LPG vs RDF
description: Labeled Property Graph (Neo4j/Cypher) vs RDF (Fuseki/SPARQL) — edge properties, identity, schema, type hierarchy and inference, duplicate edges
tags: [neo4j, lpg, rdf, fuseki, sparql, owl, comparison]
timestamp: 2026-12-21T22:55:00-05:00
---

# LPG vs RDF

| | Property Graph (Neo4j) | RDF (e.g. Apache Jena Fuseki) |
|---|---|---|
| Basic unit | Nodes and relationships, each with properties | Triples (subject–predicate–object) |
| Properties on edges | **Native** | Not native — reification or RDF-star / RDF 1.2 triple terms |
| Identity | Internal, database-local IDs | Global IRIs |
| Schema | Optional constraints (label + property) | RDFS/OWL ontologies, SHACL validation, open-world semantics |
| Type hierarchy | **None** — labels are flat tags | `rdfs:subClassOf` / `rdfs:subPropertyOf` built in |
| Inheritance | Application-maintained (extra labels) | Inferred by a reasoner (Manager ⊑ Employee ⊑ Person) |
| Meaning of "type" | Indexing / scoping tag | Set membership with logical semantics |
| Duplicate edges | Allowed (multigraph) | Identical triple stored once (set semantics) |
| Query language | Cypher / ISO GQL | SPARQL |
| Strength | Traversal, application data, path analytics | Data integration across sources, inference, shared vocabularies |

**Bridging:** the neosemantics (n10s) plugin imports RDF/OWL into Neo4j and
offers inference procedures over `subClassOf` hierarchies.

**Summary:** in Neo4j a label is an indexing and scoping tag; schema and
inheritance semantics come from constraints or explicit modeling. In RDF/OWL,
the class hierarchy is part of the model itself.

## Related

- [LPG Core Model](./model/lpg-core-model.md)
- [Labels and Relationship Types](./model/labels-and-types.md)
