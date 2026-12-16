#!/usr/bin/env bash
# D1-01 — node role labels + taint audit (SAT-04, SAT-05; strategy §5.4 Model 1; GAP-05, B3).  Type: 🔧 (cluster, no reboot).  --dry-run supported.
# Kubelets cannot set node-role.kubernetes.io/* on themselves (NodeRestriction), so the labels are applied here.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
ev=$(evidence D1-01)
names() { local n out=(); for n in "$@"; do out+=("$(nv "$n" NAME)"); done; printf '%s\n' "${out[@]}" | sort | paste -sd' '; }
# shellcheck disable=SC2086
M_NAMES=$(names $MASTERS); W_NAMES=$(names $WORKERS)
{ for n in $MASTERS; do echo "oc label node $(nv "$n" NAME) node-role.kubernetes.io/infra= --overwrite"; done
  for n in $WORKERS; do echo "oc label node $(nv "$n" NAME) node-role.kubernetes.io/hypervisor= cluster.ocs.openshift.io/openshift-storage= hypershift.openshift.io/control-plane=true --overwrite"; done
} >"$ev/labels.cmds"
dry_check D1-01
need_pass D0-10
while read -r cmd; do
  # shellcheck disable=SC2086
  if $cmd >/dev/null; then ok "${cmd#oc label node }"; else bad "$cmd"; fi
done <"$ev/labels.cmds"

on() { oc get nodes -l "$1" -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' | sort | paste -sd' '; }
chk() { local what=$1 sel=$2 want=$3 got; got=$(on "$sel")
  if [[ $got == "$want" ]]; then ok "$what = $got"; else bad "$what: got '$got', want '$want'"; fi; }
chk "SAT-04 infra label"      node-role.kubernetes.io/infra                "$M_NAMES"
chk "SAT-05 storage label"    cluster.ocs.openshift.io/openshift-storage   "$W_NAMES"
chk "SAT-04 hypervisor label" node-role.kubernetes.io/hypervisor           "$W_NAMES"
chk "SAT-04 HCP control-plane label" hypershift.openshift.io/control-plane=true "$W_NAMES"
chk "SAT-04 master role"      node-role.kubernetes.io/master               "$M_NAMES"
ov=$( { on 'node-role.kubernetes.io/master,node-role.kubernetes.io/hypervisor'; on 'node-role.kubernetes.io/master,cluster.ocs.openshift.io/openshift-storage'; on 'node-role.kubernetes.io/infra,node-role.kubernetes.io/worker'; } | xargs)
if [[ -z $ov ]]; then ok "SAT-04 no role overlap (master×hypervisor, master×storage, infra×worker)"; else bad "SAT-04 role overlap on: $ov"; fi

taints() { oc get node "$1" -o jsonpath='{range .spec.taints[*]}{.key}:{.effect}{" "}{end}'; }
for n in $MASTERS; do name=$(nv "$n" NAME); t=$(taints "$name")
  # OCP 5 seam: the key may be control-plane only.
  if [[ $t == *node-role.kubernetes.io/master:NoSchedule* || $t == *node-role.kubernetes.io/control-plane:NoSchedule* ]]; then ok "$name tainted NoSchedule"; else bad "$name missing master/control-plane NoSchedule taint (taints: '$t')"; fi
done
for n in $WORKERS; do name=$(nv "$n" NAME); t=$(taints "$name")
  if [[ $t != *NoSchedule* && $t != *NoExecute* ]]; then ok "$name has no NoSchedule/NoExecute taint"; else bad "$name unexpected taint: $t"; fi
done
ms=$(oc get scheduler cluster -o jsonpath='{.spec.mastersSchedulable}')
if [[ $ms != true ]]; then ok "mastersSchedulable is not true"; else bad "mastersSchedulable=true: ordinary pods could land on masters"; fi

oc get nodes -L node-role.kubernetes.io/infra,cluster.ocs.openshift.io/openshift-storage,node-role.kubernetes.io/hypervisor,hypershift.openshift.io/control-plane >"$ev/nodes.txt" 2>&1
finish D1-01
