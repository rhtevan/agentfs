---
type: Procedure
title: Confirming an OLSConfig Provider/Model Switch
description: How to verify that OpenShift Lightspeed is actually serving a newly configured default provider/model, using OLSConfig observedGeneration and the app-server rollout.
tags: [openshift-lightspeed, olsconfig, provider, reconcile, rollout]
timestamp: 2026-12-01T18:50:00-05:00
---

# Confirming an OLSConfig Provider/Model Switch

Patching `OLSConfig cluster` (`spec.ols.defaultProvider` / `defaultModel`)
changes only the desired state. If `status.overallStatus` reads `Ready`
right after the patch, that proves nothing, because it can be stale from
the previous generation.

## Signals

| Signal | Where |
|--------|-------|
| Desired generation | `olsconfig cluster .metadata.generation` (read after the patch) |
| Reconciled generation | `.status.conditions[type=ApiReady].observedGeneration` |
| Health | `ApiReady.status == "True"` and `.status.overallStatus == "Ready"` |
| Pod roll | `deploy/lightspeed-app-server` in `openshift-lightspeed`. The operator bumps the template annotation `ols.openshift.io/force-reload`, which changes `.metadata.generation`. |

## Procedure

```bash
NS=openshift-lightspeed
DGEN0=$(oc -n $NS get deploy lightspeed-app-server -o jsonpath='{.metadata.generation}')
oc patch olsconfig cluster --type=merge -p '{"spec":{"ols":{"defaultProvider":"P","defaultModel":"M"}}}'
WANT=$(oc get olsconfig cluster -o jsonpath='{.metadata.generation}')

# 1. wait for the operator to reconcile this generation
until oc get olsconfig cluster -o json | jq -e --argjson g "$WANT" '
  ([.status.conditions[]? | select(.type=="ApiReady")] | first) as $a
  | $a != null and ($a.observedGeneration // 0) >= $g
  and $a.status == "True" and .status.overallStatus == "Ready"' >/dev/null; do sleep 5; done

# 2. wait for a rollout only if the deployment template changed
DGEN1=$(oc -n $NS get deploy lightspeed-app-server -o jsonpath='{.metadata.generation}')
[[ $DGEN1 == "$DGEN0" ]] || oc -n $NS rollout status deploy/lightspeed-app-server --timeout=240s
```

Put a timeout on step 1, and report failure (non-zero exit) if
reconciliation or the rollout is not confirmed. Do not report success
based only on the spec.

This works whether the operator rolls the pod or hot-reloads the config,
because the rollout wait is conditional.

## Related

- [AgenticRun lifecycle](./agentic-runs/agenticrun-lifecycle.md). Agentic
  runs use their own `Agent`/`LLMProvider` resources, separate from the
  OLS chat provider configured here.
