# crc-nmstate-config Changelog


| Updated | Change |
|---------|--------|
| 2026-12-15 20:35 | v1.4.1 — Fix CSV wait: select the NMState CSV by OLM label (copied CSVs from AllNamespaces operators ended the wait early → "no matches for kind NMState"); wait for CRD Established; fail on CSV/pod timeout; fix `grep -c \|\| echo 0` double-zero; trace version aligned |
| 2026-11-09 11:23 | v1.4.0 — Added sdm_delegation signal and Workflow/Output Contract section; Added Workflow section with script delegation and Output Contract |
| 2026-11-08 23:01 | v1.3.0 — Create setup script extracting inline oc commands; Bump version to 1.3.0 |
| 2026-11-08 21:20 | v1.1.0 — Add anti-fabrication rules and CNL compliance for Observable qualification |
| 2026-11-05 19:30 | v1.0.0 — Add model-tier to frontmatter |
| 2026-06-19 19:22 | v1.0 — Initial skill |
