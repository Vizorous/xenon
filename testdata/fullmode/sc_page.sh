# shellcheck shell=bash
# Page features: dialogs, auth, PDF, clipboard, drag, iframe, find, media,
# downloads, external protocol, extensions. Sourced by scenarios.sh.
# Chromium-drawn dialogs have no Xenon label: UNVERIFIED in a real run.

TOP_Y=$((WIN_Y + 140))     # first 200 px block of a fixture page
NEXT_Y=$((WIN_Y + 340))    # second block

open_dialog() { # alert|confirm|prompt
  goto_url "${BASE}fm-dialog.html?t=$1"; wait_url "t=$1" >/dev/null
  drv click "$PAGE_X" "$TOP_Y"; sleep 1.5; shot "dialog-$1" >/dev/null
}
sc_page_alert() {
  launch alert; open_dialog alert; drv key return; sleep 1
  expect_eval "t=alert" 'document.title' alert-closed; quit_app
}
sc_page_confirm() { # accept and cancel
  launch confirm; open_dialog confirm; drv key return; sleep 1
  expect_eval "t=confirm" 'document.title' confirm-true
  drv key cmd+r; sleep 1.5; drv click "$PAGE_X" "$TOP_Y"; sleep 1.5; drv key escape; sleep 1
  expect_eval "t=confirm" 'document.title' confirm-false; quit_app
}
sc_page_prompt() {
  launch prompt; open_dialog prompt; drv type "typed"; drv key return; sleep 1
  expect_eval "t=prompt" 'document.title' prompt-typed; quit_app
}
sc_page_beforeunload() { # closing an armed page asks: Cancel keeps the tab, Leave closes it
  launch unload
  goto_url "${BASE}fm-unload.html"; wait_url fm-unload.html >/dev/null
  drv click "$PAGE_X" "$TOP_Y"; expect_eval fm-unload.html 'document.title' armed
  drv key cmd+w; expect_ax "~Leave" 4; shot leave-sheet >/dev/null
  click_role "Cancel" AXButton; sleep 1; expect_tabs 1
  drv key cmd+w; expect_ax "~Leave" 4; click_role "Leave" AXButton; sleep 1.5; expect_tabs 0
  quit_app
}
sc_page_basic_auth() { # HTTP auth prompt: Escape refuses, the right pair signs in
  launch auth
  goto_url "${FM_BASE}auth?n=1"; sleep 1.5; shot auth-prompt >/dev/null
  drv key escape; sleep 1.5; expect_eval "auth?n=1" 'document.title' auth-needed
  goto_url "${FM_BASE}auth?n=2"; sleep 1.5
  drv type "fm"; drv key tab; drv type "fixture"; drv key return; sleep 1.5
  expect_eval "auth?n=2" 'document.title' auth-ok
  quit_app
}
sc_page_pdf() { # a PDF opens in the tab, Back returns
  launch pdf
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  goto_url "${FM_BASE}doc.pdf"; wait_url doc.pdf >/dev/null; sleep 2
  expect_eval doc.pdf 'document.contentType' application/pdf; shot pdf >/dev/null; alive
  drv key "cmd+["; wait_url xn-red.html >/dev/null
  quit_app
}
sc_page_paste_undo() { # Cmd+A, C, V, Z in a text field; clipboard restored
  launch paste
  goto_url "${BASE}fm-paste.html"; wait_url fm-paste.html >/dev/null
  local saved="$TMPROOT/pasteboard.saved"
  [ -n "${DRY:-}" ] || pbpaste > "$saved"
  drv click "$PAGE_X" "$NEXT_Y"; drv type "abc"
  drv key cmd+a; drv key cmd+c; drv key right; drv key cmd+v; sleep 0.8
  local got=""
  [ -n "${DRY:-}" ] || got=$(page_eval fm-paste.html 'document.title')
  [ -n "${DRY:-}" ] || pbcopy < "$saved"
  [ -n "${DRY:-}" ] || [ "$got" = value-abcabc ] || fail "after paste: $got"
  drv key cmd+z; expect_eval fm-paste.html 'document.title' value-abc
  quit_app
}
sc_page_text_drag() { # HTML drag and drop inside the page
  launch textdrag
  goto_url "${BASE}fm-drag.html"; wait_url fm-drag.html >/dev/null
  drv drag "$PAGE_X" "$TOP_Y" "$PAGE_X" "$NEXT_Y"; sleep 1
  expect_eval fm-drag.html 'document.title' dropped-dragged-text
  quit_app
}
sc_page_iframe() { # find inside a frame, a link click navigates the frame only
  launch iframe
  goto_url "${BASE}fm-iframe.html"; wait_url fm-iframe.html >/dev/null
  drv key cmd+f; expect_ax "Find in page" 3; drv type "pangolin"; sleep 0.8
  expect_match "1 of 1"; drv key escape; sleep 0.5
  drv click "$PAGE_X" "$((WIN_Y + 200))"
  expect_eval fm-iframe.html 'document.getElementById("f").contentDocument.title' inner-next
  expect_eval fm-iframe.html 'document.title' fm-iframe
  quit_app
}
expect_match() { # match count text
  [ -n "${DRY:-}" ] && { say "[dry] match count \"$1\""; return 0; }
  local i v; for i in $(seq 1 20); do v=$(drv ax-value "Match count" 2>/dev/null); [ "$v" = "$1" ] && return 0; sleep 0.2; done
  fail "match count \"$v\", expected \"$1\""
}
sc_page_find_nomatch_case() { # no match, case-insensitive match, next / previous, close button
  launch find2
  goto_url "${BASE}fm-find.html"; wait_url fm-find.html >/dev/null
  drv key cmd+f; expect_ax "Find in page" 3; drv type "zzzz"; expect_match "No results"
  drv key cmd+a; drv type "PANGOLIN"; expect_match "1 of 3"
  drv key cmd+g; expect_match "2 of 3"
  drv key cmd+shift+g; expect_match "1 of 3"
  click_ax "Close find bar"; expect_no_ax "Find in page"
  quit_app
}
sc_page_pip() { # picture in picture opens on the Testing Display and closes
  launch pip
  goto_url "${BASE}fm-pip.html"; wait_url fm-pip.html >/dev/null; sleep 1
  drv click "$PAGE_X" "$TOP_Y"
  expect_eval fm-pip.html 'String(!!document.pictureInPictureElement)' true
  sleep 1; no_off_display; shot pip >/dev/null
  page_eval fm-pip.html 'document.exitPictureInPicture(), 1' >/dev/null
  expect_eval fm-pip.html 'String(!!document.pictureInPictureElement)' false
  quit_app
}
sc_page_fullscreen_exits() { # leave page fullscreen by double-click, Escape, and closing the tab
  launch fsexit
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  newtab_url "${BASE}fm-video2.html"; wait_url fm-video2.html >/dev/null; sleep 1
  local fs='String(!!document.fullscreenElement)'
  drv click "$PAGE_X" "$PAGE_Y" double; expect_eval fm-video2.html "$fs" true; sleep 2
  drv click "$PAGE_X" "$PAGE_Y" double; expect_eval fm-video2.html "$fs" false; sleep 3
  drv click "$PAGE_X" "$PAGE_Y" double; expect_eval fm-video2.html "$fs" true; sleep 2
  drv key escape; expect_eval fm-video2.html "$fs" false; sleep 3
  drv click "$PAGE_X" "$PAGE_Y" double; expect_eval fm-video2.html "$fs" true; sleep 2
  drv key cmd+w; sleep 3.5; expect_tabs 1; no_off_display
  expect_ax "Customize Space" 5
  quit_app
}
sc_page_password_fill() { # save a password, the next visit fills it (fixture values, mock keychain)
  launch pwfill
  goto_url "${BASE}fm-login.html"; wait_url fm-login.html >/dev/null
  drv type "tester"; drv key tab; drv type "fixture-pw"; drv key return
  wait_url fm-route.html 10 >/dev/null
  expect_ax "Save password?" 6; click_role "Save" AXButton; sleep 2
  goto_url "${BASE}fm-login.html?again=1"; wait_url "again=1" >/dev/null; sleep 1
  drv click "$PAGE_X" "$PAGE_Y"; sleep 0.8
  expect_eval "again=1" 'document.querySelector("[name=u]").value' tester
  quit_app
}
start_download() { # url-path
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  drv key cmd+l; drv type "${FM_BASE}$1"; drv key return; sleep 2
  click_ax "^Downloads"; expect_ax "Show all downloads" 4
}
sc_page_download_cancel() { # cancel a running download: no file is left
  launch dlcancel
  start_download slow.bin
  expect_ax "slow.bin" 4; click_role "Cancel" AXButton; sleep 1
  expect_ax "~Cancelled" 4; shot cancelled >/dev/null
  [ -n "${DRY:-}" ] || [ ! -f "$TMPROOT/downloads/slow.bin" ] || fail "cancelled download left a file"
  quit_app
}
sc_page_download_failure() { # the server drops the connection: no complete file, the browser carries on
  launch dlfail
  start_download broken.bin
  expect_ax "broken.bin" 4; sleep 3; shot failed >/dev/null
  [ -n "${DRY:-}" ] || [ ! -f "$TMPROOT/downloads/broken.bin" ] || fail "broken download was saved as complete"
  drv key escape; goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null; alive
  quit_app
}
sc_page_external_protocol_cancel() { # a mailto link asks first; Cancel opens nothing
  launch proto
  goto_url "${BASE}fm-proto.html"; wait_url fm-proto.html >/dev/null
  local before; before=$(pgrep -x Mail || true)
  drv click "$PAGE_X" "$TOP_Y"
  expect_ax "^Permission request" 5; shot prompt >/dev/null
  click_role "Cancel" AXButton; sleep 1.5
  expect_no_ax "^Permission request"
  [ -n "${DRY:-}" ] || [ "$(pgrep -x Mail || true)" = "$before" ] || fail "Mail was started"
  quit_app
}

# ---- extensions (the unpacked fixture extension, loaded by flag)

ext_launch() { launch "$1" --load-extension="$FM_EXT"; goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null; }
ext_menu() { click_ax "Extensions"; expect_ax "Manage Extensions" 5; }
sc_ext_popup() { # listed in the Extensions popover; clicking it opens its popup
  ext_launch extpop
  ext_menu; click_ax "FM Fixture"; sleep 1.5
  [ -n "${DRY:-}" ] || drv cdp-list "$CDP_PORT" | grep -q popup.html || fail "extension popup did not open"
  shot popup >/dev/null; drv key escape
  quit_app
}
sc_ext_pin() { # pin to the toolbar, survives restart, unpin
  ext_launch extpin
  ext_menu; click_ax "Pin to toolbar"; sleep 1; drv key escape; sleep 0.5
  expect_ax "^FM Fixture" 4
  sleep 2; quit_app
  ext_launch extpin
  expect_ax "^FM Fixture" 5
  ext_menu; click_ax "Unpin from toolbar"; sleep 1; drv key escape; sleep 0.5
  expect_no_ax "^FM Fixture"
  quit_app
}
sc_ext_pin_per_space() { # a pin in one Space's profile does not pin in another
  ext_launch extspace
  ext_menu; click_ax "Pin to toolbar"; sleep 1; drv key escape
  new_space "Other"; goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  expect_no_ax "^FM Fixture"
  drv key ctrl+1; sleep 1.5; expect_ax "^FM Fixture" 4
  quit_app
}
ext_id() { # id of the fixture extension, from the profile
  [ -n "${DRY:-}" ] && { echo dryextensionid; return 0; }
  python3 - "$PROF" "$FM_EXT" <<'PY'
import json, os, sys
for name in ("Secure Preferences", "Preferences"):
    try: d = json.load(open(os.path.join(sys.argv[1], "Default", name)))
    except Exception: continue
    for k, v in d.get("extensions", {}).get("settings", {}).items():
        if os.path.realpath(v.get("path", "")) == os.path.realpath(sys.argv[2]):
            print(k); sys.exit(0)
sys.exit(1)
PY
}
sc_ext_disable_remove() { # chrome://extensions details: switch off, then remove
  ext_launch extrm
  sleep 2; local id; id=$(ext_id) || fail "fixture extension id not found in the profile"
  goto_url "chrome://extensions/?id=$id"; sleep 2; shot details >/dev/null
  click_ax "On"; sleep 1.5
  ext_menu; shot disabled >/dev/null; drv key escape; sleep 0.5
  check "P.get('extensions', {}).get('settings', {}).get('$id', {}).get('disable_reasons') or SEC.get('extensions', {}).get('settings', {}).get('$id', {}).get('disable_reasons')"
  click_ax "Remove extension"; sleep 1.5; click_role "Remove" AXButton; sleep 2
  ext_menu; expect_no_ax "FM Fixture"
  quit_app
}
