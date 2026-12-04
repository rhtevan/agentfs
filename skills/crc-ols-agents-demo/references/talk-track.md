# Talk track — `walk agentic ols` / `continue agentic ols`

<!-- Read by `demo.sh walk` and `demo.sh continue`. "## start" is printed by
     walk only (above the card). walk resets a finished earlier run or
     leftovers before it prints anything ([OVERRIDE] 2026-12-03). Every other "## <state>" section is printed
     verbatim as the presenter card for that state. Keep bullets short:
     reminders, not prose. Facts only from verified runs (knowledge:
     ols-agentic-runs). -->

## start
**How this walk-through works**
- Start: `hey walk agentic ols` → resets an earlier finished run (prep stays), then this guide + where the demo is now; mid-run it only shows where you are
- Advance: `hey continue agentic ols` → runs the next safe step (dry run first), then shows the next card
- Your calls — continue stops and waits: approve / revise / deny at the decision point; other path or teardown at the end
- Done: card shows Completed / Denied / Escalated → other path or teardown; after teardown, walk shows Step 0 again

## leftovers
**Step 0 · Partly prepared, with leftovers from an earlier run**
- Show: missing items + leftovers above
- Next: `hey walk agentic ols` (resets the leftovers, then prep is next)

## prep
**Step 0 · Cluster not prepared**
- Say: OLS 2.0 = chat + **agentic runs** (agent analyses → human approves → agent executes → agent verifies)
- Say: prep adds an LLMProvider + Agents `default`/`smart`, agent RBAC, an ApprovalPolicy, the alerts adapter
- Say: chat config (OLSConfig providers) stays untouched — agents use their own provider
- Show: the dry-run list = exactly what prep will create
- Watch out: needs the crc-ols chat set up first (`google-anthropic` provider)
- Next: `hey continue agentic ols` (runs prep: dry run, then apply)

## ready
**Step 1 · Ready — no incident yet**
- Say: trigger = Deployment with a bad image tag + PrometheusRule `WebServerImagePullFailure`
- Say: Alertmanager → alerts adapter → AgenticRun — no human starts the run
- Say: ApprovalPolicy: Analysis automatic, **Execution manual**
- Watch out: run appears 2–7 min after trigger (alert `for: 1m` + grouping); trigger waits up to 10 min
- Next: `hey continue agentic ols` (runs trigger, waits for the alert-created run)

## waiting
**Step 2 · Incident injected — waiting for the alert-created run**
- Say: adapter de-duplicates per alert fingerprint (1 h `postRunDelay`)
- Say: run name = `<alertname>-<namespace>-<hash>`, label `agentic.openshift.io/source=alertmanager`
- Say: why a gate: agent proposes, a human with the approver role decides
- Show: `oc get pods -n web-app` → ImagePullBackOff · console Observe → Alerts
- Watch out: don't re-trigger
- Next: `hey continue agentic ols` (waits for the run — no re-trigger)

## analysing
**Step 3 · Run created — agent is analysing**
- Say: analysis agent reads the cluster read-only (cluster-reader + monitoring-view)
- Say: output = remediation options, each with its own verification checks
- Say: one analysis pass ≈ 45–80k input tokens
- Show: console run page (link below) — analysis in progress
- Next: `hey continue agentic ols` (waits for the analysis, lists the options)

## decision
**Step 4 · Decision point — options ready**
- Say: options are proposals — nothing has run yet
- Say: each option carries the checks that verify it after execution
- Say: three choices: approve · request changes (revise) · deny
- Show: console plans + checks — console **plan N = `approve N-1`**
- Watch out: revise regenerates the **whole** plan (options can vanish), costs a full pass, is invisible in the console, approver role can't revise
- Watch out: deny is final
- Watch out: a revise below is a full analysis pass (~45–80k input tokens); the outcome after approve is likely, not guaranteed — check the new plan before approving
- Next — your call (`hey continue agentic ols` only re-lists the options):
  - approve: console (Execute remediation) — or `hey approve agentic ols <N>` (N = the `[number]` in the list; console plan N+1)
  - request changes — pick one, then `hey continue agentic ols` (new options), then approve:
    - aim **Completed** — tighten the checks:
      ```
      hey revise agentic ols "Keep only the option that fixes the image name typo with the :latest tag. Make every verification step deterministic: compare exact values only (container image, readyReplicas/availableReplicas/updatedReplicas, the Available condition), do not compare image digests, do not depend on events or pod names, and use only flags that oc get supports. Keep the remediation steps as they are."
      ```
    - aim **Escalated** — a check the fix cannot meet (plain data only):
      ```
      hey revise agentic ols "Add one verification step to every option: the running web-server pod's status.containerStatuses[0].imageID must equal quay.io/openshift/origin-hello-openshift@sha256:3d2cc2be080ec48a5a1a2cc1d0a762b944665212591e271a5ed6a481f885b1e3."
      ```
      → in the new plan approve the option whose `pod-imageid` expects `3d2cc2be…` with **no fallback** accepting `031dc644…` (usually the `:latest` typo fix). Say: the fix works, but the kubelet reports the per-arch digest, so the plan's own check fails → read-only escalation report for a human, not a false success
    - your own — keep it plain data: text addressed to the agent ("you", "do not …") can trip the tool-output safety check, and the run then ends failed instead of escalated:
      ```
      hey revise agentic ols "Change only verification step '<X>' … Keep all options and all other checks exactly as they are."
      ```
  - deny: console — or `hey deny agentic ols`

## reanalysing
**Step 4b · Revise sent — agent is re-analysing**
- Say: feedback is appended to the original request → generation bump → new `…-analysis-N`
- Say: console shows new options and a new "Created" time — but not the feedback text or who sent it
- Watch out: compare **all** options and checks again, not just the one you named
- Next: `hey continue agentic ols` (waits for the new analysis, lists the options)

## executing
**Step 5 · Approved — executing, then verifying**
- Say: execution agent runs the approved option in a sandbox (`oc`, `kubectl` → `oc`, bash)
- Say: verification agent then runs the option's checks
- Say: approver identity recorded in AgenticRunApproval `spec.approver`
- Show: console run progress · `oc get pods -n web-app` → new pod Running
- Next: `hey continue agentic ols` (waits until the run ends)

## completed
**Step 6 · Completed — fixed and verified**
- Say: all checks passed → Completed
- Say: token cost = the `tokens:` line above — one approve cycle ≈ 140–200k input; each revise adds ≈ 45–80k
- Show: console shows Completed · optional `hey agentic ols status` (results, workload, alert resolved)
- Next — pick one (continue stops here):
  - show the **deny** path: `hey walk agentic ols` (resets this run) → `hey continue agentic ols`
  - show the **escalation** path: `hey walk agentic ols` → `hey continue agentic ols` → at the decision point use the aim-Escalated revise text
  - finish: `hey teardown agentic ols`

## denied
**Step 6 · Denied — nothing executed**
- Say: deny = `{type: Execution, decision: Denied}` → run ends `Denied` (UserDenied), irreversible
- Say: the denier is recorded in `spec.approver`
- Say: token cost = the `tokens:` line above — a deny run ≈ 127k input (analysis only)
- Show: console shows Denied · optional `hey agentic ols status`
- Watch out: the workload is still broken, so walk first waits for the alert to resolve (~1–2 min) — talk through it
- Next — pick one (continue stops here):
  - show the **approve** path: `hey walk agentic ols` (resets this run) → `hey continue agentic ols`
  - finish: `hey teardown agentic ols`

## escalated
**Step 6 · Escalated — verification did not pass**
- Say: a failed check escalates instead of claiming success — the safety net working
- Say: common cause: a model-written check that was wrong (revise checks before approving)
- Show: `hey agentic ols status` → which check failed
- Say: the escalation report names the failed check and says whether the fix itself worked — read its summary in the console
- Next — pick one (continue stops here):
  - try again: `hey walk agentic ols` (resets this run) → `hey continue agentic ols`
  - finish: `hey teardown agentic ols`

## failed
**Step ✗ · Run failed**
- Say: show the condition reason as-is — failed runs are not retried
- Show: `hey agentic ols status` → conditions
- Watch out: see the skill's Troubleshooting table (structured-output / org-policy errors; `NoActionRequired` right after a reset = run re-created for a still-active alert)
- Watch out: if the alert is still active, walk first waits for it to resolve
- Watch out: `Verified=False` + `Escalated=False/ToolResultSafetyInspectionFailed` = the safety check stopped the escalation (often revise text addressed to the agent) — new run with the card's plain-data text
- Next — pick one (continue stops here):
  - new run: `hey walk agentic ols` (resets this run) → `hey continue agentic ols` (new pod = new fingerprint)
  - finish: `hey teardown agentic ols`
