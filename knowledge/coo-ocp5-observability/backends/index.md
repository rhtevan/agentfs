# Backends

* [Loki and ClusterLogForwarder Behaviour (Logging 6.x)](loki-and-clf.md) - Why LokiStack needs object storage, LokiStack size costs, how duplicate log lines are handled, and how ClusterLogForwarder 6.x scopes collection by namespace, container or label (and what an empty input means).
* [Tracing Options on CRC (OTel + Tempo)](tracing-options.md) - COO ObservabilityInstaller vs a manual OpenTelemetry + TempoMonolithic install, what each requires (object storage, TechPreview), Tempo sizing, and the choice for single-node CRC.
* [Object Storage for Loki on Single-Node CRC (MCG Standalone)](object-store-on-crc.md) - Options evaluated for S3-compatible storage on OpenShift Local (MinIO, MinIO AIStor, SeaweedFS/Garage, full ODF Ceph, MCG standalone), why ODF Multicloud Object Gateway standalone was chosen, and its resource and disk cost.
