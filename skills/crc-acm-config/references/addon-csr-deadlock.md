# ACM addon CSR-cap deadlock (hypershift-addon)

Observed and fixed on CRC 2026-12-21 (OCP 5.0, ACM 5.0.1→5.0.2, MCE 5.0.1→5.0.2, auto-upgrade).
Fix script: `scripts/fix-addon-csr.sh`. Regression test: `scripts/tests/fix-addon-csr.test.sh`.

## Symptom

- New `hypershift-addon-agent-*` pod stuck in `ContainerCreating` after an MCE upgrade.
- Pod event: `MountVolume.SetUp failed for volume "hub-config" : secret "hypershift-addon-hub-kubeconfig" not found`.
- The old agent pod keeps running on its cached Secret copy, so the addon still reports `Available=True`.
  **Hidden risk:** the next CRC stop/start remounts volumes. Then both pods fail and the addon goes down.
- `oc get managedclusteraddon -n local-cluster hypershift-addon` →
  `ClusterCertificateRotated=False ClientCertificateUpdateFailed: Stop creating csr since there are too many csr created already on hub`.
- klusterlet-agent log, every 5 min:
  `Failed to validate client certificate ... unable to parse certificate` then
  `Stop creating CSR for ClientCertController@addon:hypershift-addon:type:kubeClient since there are too many CSRs created already on the hub.`

## Root cause (chain)

1. **Random agent ID per manager start.** The hub-side `hypershift-addon-manager` (namespace
   `multicluster-engine`) picks a new 5-character agent ID each time it starts. That ID is the cert subject
   (`...:addon:hypershift-addon:agent:<id>`). Other addons use a fixed name (`agent:work-manager`). Every
   manager restart (each CRC start) therefore costs one CSR.
2. **Upgrade overlap.** An OLM auto-upgrade of MCE rolls the manager Deployment. For about 20 s the old and
   new manager pods both run. Each writes its own agent ID into the ManagedClusterAddOn registration. The
   klusterlet requests a cert on every flip: 6 CSRs in 13 s (`4zq5g` ↔ `l9kkc`).
3. **Cap.** The klusterlet stops at 10 CSRs per addon. Issued CSRs from earlier starts were still present.
   Kubernetes normally removes issued CSRs after about 1 h, but some here were 4–5 days old. With them, the
   burst reached 10.
4. **Deadlock.** The last cert issued was for the old ID. The registration now holds the new ID. The
   klusterlet rejects the cert it has and is not allowed to request another. The
   `<addon>-hub-kubeconfig` Secret is never written.

Not the cause: Secret rename (old and new ReplicaSets mount the same name), Fedora host upgrade, CRC config.

## Fix (validated 2026-12-21)

Precondition: exactly one `hypershift-addon-manager` pod Running. With two, the subject keeps flipping and
the cap refills. Wait for the rollout to finish.

```bash
oc delete csr -l open-cluster-management.io/cluster-name=local-cluster,open-cluster-management.io/addon-name=hypershift-addon
```

Result: the klusterlet created 1 new CSR for the current ID within a second. It was auto-approved by
`AutoApprovedByHubCSRApprovingController`. The Secret was written about 1 min later, and the new agent pod
went 2/2 Running. `hypershift-install-job` then ran to Complete and rolled the HyperShift operator.
`ClusterCertificateRotated=True ClientCertificateUpdated`. Issued CSRs are records only; deleting them does
not revoke certs already in use.

## Prevention

The user keeps OLM auto-upgrade on (testing cluster). So the procedure is to detect and fix:

- After every CRC start and after any ACM/MCE upgrade: `fix-addon-csr.sh --check`.
- The `--check` output warns when the CSR count is within 3 of the cap. Clearing then (user-approved)
  prevents the deadlock on the next upgrade.
- Upstream: the random agent ID per manager restart is the underlying weakness. Report it to Red Hat
  (MCE / hypershift-addon). No bug or KB ID was checked at the time of writing.
