#!/usr/bin/env python3
"""mcpprobe.py — minimal streamable-HTTP MCP client (stdlib only).

Usage:
  mcpprobe.py <url> list                      # initialize + tools/list
  mcpprobe.py <url> call <tool> '<json-args>' # initialize + tools/call
Env: MCP_TOKEN (bearer token, required), MCP_AUTH_HEADER (header name, default
     Authorization; cluster-health-analyzer uses kubernetes-authorization), MCP_INSECURE=1 (skip TLS verify,
     for localhost port-forwards), MCP_CA (CA bundle path).
Output: 'TOOLS <name> ...' for list; the tool result text for call.
Exit: 0 ok, 1 protocol/HTTP error.
"""
import json, os, ssl, sys, urllib.error, urllib.request

url, action = sys.argv[1], sys.argv[2]
ctx = ssl._create_unverified_context() if os.environ.get("MCP_INSECURE") == "1" \
    else ssl.create_default_context(cafile=os.environ.get("MCP_CA") or None)
base_hdr = {os.environ.get("MCP_AUTH_HEADER", "Authorization"): "Bearer " + os.environ["MCP_TOKEN"],
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream"}
session = None


def rpc(method, params=None, rid=None):
    global session
    body = {"jsonrpc": "2.0", "method": method}
    if params is not None:
        body["params"] = params
    if rid is not None:
        body["id"] = rid
    hdr = dict(base_hdr)
    if session:
        hdr["Mcp-Session-Id"] = session
    req = urllib.request.Request(url, data=json.dumps(body).encode(), headers=hdr, method="POST")
    try:
        with urllib.request.urlopen(req, context=ctx, timeout=120) as r:
            session = r.headers.get("Mcp-Session-Id") or session
            raw = r.read().decode()
    except urllib.error.HTTPError as e:
        print(f"HTTP {e.code} on {method}: {e.read()[:300]!r}")
        sys.exit(1)
    if rid is None:
        return None
    for line in raw.splitlines():            # SSE ("data: {...}") or plain JSON
        line = line[5:].strip() if line.startswith("data:") else line.strip()
        if line.startswith("{"):
            msg = json.loads(line)
            if msg.get("id") == rid:
                if "error" in msg:
                    print(f"RPC error on {method}: {msg['error']}")
                    sys.exit(1)
                return msg["result"]
    print(f"No response for {method}: {raw[:300]!r}")
    sys.exit(1)


rpc("initialize", {"protocolVersion": "2025-03-26", "capabilities": {},
                   "clientInfo": {"name": "crc-coo-ai-probe", "version": "1"}}, rid=1)
rpc("notifications/initialized")
if action == "list":
    tools = rpc("tools/list", {}, rid=2)["tools"]
    print("TOOLS " + " ".join(t["name"] for t in tools))
    if os.environ.get("MCP_SCHEMA") == "1":
        for t in tools:
            print(json.dumps({"name": t["name"], "inputSchema": t.get("inputSchema")}))
elif action == "call":
    res = rpc("tools/call", {"name": sys.argv[3], "arguments": json.loads(sys.argv[4] if len(sys.argv) > 4 else "{}")}, rid=2)
    for c in res.get("content", []):
        if c.get("type") == "text":
            print(c["text"])
    if res.get("isError"):
        sys.exit(1)
else:
    print("usage: mcpprobe.py <url> list | call <tool> '<json>'")
    sys.exit(2)
