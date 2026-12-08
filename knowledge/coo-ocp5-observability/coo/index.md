# COO

* [Cluster Observability Operator 1.5.x on OCP 5.0](coo-on-ocp5.md) - Install facts for COO v1.5.5 on OpenShift 5.0 (CRC 2.65.0) — AllNamespaces-only install mode, owned CRDs and API versions, compatibility matrix, and install-script pitfalls.
* [COO UIPlugin Types and Fields](uiplugins.md) - The four supported UIPlugin types in COO 1.5.x (Monitoring, Logging, DistributedTracing, TroubleshootingPanel), required names, config fields, and the deprecated Dashboards type.
* [Network Observability (NOO 2.0) with COO Troubleshooting, Incident Detection and Lightspeed](network-observability.md) - How Network Observability Operator 2.0.1 connects to COO korrel8r (fixed netflow store), Incident Detection (NOO health alerts) and Lightspeed (built-in netobserv toolset) on OCP 5 / CRC, with measured results and pitfalls.
* [Incident Detection vs Troubleshooting Panel vs Lightspeed](incident-detection.md) - How cluster-health-analyzer (Incident Detection), korrel8r (Troubleshooting Panel) and OpenShift Lightspeed relate, what each deploys, what metrics and MCP endpoints they expose, and how they differ.
* [CRC Baseline Alerts and etcd Defragmentation on Single Node](crc-baseline-alerts.md) - Which alerts fire on a healthy CRC (OCP 5.0) with COO, logging, tracing and MCG, which are already silenced and by whom, and how to clear etcdDatabaseHighFragmentationRatio with a manual defrag.
