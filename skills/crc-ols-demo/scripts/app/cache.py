#!/usr/bin/env python3
"""cache.py — ols-demo workload (mounted from ConfigMap ols-demo-app).

An in-memory cache that "warms up" by adding a 1 MiB entry every 0.25 s.
CACHE_MAX_ENTRIES (from ConfigMap cache-config) bounds it: oldest entries
are evicted beyond that count. CACHE_MAX_ENTRIES=0 disables eviction (what
`demo.sh trigger` sets) → memory grows ~4 MiB/s until the container's
128Mi limit OOMKills it, again and again. Serves /healthz on :8080.
"""
import collections
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ENTRY = 1 << 20  # 1 MiB per entry


def log(level, msg):
    ts = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    print(f"{ts} {level} cache {msg}", flush=True)


try:
    MAX = int(os.environ.get("CACHE_MAX_ENTRIES", "0"))
except ValueError:
    MAX = 0
cache = collections.OrderedDict()

log("INFO", f"starting, CACHE_MAX_ENTRIES={MAX} (from ConfigMap cache-config)")
if MAX <= 0:
    log("WARN", "CACHE_MAX_ENTRIES=0: eviction disabled, the cache grows without bound")


def warm():
    n, last = 0, 0.0
    while True:
        n += 1
        cache[n] = b"\x01" * ENTRY  # filled bytes: really resident
        evicted = 0
        while MAX > 0 and len(cache) > MAX:
            cache.popitem(last=False)
            evicted += 1
        if time.monotonic() - last >= 5:
            limit = "unbounded" if MAX <= 0 else str(MAX)
            log("INFO", f"entries={len(cache)} size={len(cache)} MiB max_entries={limit}")
            last = time.monotonic()
        time.sleep(0.25)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):  # noqa: N802 — http.server API
        code, body = (200, b"ok\n") if self.path == "/healthz" else (404, b"not found\n")
        self.send_response(code)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


threading.Thread(target=warm, daemon=True).start()
ThreadingHTTPServer(("", 8080), Handler).serve_forever()
