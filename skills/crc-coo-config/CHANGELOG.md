# crc-coo-config Changelog


| Updated | Change |
|---------|--------|
| 2026-12-07 16:12 | v2.2.8 — crc-coo-config setup.sh: console path Observe → Alerting → Incidents; crc-coo-config SKILL.md: console path Observe → Alerting → Incidents (Incidents tab) |
| 2026-12-07 15:23 | v2.2.7 — crc-coo-config setup.sh: document shellcheck SC2015 (plan() returns 0) and SC1091 (optional trace-lib); crc-coo-config setup.sh: detect_lokistack prefers openshift-logging, never the NOO netobserv LokiStack; crc-coo-config SKILL.md: troubleshooting row for the LokiStack auto-detect fix |
| 2026-12-07 14:51 | v2.2.6 — crc-coo-config: GooseCrashLooping = restarts>=2 and ready==0 (KSM 2m scrape on OCP 5 misses waiting_reason); crc-coo-config: incident-simulate row notes the restarts+ready crash rule |
| 2026-12-05 00:00 | v2.2.5 — setup: unused loop counter → _ (shellcheck SC2034); setup: trace_init version matches skill (2.2.5) |
| 2026-12-04 23:59 | v2.2.5 — setup: drop unused local 'line' (shellcheck SC2034) |
| 2026-12-04 23:32 | v2.2.4 — SKILL.md: Phase 7 quality — user-invocable frontmatter; SKILL.md: spec S9 moved into order (step 1/2); SKILL.md: spec S9 moved into order (step 2/2); SKILL.md: anti-fabrication rule; SKILL.md: step completion criteria; SKILL.md: Tests T1-T8, Error Handling, Troubleshooting, Supporting Files; SKILL.md: active voice in notes; SKILL.md: active voice in S5 |
| 2026-12-04 23:20 | v2.2.3 — incident rules aggregate by (namespace,pod,container)/(namespace,deployment): drop kube-state-metrics scrape labels that misled models; SKILL.md: document incident rule aggregation (v2.2.3) |
| 2026-12-04 21:44 | v2.2.2 — Mapped output indentation; SKILL.md: incident-simulate/clear (S10, S11), UWM note, measured grouping |
| 2026-12-04 21:34 | v2.2.1 — fix: python snippets in quoted heredoc variables (quoting bug); trace_init 2.2.1 |
| 2026-12-04 21:33 | v2.2.0 — incident-simulate / incident-clear stages (UWM PrometheusRule + crash-looping Deployment; verifies firing + cluster_health_components_map + korrel8r) |
| 2026-12-04 21:26 | v2.1.0 — datasource stage: default PersesGlobalDatasource + proxy query + x509 restart workaround; SKILL.md: datasource stage (S9), silences note, CHA mcp subcommand |
| 2026-12-04 21:02 | v2.0.1 — Console plugin check selects UIPlugin-owned ConsolePlugins (covers logging-view-plugin) |
| 2026-12-04 20:03 | v2.0.0 — Restructure setup.sh into stages install|plugins|all|status|teardown with --dry-run per stage; add troubleshooting-panel plugin (agent navigation opt-in), auto-detected logging/distributed-tracing plugins, workload rollout wait (UIPlugin Available precedes pod readiness), CONFIRM=yes teardown incl. Retained Perses PV; Fix set -e abort in detect_tempo when no Tempo instance exists; SKILL.md v2.0.0: Specification S1-S8, Rules, stage/option tables, dry-run→apply→converge workflow, korrel8r fixed store URLs, Available-before-ready note, Perses PVC note |
| 2026-12-04 19:56 | v1.2.0 — Fix setup.sh for COO v1.5.5 on OCP 5: AllNamespaces OperatorGroup (remove targetNamespaces), poll Subscription installedCSV before waiting, wait UIPlugin condition=Available + Degraded check, add --dry-run with DRY_RUN_RESULT, exit non-zero on timeouts; SKILL.md: fix prerequisite (crc-post-setup-config), OCP 5 AllNamespaces note, dry-run gate + apply steps with exit codes, drop legacy steps, Perses URL and v1alpha2 notes; Remove legacy install-coo.sh (superseded by scripts/setup.sh) |
| 2026-11-09 08:41 | v1.1.0 — Create setup script; Bump to 1.1.0; Restructure Steps to delegate to setup.sh |
| 2026-11-05 19:30 | v1.0.0 — Add model-tier to frontmatter |
| 2026-06-19 18:24 | v1.0 — Initial skill |
