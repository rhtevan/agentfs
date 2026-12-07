#!/usr/bin/env python3
"""noo_verify.py — called by setup.sh verify (port-forwards already open).

Checks:
  1. Flows exist in LokiStack 'loki' (tenant 'network') over the last 10 min.
  2. korrel8r (COO Troubleshooting Panel backend) returns netflow neighbours
     for a running pod, i.e. its fixed netflow store
     loki-gateway-http.netobserv.svc:8080 is reachable and authorised.

Env: TOKEN, PORT (Loki gateway), KPORT (korrel8r), VNS/VPOD (pod to start from).
Exit 0 when both checks pass, 1 otherwise. Prints ✅/❌ lines only from
measured responses.
"""
import json
import os
import ssl
import sys
import urllib.parse
import urllib.request

CTX = ssl._create_unverified_context()  # localhost port-forward to a service-CA cert
HDR = {"Authorization": "Bearer " + os.environ["TOKEN"]}


def call(url, body=None):
    data = json.dumps(body).encode() if body is not None else None
    hdr = dict(HDR, **({"Content-Type": "application/json"} if data else {}))
    req = urllib.request.Request(url, data=data, headers=hdr, method="POST" if data else "GET")
    with urllib.request.urlopen(req, context=CTX, timeout=60) as r:
        return json.loads(r.read() or b"null")


fail = False

# 1. Flows in Loki
q = 'sum(count_over_time({app="netobserv-flowcollector"}[10m]))'
url = (f"https://localhost:{os.environ['PORT']}/api/logs/v1/network/loki/api/v1/query?"
       + urllib.parse.urlencode({"query": q}))
try:
    res = call(url)["data"]["result"]
    n = int(float(res[0]["value"][1])) if res else 0
    if n > 0:
        print(f"   ✅ Flows in Loki (tenant network, last 10 min): {n}")
    else:
        print("   ❌ No flows in Loki in the last 10 min"); fail = True
except Exception as e:  # noqa: BLE001 — report the real error
    print(f"   ❌ Loki query failed: {e}"); fail = True

# 2. korrel8r neighbours of a pod include netflow
start = 'k8s:Pod.v1.:' + json.dumps({"namespace": os.environ["VNS"], "name": os.environ["VPOD"]},
                                      separators=(",", ":"))
try:
    g = call(f"https://localhost:{os.environ['KPORT']}/api/v1alpha1/graphs/neighbours",
             {"start": {"queries": [start]}, "depth": 1})
    nodes = {n.get("class"): n.get("count", 0) for n in (g or {}).get("nodes", [])}
    summary = ", ".join(f"{k}={v}" for k, v in sorted(nodes.items()))
    nf = {k: v for k, v in nodes.items() if k and k.startswith("netflow:")}
    if nf and any(v for v in nf.values()):
        print(f"   ✅ korrel8r neighbours of {os.environ['VNS']}/{os.environ['VPOD']} include netflow: {summary}")
    else:
        print(f"   ❌ korrel8r returned no netflow neighbours ({summary or 'empty graph'})"); fail = True
except Exception as e:  # noqa: BLE001
    print(f"   ❌ korrel8r query failed: {e}"); fail = True

sys.exit(1 if fail else 0)
