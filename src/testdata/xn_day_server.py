#!/usr/bin/env python3
# Fixture server for the day-to-day self-test phases (chromium/xn_selftest_day.inc).
# Everything chromium/xn_slow_server.py serves, plus:
#   /day/landed.html        <title>Landed</title> (any query)
#   /day/redirect?n=K       302 chain of K hops to /day/landed.html?from=redirect
#   /day/links.html         a target=_blank link (#blank) to /day/landed.html?via=blank
#   /day/slowdl.bin         2 MiB attachment sent in 64 KiB chunks, 0.2 s apart
#                           (about 6 s: time to pause and resume)
# Usage: xn_day_server.py [port [root [https_port cert key]]]
#   With https_port / cert / key, the same routes are also served over TLS with
#   that (self-signed) certificate: the HTTPS warning page scenario.
import os, ssl, sys, threading, time
from http.server import ThreadingHTTPServer

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'chromium'))
import xn_slow_server  # noqa: E402

LANDED = b'<!doctype html><title>Landed</title><body>landed'
LINKS = (b'<!doctype html><title>Links</title><body>'
         b'<a id="blank" target="_blank" href="/day/landed.html?via=blank">blank</a>')
CHUNK = 64 * 1024
TOTAL = 2 * 1024 * 1024


class DayHandler(xn_slow_server.Handler):
    def do_GET(self):
        path, _, query = self.path.partition('?')
        if path == '/day/landed.html':
            self._send(LANDED, 'text/html')
        elif path == '/day/links.html':
            self._send(LINKS, 'text/html')
        elif path == '/day/redirect':
            n = 0
            for part in query.split('&'):
                if part.startswith('n='):
                    n = int(part[2:] or 0)
            target = '/day/redirect?n=%d' % (n - 1) if n > 1 else '/day/landed.html?from=redirect'
            self.send_response(302)
            self.send_header('Location', target)
            self.send_header('Content-Length', '0')
            self.send_header('Cache-Control', 'no-store')
            self.end_headers()
        elif path == '/day/slowdl.bin':
            self.send_response(200)
            self.send_header('Content-Type', 'application/octet-stream')
            self.send_header('Content-Disposition', 'attachment; filename="slowdl.bin"')
            self.send_header('Content-Length', str(TOTAL))
            self.send_header('Cache-Control', 'no-store')
            self.end_headers()
            sent = 0
            try:
                while sent < TOTAL:
                    self.wfile.write(b'x' * CHUNK)
                    self.wfile.flush()
                    sent += CHUNK
                    time.sleep(0.2)
            except (BrokenPipeError, ConnectionResetError):
                pass
        else:
            super().do_GET()


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8799
    xn_slow_server.ROOT = sys.argv[2] if len(sys.argv) > 2 else None
    if len(sys.argv) > 5:
        https = ThreadingHTTPServer(('127.0.0.1', int(sys.argv[3])), DayHandler)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(sys.argv[4], sys.argv[5])
        https.socket = ctx.wrap_socket(https.socket, server_side=True)
        threading.Thread(target=https.serve_forever, daemon=True).start()
    ThreadingHTTPServer(('127.0.0.1', port), DayHandler).serve_forever()


if __name__ == '__main__':
    main()
