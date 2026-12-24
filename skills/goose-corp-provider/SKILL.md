---
name: goose-corp-provider
description: >
  configure goose corp, goose corp provider, corp model provider,
  rotate corp key, corp status
argument-hint: "setup | rotate-key | status | list-models"
metadata:
  author: agentfs
  version: "1.4.0"
  model-tier: T2
  tags: [goose, corp, custom-provider, redhat, model-service]
  related_skills: [goose-maas-provider, goose-litellm-provider, goose-skupper-provider]
user-invocable: true
disable-model-invocation: false
---

# Configure Goose with Red Hat Corp Model Service

Set up Goose to use the Red Hat Corp model service
(`models.corp.redhat.com`) as a custom provider. The service hosts
open-weight models (Granite, Qwen, DeepSeek, Nemotron, etc.) and
proxies external models (Claude, Gemini) behind a unified
OpenAI-compatible API with bearer-token authentication.

API keys expire on the date shown in the Corp portal (the key issued
2026-11-19 lasts 90 days, to 2027-02-17). This skill handles initial setup,
key rotation, model discovery, and status checks. The API key is
stored in GNOME Keyring via `goose configure` — it never enters a
goose session or touches a file under version control.

## Overview

| Property | Value |
|----------|-------|
| **Version** | 1.4.0 |
| **Trigger** | `hey configure goose corp`, `hey rotate corp key`, `hey corp status` |
| **Dependencies** | `goose`, `curl`, `jq`, `secret-tool`, `gdbus` (GNOME Keyring) |

## Specification

| ID | Capability | Verifiable By |
|:--:|-----------|---------------|
| S1 | Discover available models from Corp endpoint | `scripts/probe-models.sh` returns model list |
| S2 | Create custom_corp provider JSON and config.yaml entry | `scripts/setup.sh` writes files, `jq` validates JSON |
| S3 | Store API key securely in GNOME Keyring | `scripts/check-key.sh` confirms key presence |
| S4 | Validate API key against live endpoint | `scripts/test.sh` gets HTTP 200 on chat completion |
| S5 | Rotate API key without entering goose session | `scripts/store-key.sh` (user-run) stores new key |
| S6 | List currently configured models | `scripts/probe-models.sh` outputs model table |
| S7 | Keep CRC OLS `corp-models` on the same key | `store-key.sh` runs crc-ols `rotate-key.sh corp-models --from-keyring` when CRC is up; exit 5 if that sync fails; crc-ols `tests/key-sync.test.sh` S1–S6 |
| S8 | Detect drift between stored `custom_corp.json` and the live catalog (retired / new models, dead default) | `scripts/check-drift.sh` exit 0 in sync, 1 drift |

## Rules

Do NOT fabricate or invent command output, status, or results.
Every report MUST come from actual script or command execution.
If a command fails, report the actual error — do not guess.

Do NOT skip steps or combine multiple operations into one step.
Execute each step in order and verify before proceeding.

Do NOT ask the user for their API key in the goose session.
The key MUST be stored out-of-band via `goose configure` or
`store-key.sh`. Asking for the key in-session leaks it to
conversation history and the LLM provider.

## Prerequisites

- Goose installed (`goose` CLI or Goose Desktop)
- Network access to `https://models.corp.redhat.com` (Red Hat VPN)
- GNOME Keyring available (`secret-tool` command works)
- `jq` installed (`which jq`)

---

## Operation: `setup`

Full initial setup of the Corp provider for Goose.

### Step 1 — Verify Endpoint Connectivity

```bash
bash ~/.agents/skills/goose-corp-provider/scripts/probe-models.sh --check
```

Exit 0 means the endpoint is reachable. Exit 1 means network
failure — the user likely needs VPN.

### Step 2 — Discover Available Models

```bash
bash ~/.agents/skills/goose-corp-provider/scripts/probe-models.sh
```

Read the output. Present the model list to the user and confirm
which model to set as default. Recommend a chat-capable model
(not embedding or reranker models).

### Step 3 — Create Provider Configuration

Dry run first (Rule 7), then apply only if `DRY_RUN_RESULT=PENDING`:

```bash
bash ~/.agents/skills/goose-corp-provider/scripts/setup.sh --model MODEL_ID --dry-run
bash ~/.agents/skills/goose-corp-provider/scripts/setup.sh --model MODEL_ID
```

Replace `MODEL_ID` with the user's chosen default model.
`CONVERGED` → already configured, skip apply.

Apply behaviour (≥ 1.2.0):
- `custom_corp.json` is written atomically; an existing differing file is
  saved as `.bak.<STAMP>` first (`--force` skips the backup).
- `config.yaml`: timestamped backup, then a line-level insert of the 4-line
  `providers.custom_corp` entry at the end of the `providers:` block (or a
  new block). No YAML re-dump — comments and wrapping are preserved. A
  parsed-YAML post-check restores the backup on any other change.
- An existing `providers.custom_corp` entry is never modified (the script
  prints an info line if its model differs) — change models via
  `goose configure` or Goose Desktop.
- `GOOSE_CONFIG_DIR` overrides `~/.config/goose` (used for temp-dir tests).

### Step 4 — Store API Key (🔒 Out-of-Band Gate)

The API key must be stored outside this goose session.

**Agent action:** Instruct the user to open a **separate terminal**
and run:

    goose configure

Then select Configure Providers → Corp → enter the API key when
prompted.

**Gate condition:** User confirms they have completed the step.

**Verification:**

```bash
bash ~/.agents/skills/goose-corp-provider/scripts/check-key.sh
```

Exit 0 means the key is present. Exit 1 means the key was not
stored — repeat the gate.

### Step 5 — Validate End-to-End

```bash
bash ~/.agents/skills/goose-corp-provider/scripts/test.sh
```

Exit 0 means a chat completion succeeded. The Corp provider is
ready. Instruct the user to restart Goose to activate the new
provider.

---

## Operation: `rotate-key`

Keys expire on the date shown in the Corp portal. Rotation does not
require a goose session. goose's keyring is the source of truth for the
Corp key: `store-key.sh` also pushes the new key to CRC OpenShift
Lightspeed (`corp-models`) so both always use the same key.

### Step 1 — Instruct User to Rotate

**Agent action:** Instruct the user to run the following in a
**separate terminal** (not in this goose session):

    bash ~/.agents/skills/goose-corp-provider/scripts/store-key.sh --expires-at YYYY-MM-DD

`--expires-at` is the expiry shown in the Corp portal. The script prompts for the new key, validates it against the
Corp endpoint, and stores it in GNOME Keyring. It is the only
script in this skill that is interactive — it is designed to be
run directly by the user, never by the agent.

After storing, it syncs the key to CRC OLS (crc-ols `rotate-key.sh
corp-models --from-keyring`), which restarts `lightspeed-app-server`
when the key changed. CRC down → it prints the command to run later.
`--no-ols-sync` skips the OLS step.

**Gate condition:** User confirms the script exited successfully.
Exit 5 = stored for goose, but the OLS sync failed — run the printed
`rotate-key.sh` command (dry-run first) once the cause is fixed.

### Step 2 — Verify

```bash
bash ~/.agents/skills/goose-corp-provider/scripts/check-key.sh
```

```bash
bash ~/.agents/skills/goose-corp-provider/scripts/test.sh
```

Both must exit 0.

### Step 3 — Restart Goose

Instruct the user to restart Goose. It reads the key from the keyring
at startup, so a running session keeps using the old key.

---

## Operation: `status`

Quick health check of the Corp provider configuration.

### Step 1 — Run Status Checks

```bash
bash ~/.agents/skills/goose-corp-provider/scripts/check-key.sh
```

```bash
bash ~/.agents/skills/goose-corp-provider/scripts/test.sh
```

```bash
bash ~/.agents/skills/goose-corp-provider/scripts/check-drift.sh
```

Report results. If any fails, guide the user through the
appropriate fix (rotate-key for auth failures, setup for missing
config). `check-drift.sh` exit 1 = the stored model list is a stale
snapshot (setup.sh copies the catalog once; models get retired): re-run
`setup.sh --model <default> --dry-run`, then apply (JSON is backed up),
then restart goose. A dead **default** model needs `goose configure`
because setup.sh never modifies an existing config.yaml entry.

---

## Operation: `list-models`

### Step 1 — Query Available Models

```bash
bash ~/.agents/skills/goose-corp-provider/scripts/probe-models.sh
```

Present the model list to the user.

---

## Reference Configuration

### Custom Provider JSON

**File:** `~/.config/goose/custom_providers/custom_corp.json`

> ⚠️ **Use this exact schema.** Do NOT write from memory or
> improvise field names. The `setup.sh` script generates this
> file — do not create it manually.

### config.yaml Provider Entry

```yaml
providers:
  custom_corp:
    enabled: true
    model: <default-model>
    configured: true
```

---

## Output Contract

All scripts output structured diagnostics:
- `✅` prefix for success conditions
- `❌` prefix for failure conditions
- `⚠️` prefix for warnings
- Exit codes follow the Error Contract (0/1/2/3; `store-key.sh` adds 4 unreadable item, 5 OLS sync failed)

## Error Handling

| Script | Idempotent | On Failure |
|--------|:----------:|------------|
| `probe-models.sh` | ✅ (read-only) | Network error — check VPN. |
| `setup.sh` | ✅ | `--dry-run` writes nothing. Apply backs up `config.yaml` (and a differing JSON); post-check restores on unexpected change. Exit 1 if the model is not in the catalog. Safe to retry. |
| `check-key.sh` | ✅ (read-only) | Exit 1 key missing — run `store-key.sh` / `goose configure`. Exit 3 keyring locked/unavailable (checked over D-Bus, never prompts). Exit 4 goose item unreadable. |
| `check-drift.sh` | ✅ (read-only) | Exit 1 drift (lists retired/new models, flags a dead default) or endpoint unreachable — re-run `setup.sh` / check VPN. `--provider-file` compares another file (e.g. a `.bak`). |
| `test.sh` | ✅ (read-only) | Auth failure — rotate key. Network failure — check VPN. Exit 3 keyring locked. Key passed to curl via a 0600 header file, never argv. |
| `store-key.sh` | ✅ | User-run only. Refuses when the keyring is locked (exit 3) or the goose item is unreadable (exit 4) — never overwrites a map it could not read. Validates via header file before storing; re-reads the map before writing; verifies the new key is present and all other goose keys (e.g. `CUSTOM_MAAS_API_KEY`) survived. Restart Goose Desktop afterwards. |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `probe-models.sh` exit 1 "connection refused" | Not on VPN | Connect to Red Hat VPN |
| `check-key.sh` exit 1 "not found in keyring" | Key not stored | Run `goose configure` → Corp |
| `test.sh` exit 1 "HTTP 401" | Key expired or invalid | Run `store-key.sh` to rotate |
| `store-key.sh` exit 5 | Key stored for goose, OLS sync failed (validation, rollout) | Run the printed `rotate-key.sh corp-models --from-keyring` (dry-run first) |
| `ℹ️ CRC/OLS not reachable — OLS NOT synced` | CRC stopped when the key was stored | After `crcstart`: run the printed command; `crc status` shows `ols_corp_key_sync: different` until then |
| `test.sh` exit 1 "HTTP 403" | Key lacks permissions | Get a new key from the Corp portal |
| Corp not in `goose configure` menu | `custom_corp.json` missing | Re-run `setup.sh` |
| "missing required key CUSTOM_CORP_API_KEY" | Key not stored, or keyring locked when the provider was built | Unlock GNOME Keyring / store key, then restart Goose |
| 🔒 exit 3 from `check-key.sh` / `test.sh` / `store-key.sh` | GNOME Keyring locked or D-Bus unavailable | Unlock (Passwords and Keys → Login → Unlock, or log in) and re-run |
| Exit 4 "could not be read as JSON" | goose keyring item corrupt/unreadable | Scripts refuse to touch it; inspect in Passwords and Keys |
| Model returns empty response | Model not available/loaded | Try a different model from `probe-models.sh` |
| goose offers a model that fails (404 / not found), e.g. `Qwen3-14B` | `custom_corp.json` is a stale snapshot: the model was retired from the Corp endpoint | `check-drift.sh`, then re-run `setup.sh` (dry-run first) and restart goose |
| Model ids flip between dotted and dashed forms (`granite-4.1-8b` / `granite-4-1-8b`) across calls | Endpoint returns ~7 models under a random alias per call (even per backend) | Expected. `setup.sh` ≥ 1.2.0 compares with `.` == `-`; the stored JSON keeps whichever alias one call returned — either form works |

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
