# Directory Update Log

## 2026-12-23 19:19
- Removed stale log.md.lock (locks now in /tmp/agentfs-locks-$UID, agentfs-setup f927358) (knowledge/goose-desktop-operations/log.md.lock)

## 2026-12-07 12:16
- Add missing OKF frontmatter (knowledge/goose-desktop-operations/plugin-registration-teardown.md)

## 2026-12-07 12:15
- Add missing OKF frontmatter (knowledge/goose-desktop-operations/reasoning-effort.md)
- Add missing OKF frontmatter (knowledge/goose-desktop-operations/plugin-registration-teardown.md)

## 2026-11-24 11:48
- New gotcha: project plugin registration persists in config.yaml after directory removal; test teardown (knowledge/goose-desktop-operations/plugin-registration-teardown.md)

## 2026-11-23 23:28
- New concept: reasoning effort gotcha (custom providers drop GOOSE_THINKING_EFFORT; medium 0/8 vs high 8/8 on R2) (knowledge/goose-desktop-operations/reasoning-effort.md)
- New concept: reasoning effort gotcha (custom providers drop GOOSE_THINKING_EFFORT; medium vs high R2 impact) (knowledge/goose-desktop-operations/reasoning-effort.md)

## 2026-08-26 12:07

- Created bundle: goose-desktop-operations
- Added toolshim-and-tool-calls.md — GOOSE_TOOLSHIM diagnostic, provider compatibility matrix, decision rule
- Added custom-provider-schema.md — 22-field schema reference, poison-JSON safeguard, three-layer defense
- Moved Incident 5 (GOOSE_TOOLSHIM Desktop hang) from skupper-vllm-deployment/agentfs-process-lessons.md to this bundle
