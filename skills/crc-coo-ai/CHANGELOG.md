# crc-coo-ai Changelog

| Updated | Change |
|---------|--------|
| 2026-12-04 23:59 | v0.4.2 — setup: remove unused LABEL (shellcheck SC2034); setup: trace_init version matches skill (0.4.2) |
| 2026-12-04 23:43 | v0.4.1 — SKILL.md: Phase 7 quality — user-invocable frontmatter; SKILL.md: workflow script line; SKILL.md: workflow as Steps 1-6 with completion criteria; SKILL.md: Tests table joined; SKILL.md: Error Handling, Troubleshooting, Supporting Files; SKILL.md: measured-behaviour notes condensed (context budget ≤300 lines); SKILL.md: reachability note folded into measured notes |
| 2026-12-04 23:19 | v0.4.0 — olstest.py: --expect alternatives (a|b) and --answer-regex for the revised incident-chain gate; olstest.py: --require-success (a korrel8r graph tool must succeed); SKILL.md: S10/S11 (show_timeseries, incident investigation, revised gate), measured OLS behaviour, T11-T13, Add to dashboard not tested |
| 2026-12-04 22:46 | v0.3.1 — setup: status shows both containers + filter strip count; unset approvalType = never; crc-coo-ai SKILL.md: spec S1-S9, rules, workflow, notes (header types, filter rationale, approval, models), tests T1-T10; SKILL.md: T4 wording matches the tested refusal path |
| 2026-12-04 22:34 | v0.3.0 — mcp-filter.py: TLS sidecar proxy stripping <INSTRUCTIONS> from cluster-health MCP results (OLS tool-result inspection); mcp-filter.py: per-connection TLS handshake + explicit close; mcp-filter.py: per-connection TLS handshake + explicit close; setup: filter sidecar (mcp-filter.py ConfigMap, ubi9/python-312-minimal digest) in front of cluster-health-mcp; probe asserts no <INSTRUCTIONS> |
| 2026-12-04 22:04 | v0.2.0 — olstest.py: OLS streaming_query harness with auto approval + tool-sequence grading |
| 2026-12-04 22:02 | v0.1.3 — setup: default approvalType tool_annotations (user decision; write tools still gated) |
| 2026-12-04 21:57 | v0.1.2 — setup: header type kubernetes (user token), CHA header kubernetes-authorization, get_incidents time_range in hours + min_severity |
| 2026-12-04 21:56 | v0.1.1 — mcpprobe: MCP_AUTH_HEADER env (CHA reads kubernetes-authorization) |
| 2026-12-04 21:53 | v0.1.0 — stdlib streamable-HTTP MCP probe (list/call); OLSConfig merge-patch calculator with previous-value annotation for restore; crc-coo-ai: mcp-servers, probe, olsconfig, status, teardown |
