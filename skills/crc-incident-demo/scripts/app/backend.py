#!/usr/bin/env python3
"""backend.py — incident-demo backend (mounted from ConfigMap incident-demo-app).

Reads DATABASE_URL at start inside span "startup: connect orders database".
A valid postgres:// URL → serves /api/orders and /healthz on :8080. An invalid
URL (what `demo.sh trigger` sets) → logs one ERROR line with its trace_id,
ends the span with status ERROR, flushes it, and exits 1, so the pod
crash-loops. No real database is contacted: the URL is only validated
(simulated dependency). Each /api/orders call is a SERVER span (parent from
the frontend's traceparent) with a CLIENT child span "SELECT orders".
"""
import json
import os
import sys
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import otlp  # noqa: E402 — sibling file from the same ConfigMap


def log(level, msg):
    ts = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    print(f"{ts} {level} backend {msg}", flush=True)


url = os.environ.get("DATABASE_URL", "")
parsed = urllib.parse.urlparse(url)
log("INFO", "starting, reading DATABASE_URL from ConfigMap backend-config")
boot = otlp.Span("startup: connect orders database", otlp.INTERNAL,
                 **{"db.system": "postgresql", "config.source": "ConfigMap backend-config"})
if parsed.scheme != "postgres" or not parsed.hostname:
    time.sleep(2)  # looks like a connect attempt; gives the collector a stable line
    msg = f"invalid DATABASE_URL {url!r}: expected postgres://user@host:port/db"
    log("ERROR", f"{msg} - cannot connect to the orders database, exiting trace_id={boot.trace_id}")
    boot.error(msg)
    boot.end()
    otlp.flush(log)
    sys.exit(1)
DB = f"{parsed.hostname}:{parsed.port or 5432}"
boot.attrs["server.address"] = DB
boot.end()
log("INFO", f"config ok, orders database {DB} (simulated), listening on :8080")
otlp.start_exporter(log)


class Handler(BaseHTTPRequestHandler):
    def _send(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):  # noqa: N802 — http.server API
        if self.path == "/healthz":
            self._send(200, {"status": "ok"})
        elif self.path.startswith("/api/orders"):
            tid, pid = otlp.parse_traceparent(self.headers.get("traceparent"))
            srv = otlp.Span("GET /api/orders", otlp.SERVER, tid, pid,
                            **{"http.request.method": "GET", "url.path": "/api/orders"})
            db = otlp.Span("SELECT orders", otlp.CLIENT, srv.trace_id, srv.span_id,
                           **{"db.system": "postgresql", "server.address": DB, "db.operation.name": "SELECT"})
            time.sleep(0.002)  # simulated query
            db.end()
            self._send(200, {"orders": 3, "database": DB})
            srv.attrs["http.response.status_code"] = 200
            srv.end()
        else:
            self._send(404, {"error": "not found"})

    def log_message(self, *_):  # quiet: the frontend logs every call
        pass


ThreadingHTTPServer(("", 8080), Handler).serve_forever()
