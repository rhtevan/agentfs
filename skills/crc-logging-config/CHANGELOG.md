# crc-logging-config Changelog

| Updated | Change |
|---------|--------|
| 2026-12-07 15:28 | v1.1.1 — crc-logging-config setup.sh: document shellcheck SC2015 (plan() returns 0) and SC1091 (optional trace-lib); crc-logging-config SKILL.md: wording (no false conditional matches) |
| 2026-12-07 13:12 | v1.1.0 — Add loggen-remove stage; accept comma or space LOG_NAMESPACES with validation; document that 'all' re-applies the forwarder namespaces; trace_init version 1.1.0; Normalize and validate LOG_NAMESPACES; parse loggen-remove; precheck skips MCG/disk checks for loggen-remove; Add stage_loggen_remove (dry-run, CONFIRM=yes, waits for pods gone); Dispatch loggen-remove stage; Spec S5/S6: LOG_NAMESPACES format and on-demand loggen; Spec S10: loggen-remove; Rules 6-7: LOG_NAMESPACES re-apply caveat, loggen-remove approval; Stage table: loggen on demand, loggen-remove; Env overrides: LOG_NAMESPACES format and demo list; Step 5: all --dry-run after loggen-remove; Note: deleted-namespace logs not queryable via gateway (measured); T5: namespace list and validation; Tests T10 loggen-remove, T11 marker in demo namespace; Error handling: loggen-remove CONFIRM, invalid LOG_NAMESPACES; Troubleshooting rows and supporting files stage list |
| 2026-12-04 23:35 | v1.0.2 — SKILL.md: Phase 7 quality — user-invocable frontmatter; SKILL.md: anti-fabrication rule; SKILL.md: anti-fabrication rule (applied); SKILL.md: workflow as Steps 1-5 with completion criteria; SKILL.md: Tests T1-T9, Error Handling, Troubleshooting, Supporting Files, Changelog link |
| 2026-12-04 21:06 | v1.0.1 — verify waits until loggen pod >=180s old; window clipped to pod start; SKILL.md with spec S1-S9, rules, workflow, notes |
| 2026-12-04 21:00 | v1.0.0 — Full stages: storage, lokistack, forwarder, loggen, all, verify, status, teardown |
| 2026-12-04 20:44 | v0.1.0 — crc-logging-config: initial setup.sh (precheck, operators, status) |
