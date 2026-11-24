# Round 3: real NSGlassEffectView (macOS 27.0.1, build 26A434 per sw_vers)

## Findings
NSGlassEffectView (AppKit, Swift-implemented, `NSClassFromString` fails; use `NSGlassEffectView.self`) exposes only coarse knobs: public `style` (regular 0 / clear 1), `tintColor`, `cornerRadius`, `contentView`; private ivars/props `_variant`(int), `_subvariant`(NSString), `_scrimState`, `_subduedState`, `_contentLensing`, `_adaptiveAppearance`, `_useReducedShadowRadius`, `_tintOpacityReduced`, `_inverseMeshed`, `effectIsInteractive`, `_groupIdentifier`, `_backdropGroupName`. No refraction/blur/specular scalars on the view. Full dump: scratchpad `gd.txt` (not kept in repo; regenerate with the dump snippet in this section's method).
The real parameters live one level down. Layer tree (BackingLayer > ... > SDFLayer > CABackdropLayer + CASDFLayer ...): the `CABackdropLayer` carries a `CAFilter` named **glassBackground** with ~80 numeric inputs, and extra `CASDFLayer` (CASDFKeyFillHighlightEffect, opacity 0 until interaction), `SDFPortalLayer`, `CASDFElementLayer`. Reading: `layer.filters[0]` + `inputKeys` + `valueForKey:`. Writing in place does NOT take effect; REPLACE the filter: `CAFilter filterWithType:"glassBackground"`, copy every input from the old one, set the changed keys with `setValue:forKey:`, then `backdropLayer.filters = [new]`. (Identity clone = 0.000 diff.) Cost per change: 0.1-0.4 ms (measured in GlassLab), no render pass of our own; compositing is the window server.

## glassBackground inputs (defaults seen on style=clear, regular differs; effect = mean abs pixel diff 0-255 over glass+40pt margin, window capture on Testing Display)
| key | default | test | effect |
|---|---|---|---|
| inputInnerRefractionAmount | -60 | -300 / +300 (blur zeroed) | strong, rim lensing; sign flips convex/concave (diff 19 / 31) |
| inputInnerRefractionHeight | 20 | 60 / 100 | strong, wider lens rim (25) |
| inputOuterRefractionAmount/Height | 0 | 100/40 | visible (12, in combo) |
| inputBlurRadius, inputBlurOpacity0..3, inputBlurDistance* | 10 / .8,.8,1,1 | 40; 0 | strong. Must zero BlurRadius+BlurOpacity+BlurFill* to see crisp refraction like Icon Composer |
| inputBlurFillBlurRadius / Normal/Darken/LightenOpacity | 8 / .83 / .9 / 0 | | medium (7 / 1.4 / 0 / .4) |
| inputFaceOpacity | 1 | 0 | strong (13.6): milky face fill; 0 = transparent glass |
| inputFaceColorMatrixWhite/Black/Saturation | 1.125/.08/1.3 | .5 | strong (29/27/13) brightness/tint of the face |
| inputClamp | 1.308 | 0 / .2 | strong (20) |
| inputBleedOpacity | 0 | 1 | medium (5.5) |
| inputAberrationAmount/Height/Offset/Angle | nil | 40 | visible in combo (22), single key only 0.1 |
| inputShadowOpacity/Amount/Height/BlurRadius/Radius/Offset | 0 / 75 / ... | up to 1 / 60 | WEAK: 0.2 (shadow is mostly outside view bounds / depends on window; not convincing) |
| inputRingShadow* | 0 | 1 | 0.0-0.4 weak |
| inputKeyFillHighlightAmount/Height/Spread/Angle/ColorBias/EffectOffset | .4/.5/2.09/1.57/-.19/-.5 | 3 etc | WEAK (0.1-0.3); the highlight layer has opacity 0, probably only active with interaction |
View-level (set via KVC): `_variant` 0..11 big effects (diff 21-54; 12 wraps to 1), `_scrimState`=1 big (49, darkens), `tintColor` big (38), `style` big, `cornerRadius` ok. No visible change: `_subduedState`, `_contentLensing`(0.4), `_useReducedShadowRadius`, `_tintOpacityReduced`, `_inverseMeshed`, `effectIsInteractive`, `_adaptiveAppearance` (0.4). **CRASH**: `_adaptiveAppearance = 3` -> Swift `Fatal error` at NSGlassEffectView.swift:736 (unvalidated enum). Setting private properties with out-of-range ints is unsafe.

## Mapping to GlassMaterial (GlassLab pane "Real NSGlassEffectView pane")
| GlassMaterial | real-view knob | status |
|---|---|---|
| refractionHeight | InnerRefractionHeight = v*60 | works (scale is my guess, not calibrated to Icon Composer) |
| refractionStrength | InnerRefractionAmount = -v*150 | works (approx scale) |
| blurStrength | BlurRadius = v*30 and BlurOpacity0..3 = min(1,4v); BlurFill* Clamp zeroed | works |
| translucency | FaceOpacity = 1 - t (enabled) else 0 | works, approx |
| hasSpecular | KeyFillHighlightAmount 3 / 0 | approx, effect weak |
| shadowStyle/Opacity | ShadowOpacity | approx, effect weak/barely visible |
| specularPlacement | none found | n/a |
| layer fill alpha | public tintColor (white alpha) | works |
Not equal to the IconRendering output (different algorithm: SDF lens vs Icon Composer layered specular/shadow); similarity is qualitative only. Not verified against Icon Composer numerically.

## Recommendation for Xenon's XNGlassView (do not apply blindly; not tested inside Xenon)
1. `glass.style = .clear` (public). Optionally `tintColor`.
2. After the view is in a window and has laid out (layer tree appears after first display; retry once ~0.3 s later), find the `CABackdropLayer` (walk `glass.layer.sublayers`), take `filters.first` named `glassBackground`.
3. Build a replacement `CAFilter(type: "glassBackground")` (ObjC: `[CAFilter filterWithType:@"glassBackground"]`), copy all `inputKeys` values from the original, then set: `inputInnerRefractionHeight` (~20-60), `inputInnerRefractionAmount` (negative, -60 default .. -150 strong), `inputBlurRadius` 0 plus `inputBlurOpacity0..3` 0 and `inputBlurFillNormalOpacity`/`DarkenOpacity` 0 and `inputClamp` 0 for crisp Icon-Composer-like glass, `inputFaceOpacity` 0..1 for frost; assign `backdropLayer.filters = [filter]`.
4. Re-apply after any style/`_variant`/appearance change (AppKit rebuilds the layers/filters). Wrap KVC in an ObjC `@try` (Swift cannot catch NSException; see catch.m). Guard everything with `respondsToSelector`/key checks and keep a fallback to the plain view.
5. Avoid `_adaptiveAppearance` (crashes on invalid ints) and out-of-range `_variant`.
Risks: all keys private; names/defaults/scales can change in any macOS update (here 27.0.1 / 26A434); AppKit may overwrite filters on layout/appearance change; CABackdropLayer/CAFilter are QuartzCore-private; App Store ineligible.

## How it was measured
`probe.swift`-style harness (borderless window on "Testing Display", accessory policy, no activation, capture via dlsym `CGWindowListCreateImage` of own window). GlassLab `--glasstest prefix` does the same with the real app UI (window forced to Testing Display). Both pane renders viewed as PNG. Interactive dragging/resizing of the glass shape in the pane is NOT implemented (size/offset sliders only). Mouse use of the pane and the user-facing window on the default display unverified by me.

# Round 2: LIVE in-process icon renderer

## Live call chain (works)
1. `dlopen` in order: IconRendering, IconComposerFoundation, IconComposerKit (all from Icon Composer.app/Contents/Frameworks; order resolves @rpath deps). The /System IconRendering also loads, so ObjC "implemented in both" warnings print; harmless so far.
2. IconComposerKit exports ObjC class `PreviewProviderRenderer` (+ `IcontoolExportImageCommand`, `ThumbnailProviderRenderer`, `IconComposerAppLauncher`). Class method `+renderWithFileURL:error:` (type `^{CGImage}32@0:8@16^@24`) found with `class_copyMethodList`, called via `unsafeBitCast(method_getImplementation, to: @convention(c)(AnyClass, Selector, NSURL, NSErrorPtr?) -> Unmanaged<CGImage>?)`.
3. Input = path of a `.icon` package (icon.json + Assets). GlassLab rewrites icon.json (~1 KB) every frame (bg.png and shape PNGs are only rewritten when changed) and calls the method. Result = CGImage 1024x1024 (fixed; renderer picks size), set directly as `CALayer.contents` of the preview view. No process spawn, no PNG encode/decode.
4. Internals (static analysis, not driven): preview renderer -> IconRendering FinalizedIcon -> render; IconRendering also has ObjC `ICRFinalizedIcon`, `ICRIconLayer` (CALayer; lightAngle/lightIntensity/lightDirection), `ICRGlobalConfiguration`, `ICRFinalizationDescriptor`, `ICRRenderingMode`. They need serialized FinalizedIcon data (`initFromSerializedData:device:error:`) or a Swift `Icon`; I could not build those without hand-rolling Swift ABI, so not used. `ictool` itself is a thin `toolMain(toolKind:)` wrapper over IconComposerFoundation/Kit. No .swiftinterface exists anywhere.
5. Direct Swift `GlassMaterial` init NOT called (resilient Swift structs; ABI by hand). Params reach the renderer through icon.json -> Icon -> GlassMaterial inside the framework.

## Measured
`GlassLab --bench`: 120 frames, every param varied per frame, 1024x1024: median 22.2 ms, p95 31.9 ms, max 40 ms (~45 fps) on this Mac. First/cold frame 75-150 ms; frames right after changing shape or blur can be ~100+ ms (UI test saw 121-141 ms averages over 2 frames). Renderer runs on a background queue with latest-wins coalescing, so sliders stay responsive.

## Verification (offscreen)
Live vs ictool reference, same params, 4 parameter sets (default; low refraction/no specular/no shadow; circle+translucency+blur+fill+vibrant+outside; capsule+inside+combined+opacity+scale+offset): mean abs pixel diff 0.01, 0.01, 0.02, 0.06 (0-255). Montage viewed: pairs match. Different sets differ clearly (diff ~10). `GL_NOSHOW=1 GlassLab --uitest prefix` builds the real window (never shown) and drives it like sliders: live image updated, ref button filled right pane, Copy params produced text. Real on-screen interaction (mouse sliders, open panel, drag-drop) NOT verified by me. Relaunched via `open -g`, window appears on default display.

## What is real-time and what is not
Real-time: all GlassMaterial params, group opacity, lighting, fill, shape/scale/offset. The background is an image LAYER inside the icon (renderer has no "arbitrary backdrop" input), so the glass refracts the bg because both are in the icon; output is the fixed 1024px squircle (crops the bg). Reference render button spawns ictool (process + PNG) and shows it in a right pane.

## Extras beyond icon.json
ICRRenderingParameters (chicletShadow radius/offset/opacity, refractionHeightMin/Max/Power, refractionStrengthMax/Power, refractionSupersampling, relativeRefraction*, gathersSpecularByElement, darkTint*, mitigatedChiclet*...) is a Swift Codable struct reachable only via Swift `parametersOverride` on `ICRIconLayer`/`FinalizedIcon.Configuration`. NOT reachable from this route; not exposed (no UI, nothing faked).
IconRendering reads NSUserDefaults (TrackedDefault): tested via volatile argument domain, keys `IconRendering_debugVisualizationMode` 1/2/3 change the output (debug views, diff 0.9/87/87; exposed as "debug view", not a material param); `SolariumHighlightWhite`, `useOS26Compositing`, `SolariumAllowHDR` = no visible change (diff 0.00-0.02), not exposed. Gotcha: setting defaults persistently would pollute `local.glasslab` domain (happened once during testing, cleaned).

## Older notes (round 1, still true)
Parameter mapping GlassMaterial -> icon.json:
| GlassMaterial | JSON | UI range | default |
|---|---|---|---|
| hasSpecular | specular | bool | true |
| shadowStyle none/neutral/vibrant/automatic | shadow.kind none/neutral/layer-color/(omitted) | popup | neutral |
| shadowOpacity | shadow.opacity | 0..1 | 0.5 |
| translucency | translucency.{enabled,value} | 0..1 + enable | off, 0.3 |
| blurStrength | blur-material | 0..1 | 0 |
| refractionHeight | refractivity.depth | 0..1 | 1 |
| refractionStrength | refractivity.strength | 0..1 | 1 |
| specularPlacement | specular-highlight-placement inside/outside (automatic omitted) | popup | automatic |
Ranges are UI choices; renderer min/max unverified; "vibrant"->layer-color and "automatic"->omitted are inferred. `features:["refractivity"]` is required at top level.
Headless: `GlassLab --render out.png k=v...` (live; `REF=1` env uses ictool), `--bench`, `--diff a b`, `--montage out imgs...`, `--uitest prefix`.
Risks: depends on Xcode's Icon Composer private classes at a hardcoded path; selector found by index 0 of method list; CGImage ownership assumed +0 (no crash seen).
