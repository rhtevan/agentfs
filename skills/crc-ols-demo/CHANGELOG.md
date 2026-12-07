# crc-ols-demo Changelog

| Updated | Change |
|---------|--------|
| 2026-12-07 15:27 | v1.0.0 — crc-ols-demo: cache workload (CACHE_MAX_ENTRIES=0 → unbounded growth → OOMKilled); crc-ols-demo: cache grows ~4 MiB/s (OOM in ~30 s); crc-ols-demo: demo.sh stages prep/trigger/act2/dashboard-check/fix/rehearse/status/reset/teardown/walk/continue; crc-ols-demo: drop unused COO_NS; crc-ols-demo cache.py: drop duplicated 'cache' prefix in the entries log line; crc-ols-demo demo.sh: code-hash template annotation so cache.py changes roll the pod; crc-ols-demo demo.sh: status labels restarts/last termination, none when no termination; crc-ols-demo demo.sh: rehearse ACT knob captured before detect() overwrites ACT; crc-ols-demo SKILL.md: Lightspeed root-cause + dashboard demo (S1-S13, T1-T11); crc-ols-demo SKILL.md: exact knowledge references; crc-ols-demo SKILL.md: scripted Step 3 (reset/teardown), CNL wording; crc-ols-demo SKILL.md: S7 wording (active voice) |
