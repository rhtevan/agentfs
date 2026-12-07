# crc-noo-config Changelog


| Updated | Change |
|---------|--------|
| 2026-12-07 15:21 | v2.0.1 — crc-noo-config setup.sh: document shellcheck SC2015 (plan() returns 0) and SC1091 (optional trace-lib) |
| 2026-12-07 13:54 | v2.0.0 — Rewrite for OCP 5 / NOO 2.0.1: staged script (precheck, install, loki, flowcollector, all, verify, status, teardown) with --dry-run; LokiStack 'loki' (openshift-network) on MCG for korrel8r netflow; operator in openshift-netobserv-operator; Add noo_verify.py: Loki flow count (tenant network) + korrel8r netflow neighbours check; Default FEATURES = all GA features in v2.0.1; Header: FEATURES default; install: print installed CSV name after wait; Rewrite SKILL.md for v2.0.0: spec S1-S8, rules, workflow steps, measured notes, tests T1-T9, error handling, troubleshooting; flowcollector dry run: show full server-side rejection reason on one line |
| 2026-11-09 08:42 | v1.2.0 — Create setup script; Bump to 1.2.0; Restructure Steps to delegate to setup.sh |
| 2026-11-08 21:20 | v1.1.0 — Add anti-fabrication rules and CNL compliance for Observable qualification |
| 2026-11-05 19:30 | v1.0.0 — Add model-tier to frontmatter |
| 2026-06-19 20:35 | v1.0 — Initial skill |
