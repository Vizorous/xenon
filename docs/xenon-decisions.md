
## Dialogs batch

Assumptions (no questions were asked):

- Emoji picker: replaced the emoji text field in New Space and Customize Space with `XNEmojiPickerButton`. Click opens an `NSPopover` grid (48 emoji, 8 columns). No free-text entry. System character palette not used because it inserts into a text responder and there is none now. `emojiField` was removed; use `emojiButton` / `resolvedEmoji`.
- Inputs: `XNGlassTextField` (name) and the emoji button use a faint `labelColor` alpha 0.07 wash, 0.5pt hairline, 9pt radius, accent border while editing. No opaque or dark fills; adapts to light and dark.
- New Space: `-[XNNewSpaceForm installInAlert:]` sets accessory view, initial first responder = name field, lays out. Controller also calls `makeFirstResponder:` on the name field after the sheet begins.
- Sliders: "default stops at 0.75" read as default value 0.75 plus a snap detent at 0.75. Every `XNCreateSlider` slider (Glass, Blur, Intensity, gallery) has one tick mark at 0.75 and snaps to 0.75 when dragged within 0.03. Programmatic values are never snapped. Gradient points are not sliders (colour disc), so unchanged.
- Model defaults now 0.75: `XNSpace.patternOpacity`, `glassLevel`, `panelBlur` (blur was 0, so a blur view is now on by default), the space background view, profile state, and the persistence fallbacks for `bg_pattern_opacity`, `glass_level`, `panel_blur` when absent (older profiles missing a key get 0.75; stored values are untouched). Pattern-pick bump when intensity is near 0 now sets 0.75 (was 0.5).
- Glass tint alpha curve re-anchored so the new default (0.75) keeps the old default look (alpha 0.16); clear stays 0.04, frosted 0.5.
