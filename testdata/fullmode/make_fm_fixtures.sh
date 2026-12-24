#!/bin/bash
# Extra full-mode fixture pages and the unpacked test extension.
# Usage: make_fm_fixtures.sh WWW_DIR EXT_DIR  (both inside the run's throwaway folder)
set -eu
W="$1"; E="$2"; mkdir -p "$W" "$E"
BLOCK='display:block;width:100%;height:200px;font:28px sans-serif;box-sizing:border-box'

cat > "$W/fm-title.html" <<'HTML'
<!doctype html><title>fm-title</title><body style="margin:0;height:100vh"><h1 id=h></h1>
<script>const t = new URLSearchParams(location.search).get('t') || 'fm-title';
document.title = t; document.getElementById('h').textContent = t;</script></body>
HTML
cat > "$W/fm-dialog.html" <<HTML
<!doctype html><title>fm-dialog</title><body style="margin:0">
<button style="$BLOCK" onclick="go()">Open dialog</button>
<script>function go() { const t = new URLSearchParams(location.search).get('t');
  if (t === 'alert') { alert('fixture alert'); document.title = 'alert-closed'; }
  else if (t === 'confirm') document.title = 'confirm-' + confirm('fixture confirm');
  else document.title = 'prompt-' + prompt('fixture prompt', ''); }</script></body>
HTML
cat > "$W/fm-unload.html" <<HTML
<!doctype html><title>fm-unload</title><body style="margin:0">
<button style="$BLOCK" onclick="document.title='armed'">Arm</button>
<script>addEventListener('beforeunload', e => { e.preventDefault(); e.returnValue = ''; });</script></body>
HTML
cat > "$W/fm-anchors.html" <<HTML
<!doctype html><title>fm-anchors</title><body style="margin:0;font:28px sans-serif">
<a href="#bottom" style="$BLOCK;background:#dec">to bottom</a><div style="height:3000px"></div><p id=bottom>bottom</p></body>
HTML
cat > "$W/fm-longlink.html" <<HTML
<!doctype html><title>fm-longlink</title><body style="margin:0">
<a id=a style="$BLOCK;background:#cde">long address</a>
<script>a.href = 'fm-title.html?t=longurl&pad=' + 'x'.repeat(8000);</script></body>
HTML
cat > "$W/fm-paste.html" <<HTML
<!doctype html><title>fm-paste</title><body style="margin:0">
<p id=src style="$BLOCK;margin:0;background:#eee">pastesource</p>
<input id=in style="$BLOCK" oninput="document.title='value-'+this.value"></body>
HTML
cat > "$W/fm-drag.html" <<HTML
<!doctype html><title>fm-drag</title><body style="margin:0;font:28px sans-serif">
<div draggable=true style="$BLOCK;background:#dec"
 ondragstart="event.dataTransfer.setData('text/plain','dragged-text')">drag me</div>
<div style="$BLOCK;background:#cde" ondragover="event.preventDefault()"
 ondrop="event.preventDefault();document.title='dropped-'+event.dataTransfer.getData('text/plain')">drop here</div></body>
HTML
echo '<!doctype html><title>fm-inner</title><body style="margin:0"><a href="fm-title.html?t=inner-next" style="display:block;height:300px;background:#fed;font:28px sans-serif">framed pangolin link</a></body>' > "$W/fm-inner.html"
echo '<!doctype html><title>fm-iframe</title><body style="margin:0"><iframe id=f src="fm-inner.html" style="border:0;width:100%;height:80vh"></iframe></body>' > "$W/fm-iframe.html"
cat > "$W/fm-pip.html" <<HTML
<!doctype html><title>fm-pip</title><body style="margin:0;background:#111">
<button style="$BLOCK" onclick="v.requestPictureInPicture()">Picture in picture</button>
<canvas id=c width=320 height=180 hidden></canvas><video id=v autoplay muted playsinline width=320></video>
<script>const g = c.getContext('2d'); let f = 0;
(function draw() { g.fillStyle = 'hsl(' + (f++ % 360) + ',70%,50%)'; g.fillRect(0, 0, 320, 180); requestAnimationFrame(draw); })();
v.srcObject = c.captureStream(30);</script></body>
HTML
cat > "$W/fm-video2.html" <<'HTML'
<!doctype html><title>fm-video2</title><body style="margin:0;background:#111">
<canvas id=c width=640 height=360 hidden></canvas>
<video id=v autoplay muted playsinline style="width:100%;height:100vh"></video>
<script>const g = c.getContext('2d'); let f = 0;
(function draw() { g.fillStyle = 'hsl(' + (f++ % 360) + ',70%,50%)'; g.fillRect(0, 0, 640, 360); requestAnimationFrame(draw); })();
v.srcObject = c.captureStream(30);
v.addEventListener('dblclick', () => document.fullscreenElement ? document.exitFullscreen() : v.requestFullscreen());</script></body>
HTML
cat > "$W/fm-proto.html" <<HTML
<!doctype html><title>fm-proto</title><body style="margin:0">
<a href="mailto:nobody@example.invalid" style="$BLOCK;background:#edc">mail link</a></body>
HTML

cat > "$E/manifest.json" <<'JSON'
{"manifest_version": 3, "name": "FM Fixture", "version": "1.0",
 "action": {"default_popup": "popup.html", "default_title": "FM Fixture"}}
JSON
echo '<!doctype html><title>fm-ext-popup</title><body style="width:200px">fixture popup</body>' > "$E/popup.html"
