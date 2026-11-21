
## Dialogs batch

Assumptions (no questions were asked):

- Emoji picker: replaced the emoji text field in New Space and Customize Space with `XNEmojiPickerButton`. Click opens an `NSPopover` grid (48 emoji, 8 columns). No free-text entry. System character palette not used because it inserts into a text responder and there is none now. `emojiField` was removed; use `emojiButton` / `resolvedEmoji`.
- Inputs: `XNGlassTextField` (name) and the emoji button use a faint `labelColor` alpha 0.07 wash, 0.5pt hairline, 9pt radius, accent border while editing. No opaque or dark fills; adapts to light and dark.
- New Space: `-[XNNewSpaceForm installInAlert:]` sets accessory view, initial first responder = name field, lays out. Controller also calls `makeFirstResponder:` on the name field after the sheet begins.
- Sliders: "default stops at 0.75" read as default value 0.75 plus a snap detent at 0.75. Every `XNCreateSlider` slider (Glass, Blur, Intensity, gallery) has one tick mark at 0.75 and snaps to 0.75 when dragged within 0.03. Programmatic values are never snapped. Gradient points are not sliders (colour disc), so unchanged.
- Model defaults now 0.75: `XNSpace.patternOpacity`, `glassLevel`, `panelBlur` (blur was 0, so a blur view is now on by default), the space background view, profile state, and the persistence fallbacks for `bg_pattern_opacity`, `glass_level`, `panel_blur` when absent (older profiles missing a key get 0.75; stored values are untouched). Pattern-pick bump when intensity is near 0 now sets 0.75 (was 0.5).
- Glass tint alpha curve re-anchored so the new default (0.75) keeps the old default look (alpha 0.16); clear stays 0.04, frosted 0.5.

## Sidebar/glass batch

Assumptions (no questions were asked):

- Content above glass: `XNGlassView.contentView` is now always a direct sibling above every glass and blur view in all modes (before, plain mode hosted it in `NSGlassEffectView.contentView`, which composites it with the glass). Glass is background only; text and icons are drawn as ordinary opaque views. Structural tests cover Clear (0), Regular (1), default and blur on; a pixel comparison was not added (in-process renders cannot draw glass).
- Click-through: "hide mode" read as a hidden sidebar (slid out, not peeking) and the concealed fullscreen strip. They already sat off screen; they now also return nil from `-hitTest:` via `clickThrough` set by the window controller, so nothing (glass, shadow, content) can swallow a click. A peeking or revealed UI takes clicks as before. The hot zones and the sidebar shadow already returned nil.
- Favorites: "resting" glass alpha 0.3 for unselected tiles (was 1.0 Clear glass); on macOS < 26 the unselected fill is a new `pinnedTileRestFill` (white 0.22 light, 0.035 dark) while selected keeps `pinnedTileFill` and hover keeps `pinnedTileHoverFill`. The selected tile still shows the faint resting glass beneath its selection glass.
- Drag padding: the highlight is a separate view under the tile stack (`favoritesDropBoxView`, accent 0.18 fill, 0.6 border, radius 18) that extends 6pt beyond the tiles on every side, so layout never shifts while dragging. It fades in/out in 0.12s. The hit region of the drop target grew from 4 to 8pt. The empty-favorites "Drop to add" zone was left as is (it is already inset by the sidebar padding).
- Crossfade: the existing `CATransition` fade is kept (0.25s, ease in/out) and hardened: skipped on the first set, when there was no background before or none after (private windows never have one), when `animated` is NO, and under Reduce Motion (`accessibilityDisplayShouldReduceMotion`). The new pattern tile is drawn synchronously inside the same transaction so the fade starts from a full frame. Pattern slider drags and appearance changes do not fade (only space switches pass `animated:YES`). A CATransition is always stored under key `transition` (`kCATransition`), not a custom key.
