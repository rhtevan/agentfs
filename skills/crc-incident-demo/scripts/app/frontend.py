#!/usr/bin/env python3
"""frontend.py — incident-demo frontend (mounted from ConfigMap incident-demo-app).

Calls BACKEND_URL once per second. Every 10 s it logs one INFO summary of
the successful calls; every failed call logs one ERROR line
("-> 502 backend unreachable: <reason> trace_id=<id>"). Each call is a CLIENT
span "GET /api/orders" (otlp.py; W3C traceparent sent to the backend), status
ERROR when the call fails. Serves on :8080:
  /metrics  incident_demo_frontend_requests_total{code="200"|"502"} and
            incident_demo_frontend_request_duration_seconds{code} (histogram;
            UWM scrapes it)
  /healthz  always 200 (the frontend itself stays up during the incident)
"""
import os
import sys
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import otlp  # noqa: E402 — sibling file from the same ConfigMap

BACKEND = os.environ.get("BACKEND_URL", "http://backend:8080/api/orders")
BUCKETS = (0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5)
COUNTS = {"200": 0, "502": 0}
HIST = {c: {"b": [0] * len(BUCKETS), "sum": 0.0} for c in COUNTS}
LOCK = threading.Lock()


def log(level, msg):
    ts = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    print(f"{ts} {level} frontend {msg}", flush=True)


def caller():
    ok, ok_ms, last = 0, 0.0, time.monotonic()
    while True:
        t0 = time.monotonic()
        span = otlp.Span("GET /api/orders", otlp.CLIENT, **{
            "http.request.method": "GET", "url.full": BACKEND, "server.address": "backend", "server.port": 8080})
        try:
            req = urllib.request.Request(BACKEND, headers={"traceparent": span.traceparent()})
            with urllib.request.urlopen(req, timeout=2) as r:
                r.read()
            code = "200"
            span.attrs["http.response.status_code"] = 200
            ok += 1
            ok_ms += (time.monotonic() - t0) * 1000
        except urllib.error.HTTPError as e:
            code = "502"
            span.error(f"backend returned HTTP {e.code}", **{"http.response.status_code": e.code})
            log("ERROR", f"GET /api/orders -> 502 backend returned HTTP {e.code} trace_id={span.trace_id}")
        except Exception as e:  # noqa: BLE001 — connection refused, timeout, DNS
            code = "502"
            reason = getattr(e, "reason", e)
            span.error(f"backend unreachable: {reason}", **{"error.type": type(reason).__name__})
            log("ERROR", f"GET /api/orders -> 502 backend unreachable: {reason} trace_id={span.trace_id}")
        span.end()
        dt = time.monotonic() - t0
        with LOCK:
            COUNTS[code] += 1
            h = HIST[code]
            h["sum"] += dt
            for i, le in enumerate(BUCKETS):
                if dt <= le:
                    h["b"][i] += 1
        if time.monotonic() - last >= 10:
            if ok:
                log("INFO", f"GET /api/orders -> 200 x{ok} in the last 10s (avg {ok_ms / ok:.0f} ms)")
            ok, ok_ms, last = 0, 0.0, time.monotonic()
        time.sleep(max(0.0, 1.0 - (time.monotonic() - t0)))


def metrics():
    name = "incident_demo_frontend_request_duration_seconds"
    with LOCK:
        lines = [
            "# HELP incident_demo_frontend_requests_total Frontend calls to the backend by result code.",
            "# TYPE incident_demo_frontend_requests_total counter",
        ] + [f'incident_demo_frontend_requests_total{{code="{c}"}} {n}' for c, n in sorted(COUNTS.items())]
        lines += [f"# HELP {name} Frontend call duration to the backend by result code.",
                  f"# TYPE {name} histogram"]
        for c, h in sorted(HIST.items()):
            lines += [f'{name}_bucket{{code="{c}",le="{le}"}} {n}' for le, n in zip(BUCKETS, h["b"])]
            lines += [f'{name}_bucket{{code="{c}",le="+Inf"}} {COUNTS[c]}',
                      f'{name}_sum{{code="{c}"}} {h["sum"]:.6f}', f'{name}_count{{code="{c}"}} {COUNTS[c]}']
    return "\n".join(lines) + "\n"


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):  # noqa: N802 — http.server API
        if self.path == "/metrics":
            body, ctype = metrics().encode(), "text/plain; version=0.0.4"
        elif self.path == "/healthz":
            body, ctype = b"ok\n", "text/plain"
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):  # quiet: scrapes and probes are not demo logs
        pass


log("INFO", f"starting, calling {BACKEND} every second, listening on :8080"
            f"{', traces → ' + otlp.ENDPOINT if otlp.ENDPOINT else ', tracing off'}")
otlp.start_exporter(log)
threading.Thread(target=caller, daemon=True).start()
ThreadingHTTPServer(("", 8080), Handler).serve_forever()
