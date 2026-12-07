#!/usr/bin/env python3
"""backend.py — incident-demo backend (mounted from ConfigMap incident-demo-app).

Reads DATABASE_URL at start. A valid postgres:// URL → serves /api/orders and
/healthz on :8080. An invalid URL (what `demo.sh trigger` sets) → logs one
ERROR line and exits 1, so the pod crash-loops. No real database is
contacted: the URL is only validated (simulated dependency).
"""
import json
import os
import sys
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def log(level, msg):
    ts = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    print(f"{ts} {level} backend {msg}", flush=True)


url = os.environ.get("DATABASE_URL", "")
parsed = urllib.parse.urlparse(url)
log("INFO", "starting, reading DATABASE_URL from ConfigMap backend-config")
if parsed.scheme != "postgres" or not parsed.hostname:
    time.sleep(2)  # looks like a connect attempt; gives the collector a stable line
    log("ERROR", f"invalid DATABASE_URL {url!r}: expected postgres://user@host:port/db "
                 "- cannot connect to the orders database, exiting")
    sys.exit(1)
DB = f"{parsed.hostname}:{parsed.port or 5432}"
log("INFO", f"config ok, orders database {DB} (simulated), listening on :8080")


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
            self._send(200, {"orders": 3, "database": DB})
        else:
            self._send(404, {"error": "not found"})

    def log_message(self, *_):  # quiet: the frontend logs every call
        pass


ThreadingHTTPServer(("", 8080), Handler).serve_forever()
