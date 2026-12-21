---
name: crc-ols
description: >
  install ols, list ols providers, add ols provider,
  switch ols provider, switch ols model, remove ols provider,
  rotate ols key, ols credential status, ols key sync
argument-hint: "install | list | add-provider | switch-provider PROVIDER MODEL | remove-provider PROVIDER | rotate-key PROVIDER"
metadata:
  author: agentfs
  version: "3.11.0"
  model-tier: T3
  tags: [openshift, crc, lightspeed, ols, llm, provider-management, credentials, rotation]
  related_skills: [gcp-vertex-models, goose-corp-provider, crc-ctl, skupper-model-provider]
user-invocable: true
disable-model-invocation: false
---

# OpenShift Lightspeed on CRC — Multi-Provider Management

Install OpenShift Lightspeed on an OpenShift Local (CRC) cluster, configure one or more LLM providers, switch between them, and apply CRC-specific tunings.


## Rules

Do NOT fabricate or invent command output, status, or results.
Every report MUST come from actual script or command execution.
If a command fails, report the actual error — do not guess.

Do NOT skip steps or combine multiple operations into one step.
Execute each step in order and verify before proceeding.

## Usage

| Operation | Script | Description |
|-----------|--------|-------------|
| `install` (or no args) | `scripts/install.sh [--dry-run]` | Install OLS operator, apply CRC fix, configure first provider, create OLSConfig. Idempotent; never mutates an existing OLSConfig |
| `list` | `scripts/list.sh` | Show all providers, models, active default, status, and credential health |
| `add-provider` | Prose (agent-orchestrated) | Add a provider: create secret, patch OLSConfig, verify rollout |
| `switch-provider` | `scripts/switch-provider.sh PROVIDER MODEL` | Switch active provider+model, wait for reconciliation, verify |
| `remove-provider` | `scripts/remove-provider.sh PROVIDER [--delete-secret]` | Remove a provider (cannot remove the active one — switch first) |
| `rotate ols key` | `scripts/rotate-key.sh corp-models [--from-keyring] [--expires-at YYYY-MM-DD] [--create] [--dry-run]` | Sync the Corp credential from goose's keyring (the source of truth): same key → labels only, no reload; different key → validate → write → reload → verify in-pod. `--expires-at` records the real expiry |
| `ols credential status` | `scripts/list.sh` | Credential age vs rotation policy + live in-pod auth probe per provider |
| `ols key sync` | `scripts/key-sync-state.sh [--secret NAME] [--context C]` | Read-only: prints `same` / `different` / `locked` / `no-key` / `no-secret` / `error` for goose keyring vs the OLS secret. No key output, no unlock prompt |

**Provider-Model relationship:** Each provider has one or more models.
OLS requires both `defaultProvider` and `defaultModel` to be set
together. Switching means selecting a provider AND one of its models
— you cannot switch to a model without specifying which provider
serves it.

---

## Prerequisites

- OpenShift Local (CRC) running (`crc status` shows Running) — verified on CRC 2.65.0 / OpenShift 5.0.0 with lightspeed-operator 2.0.1 (2026-11-23)
- Logged in as `kubeadmin` (`oc whoami` confirms)
- For each provider, appropriate credentials (see Provider Types Reference below)

---

## Operation: `install`

Full installation of the Lightspeed Operator and initial provider configuration.

**Use the script.** It performs every phase below, is idempotent, and refuses
to mutate an existing OLSConfig:

```bash
# ALWAYS dry-run first — it reports the delta and emits a result signal.
bash scripts/install.sh --dry-run --context crc-admin
#   DRY_RUN_RESULT=CONVERGED → already installed, nothing to do
#   DRY_RUN_RESULT=PENDING   → run again without --dry-run

bash scripts/install.sh --context crc-admin
```

The phases below document what the script does and how to perform each step by
hand when debugging a partial install.

### Phase 0 — Resolve provider settings (never hand-edit placeholders)

`install.sh` resolves the GCP project, location, model, and service-account key
from the **`gcp-vertex-models`** skill. Nothing is hardcoded and no placeholder
is ever sent to the cluster — the script aborts if one appears.

```bash
GVM=~/.agents/skills/gcp-vertex-models/scripts

# Model + region: highest-ranked AVAILABLE model (opus > sonnet > haiku, newest).
# Prints "<model> <region>" on stdout; diagnostics go to stderr.
read -r MODEL LOCATION < <(bash $GVM/models.sh default 2>/dev/null)

# Project: recorded by the last probe run.
PROJECT=$(bash $GVM/models.sh project)

# SA key: filters to type:service_account and rejects the default compute SA.
SA_KEY=$(bash $GVM/select-sa.sh --project "$PROJECT")

echo "$PROJECT / $LOCATION / $MODEL"
echo "$SA_KEY"
```

If the cache is missing or stale, refresh it first: `bash $GVM/probe-models.sh`.

> **Why not a placeholder:** the OLSConfig CRD does **not** validate `projectID`,
> `location`, or the model name. A placeholder produces a provider that reports
> `Ready` and then fails with a runtime 404 on the first query. `install.sh`
> rejects any value matching `YOUR_*`, `CHANGEME`, or `<...>`.

### Phase 1 — Install the Lightspeed Operator

#### Step 1: Create the namespace, OperatorGroup, and Subscription

```bash
oc apply -f - <<'EOF'
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-lightspeed
---
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: openshift-lightspeed-operator
  namespace: openshift-lightspeed
spec:
  targetNamespaces:
    - openshift-lightspeed
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: lightspeed-operator
  namespace: openshift-lightspeed
spec:
  channel: stable
  name: lightspeed-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  installPlanApproval: Automatic
EOF
```

#### Step 2: Wait for the operator to install

```bash
oc get csv -n openshift-lightspeed -w
```

Wait until the `PHASE` column shows `Succeeded`.

#### ⚠️ CRC Fix — Missing `metrics-client-ca` ConfigMap

Only when the CRC monitoring stack is disabled (the CRC default unless
`enable-cluster-monitoring` is true — `crc-post-setup-config` enables it, and
`install.sh` then reports `metrics-client-ca cm: present` and skips this fix).
Without it the operator crashes with:

```
ConfigMap "metrics-client-ca" not found in namespace "openshift-monitoring"
```

**Fix:** Create the missing ConfigMap manually by extracting the CA from the kube-apiserver:

```bash
# Extract the CA bundle
oc get configmap client-ca -n openshift-kube-apiserver \
  -o jsonpath='{.data.ca-bundle\.crt}' > /tmp/client-ca-bundle.crt

# Create the missing ConfigMap (key MUST be 'client-ca.crt', not 'ca-bundle.crt')
oc create configmap metrics-client-ca \
  --from-file=client-ca.crt=/tmp/client-ca-bundle.crt \
  -n openshift-monitoring
```

> **Critical:** The key name must be exactly `client-ca.crt`. Using a different key name (e.g., `ca-bundle.crt`) will cause the operator to remain stuck.

After creating the ConfigMap, the operator pod should start. Verify:

```bash
oc get csv -n openshift-lightspeed
# PHASE should show Succeeded
```

### Phase 2 — Configure LLM Credentials

See [Provider Types Reference](#provider-types-reference) below for the credential format required by each provider type.

**Example — Google Vertex AI Anthropic:**

First, select the correct SA key (rejects the default compute SA automatically).
Use the `$PROJECT` resolved in [Phase 0](#phase-0--resolve-provider-settings-never-hand-edit-placeholders) —
passing a literal placeholder silently disables the `--project` filter:
```bash
SA_KEY=$(bash ~/.agents/skills/gcp-vertex-models/scripts/select-sa.sh \
  --project "$PROJECT")
```

Then create the secret using the selected key:
```bash
oc create secret generic llmcreds \
  --from-file=gcp-service-account.json="$SA_KEY" \
  -n openshift-lightspeed
```

> **Tip — Choosing the right GCP service account:**
> If a dedicated service account (e.g., `vertex-ai-sa`) returns permission errors like
> `"Permission 'aiplatform.endpoints.predict' denied"`, fix the SA's IAM permissions —
> do **not** fall back to the Compute Engine default service account (it holds
> `roles/editor`, which is over-privileged for Vertex AI workloads). Grant the
> dedicated SA the required role and verify:
> ```bash
> # Grant the role (if not already)
> gcloud projects add-iam-policy-binding YOUR_PROJECT \
>   --member="serviceAccount:YOUR_SA_EMAIL" \
>   --role="roles/aiplatform.user"
>
> # Test access
> curl -s -X POST \
>   "https://aiplatform.googleapis.com/v1/projects/YOUR_PROJECT/locations/YOUR_LOCATION/publishers/anthropic/models/YOUR_MODEL:rawPredict" \
>   -H "Authorization: Bearer $(gcloud auth print-access-token --impersonate-service-account=YOUR_SA_EMAIL)" \
>   -H "Content-Type: application/json" \
>   -d '{"anthropic_version":"vertex-2023-10-16","messages":[{"role":"user","content":"hello"}],"max_tokens":50}'
> ```

### Phase 3 — Create the OLSConfig Custom Resource

Uses `$PROJECT`, `$LOCATION`, and `$MODEL` from
[Phase 0](#phase-0--resolve-provider-settings-never-hand-edit-placeholders).
Note the heredoc is **unquoted** (`<<EOF`) so the variables expand:

```bash
oc apply -f - <<EOF
apiVersion: ols.openshift.io/v1alpha1
kind: OLSConfig
metadata:
  name: cluster
spec:
  llm:
    providers:
    - name: google-anthropic
      type: google_vertex_anthropic
      credentialsSecretRef:
        name: llmcreds
      credentialKey: gcp-service-account.json
      googleVertexAnthropicConfig:
        projectID: $PROJECT
        location: $LOCATION
      models:
      - name: $MODEL
        parameters:
          maxTokensForResponse: 16384
          toolBudgetRatio: 0.3
  ols:
    defaultModel: $MODEL
    defaultProvider: google-anthropic
    maxIterations: 20
EOF
```

> **Important — `maxIterations: 20`:** This is a required tuning for the Vertex AI Anthropic provider. See [Tunings](#tunings-for-vertex-ai-anthropic-provider) below.
>
> **Important — `maxTokensForResponse: 16384` + `toolBudgetRatio: 0.3`:** Without the cap, the service default of 4096 makes large prompts return empty answers. Without the lower ratio, the cap shrinks the prompt budget to 47616, and long chats fail with 413 "Prompt is too long". See [Tuning: maxTokensForResponse](#tuning-maxtokensforresponse).

### Phase 4 — Verify deployment

```bash
# Wait for all pods to be Ready
oc get pods -n openshift-lightspeed -w

# Check OLSConfig status
oc get olsconfig cluster -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}'
# Should return: True

# Test health
oc exec deployment/lightspeed-app-server -n openshift-lightspeed \
  -c lightspeed-service-api -- curl -s http://localhost:8443/healthz -k
# Should return: {"alive":true}
```

### Phase 5 — Trust a private CA (only for providers behind an internal CA)

Skip this phase unless a provider endpoint is served by a certificate your
cluster does not already trust (typical for corporate-internal model
endpoints). Symptom: the app-server can resolve and reach the host, but TLS
verification fails.

**Diagnose first — confirm it is CA trust and not network:**

```bash
# Without -k: expect HTTP=000 and "exit code 60" (certificate verify failed)
oc exec deployment/lightspeed-app-server -n openshift-lightspeed \
  -c lightspeed-service-api -- \
  curl -s -o /dev/null -w 'HTTP=%{http_code}\n' --connect-timeout 10 \
  https://YOUR_PROVIDER_HOST/v1/models

# With -k: HTTP=200 proves the endpoint is reachable and only trust is missing
oc exec deployment/lightspeed-app-server -n openshift-lightspeed \
  -c lightspeed-service-api -- \
  curl -sk -o /dev/null -w 'HTTP=%{http_code}\n' --connect-timeout 10 \
  https://YOUR_PROVIDER_HOST/v1/models
```

**Identify the root CA that validates the chain.** Do not guess — test each
candidate anchor until one verifies:

```bash
openssl s_client -connect YOUR_PROVIDER_HOST:443 -showcerts </dev/null 2>/dev/null \
  | openssl x509 -noout -issuer

for ca in /etc/pki/ca-trust/source/anchors/*.pem; do
  if openssl s_client -connect YOUR_PROVIDER_HOST:443 -CAfile "$ca" \
       </dev/null 2>/dev/null | grep -q 'Verify return code: 0'; then
    echo "ANCHOR: $ca"
  fi
done
```

**Apply the anchor.** The ConfigMap key MUST be `ca.crt`.

```bash
oc create configmap corp-ca \
  --from-file=ca.crt=/path/to/your-root-ca.pem \
  -n openshift-lightspeed

oc patch olsconfig cluster --type=merge \
  -p '{"spec":{"ols":{"additionalCAConfigMapRef":{"name":"corp-ca"}}}}'

oc rollout status deployment/lightspeed-app-server -n openshift-lightspeed --timeout=240s
```

> **`additionalCAConfigMapRef` MERGES — it does not replace.**
> The operator mounts your ConfigMap as a *separate* `additional-ca` volume at
> `/etc/certs/ols-additional-ca`, leaving the existing `openshift-ca` volume
> (backed by `kube-root-ca.crt`) untouched. An init step concatenates both into
> `/etc/certs/cert-bundle/ols.pem`, which `SSL_CERT_FILE` points at.
> **Put ONLY your private root CA in the ConfigMap.** Adding the cluster certs
> "to be safe" silently duplicates them in the merged bundle.

**Verify — the certificate count must rise by exactly the number you added:**

```bash
oc exec deployment/lightspeed-app-server -n openshift-lightspeed \
  -c lightspeed-service-api -- bash -c '
    echo -n "merged bundle: "; grep -c "BEGIN CERTIFICATE" /etc/certs/cert-bundle/ols.pem
    echo -n "provider TLS:  HTTP="
    curl -s -o /dev/null -w "%{http_code}" --connect-timeout 10 \
      https://YOUR_PROVIDER_HOST/v1/models; echo
    echo -n "cluster API:   HTTP="
    curl -s -o /dev/null -w "%{http_code}" --connect-timeout 5 \
      https://kubernetes.default.svc/version; echo'
```

Both `HTTP=200`. The cluster API check is a regression guard: it proves the
merge did not displace the cluster's own trust anchors.

**Rollback:**

```bash
oc patch olsconfig cluster --type=json \
  -p '[{"op":"remove","path":"/spec/ols/additionalCAConfigMapRef"}]'
```

---

## Operation: `add-provider`

Add an additional LLM provider to an existing OpenShift Lightspeed deployment.

**Use the script.** It performs all five steps below, guards against the two
failure modes that break the app-server (shared secret, wrong model name), and
is idempotent:

```bash
bash scripts/add-provider.sh NAME --type TYPE --model MODEL --url URL \
  [--from-keyring] [--set-default] --dry-run --context crc-admin
#   DRY_RUN_RESULT=CONVERGED → provider already exists
#   DRY_RUN_RESULT=PENDING   → re-run without --dry-run
```

Worked example (an openai-compatible endpoint whose key is in the keyring):

```bash
bash scripts/add-provider.sh corp-models \
  --type openai \
  --url https://models.corp.redhat.com/oai/v1 \
  --model Qwen3.8-27B-FP8 \
  --from-keyring --set-default --context crc-admin
```

The steps below document what the script does, for manual debugging.

### Step 1: Identify the provider type

```bash
bash scripts/add-provider.sh --help
```

Ask the user for:
- **Provider type** — one of: `openai`, `google_vertex_anthropic`, `azure_openai`, `watsonx`, `bam`
- **Provider name** — a unique identifier (e.g., `maas-litellm`, `my-openai`)
- **URL** — required for `openai` type (the base API URL, e.g., `https://api.openai.com/v1`)
- **Models** — list of model names to configure
- **Credentials** — API key or service account key

### Step 2: Create the credentials secret

Create a **separate** secret for the new provider (do NOT modify existing secrets).

**Preferred — scripted.** `rotate-key.sh` validates the key against the live
endpoint *before* writing, so a bad key never reaches the cluster. The key flows
keyring/prompt → `mktemp` (mode 600) → `oc` → `shred`, and is never printed:

```bash
# Key already in GNOME Keyring (stored by goose-corp-provider/scripts/store-key.sh):
bash scripts/rotate-key.sh corp-models --from-keyring --create --context crc-admin

# Otherwise prompt (no echo, not stored in shell history):
bash scripts/rotate-key.sh corp-models --create --context crc-admin
```

The provider must already be in the OLSConfig — `rotate-key.sh` resolves the
secret name, credential key, URL, and model from the CRD rather than taking
them as arguments. `add-provider.sh --from-keyring` sequences this for you.

> **`rotate-key.sh` is scoped to `corp-models`.**
> It is the only OLS provider on a key-rotation cycle (Corp sets the expiry
> date — the key issued 2026-11-19 expires 2027-02-17, 90 days). Any other provider name exits 1 with guidance. This is deliberate:
> rotating a provider that is *not* on a cycle replaces a working credential
> with a typed string.
>
> | Provider | Credential | Rotation |
> |----------|-----------|----------|
> | `corp-models` | bearer token, GNOME Keyring | ✅ expiry from the Corp portal (`--expires-at`) — this script |
> | `google-anthropic` | GCP service-account JSON | ❌ re-issue in IAM, then `oc set data --from-file` |
> | `skupper-model-*` | lab tokens | ❌ no cycle |
>
> **Goose's keyring is the source of truth (3.11.0).** OLS `corp-models`
> always uses the same key as goose's `custom_corp` provider:
>
> | Path | What happens |
> |------|--------------|
> | `goose-corp-provider/scripts/store-key.sh [--expires-at D]` (user, terminal) | Stores the key for goose, then runs `rotate-key.sh corp-models --from-keyring` if CRC is up. CRC down → prints the command to run later |
> | `rotate-key.sh corp-models --from-keyring` | `key-sync-state.sh` compares the keys. **Same:** only `--expires-at`/`--rotation-days` labels change; no key write, no `rotated-at` reset, no app-server restart. **Different:** full rotation, whatever the age |
> | `list.sh` | `Sync:` line for `corp-models`; `Age:` counts down to `crc-ols/expires-at` when set |
> | `crc status` | `ols_corp_key_sync: same / different` and the expiry reminder |
>
> `crc-ols/expires-at` (YYYY-MM-DD, from the Corp portal) beats the
> `rotation-days` estimate everywhere. A rotation without `--expires-at`
> **removes** the old date, because it belonged to the old key.
>
> `--force-unmanaged-provider` bypasses the name check for a genuinely new
> bearer-token provider; `add-provider.sh` passes it when creating a secret
> that does not yet exist. The provider-**type** guard still applies and
> cannot be bypassed.
>
> **Want a countdown on a credential this script will not rotate?** Use
> `--stamp-only`, which sets `crc-ols/rotation-days` and/or `crc-ols/expires-at` and nothing else —
> no credential write, no reload, allowed on any provider:
>
> ```bash
> bash scripts/rotate-key.sh google-anthropic --stamp-only --rotation-days 365 --context crc-admin
> ```
>
> It deliberately leaves `crc-ols/rotated-at` unset. Stamping `rotated-at=now`
> on a credential that is months old would reset its apparent age and hide
> exactly what the countdown exists to surface; `list.sh` and `crc status`
> fall back to `creationTimestamp` instead. The reminder then points at the
> provider rather than at `rotate-key.sh`.

The manual equivalent is below.

**⚠️ Security: Never pass API keys as command-line arguments or paste them into an AI chat session.** Use the file-based approach below to avoid keys leaking into shell history, process listings, or conversation logs.

**For OpenAI-compatible providers (including MaaS/LiteLLM):**

The user should run these commands themselves in a terminal:
```bash
# Write the API key to a temporary file (no trailing newline)
echo -n 'PASTE_YOUR_API_KEY_HERE' > /tmp/llm-key.txt

# Create the secret from the file
oc create secret generic NEW_SECRET_NAME \
  --from-file=apitoken=/tmp/llm-key.txt \
  -n openshift-lightspeed

# Remove the temporary file immediately
rm /tmp/llm-key.txt
```

> **Why file-based?** Using `--from-literal=` can introduce trailing whitespace/newline issues and exposes the key in shell history and `/proc` process listings. The file-based approach (`--from-file=`) avoids both problems.

> **Note on credential key naming:** The `credentialKey` field in the OLSConfig tells the operator which key to read from the secret. The default is `apitoken` if not specified. Use a clear key name and reference it in the OLSConfig.

**For Google Vertex AI Anthropic:**
```bash
oc create secret generic NEW_SECRET_NAME \
  --from-file=gcp-service-account.json=/path/to/your-sa-key.json \
  -n openshift-lightspeed
```

> **Troubleshooting 401 errors:** If the health check fails with `401 Unauthorized` after creating the secret, the most common cause is extra whitespace or newline characters in the key. Delete the secret (`oc delete secret NAME -n openshift-lightspeed`) and recreate it using the file-based approach above, ensuring `echo -n` (no trailing newline) is used.

### Step 3: Get the current providers configuration

```bash
oc get olsconfig cluster -o jsonpath='{.spec.llm.providers[*].name}'

# Or let the script check for you — it exits CONVERGED if the name is taken
# and fails fast if the secret name collides with another provider:
bash scripts/add-provider.sh NAME --type TYPE --model MODEL --url URL --dry-run
```

This shows existing provider names to avoid conflicts.

### Step 4: Patch the OLSConfig to add the new provider

Use a JSON patch to append the new provider to the existing providers array.
`add-provider.sh` builds this patch for you and backs up the OLSConfig first:

```bash
bash scripts/add-provider.sh NAME --type TYPE --model MODEL --url URL --context crc-admin
```

The hand-written equivalent:

**Example — Adding an OpenAI-compatible provider:**
```bash
oc patch olsconfig cluster --type=json -p '[
  {
    "op": "add",
    "path": "/spec/llm/providers/-",
    "value": {
      "name": "PROVIDER_NAME",
      "type": "openai",
      "url": "PROVIDER_URL",
      "credentialsSecretRef": {
        "name": "NEW_SECRET_NAME"
      },
      "credentialKey": "apitoken",
      "models": [
        {"name": "MODEL_1"},
        {"name": "MODEL_2"}
      ]
    }
  }
]'
```

**Example — Adding a Google Vertex AI Anthropic provider:**
```bash
oc patch olsconfig cluster --type=json -p '[
  {
    "op": "add",
    "path": "/spec/llm/providers/-",
    "value": {
      "name": "PROVIDER_NAME",
      "type": "google_vertex_anthropic",
      "credentialsSecretRef": {
        "name": "NEW_SECRET_NAME"
      },
      "credentialKey": "gcp-service-account.json",
      "googleVertexAnthropicConfig": {
        "projectID": "YOUR_GCP_PROJECT",
        "location": "YOUR_LOCATION"
      },
      "models": [
        {"name": "MODEL_NAME"}
      ]
    }
  }
]'
```

### Step 5: Verify the provider was added

```bash
# Scripted: providers, models, default, status, and credential health
bash scripts/list.sh --context crc-admin
```

```bash
# List all providers
oc get olsconfig cluster -o jsonpath='{range .spec.llm.providers[*]}{.name}{"\t"}{.type}{"\t"}{range .models[*]}{.name}{", "}{end}{"\n"}{end}'

# Wait for pods to restart and stabilize
oc get pods -n openshift-lightspeed -w

# Check overall status
oc get olsconfig cluster -o jsonpath='{.status.overallStatus}'
# Should return: Ready
```

---

## Operation: `list`

```bash
bash ~/.agents/skills/crc-ols/scripts/list.sh --context crc-admin
```

Shows all configured providers with type, URL, secret, models, the
active default provider+model, and overall OLS status.

For Skupper-backed providers (URLs containing `listener-`), the
script also probes the live `/v1/models` endpoint via the CRC router
pod and compares against the configured model names. Possible results:

| Status | Meaning |
|:------:|---------|
| ✅ Live | Configured model matches what the backend serves |
| ❌ MISMATCH | Configured model not found — wrong profile or model name |
| ⚠️ UNREACHABLE | Backend not responding — VAN down or model stopped |

---

## Operation: `switch-provider`

Switch the active provider and its model. Both PROVIDER and MODEL
are required — models belong to providers.

```bash
bash ~/.agents/skills/crc-ols/scripts/switch-provider.sh PROVIDER MODEL --context crc-admin
```

The script validates the provider and model, patches `defaultProvider`
and `defaultModel`, then waits (up to `SWITCH_TIMEOUT`, default 240 s) until:

1. OLSConfig `ApiReady=True` with `observedGeneration` ≥ the new generation and `overallStatus=Ready`.
   The status is usually already `Ready` before the patch, so a plain `Ready` check proves nothing.
2. `deploy/lightspeed-app-server` finishes its rollout, when the operator changed it. Otherwise it reports "no rollout needed".

Read the `Rollout:` line and the last line. `✅ Switch complete` (exit 0) means OLS serves the new pair.
`❌ … not confirmed serving it` (exit 1) means the spec changed but the service did not confirm it. Re-run the script to re-check. Do NOT report success.

To see available providers and their models first, run `list`.

---

## Operation: `remove-provider`

Remove a provider from OLSConfig. Cannot remove the active default —
switch to another provider first.

```bash
bash ~/.agents/skills/crc-ols/scripts/remove-provider.sh PROVIDER --context crc-admin
# With secret cleanup:
bash ~/.agents/skills/crc-ols/scripts/remove-provider.sh PROVIDER --delete-secret --context crc-admin
```

The script finds the provider's index, verifies it's not the default,
removes it via JSON patch, and optionally deletes the credentials secret.

---

## Provider Types Reference

| Type | `type` value | URL Required | Credential Format | Extra Config |
|------|-------------|-------------|-------------------|-------------|
| OpenAI / OpenAI-compatible (LiteLLM, MaaS, vLLM) | `openai` | ✅ Yes | API key in secret (`--from-file=apitoken=FILE`) | None |
| Self-hosted via Skupper (Granite, vLLM) | `openai` | ✅ Yes (in-cluster) | Dummy key (`no-key-required`) | Requires `skupper-model-provider` VAN running |
| Google Vertex AI Anthropic | `google_vertex_anthropic` | ❌ No | GCP SA key JSON (`--from-file=gcp-service-account.json=FILE`) | `googleVertexAnthropicConfig` (projectID, location) |
| Azure OpenAI | `azure_openai` | ✅ Yes | API key in secret | `azureOpenAIConfig` |
| WatsonX | `watsonx` | ✅ Yes | API key in secret | None |
| BAM | `bam` | ✅ Yes | API key in secret | None |

### Credential Security Notes

- **Never commit credentials** to version control — this skill uses placeholder values only
- Each provider should use a **separate secret** for isolation
- Secret names should be descriptive (e.g., `llmcreds`, `maas-llmcreds`)
- The `credentialKey` in OLSConfig must match the key name used when creating the secret

### Self-Hosted Models via Skupper

Models served by `hosted-model-ctl` on remote GPU hosts can be exposed to the CRC cluster through the Skupper VAN (managed by `skupper-model-provider`). These appear as in-cluster OpenAI-compatible endpoints.

**How it works:**
1. `skupper-model-provider` creates a Listener + Service inside the CRC namespace (e.g., `listener-model-api-rhel-ai.model-provider-crc:9000`)
2. Traffic is routed over the Skupper link to the remote host's model container
3. OLS connects to this in-cluster service as an `openai` type provider

**Naming convention:** Use `skupper-model-<host>` (e.g., `skupper-model-rhel`,
`skupper-model-rhtevan`). Each provider needs its own credentials secret —
two providers sharing the same `credentialsSecretRef` causes a Kubernetes
duplicate volume mount error.

**Setup pattern** (verified 2026-11-23 with rhtevan-work `g3b-16k`):
```bash
# Model ID exactly as the backend reports it — query it from inside the cluster
oc exec deployment/lightspeed-app-server -n openshift-lightspeed -c lightspeed-service-api -- \
  curl -s http://listener-model-api-rhtevan-work.model-provider-crc:9000/v1/models

# --dummy-key creates skupper-model-rhtevan-llmcreds (apitoken=no-key-required)
# BEFORE patching the provider in. Dry-run first (Rule 7).
bash scripts/add-provider.sh skupper-model-rhtevan --type openai \
  --url http://listener-model-api-rhtevan-work.model-provider-crc:9000/v1 \
  --model /models/granite-4.1-3b-Q4_K_M.gguf --dummy-key --dry-run --context crc-admin
```

**Small llama.cpp models under OLS — what to expect:** OLS sends every
openshift-mcp-server tool definition with every request (34 tools ≈ 11.7K
tokens). With `g3b-16k` a single question works (HTTP 200, real tool call,
~20–50 s) but peaks at ~14K of 16K tokens, so long chats overflow, and a 3B
model can answer wrongly. Do **not** set `contextWindowSize: 16384` — OLS then
rejects every request with HTTP 413 (`Tool definitions (11749 tokens) … exceed
prompt budget`). Keep a cloud provider as the default.

**Dependencies:** Requires `skupper-model-provider` VAN to be running
(`start skupper`) and a model started via `hosted-model-ctl` on the target host.

---

## Tunings for Vertex AI Anthropic Provider

### Tuning: maxIterations

**Problem:** When `maxIterations` is set to the default of `5`, and the model uses tools through all 5 iterations, the OLS code enters a "final round" path that passes `tool_choice="none"` to the LLM. This parameter is valid for OpenAI but **incompatible with the Anthropic API via Vertex AI**. The Anthropic SDK interprets the string `"none"` as a tool name and returns:

```
Tool 'none' not found in provided tools
```

**Symptoms:**
- Simple queries (e.g., "hello") work fine — they finish without using tools and never hit the final round
- Complex cluster-related queries fail with: `[LLM Backend] An error occurred during LLM invocation`
- Logs show the model successfully completes 4 tool iterations, then crashes on the 5th

**Root cause:** In `llm_execution_agent.py`, the final-round code path:
```python
# is_final_round = True when i == max_rounds
llm = self.bare_llm.bind_tools(tools_map, tool_choice="none")
```
The `langchain-google-vertexai` adapter passes `tool_choice="none"` unmodified to the Anthropic SDK, which expects object format (`{"type": "auto"}`) not string format.

**Fix:** Set `maxIterations` to a high value (e.g., `20`) so the model naturally finishes its tool loop before the forced final round:

```bash
oc patch olsconfig cluster --type=merge -p '{"spec":{"ols":{"maxIterations": 20}}}'
```

With `maxIterations: 20`, the model will finish with `model_finished_without_tools` at around iteration 5–6 and never encounter the buggy `tool_choice="none"` final-round code path.

### Tuning: maxTokensForResponse

**Problem:** When `maxTokensForResponse` is unset, the service sends `max_tokens: 4096` to Vertex (`DEFAULT_MAX_TOKENS_FOR_RESPONSE`). The CRD docs say the default is 2048, but the operator omits the field, so the service default applies. With Opus models and large prompts (for example, "validate the following <multi-page design doc>"), the first round hits the cap before it emits any text or tool call. OLS then stores an **empty answer** and reports no error.

**Symptoms:**
- The console chat shows an endless spinner or a blank answer. Small queries in a fresh chat still work.
- The failing round always takes about 42–45 seconds, which is how long Opus takes to stream about 4,096 tokens.
- Logs: `Tool loop iteration 1/20 outcome=model_finished_without_tools ... ai_rounds=0`, then `Storing conversation history`.
- Audit span `request.completed` has `total_output_tokens` = `0`, and no error status.
- Follow-ups in the same conversation also come back empty (even "hello"), because the large document stays in the history.
- OLS does not log Anthropic's `stop_reason`, so the logs never say "max_tokens".

**Fix:** Set the cap per model, at provider index 0 for `google-anthropic`. This rolls the app-server pod, which cancels any in-flight chat.

```bash
oc patch olsconfig cluster --type=json -p '[
 {"op":"test","path":"/spec/llm/providers/0/name","value":"google-anthropic"},
 {"op":"add","path":"/spec/llm/providers/0/models/0/parameters/maxTokensForResponse","value":16384}]'
# verify: the generated config shows the new cap
oc get cm olsconfig -n openshift-lightspeed -o jsonpath='{.data.olsconfig\.yaml}' | grep max_tokens_for_response
```

**Why 16384 and not higher** (from OLS 2.0.2 code):
- **Hard limit:** `maxTokensForResponse + context_window × toolBudgetRatio` must stay below `context_window`. With the defaults (128000 × 0.5), the cap must be ≤ 63999, or the config fails validation.
- **Round timeout:** `TOOL_CALL_ROUND_TIMEOUT = 300`s. At about 70–95 tokens per second, one round can produce only about 21–28k tokens. Above that, long answers end with "I could not complete this request in time" instead.
- **Anthropic SDK guard:** non-streaming calls with `max_tokens > 21333` raise `ValueError`. OLS calls the same model without streaming for the tool-result classifier and the history summarizer. It is unconfirmed whether those calls inherit this cap.
- **Prompt budget (the one that bites):** the cap and the tool-result reserve are *both* subtracted from the window before the prompt is counted. `prompt_budget = context_window − maxTokensForResponse − context_window × toolBudgetRatio`. The prompt includes the question, history and tool definitions (about 18k tokens with the openshift, korrel8r and cluster-health MCP servers). With 16384 and the default ratio of 0.5, the budget is only **47616** tokens. Raising the cap therefore requires lowering `toolBudgetRatio` (see below).
- **Safe range:** 16384–20000, together with `toolBudgetRatio: 0.3`.

#### Companion setting: `toolBudgetRatio: 0.3`

**Problem:** After raising the cap to 16384 with the default ratio of 0.5, a long conversation fails with a **413** before any LLM call:

```
ERROR: Prompt is too long: Tool definitions (18015 tokens) with current request (33464 tokens) exceed prompt budget (47616 tokens)
```

Splitting a large document across several messages makes this worse, because every part stays in the history.

**Fix:** Lower the tool-result reserve. Tool results on CRC peaked at about 19k tokens, so a reserve of 38400 still leaves about 2× headroom.

```bash
oc patch olsconfig cluster --type=json -p '[
 {"op":"test","path":"/spec/llm/providers/0/name","value":"google-anthropic"},
 {"op":"replace","path":"/spec/llm/providers/0/models/0/parameters/toolBudgetRatio","value":0.3}]'
```

| Setting | Tool reserve | Prompt budget |
|---|---|---|
| cap 4096, ratio 0.5 (defaults) | 64000 | 59904 |
| cap 16384, ratio 0.5 | 64000 | **47616** (413 errors) |
| **cap 16384, ratio 0.3** | 38400 | **73216** |

**Not this setting: "Unprocessable Entity" (422).** The console shows this when a single message exceeds **32000 characters** (`LLMRequest.query = Field(max_length=32_000)`, hardcoded). The request is rejected before processing, so nothing is logged. No OLSConfig setting changes this limit. Trim the message (`wc -m`).

**Verified (2026-12-14, CRC, OCP 5.0.0, operator 2.0.2, `claude-opus-5-5`):**
- **At 4096:** the same OPP validation prompt came back empty 2 out of 2 times.
- **At 16384:** Vertex received `max_tokens: 16384` (seen in DEBUG). Round 1 ran 66 seconds, then made tool calls. The request finished with 4 rounds and **1669 output tokens** in 115 seconds.

- **At 16384 with ratio 0.5:** the 4th message in a long chat failed with the 413 above. After switching to ratio 0.3, the config validated and the app-server rolled out cleanly.

> **Note:** Since v3.10.3, `install.sh` and the Phase 3 heredoc set `maxTokensForResponse: 16384` when they create the OLSConfig. Since v3.10.4, they also set `toolBudgetRatio: 0.3`. A cluster installed earlier, or one where the OLSConfig already existed (install skips the create), still needs both patches above.

### Tuning: introspectionEnabled (Optional)

If you do **not** want Lightspeed to interact with the hosting cluster at all (pure documentation Q&A mode), you can disable the built-in MCP server:

```bash
oc patch olsconfig cluster --type=merge -p '{"spec":{"ols":{"introspectionEnabled": false}}}'
```

This removes the `openshift-mcp-server` sidecar container entirely. To re-enable:

```bash
oc patch olsconfig cluster --type=merge -p '{"spec":{"ols":{"introspectionEnabled": true}}}'
```

> **Note:** The field `clusterInteraction.enabled` does NOT exist in the CRD and will be silently ignored. The correct field is `introspectionEnabled`.

---

## Verification

After completing any operation, verify through the OpenShift web console:

1. Open the OpenShift web console
2. Click the Lightspeed chat icon (bottom-right)
3. Test a simple query: `hello` — should respond immediately
4. Test a cluster query: `list all pods in the openshift-lightspeed namespace` — should use MCP tools and return pod information
5. If the cluster query works without the `[LLM Backend]` error, the configuration is correct

## Quick Reference

| Setting | Default | Recommended for Vertex AI | Purpose |
|---|---|---|---|
| `maxIterations` | `5` | `20` | Avoid `tool_choice="none"` bug on final round |
| `maxTokensForResponse` (model) | `4096` (service) | `16384` | Avoid empty answers on large prompts |
| `toolBudgetRatio` (model) | `0.5` | `0.3` | Keep the prompt budget at 73216 with the 16384 cap (avoid 413 "Prompt is too long") |
| `introspectionEnabled` | `true` (omitted) | `true` or `false` | Enable/disable cluster MCP server |
| Secret key name | — | `gcp-service-account.json` | Must match `credentialKey` in OLSConfig |
| ConfigMap key (CRC fix) | — | `client-ca.crt` | Must be this exact key name, not `ca-bundle.crt` |


## Gotchas

| Issue | Root Cause | Fix |
|-------|-----------|-----|
| `metrics-client-ca` ConfigMap not found | CRC monitoring stack disabled (not the case after `crc-post-setup-config`) | Create manually from kube-apiserver CA; key MUST be `client-ca.crt` (not `ca-bundle.crt`) |
| 401 Unauthorized after secret creation | Whitespace/newline in API key via `--from-literal` | Use `echo -n` + `--from-file=` approach |
| Duplicate volume mount error | Two providers sharing the same `credentialsSecretRef` | Each provider MUST use a separate secret |
| `tool_choice="none"` error (Vertex AI) | OLS final-round code sends `tool_choice="none"` incompatible with Anthropic SDK | Set `maxIterations: 20` to avoid the final-round code path |
| HTTP 400 "failed to parse grammar" (llama.cpp provider) | llama.cpp turns tool JSON schemas into a GBNF grammar and, before PR #26939 (e.g. b9994), copies regex shorthands (`\d` `\w` `\s` `\/`) in a `pattern` verbatim → `unknown escape`. openshift-mcp-server's Prometheus tools use `^\d+[smhdwy]$`, so **every** OLS request fails. Goose works because its tools have no `pattern` | Upgrade llama.cpp to ≥ b12648 (hosted-model-ctl 7.16.0 pins it) — unsupported patterns fall back to any-string with a WARNING. Do NOT use `introspectionEnabled: false` as the fix: it is global and removes tools from every provider |
| HTTP 413 "Prompt is too long" for a llama.cpp provider | `contextWindowSize: 16384` makes OLS budget the ~11.7K tokens of tool definitions against what is left after the response reserve | Leave `contextWindowSize` unset for 16K models (the real prompt ~14K fits llama.cpp's 16384); for real headroom use a ≥32K model |
| `install.sh` prints `rollout … not complete` right after install | The operator creates `lightspeed-app-server` only after reconciling OLSConfig; the old wait ran before the deployment existed | Fixed in 3.9.0 (waits for the deployment first). Earlier: `oc rollout status deploy/lightspeed-app-server -n openshift-lightspeed` |
| `clusterInteraction.enabled` silently ignored | Field does NOT exist in the CRD | Use `introspectionEnabled` instead |
| `defaultModel` mismatch goes undetected | OLSConfig CRD does not validate model exists under the provider — mismatch causes runtime 404 | `switch-provider.sh` validates model exists under provider before patching |
| Provider unreachable: in-pod `curl` → `HTTP=000`, `exit code 60` | Provider served by a private/corporate CA absent from the cluster trust bundle. `curl -k` → 200 confirms it is trust, not network | Add the root CA via `spec.ols.additionalCAConfigMapRef` — see [Phase 5](#phase-5--trust-a-private-ca-only-for-providers-behind-an-internal-ca) |
| Rotation backup leaks the old key | `rotate-key.sh` writes `/tmp/<secret>.bak.<ts>.yaml` (mode 600) containing the PREVIOUS key, and `/tmp` survives until reboot or the 10-day tmpfiles sweep | `shred -u /tmp/<secret>.bak.*.yaml` once the new key is confirmed. Same applies to any `oc get secret -o yaml` you redirect to a file |
| Duplicate certs in the merged CA bundle | Assuming `additionalCAConfigMapRef` *replaces* the trust bundle and pre-concatenating `kube-root-ca.crt` into it | It **merges** via a separate `additional-ca` volume. Put ONLY the private root CA in the ConfigMap; key MUST be `ca.crt` |
| `rotate-key.sh` refuses a provider with `❌ does not use a bearer token` | The provider's credential is a structured secret (GCP service-account JSON for `google_vertex_anthropic`, API-key+URL pairs for `watsonx`), not a pasteable token. It is revoked and re-issued at the provider, and has no calendar expiry | Re-issue in GCP IAM, then `oc set data secret/<name> -n openshift-lightspeed --from-file=<key>=<new-key.json>`. Do not stamp `crc-ols/rotation-days` on it — there is no 30-day cycle to track |
| A secret shows a rotation countdown nobody configured | Reading the `--rotation-days` *default* as if it were policy. Only `crc-ols/rotation-days` on the secret is policy | Unstamped secrets report `no rotation policy set` / `➖`. Stamp one only for credentials that genuinely rotate on a cycle |
| Credential probe reports `✅ HTTP 200` for a key that is invalid | `GET /v1/models` is **unauthenticated** on many OpenAI-compatible endpoints. Verified against `models.corp.redhat.com/oai/v1` on 2026-11-16: a garbage bearer token returns **200** from `/models` and **401** from `/chat/completions` | Probe authentication with a real inference call: `POST {url}/chat/completions` with `max_tokens: 1`. `list.sh` and `rotate-key.sh` do this. Never infer credential validity from `/models` |
| `rotate within 3d` for a key with weeks left | The `rotation-days` default (30) is an estimate; Corp keys now last 90 days (2026-11-19 → 2027-02-17) | Record the real date: `rotate-key.sh corp-models --from-keyring --expires-at YYYY-MM-DD` (labels only when the key is in sync). Do NOT re-rotate to clear the warning — that resets `rotated-at` and hides the real age |
| OLS and goose use different corp keys | Key stored for goose while CRC was down, or rotated by hand | `list.sh` shows `Sync: ⚠️ differs`; `crc status` shows `ols_corp_key_sync: different`. Fix: `rotate-key.sh corp-models --from-keyring --dry-run`, then apply |

## Specification

| ID | Capability | Verifiable By |
|:--:|-----------|---------------|
| S1 | Install OLS operator on CRC with metrics-client-ca fix | Operator CSV `Succeeded`, OLSConfig `Ready` |
| S2 | List all providers, models, active default, and status | `scripts/list.sh` outputs structured report |
| S3 | Add a new provider with separate credentials secret | Provider appears in `list` output, status `Ready` |
| S4 | Switch active provider+model pair | `scripts/switch-provider.sh` → new default, status `Ready` |
| S5 | Remove a non-default provider | `scripts/remove-provider.sh` → provider gone, status `Ready` |
| S6 | Block removal of the active default provider | `scripts/remove-provider.sh` → exit 1 with clear error |
| S7 | Detect Skupper provider model mismatch | `scripts/list.sh` → ❌ MISMATCH when configured model differs from live backend |
| S8 | Trust a private/corporate CA so a provider's TLS verifies without `-k` | In-pod `curl` to the provider WITHOUT `-k` returns HTTP 200; cluster API still HTTP 200 |
| S9 | Install idempotently and never mutate an existing OLSConfig | `scripts/install.sh --dry-run` on an installed cluster → `DRY_RUN_RESULT=CONVERGED`, `Changes: none` |
| S10 | Resolve project/location/model/SA key from `gcp-vertex-models`, never a placeholder | `scripts/install.sh --dry-run` prints concrete values; `--project YOUR_GCP_PROJECT` exits 1 |
| S11 | Rotate or create the Corp credential with pre-flight validation and in-pod verification | `scripts/rotate-key.sh corp-models` → validated before write, secret stamped, in-pod probe HTTP 200 |
| S12 | Refuse to write a secret when the new key fails validation | `scripts/rotate-key.sh` on a bad key → exit 1, `Secret NOT modified` |
| S13 | Report credential age against the rotation policy and live auth state | `scripts/list.sh` → `=== Credential Health ===` with Age + Auth per provider |
| S15 | Put any credential under a review countdown without touching it | `scripts/rotate-key.sh PROVIDER --stamp-only --rotation-days N` → only `crc-ols/rotation-days` changes; `rotated-at` and secret data untouched |
| S14 | Confine rotation to the one provider that is on a rotation cycle | `scripts/rotate-key.sh` exits 1 for any provider other than `corp-models`; the provider-type guard still refuses non-bearer credentials even with `--force-unmanaged-provider` |
| S16 | Keep OLS `corp-models` on goose's keyring key | `rotate-key.sh corp-models --from-keyring`: same key → labels only, no SETDATA/rollout; different → rotate even inside the window |
| S17 | Track the real key expiry | `--expires-at YYYY-MM-DD` stamps `crc-ols/expires-at`; `list.sh` / `crc status` count down to it; rotation without it removes the stale date |
| S18 | Report keyring/secret sync without exposing the key | `key-sync-state.sh` prints one word; `list.sh` `Sync:` line |

## Tests

| Test | Spec | Command | Expected |
|:----:|:----:|---------|----------|
| T1 | S2 | `bash scripts/list.sh --context crc-admin` | Default + all providers + status `Ready` |
| T2 | S4 | `bash scripts/switch-provider.sh skupper-model-rhel ibm-granite/granite-4.2-8b-fp8 --context crc-admin` | `✅ Switch complete`, status `Ready` |
| T3 | S6 | `bash scripts/remove-provider.sh skupper-model-rhel --context crc-admin` (while it's the default) | Exit 1, `❌ Cannot remove...` |
| T4 | S5 | `bash scripts/remove-provider.sh skupper-model-rhtevan --context crc-admin` (after switching away) | `✅ Provider removed` |
| T5 | S7 | `bash scripts/list.sh --context crc-admin` (with VAN running + models started) | Skupper providers show `✅ Live` |
| T6 | S7 | `bash scripts/list.sh --context crc-admin` (with VAN stopped) | Skupper providers show `⚠️ UNREACHABLE` |
| T7 | S8 | `oc exec deployment/lightspeed-app-server -n openshift-lightspeed -c lightspeed-service-api -- curl -s -o /dev/null -w '%{http_code}' https://models.corp.redhat.com/oai/v1/models` | `200` (no `-k`) |
| T8 | S8 | `oc exec deployment/lightspeed-app-server -n openshift-lightspeed -c lightspeed-service-api -- grep -c 'BEGIN CERTIFICATE' /etc/certs/cert-bundle/ols.pem` | Count = baseline + certs in `corp-ca` (merge, not replace) |
| T9 | S9 | `bash scripts/install.sh --dry-run --context crc-admin` (installed cluster) | `Changes: none` + `DRY_RUN_RESULT=CONVERGED`, exit 0 |
| T10 | S10 | `bash scripts/install.sh --dry-run --context crc-admin` | Prints a real project/location/model + an SA-key path of type `service_account` |
| T11 | S10 | `bash scripts/install.sh --dry-run --context crc-admin --project YOUR_GCP_PROJECT` | Exit 1, `Placeholder value ... refusing to install` |
| T12 | S11 | `bash scripts/rotate-key.sh corp-models --from-keyring --dry-run --context crc-admin` | Prints secret/key/url/model resolved from the CRD + `DRY_RUN_RESULT=` |
| T13 | S11 | `bash scripts/rotate-key.sh corp-models --from-keyring --context crc-admin` | `✅ HTTP 200` pre-flight, `Stamped: crc-ols/rotated-at=...`, in-pod probe `✅ HTTP 200` |
| T14 | S12 | `bash scripts/rotate-key.sh nosuchprovider --dry-run --context crc-admin` | Exit 1, `not the rotation-managed provider` (the scope gate fires before any cluster read) |
| T16 | S14 | `bash scripts/rotate-key.sh google-anthropic --dry-run --context crc-admin` | Exit 1, `not the rotation-managed provider` |
| T17 | S14 | `bash scripts/rotate-key.sh google-anthropic --dry-run --force-unmanaged-provider --context crc-admin` | Exit 1, `does not use a bearer token` — the type guard cannot be bypassed |
| T18 | S14 | `bash scripts/rotate-key.sh corp-models --dry-run --context crc-admin` | Exit 0, `DRY_RUN_RESULT=CONVERGED` |
| T19 | S15 | `bash scripts/rotate-key.sh skupper-model-rhel --stamp-only --dry-run --context crc-admin` | Exit 2, `--stamp-only requires --rotation-days N` |
| T20 | S15 | `bash scripts/rotate-key.sh skupper-model-rhel --stamp-only --rotation-days 90 --dry-run --context crc-admin` | Exit 0, only the `rotation-days` change listed, `credential NOT touched` |
| T15 | S13 | `bash scripts/list.sh --context crc-admin` | `Credential Health` shows `Age:` and `Auth:` for every provider |
| T21 | S16–S18 | `bash scripts/tests/key-sync.test.sh` | `=== 27 passed, 0 failed ===` (offline: fake oc, secret-tool, gdbus, curl) |
| T22 | S16 | `bash scripts/rotate-key.sh corp-models --from-keyring --dry-run --context crc-admin` (in sync) | `Sync: … -> same`, `Changes: none (secret already holds the goose keyring key)`, `CONVERGED` |
| T23 | S17 | `bash scripts/list.sh --context crc-admin` | `corp-models` `Age: ✅ expires 2027-02-17 — Nd left`, `Sync: ✅ same key as goose keyring` |

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
