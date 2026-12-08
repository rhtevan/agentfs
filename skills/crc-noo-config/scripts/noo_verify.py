#!/usr/bin/env python3
"""noo_verify.py — called by setup.sh verify (port-forwards already open).

Checks:
  1. Flows exist in LokiStack 'loki' (tenant 'network') over the last 10 min.
  2. korrel8r (COO Troubleshooting Panel backend) returns netflow neighbours
     for a running pod, i.e. its fixed netflow store
     loki-gateway-http.netobserv.svc:8080 is reachable and authorised.
     An empty VPOD (no usable pod) is reported as ❌ and fails.
  3. Only when FLOW_NS is set and FLOW_TARGETS covers Loki: flows stored in the
     last 2 min whose source and destination namespaces are both outside the
     list. Informational (⚠️), never fails: flows ingested just before the
     filter took effect can still fall in the window.
  4. Only when FLOW_NS is set and FLOW_TARGETS covers Metrics: Thanos
     increase(netobserv_namespace_flows_total[2m]) by namespace pair; pairs
     outside the list are reported (⚠️, never fails).

Env: TOKEN, PORT (Loki gateway), KPORT (korrel8r), PPORT (Thanos querier, only
for check 4), VNS/VPOD (pod to start from), FLOW_NS (optional comma list),
FLOW_TARGETS (Loki | Metrics | Loki,Metrics | AllOutputs).
Exit 0 when checks 1 and 2 pass, 1 otherwise.

--rank (used by setup.sh to choose the korrel8r pod namespace): print the
FLOW_NS namespaces that have stored flows in the last 10 min, most flows
first, one per line; needs only TOKEN, PORT, FLOW_NS. Read-only. Prints ✅/❌ lines only from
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


def flow_pairs(window):
    """[(src_ns, dst_ns, count)] of stored flows over the window (Loki stream labels)."""
    q = ('sum by (SrcK8S_Namespace, DstK8S_Namespace) '
         f'(count_over_time({{app="netobserv-flowcollector"}}[{window}]))')
    url = (f"https://localhost:{os.environ['PORT']}/api/logs/v1/network/loki/api/v1/query?"
           + urllib.parse.urlencode({"query": q}))
    return [(r["metric"].get("SrcK8S_Namespace", ""), r["metric"].get("DstK8S_Namespace", ""),
             int(float(r["value"][1]))) for r in call(url)["data"]["result"]]


def scope_line(label, pairs):
    """One ✅/⚠️ line for [(src, dst, value)] against flow_ns."""
    inside = outside = 0
    others = set()
    for src, dst, n in pairs:
        if src in flow_ns or dst in flow_ns:
            inside += n
        else:
            outside += n
            others.update(x for x in (src, dst) if x)
    if outside == 0:
        return f"   ✅ {label}: {inside} flows, all to/from {','.join(flow_ns)}"
    return (f"   ⚠️  {label}: {outside} of {inside + outside} flows outside {','.join(flow_ns)} "
            f"(e.g. {', '.join(sorted(others)[:5]) or 'no namespace'})")


flow_ns = [n for n in os.environ.get("FLOW_NS", "").split(",") if n]
targets = os.environ.get("FLOW_TARGETS", "")

if sys.argv[1:] == ["--rank"]:
    counts = dict.fromkeys(flow_ns, 0)
    for src, dst, n in flow_pairs("10m"):
        for ns in {src, dst} & counts.keys():
            counts[ns] += n
    for ns, n in sorted(counts.items(), key=lambda kv: -kv[1]):
        if n:
            print(ns)
    sys.exit(0)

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
if not os.environ.get("VPOD"):
    print("   ❌ korrel8r check skipped: no running pod to start from"); fail = True
start = 'k8s:Pod.v1.:' + json.dumps({"namespace": os.environ["VNS"], "name": os.environ["VPOD"]},
                                      separators=(",", ":"))
try:
    if not os.environ.get("VPOD"):
        raise LookupError("skipped")
    g = call(f"https://localhost:{os.environ['KPORT']}/api/v1alpha1/graphs/neighbours",
             {"start": {"queries": [start]}, "depth": 1})
    nodes = {n.get("class"): n.get("count", 0) for n in (g or {}).get("nodes", [])}
    summary = ", ".join(f"{k}={v}" for k, v in sorted(nodes.items()))
    nf = {k: v for k, v in nodes.items() if k and k.startswith("netflow:")}
    if nf and any(v for v in nf.values()):
        print(f"   ✅ korrel8r neighbours of {os.environ['VNS']}/{os.environ['VPOD']} include netflow: {summary}")
    else:
        print(f"   ❌ korrel8r returned no netflow neighbours ({summary or 'empty graph'})"); fail = True
except LookupError:
    pass
except Exception as e:  # noqa: BLE001
    print(f"   ❌ korrel8r query failed: {e}"); fail = True

# 3. Loki flow filter scope (SrcK8S_Namespace/DstK8S_Namespace are Loki stream labels)
if flow_ns and ("Loki" in targets or targets == "AllOutputs"):
    try:
        print(scope_line("Loki flow scope (last 2 min)", flow_pairs("2m")))
    except Exception as e:  # noqa: BLE001
        print(f"   ⚠️  Loki flow scope query failed: {e}")

# 4. Metrics flow filter scope (flowlogs-pipeline netobserv_namespace_flows_total)
if flow_ns and ("Metrics" in targets or targets == "AllOutputs"):
    try:
        q = ("sum by (SrcK8S_Namespace, DstK8S_Namespace) "
             "(increase(netobserv_namespace_flows_total[2m]))")
        url = (f"https://localhost:{os.environ['PPORT']}/api/v1/query?"
               + urllib.parse.urlencode({"query": q}))
        pairs = [(r["metric"].get("SrcK8S_Namespace", ""), r["metric"].get("DstK8S_Namespace", ""),
                  round(float(r["value"][1]))) for r in call(url)["data"]["result"]]
        print(scope_line("Metrics flow scope (netobserv_namespace_flows_total, last 2 min)",
                         [x for x in pairs if x[2] > 0]))
    except Exception as e:  # noqa: BLE001
        print(f"   ⚠️  Metrics flow scope query failed: {e}")

sys.exit(1 if fail else 0)
