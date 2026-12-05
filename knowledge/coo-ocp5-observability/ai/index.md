# AI Integration

* [OLSConfig 2.0.1 Fields for MCP and Tool Control](olsconfig-mcp-fields.md) - OpenShift Lightspeed 2.0.1 OLSConfig fields relevant to observability integration — mcpServers, featureGates, introspection, tool approval, tool filtering — plus the built-in openshift-mcp-server configuration and its hazards.
* [Lightspeed Dashboard Creation via show_timeseries and Perses](lightspeed-dashboards.md) - Prerequisites and pitfalls for OpenShift Lightspeed rendering inline Perses charts (show_timeseries) and saving them to a Perses dashboard through the COO monitoring plugin.
* [Observability MCP Servers Landscape](observability-mcp-servers.md) - Which MCP servers expose OpenShift observability data (openshift-mcp-server, korrel8r, cluster-health-analyzer, rhobs/obs-mcp, perses/mcp-server), what tools each offers, who deploys it, and how to wire them to OLS and goose.
* [Model Choice for OLS Observability Tool Calls](model-choice-for-tools.md) - Why a mid-size remote model (Qwen3.8-27B-FP8 on an OpenAI-compatible corp endpoint) is tested first for show_timeseries and incident-analysis chains, the pass thresholds, and the Qwen-specific risks.
