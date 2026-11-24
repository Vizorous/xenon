# Settings in the app menu

- The toolbar gear (`settingsButton`) is gone. The ⋯ menu and the sidebar gear menu have no Settings item either.
- The app menu (named after the product) has exactly one `Settings…` (Cmd+,). In Chromium this is the existing `IDC_OPTIONS` item; `XenonWindow::HandleCommand` routes it to the native Settings window. In the standalone app `XNCreateMainMenu` has the same item.
- `Chromium Settings…` (no shortcut) is inserted right after it by `xenon::InstallChromiumSettingsMenuItem()` (called when a Xenon window attaches; idempotent; finds the item by Cmd+, / title, so no product name is hard-coded) and opens chrome://settings in the key Xenon window. The native window's buttons are named `Chromium Settings…` and `Chromium Privacy Settings…`.
- Tests: standalone `TestMainMenuSettings`, toolbar and menu checks updated; selftest `settings` phase checks one `Settings…` and one `Chromium Settings…` in the app menu, IDC_OPTIONS opens the native window on the test display, and the Chromium item opens chrome://settings.
- Standalone `--only=Peek` once failed "pointer leave closes the peek immediately" in a full run and passes alone (timing flake, unrelated).
