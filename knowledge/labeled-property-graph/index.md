# Labeled Property Graph (Neo4j)

Core concepts of the Labeled Property Graph (LPG) model as implemented by Neo4j — element anatomy, labels vs relationship types, identity, schema-optional constraints, property value types and updates, how labels/types/properties drive query performance, and how LPG compares to RDF.

**One-line model:** Labeled Property Graph = graph topology (nodes + directed edges) + labels/types (free-form tags) + properties (schema-free key-value maps).

## Model

* [Model](model/index.md) - Element anatomy, labels and relationship types, element identity

## Schema

* [Schema](schema/index.md) - Schema-optional constraints and the kind-label pseudo-schema convention

## Properties

* [Properties](properties/index.md) - Storable value types and property-map updates

## Querying

* [Querying](querying/index.md) - How labels, relationship types and indexed properties accelerate queries

## Comparison

* [LPG vs RDF](lpg-vs-rdf.md) - Labeled Property Graph (Neo4j/Cypher) vs RDF (Fuseki/SPARQL) — edge properties, identity, schema, type hierarchy and inference, duplicate edges
