#!/usr/bin/env python3
"""tracegen.py — send test traces over OTLP/HTTP JSON with the stdlib only.

Env: OTLP_ENDPOINT (e.g. http://otel-collector.openshift-tracing.svc:4318),
     TRACES (default 5), SPANS (spans per trace, default 3),
     SERVICE (service.name, default goose-tracegen).
Prints one 'TRACE_ID=<hex>' line per trace, then 'SENT_OK traces=N spans=M',
or 'HTTP <code>: ...' and exits 1.
"""
import json, os, secrets, sys, time, urllib.request

EP = os.environ["OTLP_ENDPOINT"].rstrip("/") + "/v1/traces"
TRACES = int(os.environ.get("TRACES", "5"))
SPANS = int(os.environ.get("SPANS", "3"))
SERVICE = os.environ.get("SERVICE", "goose-tracegen")


def span(trace_id, span_id, parent, name, start_ns, dur_ns):
    s = {"traceId": trace_id, "spanId": span_id, "name": name, "kind": 2 if not parent else 1,
         "startTimeUnixNano": str(start_ns), "endTimeUnixNano": str(start_ns + dur_ns),
         "attributes": [{"key": "crc.test", "value": {"stringValue": "crc-tracing-config"}}],
         "status": {"code": 1}}
    if parent:
        s["parentSpanId"] = parent
    return s


spans, ids = [], []
now = time.time_ns()
for t in range(TRACES):
    tid = secrets.token_hex(16)
    ids.append(tid)
    root = secrets.token_hex(8)
    start = now - (TRACES - t) * 1_000_000_000
    spans.append(span(tid, root, None, "GET /tracegen", start, 300_000_000))
    for i in range(1, SPANS):
        spans.append(span(tid, secrets.token_hex(8), root, f"step-{i}", start + i * 50_000_000, 80_000_000))

body = {"resourceSpans": [{
    "resource": {"attributes": [{"key": "service.name", "value": {"stringValue": SERVICE}}]},
    "scopeSpans": [{"scope": {"name": "tracegen"}, "spans": spans}]}]}
req = urllib.request.Request(EP, data=json.dumps(body).encode(), method="POST",
                             headers={"Content-Type": "application/json"})
try:
    with urllib.request.urlopen(req, timeout=30) as r:
        r.read()
except urllib.error.HTTPError as e:
    print(f"HTTP {e.code}: {e.read()[:300]!r}")
    sys.exit(1)
for tid in ids:
    print(f"TRACE_ID={tid}")
print(f"SENT_OK traces={TRACES} spans={len(spans)}")
