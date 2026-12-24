#!/usr/bin/env python3
"""Second local fixture server for the full-mode scenarios: HTTP auth, status
codes, redirects, cookies, a PDF and slow / broken downloads. 127.0.0.1 only.
Usage: fm_server.py PORT. The Basic auth pair is a throwaway test value that
exists only in this fixture."""
import base64
import http.server
import sys
import time
from urllib.parse import parse_qs, urlparse

AUTH = "Basic " + base64.b64encode(b"fm:fixture").decode()


def pdf():
    objs = [
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]>>",
    ]
    out, offs = b"%PDF-1.4\n", []
    for i, body in enumerate(objs, 1):
        offs.append(len(out))
        out += b"%d 0 obj" % i + body + b"endobj\n"
    xref = len(out)
    out += b"xref\n0 4\n0000000000 65535 f \n"
    out += b"".join(b"%010d 00000 n \n" % o for o in offs)
    return out + b"trailer<</Size 4/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF\n" % xref


class Handler(http.server.BaseHTTPRequestHandler):
    def page(self, code, title, headers=()):
        body = ("<!doctype html><title>%s</title><h1>%s</h1>" % (title, title)).encode()
        self.send_response(code)
        for k, v in headers:
            self.send_header(k, v)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        u = urlparse(self.path)
        q = parse_qs(u.query)
        if u.path == "/auth":
            if self.headers.get("Authorization") == AUTH:
                return self.page(200, "auth-ok")
            return self.page(401, "auth-needed", [("WWW-Authenticate", 'Basic realm="fm"')])
        if u.path.startswith("/status/"):
            code = int(u.path.rsplit("/", 1)[1])
            return self.page(code, "status-%d" % code)
        if u.path == "/redirect":
            return self.page(302, "moved", [("Location", "/landed?from=302")])
        if u.path == "/landed":
            return self.page(200, "landed")
        if u.path == "/cookie/set":
            value = q.get("v", ["x"])[0]
            return self.page(200, "cookie-set", [("Set-Cookie", "fm=%s; Max-Age=3600; Path=/" % value)])
        if u.path == "/cookie/get":
            jar = dict(p.strip().split("=", 1) for p in self.headers.get("Cookie", "").split(";") if "=" in p)
            return self.page(200, "cookie-%s" % jar.get("fm", "none"))
        if u.path == "/doc.pdf":
            body = pdf()
            self.send_response(200)
            self.send_header("Content-Type", "application/pdf")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            return self.wfile.write(body)
        if u.path in ("/slow.bin", "/broken.bin"):
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Disposition", "attachment")
            self.send_header("Content-Length", str(8 * 1024 * 1024))
            self.end_headers()
            try:
                for _ in range(8 if u.path == "/broken.bin" else 512):
                    self.wfile.write(b"\0" * 16384)
                    time.sleep(0.1 if u.path == "/broken.bin" else 0.25)
            except (BrokenPipeError, ConnectionResetError):
                pass
            self.close_connection = True
            return
        return self.page(404, "status-404")

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s\n" % (self.command, fmt % args))


http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
