# Approved golden images

Window-only captures that the standalone suite compares against
(`standalone/xn_ui_tests_day.inc`, test `TestDaySettingsGoldens`, phase T).

- `settings-<pane>-<light|dark>.png`: the native Settings window, every pane
  (General, Appearance, Profiles, Links, Shortcuts, Privacy, Advanced), mock model
  (`XNBrowserModel sampleModel`), empty Pathfinder and shortcut stores, animations
  off, window parked at the fixed spot on "Testing Display" (1920x1080 @2x).

Tolerance: a pixel differs when one RGBA channel moved by more than 40/255; a
pane fails when more than 1.5 % of the unmasked pixels differ, or when the
image size differs (other display scale or window size). Mask: the title bar's
window buttons (top-left 90 x 34 pt), whose look follows key / main state.

All seven panes use the Profiles window height. The twelve light and dark
references that still used individual pane heights were replaced with approved
1472 × 1224 captures from the pre-refactor build at `cec8802`. The two Privacy
references already used this size and remain unchanged.

A failing pane writes `<name>.png` and `<name>-diff.png` (differing pixels red)
into the suite's out dir. After a deliberate UI change, review those and
re-approve with `XN_UPDATE_GOLDEN=1 standalone/run_ui_tests.sh` (or
`--only=TestDaySettingsGoldens`); a missing golden is created on the first run.
`XN_GOLDEN_DIR` points the test at another folder.
