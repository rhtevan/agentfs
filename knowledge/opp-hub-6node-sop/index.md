# OPP Hub 6-node SOP (HPE DL385 Gen11, OCP 4.22, ABI)

A dedicated bundle for the Standard Operating Procedure that builds,
accepts and operates the 6-node converged OpenShift Platform Plus hub.
The SOP can be run by a person and is the single source from which the
agent skill is generated and tested on the dedicated target hardware.

**Status:** Draft v0.5, aligned to the guiding [strategy.md](strategy.md)
Rev 8.2 (Model 1, draft pending re-sign-off; OI-11, OI-13 and OI-14 closed).
Parts 1–9 are written; all 61 scripts pass `bash -n` and
`shellcheck -S warning`, and every changed 🔧 script renders with
`--dry-run`, but the v0.3 fake-`oc` logic tests have **not** been
re-run since the v0.4 rebase and nothing has run on a cluster. Parts 10–11, Part R and Appendix D are
pending. OQ-1 is resolved: hosted control planes run on the hub workers.

**Layout:** `sop.md` holds the instructions only. Each step is one
paste-ready line that runs a script from `scripts/`. The params example
and the attestation form are in `templates/`. See the script catalog.
**Rule:** this bundle holds placeholders only. Real site values and
secrets live in the project params file (`opp-hub.params.env`).

How the pieces fit (I.K.E.A.): the strategy (Rev 8.2) is the
*Information*. The concepts below are the *Knowledge*. `sop.md` is the
*Expertise*. The generated skill is the *Action*.

# Concepts

* [Strategy — Rev 8.2 (Model 1)](strategy.md) - **Guiding design for the whole bundle** (draft, pending re-sign-off). Nodes 1–3 master + infra: metrics and logs on local LVMS, single-replica databases on ODF RBD (RBD client only). Nodes 4–6: all of ODF, OSDs on Disks 4+ (Disk 3 reserved), OpenShift Virtualization with a capped `bond1.230` migration network, hosted control planes with hosted etcd on ODF RBD (Appendix I). Fencing with NHC + SNR. Every other file in this bundle is aligned to it (v0.5); deviations are listed in SOP Appendix B
* [SOP — 6-node OPP hub](sop.md) - The procedure itself. Human-executable and skill source of truth. Part format: paste one line per step, Reference Output shows the generated files; Appendix B lists the deviations from the strategy
* [Script catalog](scripts-catalog.md) - Every script in `scripts/` and template in `templates/`, mapped to its step, type and `--dry-run` support
* [Hardware specification](hardware-spec.md) - DL385 Gen11 spec with parameters, slot map (master Disk 3 etcd + Disks 4+ LVMS; worker Disk 3 reserved, Disks 4+ OSDs), subscription/capacity math and the Gate 2 fill-in table
* [Design decisions](design-decisions.md) - DEC-01…DEC-23 (with the H4 owner decision) and resolved question OQ-1: Model 1 topology (DEC-13), hosted etcd on ODF RBD (DEC-14), LVMS for master metrics/logs (DEC-15), all of ODF on Nodes 4–6 (DEC-16), hybrid master storage (DEC-17), RBD as default StorageClass (DEC-18), worker Disk 3 reserved (DEC-19), migration network + cap (DEC-20), fencing (DEC-21), new platform services (DEC-22), name back to Model 1 (DEC-23), the copy-paste contract, ABI connected and the gap-fill policy. DEC-01 / DEC-02 superseded
* [Review findings](review-findings.md) - B/H/M/S/D findings, the GAP-01…GAP-13 register the v0.4 rebase findings N1–N8 and the Rev 8.2 findings R1–R12, each mapped to SOP steps and tracked to verified-on-target
* [OCP 5 compatibility seams](ocp5-compat-seams.md) - What is parameterised or written for both versions so the 4.22 SOP carries forward to OCP 5
