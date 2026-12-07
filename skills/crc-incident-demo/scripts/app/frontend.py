#!/usr/bin/env python3
"""frontend.py — incident-demo frontend (mounted from ConfigMap incident-demo-app).

Calls BACKEND_URL once per second. Every 10 s it logs one INFO summary of
the successful calls; every failed call logs one ERROR line
("-> 502 backend unreachable: <reason>"). Serves on :8080:
  /metrics  incident_demo_frontend_requests_total{code="200"|"502"} (UWM scrapes it)
  /healthz  always 200 (the frontend itself stays up during the incident)
"""
import os
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BACKEND = os.environ.get("BACKEND_URL", "http://backend:8080/api/orders")
COUNTS = {"200": 0, "502": 0}
LOCK = threading.Lock()


def log(level, msg):
    ts = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    print(f"{ts} {level} frontend {msg}", flush=True)


def caller():
    ok, ok_ms, last = 0, 0.0, time.monotonic()
    while True:
        t0 = time.monotonic()
        try:
            with urllib.request.urlopen(BACKEND, timeout=2) as r:
                r.read()
            code = "200"
            ok += 1
            ok_ms += (time.monotonic() - t0) * 1000
        except urllib.error.HTTPError as e:
            code = "502"
            log("ERROR", f"GET /api/orders -> 502 backend returned HTTP {e.code}")
        except Exception as e:  # noqa: BLE001 — connection refused, timeout, DNS
            code = "502"
            reason = getattr(e, "reason", e)
            log("ERROR", f"GET /api/orders -> 502 backend unreachable: {reason}")
        with LOCK:
            COUNTS[code] += 1
        if time.monotonic() - last >= 10:
            if ok:
                log("INFO", f"GET /api/orders -> 200 x{ok} in the last 10s (avg {ok_ms / ok:.0f} ms)")
            ok, ok_ms, last = 0, 0.0, time.monotonic()
        time.sleep(max(0.0, 1.0 - (time.monotonic() - t0)))


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):  # noqa: N802 — http.server API
        if self.path == "/metrics":
            with LOCK:
                lines = [
                    "# HELP incident_demo_frontend_requests_total Frontend calls to the backend by result code.",
                    "# TYPE incident_demo_frontend_requests_total counter",
                ] + [f'incident_demo_frontend_requests_total{{code="{c}"}} {n}' for c, n in sorted(COUNTS.items())]
            body, ctype = ("\n".join(lines) + "\n").encode(), "text/plain; version=0.0.4"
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


log("INFO", f"starting, calling {BACKEND} every second, listening on :8080")
threading.Thread(target=caller, daemon=True).start()
ThreadingHTTPServer(("", 8080), Handler).serve_forever()
