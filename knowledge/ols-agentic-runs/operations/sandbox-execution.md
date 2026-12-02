---
type: Reference
title: Agentic Sandbox Execution Environment
description: Facts about the lightspeed-agentic-sandbox image that runs execution and verification commands, and how to inspect it on a CRC cluster without registry credentials.
tags: [openshift-lightspeed, sandbox, kubectl, oc, crc]
timestamp: 2026-12-01T18:50:00-05:00
---

# Agentic Sandbox Execution Environment

Execution and verification steps of an
[AgenticRun](../agentic-runs/agenticrun-lifecycle.md) run inside
`registry.redhat.io/openshift-lightspeed/lightspeed-agentic-sandbox-rhel9`.

## Facts (operator 2.0.1)

| Item | Value |
|------|-------|
| `oc` | client 4.21 |
| `kubectl` | `/usr/bin/kubectl -> /usr/bin/oc` symlink, which reports kubectl v1.34.1 |
| Shell | `bash` is present. Checks run through a shell. |

Consequences:

- Remediation steps written with `kubectl …` work. A plan does not need
  rewriting from `kubectl` to `oc`.
- Compound verification commands such as
  `NEW_POD=$(oc get pod …); oc logs "$NEW_POD"` work, and stderr (for example
  "No resources found") is captured into the check result.

## Inspecting the image on CRC without registry credentials

Pulling from `registry.redhat.io` on a workstation fails without a login
(`unauthorized: Please login to the Red Hat Registry`). The CRC VM already
has the image cached:

```bash
ssh -i ~/.crc/machines/crc/id_ed25519 -p 2222 core@127.0.0.1 \
  'sudo podman run --rm --pull=never <sandbox-image>@sha256:<digest> \
     sh -c "ls -l /usr/bin/kubectl; oc version --client; command -v bash"'
```

## Related

- [AgenticRun lifecycle](../agentic-runs/agenticrun-lifecycle.md)
