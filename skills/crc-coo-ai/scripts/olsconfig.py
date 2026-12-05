#!/usr/bin/env python3
"""olsconfig.py — compute the OLSConfig merge patch for crc-coo-ai.

stdin: current `oc get olsconfig cluster -o json`.
argv[1]: apply | teardown
Env: SERVERS (JSON list of mcpServers entries owned by this skill),
     APPROVAL (never|always|tool_annotations), BYOK_RAG_ONLY (true|false),
     TOOL_FILTERING (true|false).
Prints the JSON merge patch.

apply:    adds featureGates MCPServer (+ToolFiltering), upserts our mcpServers by
          name (others kept), sets ols.introspectionEnabled=true and
          ols.toolsApprovalConfig.approvalType, optionally ols.byokRAGOnly=true.
          The first apply records the previous values in annotation
          crc.agentfs/coo-ai-previous.
teardown: removes our mcpServers and restores the recorded previous values.
"""
import json, os, sys

ANN = "crc.agentfs/coo-ai-previous"
OLS_KEYS = ("toolsApprovalConfig", "byokRAGOnly", "introspectionEnabled")
mode = sys.argv[1]
cur = json.load(sys.stdin)
spec = cur.get("spec", {})
ols = spec.get("ols", {})
ours = json.loads(os.environ.get("SERVERS", "[]"))
names = {s["name"] for s in ours}
ann = (cur.get("metadata", {}).get("annotations") or {}).get(ANN)
others = [s for s in (spec.get("mcpServers") or []) if s["name"] not in names]

if mode == "apply":
    prev = json.loads(ann) if ann else dict({"featureGates": spec.get("featureGates")},
                                            **{k: ols.get(k) for k in OLS_KEYS})
    gates = set(spec.get("featureGates") or []) | {"MCPServer"}
    if os.environ.get("TOOL_FILTERING") == "true":
        gates.add("ToolFiltering")
    olsp = {"introspectionEnabled": True,
            "toolsApprovalConfig": dict(ols.get("toolsApprovalConfig") or {}, approvalType=os.environ["APPROVAL"])}
    if os.environ.get("BYOK_RAG_ONLY") == "true":
        olsp["byokRAGOnly"] = True
    patch = {"metadata": {"annotations": {ANN: json.dumps(prev, sort_keys=True)}},
             "spec": {"featureGates": sorted(gates), "mcpServers": others + ours, "ols": olsp}}
elif mode == "teardown":
    prev = json.loads(ann) if ann else {}
    gates = prev.get("featureGates")
    if others and "MCPServer" not in (gates or []):
        gates = sorted(set(gates or []) | {"MCPServer"})     # remaining servers still need the gate
    patch = {"metadata": {"annotations": {ANN: None}},
             "spec": {"featureGates": gates, "mcpServers": others or None,
                      "ols": {k: prev.get(k) for k in OLS_KEYS}}}
else:
    sys.exit("usage: olsconfig.py apply|teardown < olsconfig.json")
print(json.dumps(patch))
