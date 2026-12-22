#!/bin/bash
# Regenerates every fixture the Xenon Chromium self-test (`--xenon-selftest`)
# needs. Usage: make_fixtures.sh [dir]   (default /tmp/xenon-fixtures)
# Layout:
#   <dir>/www/            served by xn_slow_server.py (port 8799): pages,
#                         xenon-test.bin, ac-*.html, fav.html, xn-popup.html, xn-app.html
#   <dir>/ext/{test,badge,spin,noicon,disabled}/   unpacked MV3 extensions
set -euo pipefail
ROOT="${1:-/tmp/xenon-fixtures}"
mkdir -p "$ROOT/www" "$ROOT/ext"

python3 - "$ROOT" <<'PY'
import json, os, struct, sys, zlib

root = sys.argv[1]

def png(path, size=48, rgb=(66, 133, 244)):
    row = b'\x00' + bytes(rgb) * size
    raw = row * size
    def chunk(t, d):
        c = struct.pack('>I', len(d)) + t + d
        return c + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    data = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', size, size, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))
    open(path, 'wb').write(data)

def ext(name, title, bg_js, icon=True, popup=False):
    d = os.path.join(root, 'ext', name)
    os.makedirs(d, exist_ok=True)
    action = {'default_title': title}
    if icon:
        action['default_icon'] = {'48': 'icon.png'}
        png(os.path.join(d, 'icon.png'))
    if popup:
        action['default_popup'] = 'popup.html'
        open(os.path.join(d, 'popup.html'), 'w').write(
            '<!doctype html><title>popup</title><body style="width:200px;height:80px">'
            'Xenon test popup</body>')
    manifest = {'manifest_version': 3, 'name': title, 'version': '1.0', 'action': action,
                'background': {'service_worker': 'bg.js'}}
    json.dump(manifest, open(os.path.join(d, 'manifest.json'), 'w'), indent=1)
    open(os.path.join(d, 'bg.js'), 'w').write(bg_js)

# kTestExtensionName: badge "88", red bg (0xd93025), yellow text (0xffff00), popup.
ext('test', 'Xenon Test Extension',
    "chrome.action.setBadgeText({text:'88'});"
    "chrome.action.setBadgeBackgroundColor({color:'#d93025'});"
    "chrome.action.setBadgeTextColor({color:'#ffff00'});", popup=True)
# kBadgeExtensionName: "999+" green, white text.
ext('badge', 'Xenon Badge Extension',
    "chrome.action.setBadgeText({text:'999+'});"
    "chrome.action.setBadgeBackgroundColor({color:'#188038'});"
    "chrome.action.setBadgeTextColor({color:'#ffffff'});")
# Robustness: badge text changes every 40 ms (keepalive ping keeps the worker up).
ext('spin', 'Xenon Robust Spin Extension',
    "let n=0;setInterval(()=>{chrome.action.setBadgeText({text:String(++n%100)});"
    "chrome.action.setBadgeBackgroundColor({color:n%2?'#d93025':'#1a73e8'});},40);")
ext('noicon', 'Xenon Robust NoIcon Extension', "/* no icon, no badge */", icon=False)
ext('disabled', 'Xenon Robust Disabled Extension', "chrome.action.disable();")

www = os.path.join(root, 'www')
def page(name, body):
    open(os.path.join(www, name), 'w').write(body)
page('fav.html', '<link rel=icon href="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 '
     'width=%2716%27 height=%2716%27%3E%3Crect width=%2716%27 height=%2716%27 fill=%27%23e91e63%27/%3E'
     '%3C/svg%3E"><title>fav</title><body>fav</body>')
# The welcome's icon prefetch (phase welcome): the apple-touch-icon (green)
# must win over the small rel=icon (red).
page('xn-welcome-app.html', '<!doctype html><link rel=icon href="xn-welcome-small.png">'
     '<link rel="apple-touch-icon" sizes="180x180" href="/xn-welcome-touch.png"><title>app</title>')
png(os.path.join(www, 'xn-welcome-touch.png'), 180, (0, 200, 83))
png(os.path.join(www, 'xn-welcome-small.png'), 16, (220, 40, 40))
page('xn-popup.html', '<!doctype html><title>XNPopup</title><body style="background:#fff">popup</body>')
page('xn-red.html', '<!doctype html><title>xn-red.html</title><body style="margin:0;height:100vh;background:#dc2828"></body>')
page('xn-blue.html', '<!doctype html><title>xn-blue.html</title><body style="margin:0;height:100vh;background:#2850dc"></body>')
# Phase pepc: the page embedded permission element, as Meet's "Use camera"
# (<usermedia type=camera>: needs --enable-blink-features=UserMediaElementLegacy).
page('xn-pepc.html', '<!doctype html><title>pepc</title><body style="margin:0;background:#fff">'
     '<div style="position:absolute;left:240px;top:200px"><usermedia id=p type="camera"></usermedia></div>'
     '<script>const p=document.getElementById("p");'
     'function rect(){const r=p.getBoundingClientRect();'
     'document.title="rect:"+[r.left,r.top,r.width,r.height].map(Math.round).join(",")}'
     'function cam(){navigator.permissions.query({name:"camera"}).then(s=>{document.title="cam:"+s.state})}'
     '</script></body>')
# Phase peek: links to the same host and to the other loopback name (127.0.0.1
# <-> localhost: another site), target=_blank; mousedowns are counted (a click
# on the dimmed page must never reach it).
page('xn-peek.html', '<!doctype html><title>peek-a</title><style>a{position:absolute;left:40px;'
     'display:block;width:260px;height:44px;background:#ddd;font:16px sans-serif;line-height:44px}'
     '</style><body style="margin:0;height:100vh;background:#fff">'
     '<a id=same href="xn-peek-b.html" style="top:40px">same</a>'
     '<a id=cross style="top:100px">cross</a>'
     '<a id=blank target=_blank style="top:160px">blank</a>'
     '<a id=cross2 style="top:220px">cross2</a>'
     '<script>var other=location.hostname=="localhost"?"127.0.0.1":"localhost";'
     'var o=location.protocol+"//"+other+":"+location.port+"/";'
     'cross.href=o+"xn-peek-b.html";blank.href=o+"xn-peek-b.html";cross2.href=o+"xn-peek-c.html";'
     'var downs=0;addEventListener("mousedown",()=>downs++,true);'
     'function rect(id){const r=document.getElementById(id).getBoundingClientRect();'
     'document.title="rect:"+[r.left,r.top,r.width,r.height].map(Math.round).join(",")}'
     'function count(){document.title="downs:"+downs}</script></body>')
page('xn-peek-b.html', '<!doctype html><title>peek-b</title><body style="margin:0;height:100vh;background:#e8f0ff">b</body>')
page('xn-peek-c.html', '<!doctype html><title>peek-c</title><body style="margin:0;height:100vh;background:#fff0e8">c</body>')
page('xn-app.html', '<!doctype html><title>XNPopup</title><body style="background:#fff">app</body>')
for n in ('quokka', 'narwhal', 'pangolin', 'wombat'):
    page('ac-%s.html' % n, '<!doctype html><title>ac-%s</title><body>%s</body>' % (n, n))
open(os.path.join(www, 'xenon-test.bin'), 'wb').write(bytes(range(256)) * 64)
# Media controls (phase `media`): a looping 440 Hz tone at about -66 dBFS RMS,
# just above Chromium's audible threshold (-72 dBFS) and barely audible; the
# test mutes the tab before playing it. Title: AudioReady -> playing / paused.
import math
rate, amp = 44100, 24
frames = b''.join(struct.pack('<h', int(round(amp * math.sin(2 * math.pi * 440 * i / rate))))
                  for i in range(rate * 2))
open(os.path.join(www, 'xn-tone.wav'), 'wb').write(
    b'RIFF' + struct.pack('<I', 36 + len(frames)) + b'WAVE' +
    b'fmt ' + struct.pack('<IHHIIHH', 16, 1, 1, rate, rate * 2, 2, 16) +
    b'data' + struct.pack('<I', len(frames)) + frames)
page('xn-audio.html', '<!doctype html><title>AudioReady</title><body style="background:#fff">'
     '<audio id=a src="xn-tone.wav" loop preload=auto></audio><script>'
     'const a=document.getElementById("a");'
     'a.onplay=()=>document.title="playing";a.onpause=()=>document.title="paused";'
     '</script></body>')
PY
echo "fixtures in $ROOT"
echo "serve:  python3 $(dirname "$0")/../chromium/xn_slow_server.py 8799 $ROOT/www"
