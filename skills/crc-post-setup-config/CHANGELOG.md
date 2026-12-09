# crc-post-setup-config Changelog


| Updated | Change |
|---------|--------|
| 2026-12-08 21:50 | v1.6.0 — New AlertRelabelConfig manifest: drop HighOverallControlPlaneMemory on single-node CRC; Silence HighOverallControlPlaneMemory (1 year) alongside AlertmanagerReceiversNotConfigured; Part 3: header + trace version 1.6.0; silenced() takes an alertname; Add ARC name + SILENCED_ALERTS list (AlertmanagerReceiversNotConfigured, HighOverallControlPlaneMemory); Part 3 --check reports each silence + the AlertRelabelConfig; apply runs oc apply alert-relabel-configs.yaml before silences; SKILL.md: document HighOverallControlPlaneMemory silence + AlertRelabelConfig (What It Configures, S5, Part 3, Verification, T5, Supporting Files) |
| 2026-12-05 00:01 | v1.5.2 — setup: wait_mcp loop counters → _ (shellcheck SC2034), part 1/2; setup: wait_mcp loop counters → _ (shellcheck SC2034), part 2/2; setup: trace_init version matches skill (1.5.2) |
| 2026-12-04 23:45 | v1.5.1 — SKILL.md: Phase 7 quality — user-invocable frontmatter; SKILL.md: Specification S1-S7, workflow Steps 1-3 via setup.sh, manual parts marked reference-only; SKILL.md: drop script-internal SILENCES reference; SKILL.md: Tests T1-T8, Error Handling, Troubleshooting, Supporting Files lists scripts/setup.sh; SKILL.md: Part Details condensed to a reference table (no duplicate manual procedure, no helper-script internals) |
| 2026-12-04 21:44 | v1.5.0 — enableUserWorkload: ENABLE_UWM=true|false, preserves live value when unset; Part 1 reports/waits UWM; SKILL.md: ENABLE_UWM / User Workload Monitoring |
| 2026-11-23 14:52 | v1.4.0 — crc-post-setup-config: setup.sh rewritten to orchestrate the documented helpers (was: KubeletConfig 512Mi + wrong silences, no retention); Part 4 removes the security-notice console banner; --check prints DRY_RUN_RESULT; crc-post-setup-config: apply-system-reserved.sh restart hint uses crcstop && crcstart; crc-post-setup-config: Part 4 console banner removal; Quick Run section (setup.sh --check gate); banner verification item; crc-post-setup-config: Part 2 waits for MachineConfigPool rollout (MCD reboots the node itself on OCP 5.0); no manual restart; crc-post-setup-config: apply-system-reserved.sh says the MCD reboots the node itself; do not crcstop until MCP updated; crc-post-setup-config: Part 2 doc — automatic MCD reboot, no manual restart, never crcstop during it; verification via MCP + allocatable |
| 2026-11-23 13:53 | v1.3.1 — crc-post-setup-config: restart hint uses crcstop && crcstart (wrapper rule) |
| 2026-11-08 23:00 | v1.3.0 — Create setup script extracting inline oc commands; Bump version to 1.3.0 |
| 2026-11-08 21:20 | v1.1.0 — Add anti-fabrication rules and CNL compliance for Observable qualification |
| 2026-11-05 19:30 | v1.0.0 — Add model-tier to frontmatter |
| 2026-06-19 19:41 | v1.0 — Initial skill |
