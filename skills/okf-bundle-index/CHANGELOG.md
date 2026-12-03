# okf-bundle-index Changelog


| Updated | Change |
|---------|--------|
| 2026-12-03 10:57 | v1.5.1 — audit-index.sh: skip external links (scheme://, mailto:) in the broken-link check — they are not bundle files |
| 2026-11-08 22:34 | v1.5.0 — Add Rules + trace + bump to 1.5.0; Add trace-lib.sh; Add trace-lib.sh |
| 2026-11-05 19:31 | v1.4.1 — Add model-tier to frontmatter |
| 2026-10-16 20:12 | v1.4.1 — Fix: allow **bold** markdown in description extraction — awk pattern excluded * which caught ** bold openers |
| 2026-08-26 12:36 | v1.4.0 — rebuild-index.sh: sort concepts and sub-bundles newest-first by mtime (matching skill index pattern) |
| 2026-07-09 02:09 | v1.3 — `rebuild-index.sh` now extracts sub-bundle descriptions from their `index.md` (first paragraph after heading), truncated to 120 chars |
| 2026-07-09 01:55 | v1.2 — Fixed default path to `~/.agents/knowledge/` (USER scope), removed obsolete `okf-bundle-merge` reference |
| 2026-06-25 23:20 | v1.0 — Initial skill |
