"""otlp.py — minimal stdlib OTLP/HTTP JSON span exporter for the incident demo.

The pinned ubi9/python-312-minimal image has no OpenTelemetry SDK and the demo
installs nothing, so spans are built by hand and POSTed as OTLP JSON to
$OTEL_EXPORTER_OTLP_ENDPOINT/v1/traces (crc-tracing-config collector 'otel' in
openshift-tracing; its k8s_attributes processor adds k8s.pod.name/namespace,
which korrel8r uses to link a Pod to its spans). W3C traceparent propagates the
trace from frontend to backend. Export failures never break the app: the first
one is logged as WARN, later ones are counted silently.
"""
import json
import os
import random
import threading
import time
import urllib.request

ENDPOINT = os.environ.get("OTEL_EXPORTER_OTLP_ENDPOINT", "").rstrip("/")
SERVICE = os.environ.get("OTEL_SERVICE_NAME", "unknown")
NAMESPACE = os.environ.get("POD_NAMESPACE", "incident-demo")
INTERNAL, SERVER, CLIENT = 1, 2, 3          # OTLP SpanKind
_buf, _lock, _state = [], threading.Lock(), {"failed": 0}


def _id(nbytes):
    return f"{random.getrandbits(nbytes * 8):0{nbytes * 2}x}"


def _attrs(d):
    out = []
    for k, v in d.items():
        if isinstance(v, bool):
            out.append({"key": k, "value": {"boolValue": v}})
        elif isinstance(v, int):
            out.append({"key": k, "value": {"intValue": str(v)}})
        else:
            out.append({"key": k, "value": {"stringValue": str(v)}})
    return out


def parse_traceparent(header):
    """'00-<trace>-<span>-01' → (trace_id, span_id) or (None, None)."""
    p = (header or "").split("-")
    if len(p) == 4 and len(p[1]) == 32 and len(p[2]) == 16:
        return p[1], p[2]
    return None, None


class Span:
    def __init__(self, name, kind=INTERNAL, trace_id=None, parent_id=None, **attrs):
        self.trace_id, self.span_id, self.parent_id = trace_id or _id(16), _id(8), parent_id or ""
        self.name, self.kind, self.attrs = name, kind, attrs
        self.start, self.status, self.events = time.time_ns(), {"code": 0}, []

    def traceparent(self):
        return f"00-{self.trace_id}-{self.span_id}-01"

    def error(self, message, **attrs):
        self.status = {"code": 2, "message": message}
        self.attrs.update(attrs)
        self.events.append({"timeUnixNano": str(time.time_ns()), "name": "exception",
                            "attributes": _attrs({"exception.message": message})})

    def end(self):
        if self.status["code"] == 0:
            self.status = {"code": 1}
        span = {"traceId": self.trace_id, "spanId": self.span_id, "parentSpanId": self.parent_id,
                "name": self.name, "kind": self.kind, "startTimeUnixNano": str(self.start),
                "endTimeUnixNano": str(time.time_ns()), "attributes": _attrs(self.attrs),
                "events": self.events, "status": self.status}
        with _lock:
            _buf.append(span)
            del _buf[:-2000]                # bounded when the collector is down


def flush(log=print):
    """POST buffered spans; returns the number sent (0 when disabled or failed)."""
    if not ENDPOINT:
        return 0
    with _lock:
        spans = _buf[:]
        _buf.clear()
    if not spans:
        return 0
    body = {"resourceSpans": [{
        "resource": {"attributes": _attrs({"service.name": SERVICE, "service.namespace": NAMESPACE})},
        "scopeSpans": [{"scope": {"name": "incident-demo"}, "spans": spans}]}]}
    req = urllib.request.Request(ENDPOINT + "/v1/traces", data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=3) as r:
            r.read()
        return len(spans)
    except Exception as e:  # noqa: BLE001 — tracing must never break the demo app
        _state["failed"] += 1
        if _state["failed"] == 1:
            log("WARN", f"OTLP export to {ENDPOINT} failed ({e}); spans dropped, further failures not logged")
        return 0


def start_exporter(log=print, interval=5):
    def loop():
        while True:
            time.sleep(interval)
            flush(log)
    threading.Thread(target=loop, daemon=True).start()
