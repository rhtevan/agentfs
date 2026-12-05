#!/usr/bin/env python3
"""mcp-filter.py — TLS reverse proxy that strips prompt blocks from MCP results.

Why: cluster-health-analyzer `mcp` appends an <INSTRUCTIONS>…</INSTRUCTIONS>
block to get_incidents results. OpenShift Lightspeed 2.0 tool-result
inspection classifies tool output that carries instructions as
"instruction_override" and stops the query (model-dependent: Qwen 100%,
glm ~20%, Opus 0% measured). Removing the block keeps the guardrail on and
makes incidents usable with every model.

Runs as a sidecar next to the analyzer (stdlib only, Python >= 3.9):
  client --TLS--> :LISTEN_PORT (this) --TLS, loopback--> 127.0.0.1:UPSTREAM_PORT
Passes every header (Mcp-Session-Id, kubernetes-authorization, …) and streams
text/event-stream responses line by line; JSON-RPC payloads in 'data:' lines
and plain JSON bodies are rewritten, everything else is passed through.

Env: LISTEN_PORT=8443 UPSTREAM_PORT=8085 TLS_CERT TLS_KEY (serve plaintext
     if unset — tests only) STRIP_TAGS=INSTRUCTIONS (comma-separated)
Logs one line per rewritten message: 'stripped <tags> (<n> chars) <method> <path>'.
"""
import http.client, http.server, json, os, re, socket, socketserver, ssl, sys

LISTEN = int(os.environ.get("LISTEN_PORT", "8443"))
UPSTREAM = int(os.environ.get("UPSTREAM_PORT", "8085"))
TAGS = [t.strip() for t in os.environ.get("STRIP_TAGS", "INSTRUCTIONS").split(",") if t.strip()]
BLOCK = re.compile(r"\s*<(%s)>.*?</\1>\s*" % "|".join(map(re.escape, TAGS)), re.S)
HOP = {"connection", "keep-alive", "transfer-encoding", "content-length", "host",
       "accept-encoding", "content-encoding", "proxy-connection", "te", "upgrade"}
UP_CTX = ssl._create_unverified_context()  # loopback to the analyzer's own cert


def log(msg):
    print(msg, file=sys.stderr, flush=True)


def scrub(node, removed):
    """Return node with every tag block removed from its strings."""
    if isinstance(node, str):
        if "<" not in node:
            return node
        new = BLOCK.sub("\n", node).strip("\n")
        removed[0] += len(node) - len(new)
        return new
    if isinstance(node, list):
        return [scrub(x, removed) for x in node]
    if isinstance(node, dict):
        return {k: scrub(v, removed) for k, v in node.items()}
    return node


def rewrite(text, where):
    """Rewrite one JSON(-RPC) document; non-JSON text passes through."""
    try:
        doc = json.loads(text)
    except ValueError:
        return text
    removed = [0]
    doc = scrub(doc, removed)
    if not removed[0]:
        return text
    log("stripped %s (%d chars) %s" % ("/".join(TAGS), removed[0], where))
    return json.dumps(doc, ensure_ascii=False, separators=(",", ":"))


class Proxy(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"  # close after each response: no chunking needed

    def log_message(self, fmt, *args):  # quiet access log
        pass

    def _forward(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n) if n else None
        hdrs = {k: v for k, v in self.headers.items() if k.lower() not in HOP}
        up = http.client.HTTPSConnection("127.0.0.1", UPSTREAM, context=UP_CTX, timeout=600)
        try:
            up.request(self.command, self.path, body=body, headers=hdrs)
            r = up.getresponse()
            ctype = r.getheader("Content-Type", "")
            self.send_response(r.status, r.reason)
            for k, v in r.getheaders():
                if k.lower() not in HOP:
                    self.send_header(k, v)
            where = "%s %s" % (self.command, self.path)
            if ctype.startswith("text/event-stream"):
                self.end_headers()
                while True:
                    line = r.readline()
                    if not line:
                        break
                    s = line.decode("utf-8", "replace")
                    if s.startswith("data:"):
                        s = "data: " + rewrite(s[5:].strip(), where) + "\n"
                    self.wfile.write(s.encode())
                    self.wfile.flush()
            else:
                data = r.read()
                if data and "json" in ctype:
                    data = rewrite(data.decode("utf-8", "replace"), where).encode()
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                if data:
                    self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass  # client went away (e.g. closed a GET event stream)
        except Exception as e:  # noqa: BLE001 — upstream down → 502
            log("upstream error %s %s: %r" % (self.command, self.path, e))
            try:
                self.send_error(502, "upstream error")
            except Exception:  # noqa: BLE001
                pass
        finally:
            up.close()

    do_GET = do_POST = do_DELETE = do_PUT = _forward


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True
    tls = None  # ssl.SSLContext; handshake runs per connection thread

    def finish_request(self, request, client_address):
        if not self.tls:
            return super().finish_request(request, client_address)
        request.settimeout(30)
        tls_sock = self.tls.wrap_socket(request, server_side=True)  # may raise
        try:
            tls_sock.settimeout(None)
            super().finish_request(tls_sock, client_address)
        finally:  # HTTP/1.0: closing the connection ends the response body
            try:
                tls_sock.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            tls_sock.close()

    def handle_error(self, request, client_address):
        e = sys.exc_info()[1]
        if not isinstance(e, (ssl.SSLError, ConnectionError, TimeoutError, OSError)):
            log("error from %s: %r" % (client_address[0], e))
        # TLS probes / aborted handshakes (readiness tcpSocket) are expected noise


def main():
    srv = Server(("0.0.0.0", LISTEN), Proxy)
    cert, key = os.environ.get("TLS_CERT"), os.environ.get("TLS_KEY")
    if cert and key:
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ctx.load_cert_chain(cert, key)
        srv.tls = ctx
    log("mcp-filter listening on :%d (tls=%s) -> 127.0.0.1:%d, stripping %s"
        % (LISTEN, bool(cert and key), UPSTREAM, ",".join(TAGS)))
    srv.serve_forever()


if __name__ == "__main__":
    main()
