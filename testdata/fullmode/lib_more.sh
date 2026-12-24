# shellcheck shell=bash
# Helpers shared by the scenario files; sourced by scenarios.sh.
FM_PORT=8798
FM_BASE="http://127.0.0.1:$FM_PORT/"

alive() { [ -n "${DRY:-}" ] && return 0; kill -0 "$APP_PID" 2>/dev/null || fail "the test browser is gone"; }

# Wait until the page with this URL has loaded and painted a frame. Best effort:
# it never fails (the scenario's own assertion does); redirects and dialogs fall
# through after 6 s.
wait_ready() { # url-substring
  [ -n "${DRY:-}" ] && return 0
  local i id r
  for i in $(seq 1 30); do
    id=$(cdp_urls 2>/dev/null | grep -F -- "$1" | head -1 | cut -d' ' -f1)
    if [ -n "$id" ]; then
      r=$("$DRIVER" cdp-eval "$CDP_PORT" "$id" \
        'document.readyState!=="complete"?"loading":(window.__xnp||(window.__xnp=1,requestAnimationFrame(function(){requestAnimationFrame(function(){window.__xnp=2})})),String(window.__xnp))' 2>/dev/null)
      [ "$r" = 2 ] && { sleep 0.3; return 0; }
    fi
    sleep 0.2
  done
  say "note: \"$1\" not seen ready"
}
settle() { # url just entered
  [ -n "${DRY:-}" ] && return 0
  case "$1" in
    *slow*) sleep 1.2 ;;
    "$BASE"*|"$FM_BASE"*) sleep 0.4; wait_ready "$1" ;;
    *) sleep 1.2 ;;
  esac
}

# State assertions over the throwaway profile. Names in the expression:
#   P Default/Preferences, SEC Default/Secure Preferences, L Local State,
#   H "Xenon Shell State", F Default/Xenon State, A {profile dir: Xenon State},
#   T all tabs of all profiles, S Spaces (Local State xenon.spaces), names,
#   sp(name) one Space. Polls until true.
check() { # python-expression [timeout s]
  [ -n "${DRY:-}" ] && { say "[dry] state: $1"; return 0; }
  python3 - "$PROF" "$1" "${2:-20}" <<'PY' || fail "state check failed: $1"
import glob, json, os, sys, time
root, expr, limit = sys.argv[1], sys.argv[2], float(sys.argv[3])
def load(rel):
    try: return json.load(open(os.path.join(root, rel)))
    except Exception: return {}
end = time.time() + limit
while True:
    env = dict(P=load("Default/Preferences"), SEC=load("Default/Secure Preferences"), L=load("Local State"),
               H=load("Xenon Shell State"), F=load("Default/Xenon State"))
    env["A"] = {os.path.basename(os.path.dirname(p)): load(os.path.relpath(p, root))
                for p in glob.glob(os.path.join(glob.escape(root), "*", "Xenon State"))}
    env["T"] = [t for s in env["A"].values() for t in s.get("tabs", [])]
    try: env["S"] = json.loads(env["L"]["xenon"]["spaces"])["spaces"]
    except Exception: env["S"] = []
    env["names"] = [s.get("name") for s in env["S"]]
    env["json"], env["os"], env["root"] = json, os, root
    env["sp"] = lambda n, e=env: [s for s in e["S"] if s.get("name") == n][0]
    error = None
    try:
        if eval(expr, env): sys.exit(0)
    except Exception as ex:
        error = ex
    if time.time() > end:
        print("  got names=%s H=%s tabs=%s error=%r" % (env["names"], env["H"],
              [t.get("url") for t in env["T"]][:12], error), file=sys.stderr)
        sys.exit(1)
    time.sleep(0.4)
PY
}
# Value of an expression over the same files (for before / after comparisons).
peek_state() { # python-expression
  [ -n "${DRY:-}" ] && { echo dry; return 0; }
  python3 - "$PROF" "$1" <<'PY'
import json, os, sys
def load(rel):
    try: return json.load(open(os.path.join(sys.argv[1], rel)))
    except Exception: return {}
env = dict(P=load("Default/Preferences"), L=load("Local State"), H=load("Xenon Shell State"), F=load("Default/Xenon State"))
try: env["S"] = json.loads(env["L"]["xenon"]["spaces"])["spaces"]
except Exception: env["S"] = []
env["sp"] = lambda n: [s for s in env["S"] if s.get("name") == n][0]
try: print(json.dumps(eval(sys.argv[2], env), sort_keys=True))
except Exception: print("missing")
PY
}
expect_changed() { # python-expression before-value
  [ -n "${DRY:-}" ] && { say "[dry] expect change of $1"; return 0; }
  local i v
  for i in $(seq 1 40); do v=$(peek_state "$1"); [ "$v" != "$2" ] && [ "$v" != missing ] && return 0; sleep 0.5; done
  fail "$1 did not change from $2 (now $v)"
}

# Rect of the frontmost test window: WX WY WW WH.
win_rect() {
  if [ -n "${DRY:-}" ]; then WX=$WIN_X; WY=$WIN_Y; WW=$WIN_W; WH=$WIN_H; return 0; fi
  local r t s
  r=$(drv windows | head -1 | cut -f2)
  [ -n "$r" ] || fail "no window"
  WX=${r%%,*}; t=${r#*,}; WY=${t%% *}; s=${r##* }; WW=${s%x*}; WH=${s#*x}
}
# Scroll the front window until the element lies inside it.
reveal() { # label [role]
  [ -n "${DRY:-}" ] && return 0
  local i x y w h
  for i in $(seq 1 14); do
    win_rect
    if read -r x y w h < <("$DRIVER" --pid "$APP_PID" ax-rect "$1" ${2:+"$2"} 2>/dev/null) && [ -n "$h" ]; then
      [ "$y" -ge $((WY + 40)) ] && [ $((y + h)) -le $((WY + WH - 10)) ] && return 0
      if [ "$y" -lt $((WY + 40)) ]; then drv scroll $((WX + WW / 2)) $((WY + WH / 2)) 0 250
      else drv scroll $((WX + WW / 2)) $((WY + WH / 2)) 0 -250; fi
    else
      drv scroll $((WX + WW / 2)) $((WY + WH / 2)) 0 -250
    fi
    sleep 0.6
  done
  fail "\"$1\" could not be scrolled into the window"
}
ax_val() { # label [role]
  [ -n "${DRY:-}" ] && { echo dry; return 0; }
  drv ax-value "$1" ${2:+"$2"} || fail "no value for \"$1\""
}
# Click a fraction (0-100) along a slider.
click_slider() { # label percent
  if [ -n "${DRY:-}" ]; then drv click "$PAGE_X" "$PAGE_Y"; return 0; fi
  local x y w h
  read -r x y w h < <(drv ax-rect "$1" AXSlider) || fail "no slider \"$1\""
  [ -n "${h:-}" ] || fail "no slider \"$1\""
  drv click $((x + 8 + (w - 16) * $2 / 100)) $((y + h / 2))
}
expect_gone_window() { # expected count
  expect_windows "$1"; alive
}
ui_menu() { # top-level item... : real clicks through the toolbar "More" menu
  click_ax "More"; sleep 0.6
  local item
  for item in "$@"; do expect_menuitem "$item" 4; click_menuitem "$item"; sleep 0.6; done
}
# The app's own menu bar, by AXPress on the item (no pointer). The menu bar
# title is "Tabs" in the Chromium build, "Tab" in the standalone shell.
menu_cmd() { # menu item [subitem]
  drv ax-menu "$@" || fail "menu $* unavailable"
  sleep 0.8
}

