#!/usr/bin/env python3
"""evidence.py — called by `demo.sh evidence` (port-forwards already open).

Shows the evidence the Troubleshooting Panel walks through, measured from
the same backends:
  1. Loki (logging tenant 'application'): backend ERROR lines and frontend
     '-> 502' lines in namespace NS over the last WINDOW minutes, with the
     newest line of each.
  2. korrel8r neighbours (depth 1) of the frontend pod: which signal classes
     the panel can jump to (log:, netflow:, metric:, alert:, ...).

Env: TOKEN, LPORT (logging-loki-gateway-http), KPORT (korrel8r), NS, POD
(frontend pod), WINDOW (minutes, default 30).
Exit 0 when backend ERROR lines, frontend 502 lines, and korrel8r log: plus
netflow: neighbours are all present; 1 otherwise. Prints only measured data.
"""
import json
import os
import ssl
import sys
import time
import urllib.parse
import urllib.request

CTX = ssl._create_unverified_context()  # localhost port-forward to a service-CA cert
HDR = {"Authorization": "Bearer " + os.environ["TOKEN"]}
NS, POD = os.environ["NS"], os.environ["POD"]
WINDOW = int(os.environ.get("WINDOW", "30"))
LOKI = f"https://localhost:{os.environ['LPORT']}/api/logs/v1/application/loki/api/v1"


def call(url, body=None):
    data = json.dumps(body).encode() if body is not None else None
    hdr = dict(HDR, **({"Content-Type": "application/json"} if data else {}))
    req = urllib.request.Request(url, data=data, headers=hdr, method="POST" if data else "GET")
    with urllib.request.urlopen(req, context=CTX, timeout=60) as r:
        return json.loads(r.read() or b"null")


def loki(path, **q):
    return call(LOKI + path + "?" + urllib.parse.urlencode(q))["data"]["result"]


fail = False
checks = [("backend", "ERROR", "backend ERROR lines"), ("frontend", "-> 502", "frontend 502 lines")]
for container, needle, label in checks:
    sel = '{kubernetes_namespace_name="%s",kubernetes_container_name="%s"} |= "%s"' % (NS, container, needle)
    try:
        res = loki("/query", query=f"sum(count_over_time({sel} [{WINDOW}m]))")
        n = int(float(res[0]["value"][1])) if res else 0
        if n == 0:
            print(f"   ❌ Loki: no {label} in {NS} (last {WINDOW} min)"); fail = True
            continue
        now = time.time()
        last = loki("/query_range", query=sel, start=int((now - WINDOW * 60) * 1e9), end=int(now * 1e9),
                    limit=1, direction="backward")
        line = last[0]["values"][0][1] if last and last[0]["values"] else "?"
        try:  # ViaQ records are JSON; show the message only
            line = json.loads(line).get("message", line)
        except ValueError:
            pass
        print(f"   ✅ Loki: {n} {label} in {NS} (last {WINDOW} min) — newest: {line.strip()[:160]}")
    except Exception as e:  # noqa: BLE001 — report the real error
        print(f"   ❌ Loki query for {label} failed: {e}"); fail = True

start = 'k8s:Pod.v1.:' + json.dumps({"namespace": NS, "name": POD}, separators=(",", ":"))
try:
    g = call(f"https://localhost:{os.environ['KPORT']}/api/v1alpha1/graphs/neighbours",
             {"start": {"queries": [start]}, "depth": 1})
    nodes = {n.get("class"): n.get("count", 0) for n in (g or {}).get("nodes", [])}
    summary = ", ".join(f"{k}={v}" for k, v in sorted(nodes.items()) if k)
    have = {p: any(k and k.startswith(p) and v for k, v in nodes.items()) for p in ("log:", "netflow:")}
    mark = "✅" if all(have.values()) else "❌"
    print(f"   {mark} korrel8r neighbours of pod {NS}/{POD}: {summary or 'empty graph'}")
    for p, ok in have.items():
        if not ok:
            print(f"   ❌ korrel8r: no {p} neighbours"); fail = True
except Exception as e:  # noqa: BLE001
    print(f"   ❌ korrel8r query failed: {e}"); fail = True

sys.exit(1 if fail else 0)
