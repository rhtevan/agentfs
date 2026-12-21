# crc-status Changelog


| Updated | Change |
|---------|--------|
| 2026-12-21 12:23 | v2.4.1 — crc-status: ols_corp_key_expires always shows the corp key expiry (date + days left, or estimate + action); crc-status v2.4.1: ols_corp_key_expires field, S6 |
| 2026-12-21 12:04 | v2.4.0 — crc-status: OLS reminder prefers crc-ols/expires-at; ols_corp_key_sync vs goose keyring; corp secret name from CRD (fixes corp-llmcreds mismatch); crc-status v2.4.0: expires-at reminder, ols_corp_key_sync, S5; version table synced (was 2.1.0) |
| 2026-11-23 14:37 | v2.3.1 — crc-status: banner present → point to crc-post-setup-config Part 4 (status stays read-only) |
| 2026-11-16 13:30 | v2.3.0 — Fall back to creationTimestamp for stamp-only secrets; Action line matches which secret is due; Rotation check falls back to creationTimestamp when a secret carries crc-ols/rotation-days but no rotated-at (the --stamp-only case). Previously it required both annotations and silently skipped such secrets, disagreeing with crc-ols list.sh. The action line now names rotate-key.sh only when corp-llmcreds is the secret that is due. |
| 2026-11-16 13:17 | v2.2.1 — Rotation action line names corp-models, the only managed provider; Rotation action line names corp-models instead of a <provider> placeholder, since rotate-key.sh now refuses other providers. |
| 2026-11-16 11:24 | v2.2.0 — Add OLS credential rotation reminder: read-only annotation check, warns at <=7d and overdue; Add S4 + ols_credential_rotation_due output field |
| 2026-11-08 18:57 | v2.1.0 — Re-scored under current standard: O 75→93.75, B 75→98.94, build+observable gated, sdm_delegation exemption |
| 2026-11-05 19:30 | v2.1.0 — Add model-tier to frontmatter |
| 2026-10-31 22:49 | v2.1.0 — Reframe Step 2 prose to remove opaque script key references, add Output Contract section — fix interface_opacity; Bump frontmatter version to 2.1.0; Bump overview table version to 2.1.0; Add Output Contract section — document script output fields as public interface; Update quality scores after interface_opacity fix — 59.8→76.5, now qoo-qualified |
| 2026-10-27 17:55 | v2.0.0 — QOO conversion: added scripts/check-status.sh, CNL rewrite, anti-fabrication rules, qoo-profile.yaml. Before: 0 scripts, 111 lines, 40% on 14B. |
| 2026-09-24 23:10 | v1.1.0 — Add scope boundaries, hard gate on stopped cluster, decision-point table, prescribed agent behavior per P7 |
| 2026-06-19 18:12 | v1.0 — Initial skill |
