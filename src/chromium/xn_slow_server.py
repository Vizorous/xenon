#!/usr/bin/env python3
# Fixture server for the Xenon self-test (`--xenon-selftest=loading|appearance`):
#   /slow.html   a page with 6 parser-blocking scripts, fetched in parallel but
#                answered 0.8s, 1.6s ... 4.8s late, so the load progress
#                rises gradually over ~5s
#   /auth        401 with Basic auth (HTTP auth dialog, `--xenon-selftest=prompts`)
#   /scheme.html sets its title to scheme-dark / scheme-light from
#                matchMedia('(prefers-color-scheme: dark)') and keeps it updated
#   anything else: a static file from <root> when a root dir is given
# Usage: xn_slow_server.py [port [root]]   (default 8799, no root)
import mimetypes, sys, time
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SCHEME = b"""<!doctype html><title>init</title><body>scheme<script>
const m = matchMedia('(prefers-color-scheme: dark)');
function u() { document.title = m.matches ? 'scheme-dark' : 'scheme-light'; }
u(); m.addEventListener('change', u);</script>"""


ROOT = sys.argv[2] if len(sys.argv) > 2 else None


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def handle(self):
        # Navigation, cancellation and closing a tab can all end a slow response.
        try:
            super().handle()
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _send(self, body, ctype, code=200, headers=None):
        self.send_response(code)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Cache-Control', 'no-store')
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def _pf(self, name):
        # Pathfinder fixtures: 200 / 401 / 403 / 'You need access', and a
        # cookie-guarded document (200 with the cookie pf=ok, else 403).
        cookies = self.headers.get('Cookie', '')
        extra = {}
        if name == 'ok':
            code, title = 200, 'Doc OK'
        elif name == 'denied':
            code, title = 403, 'Forbidden'
        elif name == 'unauth':
            code, title = 401, 'Sign in'
        elif name == 'needaccess':
            code, title = 200, 'You need access'
        elif name == 'login':
            code, title = 200, 'Logged in'
            extra = {'Set-Cookie': 'pf=ok; Path=/'}
        elif name.startswith('guarded'):
            code, title = (200, 'Guarded Doc') if 'pf=ok' in cookies else (403, 'Forbidden')
        else:
            code, title = 404, 'Not found'
        body = ('<!doctype html><title>%s</title><body>%s' % (title, title)).encode()
        self._send(body, 'text/html', code, extra)

    def do_GET(self):
        path, _, query = self.path.partition('?')
        if path == '/slow.html':
            scripts = ''.join('<script src="/slow.js?n=%d&q=%s"></script>' % (i, query)
                              for i in range(6))
            self._send(('<!doctype html><title>slow</title><body style="margin:0;'
                        'background:#fff"><h1>slow</h1>%s' % scripts).encode(), 'text/html')
        elif path == '/slow.js':
            n = int(query.split('&')[0].split('=')[1]) if query else 0
            time.sleep(0.8 * (n + 1))  # preloaded in parallel: stagger them
            self._send(b'/* slow */', 'application/javascript')
        elif path == '/auth':
            if 'Authorization' in self.headers:
                self._send(b'<!doctype html><title>authed</title>', 'text/html')
            else:
                self.send_response(401)
                self.send_header('WWW-Authenticate', 'Basic realm="xenon"')
                self.send_header('Content-Length', '0')
                self.end_headers()
        elif path == '/scheme.html':
            self._send(SCHEME, 'text/html')
        elif path.startswith('/pf/'):
            self._pf(path[4:])
        elif ROOT and (file := Path(ROOT) / path.rsplit('/', 1)[-1]).is_file():
            self._send(file.read_bytes(),
                       mimetypes.guess_type(str(file))[0] or 'application/octet-stream')
        else:
            self.send_error(404)


if __name__ == '__main__':
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8799
    ThreadingHTTPServer(('127.0.0.1', port), Handler).serve_forever()
