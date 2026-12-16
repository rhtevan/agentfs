#!/usr/bin/env bash
# op-lib.sh — Part 5 operator table and InstallPlan allowlist. Sourced by op-0*.sh AFTER sop-lib.sh.
# Do NOT run or source this file in your own terminal.
# Pure functions only (no cluster calls), so the allowlist can be unit-tested.

# key | package | namespace | channel parameter | placement (infra|none) | OperatorGroup (own|all) | Subscription name
# Strategy §7.2 (Model 1, Rev 8.2): LVMS, ACM, Quay, ACS, Loki, Logging, GitOps, Pipelines, NHC and SNR carry the infra
# config. ODF (DEC-16), NMState, LSO, CNV and MetalLB keep the default placement (Nodes 4-6). MCE is installed later
# by the MultiClusterHub (Part 9). Package/channel names of the Rev 8.2 rows were checked against the 4.22 index (OI-14 closed); OP-01 re-checks them.
# Pipelines shares openshift-operators (global OperatorGroup); NHC + SNR share one OperatorGroup (strategy §7.2 rule 4).
op_rows() {
  cat <<EOF
nmstate|kubernetes-nmstate-operator|openshift-nmstate|CH_NMSTATE|none|own|kubernetes-nmstate-operator
lso|local-storage-operator|openshift-local-storage|CH_LSO|none|own|local-storage-operator
lvms|lvms-operator|${LVMS_NAMESPACE:-openshift-lvm-storage}|CH_LVMS|infra|own|lvms-operator
odf|odf-operator|openshift-storage|CH_ODF|none|own|odf-operator
acm|advanced-cluster-management|open-cluster-management|CH_ACM|infra|own|advanced-cluster-management
quay|quay-operator|quay-enterprise|CH_QUAY|infra|own|quay-operator
cnv|kubevirt-hyperconverged|openshift-cnv|CH_CNV|none|own|hco-operatorhub
metallb|metallb-operator|metallb-system|CH_METALLB|none|all|metallb-operator
acs|rhacs-operator|rhacs-operator|CH_ACS|infra|all|rhacs-operator
loki|loki-operator|openshift-operators-redhat|CH_LOKI|infra|all|loki-operator
logging|cluster-logging|openshift-logging|CH_LOGGING|infra|own|cluster-logging
gitops|openshift-gitops-operator|openshift-gitops-operator|CH_GITOPS|infra|all|openshift-gitops-operator
pipelines|openshift-pipelines-operator-rh|openshift-operators|CH_PIPELINES|infra|all|openshift-pipelines-operator-rh
nhc|node-healthcheck-operator|openshift-workload-availability|CH_NHC|infra|all|node-healthcheck-operator
snr|self-node-remediation|openshift-workload-availability|CH_SNR|infra|all|self-node-remediation-operator
EOF
}

# Rev 8.2 (DEC-16): openshift-storage is no longer split — every ODF pod runs on Nodes 4-6 with the default placement,
# so no ODF Subscription gets the infra config. (Rev 8.1 op_worker_side split removed; OI-06 closed.)

# Strategy §7.2 OperatorGroup names: <namespace>-group, except LSO (local-storage-group) and the shared
# openshift-workload-availability group. openshift-operators keeps its built-in global-operators group (OP-02 never adds one).
op_og_name() { case $1 in openshift-local-storage) echo local-storage-group ;; openshift-workload-availability) echo workload-availability-group ;; *) echo "$1-group" ;; esac; }

# Namespaces of the active rows (unique, table order).
op_namespaces() { op_rows | cut -d'|' -f3 | awk '!seen[$0]++'; }

# op_csv_allowed CSV "EXPECTED_HEAD_CSVS" "DEP_PREFIXES"
# Allowed when CSV is one of the expected head CSVs (exact match), or when its name prefix
# (text before the first dot, e.g. ocs-operator in ocs-operator.v4.22.0-rhodf) is in the dependency allowlist.
op_csv_allowed() {
  local csv=$1 heads=" $2 " deps=" $3 " prefix=${1%%.*}
  [[ -n $csv ]] || return 1
  [[ $heads == *" $csv "* ]] && return 0
  [[ $deps == *" $prefix "* ]] && return 0
  return 1
}

# op_plan_verdict "EXPECTED_HEAD_CSVS" "DEP_PREFIXES" CSV...
# Prints the CSVs that are NOT allowed (one per line). Empty output = approve the plan.
op_plan_verdict() {
  local heads=$1 deps=$2 c; shift 2
  for c in "$@"; do op_csv_allowed "$c" "$heads" "$deps" || echo "$c"; done
}

# Infra placement for Subscription.spec.config (pattern §4.0 A): both taint keys (OCP 5 seam 1) + infra.
OP_INFRA_CONFIG_JSON='{"nodeSelector":{"node-role.kubernetes.io/infra":""},"tolerations":[{"key":"node-role.kubernetes.io/master","operator":"Exists","effect":"NoSchedule"},{"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"},{"key":"node-role.kubernetes.io/infra","operator":"Exists","effect":"NoSchedule"}]}'

op_infra_config_yaml() { # indent
  local p=$1
  cat <<EOF
${p}config:
${p}  nodeSelector:
${p}    node-role.kubernetes.io/infra: ""
${p}  tolerations:
${p}  - key: node-role.kubernetes.io/master
${p}    operator: Exists
${p}    effect: NoSchedule
${p}  - key: node-role.kubernetes.io/control-plane
${p}    operator: Exists
${p}    effect: NoSchedule
${p}  - key: node-role.kubernetes.io/infra
${p}    operator: Exists
${p}    effect: NoSchedule
EOF
}

# passed_after A B — true when the latest "B PASS" line in the state file comes after the latest "A PASS" line.
passed_after() {
  local a b
  a=$(grep -n "^$1 PASS " "$STATE_FILE" 2>/dev/null | tail -1 | cut -d: -f1)
  b=$(grep -n "^$2 PASS " "$STATE_FILE" 2>/dev/null | tail -1 | cut -d: -f1)
  [[ -n $a && -n $b ]] && ((b > a))
}
