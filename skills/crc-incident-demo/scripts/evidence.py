#!/usr/bin/env python3
"""evidence.py — called by `demo.sh evidence` (port-forwards already open).

Measures what the console shows during the incident, from the same backends:
  1. Logs (logging LokiStack, tenant 'application'): backend ERROR lines and
     frontend '-> 502' lines in NS over the last WINDOW minutes, newest of each.
  2. Traces (Tempo 'platform', korrel8r's /api/search path): frontend spans with
     status error and backend 'startup: connect orders database' error spans.
  3. Network Traffic (NetObserv LokiStack, tenant 'network'): frontend → backend
     flow records of the last 2 min. Pass when SYN-only records (handshakes
     never answered) outnumber records with ACK: a healthy run also has a few
     SYN-only records (a connection can be split across flow records;
     measured 8 SYN-only vs 46 ACK in 3 min).
  4. Network Health (Thanos): the alert A_NET is listed by the rules API with
     match[]={netobserv="true"} (the query the Network Health page makes) and
     its current state.
  5. korrel8r neighbours (depth 1) of the frontend pod: log:, trace: and
     netflow: are required (also shows metric:, alert:, k8s:...).

Env: TOKEN, LPORT (logging-loki-gateway-http), KPORT (korrel8r), NPORT
(netobserv loki-gateway-http), TPORT (tempo-platform-gateway :8080), THANOS
(thanos-querier route host), A_NET, NS, POD (frontend pod), WINDOW (minutes,
default 30). Exit 0 when every check passes, 1 otherwise. Prints only
measured data.
"""
import json
import os
import ssl
import sys
import time
import urllib.parse
import urllib.request

CTX = ssl._create_unverified_context()  # localhost port-forwards to service-CA certs
HDR = {"Authorization": "Bearer " + os.environ["TOKEN"]}
NS, POD = os.environ["NS"], os.environ["POD"]
WINDOW = int(os.environ.get("WINDOW", "30"))
LOKI = f"https://localhost:{os.environ['LPORT']}/api/logs/v1/application/loki/api/v1"
NETLOKI = f"https://localhost:{os.environ['NPORT']}/api/logs/v1/network/loki/api/v1"
TEMPO = f"https://localhost:{os.environ['TPORT']}/api/traces/v1/platform/tempo/api"
THANOS = f"https://{os.environ['THANOS']}/api/v1"
NOW = time.time()
fail = False


def call(url, body=None):
    data = json.dumps(body).encode() if body is not None else None
    hdr = dict(HDR, **({"Content-Type": "application/json"} if data else {}))
    req = urllib.request.Request(url, data=data, headers=hdr, method="POST" if data else "GET")
    with urllib.request.urlopen(req, context=CTX, timeout=60) as r:
        return json.loads(r.read() or b"null")


def get(base, path, **q):
    return call(base + path + "?" + urllib.parse.urlencode(q))


def bad(msg):
    global fail
    print(f"   ❌ {msg}")
    fail = True


# 1. Logs ------------------------------------------------------------------
print(" Logs (Observe → Logs, tenant application)")
for container, needle, label in [("backend", "ERROR", "backend ERROR lines"), ("frontend", "-> 502", "frontend 502 lines")]:
    sel = '{kubernetes_namespace_name="%s",kubernetes_container_name="%s"} |= "%s"' % (NS, container, needle)
    try:
        res = get(LOKI, "/query", query=f"sum(count_over_time({sel} [{WINDOW}m]))")["data"]["result"]
        n = int(float(res[0]["value"][1])) if res else 0
        if n == 0:
            bad(f"Loki: no {label} in {NS} (last {WINDOW} min)")
            continue
        last = get(LOKI, "/query_range", query=sel, start=int((NOW - WINDOW * 60) * 1e9), end=int(NOW * 1e9),
                   limit=1, direction="backward")["data"]["result"]
        line = last[0]["values"][0][1] if last and last[0]["values"] else "?"
        try:  # ViaQ records are JSON; show the message only
            line = json.loads(line).get("message", line)
        except ValueError:
            pass
        print(f"   ✅ Loki: {n} {label} (last {WINDOW} min) — newest: {line.strip()[:170]}")
    except Exception as e:  # noqa: BLE001 — report the real error
        bad(f"Loki query for {label} failed: {e}")

# 2. Traces ----------------------------------------------------------------
print(" Traces (Observe → Traces, Tempo platform)")
for label, q in [("frontend error spans (GET /api/orders, backend unreachable)",
                  '{resource.service.name="frontend" && status=error}'),
                 ("backend startup error spans (invalid DATABASE_URL)",
                  '{resource.service.name="backend" && name="startup: connect orders database" && status=error}')]:
    try:
        tr = get(TEMPO, "/search", q=q, start=int(NOW - WINDOW * 60), end=int(NOW), limit=100).get("traces", [])
        if tr:
            newest = max(tr, key=lambda t: int(t.get("startTimeUnixNano", "0")))
            print(f"   ✅ Tempo: {len(tr)}{'+' if len(tr) == 100 else ''} traces with {label} (last {WINDOW} min)"
                  f" — newest trace {newest.get('traceID', '?')}")
        else:
            bad(f"Tempo: no traces with {label} (last {WINDOW} min)")
    except Exception as e:  # noqa: BLE001
        bad(f"Tempo search failed: {e}")

# 3. Network Traffic -------------------------------------------------------
print(" Network Traffic (Observe → Network Traffic, NetObserv flows)")
try:
    sel = ('{app="netobserv-flowcollector",SrcK8S_Namespace="%s",DstK8S_Namespace="%s"} | json'
           ' | SrcK8S_OwnerName="frontend" | DstK8S_OwnerName="backend"' % (NS, NS))
    res = get(NETLOKI, "/query_range", query=sel, start=int((NOW - 120) * 1e9), end=int(NOW * 1e9),
              limit=2000, direction="backward")["data"]["result"]
    syn_only = acked = 0
    for stream in res:
        for _, line in stream["values"]:
            flags = json.loads(line).get("Flags") or []
            if flags == ["SYN"]:
                syn_only += 1
            elif "ACK" in flags or "SYN_ACK" in flags:
                acked += 1
    msg = f"frontend → backend :8080 flows (last 2 min): {syn_only} SYN only (never answered), {acked} with ACK"
    if syn_only > acked:
        print(f"   ✅ {msg}")
    else:
        bad(msg + " — handshakes mostly answered (healthy)")
except Exception as e:  # noqa: BLE001
    bad(f"NetObserv Loki query failed: {e}")

# 4. Network Health --------------------------------------------------------
print(" Network Health (Observe → Network Health → Namespaces)")
a_net = os.environ["A_NET"]
try:
    groups = get(THANOS, "/rules", type="alert", **{"match[]": '{netobserv="true"}'})["data"]["groups"]
    rule = next((r for g in groups for r in g["rules"] if r.get("name") == a_net), None)
    if rule is None:
        bad(f"rules API (match netobserv=\"true\") does not list {a_net} — Network Health will not show it")
    else:
        alerts = [a for a in rule.get("alerts", []) if a.get("labels", {}).get("namespace") == NS]
        states = sorted({a.get("state", "?") for a in alerts}) or ["inactive"]
        val = next((a.get("value") for a in alerts if a.get("state") == "firing"), None)
        if "firing" in states:
            print(f"   ✅ {a_net} firing (listed with netobserv=\"true\"; value {float(val):.0f}% undelivered)")
        else:
            bad(f"{a_net} listed with netobserv=\"true\" but {'/'.join(states)} — not firing yet")
except Exception as e:  # noqa: BLE001
    bad(f"Thanos rules query failed: {e}")

# 5. Troubleshooting Panel -------------------------------------------------
print(" Troubleshooting Panel (korrel8r neighbours of the frontend pod)")
start = 'k8s:Pod.v1.:' + json.dumps({"namespace": NS, "name": POD}, separators=(",", ":"))
try:
    g = call(f"https://localhost:{os.environ['KPORT']}/api/v1alpha1/graphs/neighbours",
             {"start": {"queries": [start]}, "depth": 1})
    nodes = {n.get("class"): n.get("count", 0) for n in (g or {}).get("nodes", [])}
    summary = ", ".join(f"{k}={v}" for k, v in sorted(nodes.items()) if k)
    have = {p: any(k and k.startswith(p) and v for k, v in nodes.items()) for p in ("log:", "trace:", "netflow:")}
    print(f"   {'✅' if all(have.values()) else '❌'} korrel8r neighbours of pod {NS}/{POD}: {summary or 'empty graph'}")
    for p, ok in have.items():
        if not ok:
            bad(f"korrel8r: no {p} neighbours")
except Exception as e:  # noqa: BLE001
    bad(f"korrel8r query failed: {e}")

sys.exit(1 if fail else 0)
