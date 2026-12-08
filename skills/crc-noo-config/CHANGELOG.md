# crc-noo-config Changelog


| Updated | Change |
|---------|--------|
| 2026-12-07 18:29 | v2.2.0 — FLOW_TARGETS (Loki, Metrics, Loki,Metrics): one processor.filters entry per target; status/verify report the live filter; verify keeps reporting scope without a pod (korrel8r ❌ instead of exit); Thanos metrics flow scope check (netobserv_namespace_flows_total); SKILL S9/Rule 7/T11-T12/notes/troubleshooting |
| 2026-12-07 16:47 | v2.1.0 — FLOW_NAMESPACES Loki flow filter (processor.filters), VERIFY_NS default from the list; flow filter scope report (FLOW_NS); S9/Rule 7/T10-T11: FLOW_NAMESPACES flow filter; verify: korrel8r pod namespace = listed namespace with most stored flows (--rank); log-only goose-loggen has none |
| 2026-12-07 15:21 | v2.0.1 — crc-noo-config setup.sh: document shellcheck SC2015 (plan() returns 0) and SC1091 (optional trace-lib) |
| 2026-12-07 13:54 | v2.0.0 — Rewrite for OCP 5 / NOO 2.0.1: staged script (precheck, install, loki, flowcollector, all, verify, status, teardown) with --dry-run; LokiStack 'loki' (openshift-network) on MCG for korrel8r netflow; operator in openshift-netobserv-operator; Add noo_verify.py: Loki flow count (tenant network) + korrel8r netflow neighbours check; Default FEATURES = all GA features in v2.0.1; Header: FEATURES default; install: print installed CSV name after wait; Rewrite SKILL.md for v2.0.0: spec S1-S8, rules, workflow steps, measured notes, tests T1-T9, error handling, troubleshooting; flowcollector dry run: show full server-side rejection reason on one line |
| 2026-11-09 08:42 | v1.2.0 — Create setup script; Bump to 1.2.0; Restructure Steps to delegate to setup.sh |
| 2026-11-08 21:20 | v1.1.0 — Add anti-fabrication rules and CNL compliance for Observable qualification |
| 2026-11-05 19:30 | v1.0.0 — Add model-tier to frontmatter |
| 2026-06-19 20:35 | v1.0 — Initial skill |
