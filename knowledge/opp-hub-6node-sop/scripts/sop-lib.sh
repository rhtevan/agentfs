#!/usr/bin/env bash
# sop-lib.sh — shared helpers, sourced by every SOP script.
# Do NOT run or source this file in your own terminal; run the step scripts with `bash`.
# Fixed layout (OPP_HOME = parent of the folder that holds this file, normally ~/opp-hub):
#   opp-hub.params.env  sop/  templates/  bin/  cache/  inputs/  install/  evidence/  www/  sop-state.log  cluster-marker
OPP_HOME=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SITE_PARAMS=${SITE_PARAMS:-$OPP_HOME/opp-hub.params.env}
if [[ ! -f "$SITE_PARAMS" ]]; then
  echo "STOP: params file $SITE_PARAMS not found. Do SOP setup step S-02 first." >&2; exit 2
fi
set -a; source "$SITE_PARAMS"; set +a
SOP_DIR=$OPP_HOME/sop
INPUT_DIR=$OPP_HOME/inputs
INSTALL_DIR=$OPP_HOME/install
EVIDENCE_DIR=$OPP_HOME/evidence
CACHE_DIR=$OPP_HOME/cache
STATE_FILE=$OPP_HOME/sop-state.log
export PATH="$OPP_HOME/bin:$PATH"
# Always talk to THIS cluster, never to whatever KUBECONFIG the shell had.
export KUBECONFIG="$INSTALL_DIR/auth/kubeconfig"
[[ -f "$OPP_HOME/cluster-marker" ]] && source "$OPP_HOME/cluster-marker"
MASTERS="1 2 3"; WORKERS="4 5 6"; NODES="$MASTERS $WORKERS"
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
DRY_RUN=0; for _a in "$@"; do [[ $_a == --dry-run ]] && DRY_RUN=1; done
FAILS=0

nv()           { local v="NODE${1}_${2}"; printf '%s' "${!v:-}"; }
ok()           { echo "  PASS $*"; }
bad()          { echo "  FAIL $*"; FAILS=$((FAILS+1)); }
info()         { echo "  INFO $*"; }
require_vars() { local v rc=0; for v in "$@"; do [[ -n "${!v:-}" ]] || { echo "STOP: parameter $v is empty in $SITE_PARAMS" >&2; rc=1; }; done; ((rc==0)) || exit 1; }
step_done()    { [[ -f "$STATE_FILE" ]] && grep -q "^$1 PASS " "$STATE_FILE"; }
need_pass()    { local s; for s in "$@"; do step_done "$s" || { echo "STOP: step $s has not passed yet. Run it first." >&2; exit 1; }; done; }
evidence()     { mkdir -p "$EVIDENCE_DIR/$1"; printf '%s' "$EVIDENCE_DIR/$1"; }
mark_pass()    { echo "$1 PASS $(date -Is) ${CLUSTER_ID:-pre-install}" >>"$STATE_FILE"; echo "==> PASS $1"; }
mark_fail()    { echo "$1 FAIL $(date -Is) ${CLUSTER_ID:-pre-install} ${2:-}" >>"$STATE_FILE"; echo "==> FAIL $1 ${2:-}" >&2; exit 1; }
finish()       { if ((FAILS==0)); then mark_pass "$1"; else mark_fail "$1" "$FAILS check(s) failed"; fi; }
dry_exit()     { echo "DRY_RUN_RESULT=$1"; exit 0; }
# Dry-run convention for mutating steps: CONVERGED if the step already passed in this run, else PENDING.
dry_check()    { ((DRY_RUN)) || return 0; if step_done "$1"; then dry_exit CONVERGED; else dry_exit PENDING; fi; }
# ⛔ approval. Interactive, or non-interactive when SOP_APPROVE="<step>:<cluster-name>".
# An agent may set SOP_APPROVE only after the user approved THIS step in THIS run.
approve() {
  local ans; echo "⛔ $1 will: $2" >&2
  if [[ "${SOP_APPROVE:-}" == "$1:$CLUSTER_NAME" ]]; then ans=$CLUSTER_NAME
  else read -r -p "Type the cluster name ($CLUSTER_NAME) to approve $1 (anything else aborts): " ans; fi
  [[ "$ans" == "$CLUSTER_NAME" ]] || { echo "STOP: $1 not approved" >&2; exit 1; }
  echo "$1 APPROVED $(date -Is) ${USER:-unknown}" >>"$STATE_FILE"
}
# Redfish call to an HPE iLO. Credentials come from the netrc file, never from the command line.
redfish() { local bmc=$1 method=$2 path=$3 data=${4:-}
  curl -sSk --fail-with-body --max-time 30 --netrc-file "$BMC_NETRC" -X "$method" \
       -H 'Content-Type: application/json' ${data:+-d "$data"} "https://${bmc}${path}"; }
