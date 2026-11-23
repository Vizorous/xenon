# Project instructions

## UI testing (Xenon / Helium)

Always run UI tests inside the virtual display named "Testing Display".

- Every test window (Helium `--xenon-selftest=<phase>`, `testdata/run_selftests.sh`, `testdata/run_onscreen.sh`, standalone `--uitest`) must open on that display only.
- Never place test windows on the built-in or any external display, including default placement.
- Find the display via `system_profiler SPDisplaysDataType` or `NSScreen` frame, then pass `--window-position` inside its bounds.
- Verify no window landed on another display. If one did, stop and report.
- If "Testing Display" is missing, create it with BetterDisplay at Full HD (1920x1080), then run tests on it. Never fall back to a real display.
  ```bash
  /Applications/BetterDisplay.app/Contents/MacOS/BetterDisplay create -type=VirtualScreen -virtualScreenName="Testing Display" -aspectWidth=16 -aspectHeight=9 -resolutionList=1920x1080 -useResolutionList=on
  ```
  Then set it to 1920x1080 (`set -nameLike="Testing Display" -resolution=1920x1080`). Needs BetterDisplay running with CLI integration enabled. If creation fails, report it and stop.
- Do not discard or alter any other display.
- Launch with `open -g -n`. No real input, no CGEvent/osascript, no app activation, no display sleep or lock.
