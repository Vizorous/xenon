# TODO

## Xenon: custom glass effect via CABackdropLayer

Goal: recreate Apple's Liquid Glass look ourselves, with tunable refraction, blur, translucency, specular and shadow, instead of relying on `NSGlassEffectView`'s coarse style/tint/cornerRadius.

Background (from `tools/glass-lab/NOTES.md`):
- The real `NSGlassEffectView` does refraction and blur in one `CABackdropLayer` through a `glassBackground` `CAFilter` (about 80 numeric inputs).
- `CABackdropLayer` and the `CAFilter` class are private (not in the macOS 27.2 SDK headers). Tested only on macOS 27.0.1 (build 26A434).
- Editing the filter in place does nothing. Build a new `CAFilter`, copy every input, change yours, assign `backdropLayer.filters`.
- Working inputs: `inputInnerRefractionHeight`, `inputInnerRefractionAmount`, `inputBlurRadius` + `inputBlurOpacity0..3`, `inputFaceOpacity`.
- Weak inputs: `inputKeyFillHighlight*` (specular), `inputShadowOpacity` (shadow). No `specularPlacement` input found.
- Crash: `_adaptiveAppearance = 3` aborts at `NSGlassEffectView.swift:736`.

### Prototype (GlassLab)
- [ ] Build a bare `CABackdropLayer` with a hand-made `glassBackground` `CAFilter`, with no `NSGlassEffectView`.
- [ ] Compare it side by side with the real `NSGlassEffectView` pane and list what differs.
- [ ] Calibrate scale factors (guesses today: height x60, strength x-150) against Icon Composer renders.
- [ ] Find where specular highlights and shadows are drawn (probably other layers) and copy them.
- [ ] Shape: corner radius, `cornerCurve`, capsule and circle masks.
- [ ] Adaptive light/dark and scrim behaviour.
- [ ] Measure per-change cost and frame cost over moving content.

### Xenon integration
- [ ] Decide fallback: use `NSGlassEffectView` plus filter edit, or the standalone layer.
- [ ] Add refraction strength and height settings to `XNGlassView` and the space model.
- [ ] Re-apply the filter after AppKit rebuilds layers (style, variant, appearance changes).
- [ ] Guard against missing classes or keys on other macOS versions (fall back to stock glass).
- [ ] Never set the crashing keys (`_adaptiveAppearance = 3`, out-of-range `_variant`).
- [ ] Tests (Testing Display only), patch regeneration, docs note in `docs/xenon-decisions.md`.

### Open questions
- [ ] Does a standalone `CABackdropLayer` render the same as the one inside `NSGlassEffectView`?
- [ ] Can a Swift-only `ICRRenderingParameters` route (chiclet shadow, refraction Min/Max/Power, supersampling) be reached for the missing tunings?
