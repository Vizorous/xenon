// GlassLab: live tuner for Apple's private IconRendering Liquid Glass.
// LIVE route: generate a .icon document (bg image layer + glass shape layer), then call
// IconComposerKit's ObjC class PreviewProviderRenderer +renderWithFileURL:error: IN-PROCESS
// (returns a CGImage; no process spawn, no PNG). ictool kept only as a "Reference render".
import AppKit

let ictool = "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"

// MARK: params
struct P {
    var specular = true
    var shadow = "neutral"            // none / neutral / vibrant / automatic
    var shadowOpacity = 0.5
    var transEnabled = false
    var translucency = 0.3
    var blur = 0.0
    var refrHeight = 1.0
    var refrStrength = 1.0
    var placement = "automatic"       // automatic / inside / outside
    var opacity = 1.0
    var lighting = "individual"       // individual / combined
    var fillAlpha = 0.0
    var shape = "roundrect"
    var shapeScale = 1.0
    var offX = 0.0, offY = 0.0
    var size = 1024

    func iconJSON() -> [String: Any] {
        var g: [String: Any] = [
            "layers": [[
                "image-name": "\(shape).png", "name": "shape", "glass": true,
                "fill": ["solid": "srgb:1,1,1,\(fillAlpha)"],
                "position": ["scale": shapeScale, "translation-in-points": [offX, offY]],
            ] as [String: Any]],
            "lighting": lighting, "specular": specular, "opacity": opacity,
            "blur-material": blur,
            "refractivity": ["enabled": true, "depth": refrHeight, "strength": refrStrength] as [String: Any],
            "translucency": ["enabled": transEnabled, "value": translucency] as [String: Any],
        ]
        var sh: [String: Any] = ["opacity": shadowOpacity]
        switch shadow {
        case "none": sh["kind"] = "none"
        case "neutral": sh["kind"] = "neutral"
        case "vibrant": sh["kind"] = "layer-color"
        default: break // automatic: key omitted
        }
        g["shadow"] = sh
        if placement != "automatic" { g["specular-highlight-placement"] = placement }
        return [
            "features": ["refractivity"], "fill": "none",
            "groups": [g, ["layers": [["image-name": "bg.png", "name": "bg", "glass": false]]]],
            "supported-platforms": ["squares": "shared"],
        ]
    }
    func copyText() -> String {
        let f = { (d: Double) in String(format: "%.3f", d) }
        let gm = """
        GlassMaterial(hasSpecular: \(specular), shadowStyle: .\(shadow), shadowOpacity: \(f(shadowOpacity)), translucency: \(transEnabled ? f(translucency) : "nil /*off*/"), blurStrength: \(f(blur)), refractionHeight: \(f(refrHeight)), refractionStrength: \(f(refrStrength)), specularPlacement: .\(placement))
        """
        let js = (try? JSONSerialization.data(withJSONObject: (iconJSON()["groups"] as! [Any])[0], options: [.prettyPrinted, .sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return gm + "\n// icon.json group (extras: opacity \(f(opacity)), lighting \(lighting), layerFillAlpha \(f(fillAlpha)))\n" + js
    }
}

// MARK: assets
let work = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("glasslab-\(getpid())/G.icon")
let assets = work.appendingPathComponent("Assets")

func bitmap(_ n: Int) -> NSBitmapImageRep {
    NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
}
func draw(_ rep: NSBitmapImageRep, _ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    body()
    NSGraphicsContext.restoreGraphicsState()
}
func draw2(_ rep: NSBitmapImageRep, _ body: () -> Void) { draw(rep, body) }
func savePNG(_ r: NSBitmapImageRep, _ n: String) { try? r.representation(using: .png, properties: [:])!.write(to: assets.appendingPathComponent(n)) }

func defaultBackground() -> NSImage {
    let N = 1024, r = bitmap(N)
    draw(r) {
        let R = NSRect(x: 0, y: 0, width: N, height: N)
        NSGradient(colors: [NSColor(red: 0.98, green: 0.62, blue: 0.30, alpha: 1), NSColor(red: 0.85, green: 0.25, blue: 0.45, alpha: 1), NSColor(red: 0.30, green: 0.20, blue: 0.70, alpha: 1), NSColor(red: 0.10, green: 0.45, blue: 0.85, alpha: 1)])!.draw(in: R, angle: 55)
        let blobs: [(CGFloat, CGFloat, CGFloat, NSColor)] = [(250, 760, 260, .systemYellow), (760, 300, 300, .systemTeal), (500, 500, 180, .white), (820, 820, 200, .systemGreen), (180, 220, 220, .systemCyan)]
        for (x, y, rad, c) in blobs {
            NSGradient(colors: [c.withAlphaComponent(0.8), c.withAlphaComponent(0)])!.draw(fromCenter: NSPoint(x: x, y: y), radius: 0, toCenter: NSPoint(x: x, y: y), radius: rad, options: [])
        }
        NSColor.white.withAlphaComponent(0.9).setFill()   // hard edges + text-like bars make refraction visible
        for i in 0..<9 { NSBezierPath(rect: NSRect(x: 0, y: CGFloat(i) * 120 + 30, width: CGFloat(N), height: 14)).fill() }
        NSColor.black.withAlphaComponent(0.85).setFill()
        for i in 0..<7 { NSBezierPath(ovalIn: NSRect(x: 90 + i * 130, y: 140 + (i % 3) * 300, width: 70, height: 70)).fill() }
    }
    let img = NSImage(size: NSSize(width: N, height: N)); img.addRepresentation(r); return img
}

func writeBackground(_ img: NSImage) {   // cover-crop to 1024 square
    let N = 1024, r = bitmap(N)
    draw(r) {
        let s = img.size, k = max(CGFloat(N) / s.width, CGFloat(N) / s.height)
        let w = s.width * k, h = s.height * k
        img.draw(in: NSRect(x: (CGFloat(N) - w) / 2, y: (CGFloat(N) - h) / 2, width: w, height: h), from: .zero, operation: .copy, fraction: 1)
    }
    savePNG(r, "bg.png")
}

func setupAssets() {
    try? FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    let N = 1024
    let shapes: [(String, (NSRect) -> NSBezierPath)] = [
        ("roundrect", { _ in NSBezierPath(roundedRect: NSRect(x: 200, y: 300, width: 624, height: 424), xRadius: 160, yRadius: 160) }),
        ("circle", { _ in NSBezierPath(ovalIn: NSRect(x: 262, y: 262, width: 500, height: 500)) }),
        ("capsule", { _ in NSBezierPath(roundedRect: NSRect(x: 120, y: 400, width: 784, height: 224), xRadius: 112, yRadius: 112) }),
    ]
    for (n, f) in shapes { let r = bitmap(N); draw(r) { NSColor.white.setFill(); f(.zero).fill() }; savePNG(r, n + ".png") }
    let x = URL(fileURLWithPath: NSHomeDirectory() + "/Documents/Xenon.icon/Assets/X (2).png")
    if let d = try? Data(contentsOf: x) { try? d.write(to: assets.appendingPathComponent("xenon-x.png")) }
    else { try? FileManager.default.copyItem(at: assets.appendingPathComponent("roundrect.png"), to: assets.appendingPathComponent("xenon-x.png")) }
    writeBackground(defaultBackground())
}

var renderLock = NSLock()
func render(_ p: P, to out: URL) -> String? {   // returns error text or nil
    renderLock.lock(); defer { renderLock.unlock() }
    guard let d = try? JSONSerialization.data(withJSONObject: p.iconJSON(), options: [.prettyPrinted]) else { return "json" }
    try? d.write(to: work.appendingPathComponent("icon.json"))
    let pr = Process(); pr.executableURL = URL(fileURLWithPath: ictool)
    pr.arguments = [work.path, "--export-image", "--output-file", out.path, "--platform", "macOS", "--rendition", "Default", "--width", "\(p.size)", "--height", "\(p.size)", "--scale", "1"]
    let e = Pipe(); pr.standardError = e; pr.standardOutput = Pipe()
    do { try pr.run() } catch { return "\(error)" }
    pr.waitUntilExit()
    if pr.terminationStatus != 0 || !FileManager.default.fileExists(atPath: out.path) {
        return String(data: e.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "ictool failed"
    }
    return nil
}

// MARK: live in-process renderer (private IconComposerKit / IconRendering via ObjC runtime)
typealias PreviewFn = @convention(c) (AnyClass, Selector, NSURL, UnsafeMutablePointer<NSError?>?) -> Unmanaged<CGImage>?
var previewCls: AnyClass?; var previewSel: Selector?; var previewFn: PreviewFn?
func loadPrivate() -> String? {
    let FW = "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Frameworks/"
    for n in ["IconRendering", "IconComposerFoundation", "IconComposerKit"] {   // order matters: resolves @rpath deps
        if dlopen(FW + "\(n).framework/Versions/A/\(n)", RTLD_NOW) == nil { return String(cString: dlerror()) }
    }
    guard let c = NSClassFromString("PreviewProviderRenderer") else { return "PreviewProviderRenderer not found" }
    var n: UInt32 = 0
    guard let ml = class_copyMethodList(object_getClass(c), &n), n > 0 else { return "no methods" }
    previewCls = c; previewSel = method_getName(ml[0])   // renderWithFileURL:error:
    previewFn = unsafeBitCast(method_getImplementation(ml[0]), to: PreviewFn.self)
    return nil
}
var liveError = ""
func renderLive(_ p: P) -> CGImage? {
    renderLock.lock(); defer { renderLock.unlock() }
    if previewFn == nil, let e = loadPrivate() { liveError = e; return nil }
    guard let d = try? JSONSerialization.data(withJSONObject: p.iconJSON()) else { return nil }
    try? d.write(to: work.appendingPathComponent("icon.json"))
    var e: NSError?
    guard let r = previewFn!(previewCls!, previewSel!, work as NSURL, &e) else { liveError = "\(e as Any)"; return nil }
    return r.takeUnretainedValue()   // +0 (no Create/copy in selector); CFRetain'd by Swift
}
func writePNG(_ i: CGImage, _ path: String) {
    let r = NSBitmapImageRep(cgImage: i); try? r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

var dbgDefaults: [String: Any] = [:]
func setDebugDefault(_ k: String, _ v: Any) {   // volatile (argument domain): never written to disk
    dbgDefaults[k] = v; UserDefaults.standard.setVolatileDomain(dbgDefaults, forName: UserDefaults.argumentDomain)
}
// MARK: headless mode:  GlassLab --render out.png key=value ...
func applyKV(_ p: inout P, _ k: String, _ v: String) {
    let d = Double(v) ?? 0, b = (v == "1" || v == "true")
    switch k {
    case "specular": p.specular = b; case "shadow": p.shadow = v; case "shadowOpacity": p.shadowOpacity = d
    case "transEnabled": p.transEnabled = b; case "translucency": p.translucency = d; case "blur": p.blur = d
    case "refrHeight": p.refrHeight = d; case "refrStrength": p.refrStrength = d; case "placement": p.placement = v
    case "opacity": p.opacity = d; case "lighting": p.lighting = v; case "fillAlpha": p.fillAlpha = d
    case "shape": p.shape = v; case "shapeScale": p.shapeScale = d; case "offX": p.offX = d; case "offY": p.offY = d
    case "size": p.size = Int(d); case "bg": if let i = NSImage(contentsOfFile: v) { writeBackground(i) }
    case "SolariumHighlightWhite", "IconRendering_debugVisualizationMode", "useOS26Compositing", "SolariumAllowHDR":
        setDebugDefault(k, Int(v).map { $0 as Any } ?? b)
    default: FileHandle.standardError.write("unknown key \(k)\n".data(using: .utf8)!)
    }
}
let args = CommandLine.arguments
if args.count > 3 && args[1] == "--montage" {   // --montage out.png img... (tiles at 400px, in a row)
    let imgs = args.dropFirst(3).compactMap { NSImage(contentsOfFile: $0) }
    let W = 400, r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W * imgs.count, pixelsHigh: W, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    draw2(r) { for (i, im) in imgs.enumerated() { im.draw(in: NSRect(x: i * W, y: 0, width: W, height: W)) } }
    try? r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2])); exit(0)
}
if args.count > 3 && args[1] == "--diff" {   // mean abs channel diff 0..255 between two images
    func px(_ p: String) -> [UInt8] { let i = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: p)))!; let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 512, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!; draw2(r) { i.draw(in: NSRect(x: 0, y: 0, width: 512, height: 512)) }; return Array(UnsafeBufferPointer(start: r.bitmapData!, count: r.bytesPerRow * 512)) }
    let a = px(args[2]), b = px(args[3]); var t = 0.0; for i in 0..<a.count { t += abs(Double(a[i]) - Double(b[i])) }
    print(String(format: "meanabsdiff %.2f", t / Double(a.count))); exit(0)
}
if args.count > 1 && args[1] == "--bench" {   // frame time while sweeping all params
    setupAssets(); var p = P(); var ts: [Double] = []
    _ = renderLive(p)
    for i in 0..<120 {
        let t = Double(i) / 119
        p.refrHeight = t; p.refrStrength = 1 - t; p.blur = t * 0.5; p.shadowOpacity = t; p.translucency = t; p.transEnabled = i % 2 == 0
        p.offX = (t - 0.5) * 300; p.shapeScale = 0.6 + t * 0.6; p.placement = ["automatic", "inside", "outside"][i % 3]
        let t0 = Date(); guard renderLive(p) != nil else { print("ERR", liveError); exit(1) }
        ts.append(Date().timeIntervalSince(t0) * 1000)
    }
    ts.sort(); print(String(format: "frames 120  median %.1f ms  p95 %.1f ms  max %.1f ms  (1024x1024)", ts[60], ts[113], ts[119])); exit(0)
}
if args.count > 2 && args[1] == "--render" {
    setupAssets()
    var p = P()
    for a in args.dropFirst(3) { let kv = a.split(separator: "=", maxSplits: 1).map(String.init); if kv.count == 2 { applyKV(&p, kv[0], kv[1]) } }
    if ProcessInfo.processInfo.environment["REF"] != nil {      // ictool reference render
        if let e = render(p, to: URL(fileURLWithPath: args[2])) { print("ERR", e); exit(1) }
    } else {
        let t0 = Date()
        guard let i = renderLive(p) else { print("ERR live", liveError); exit(1) }
        print(String(format: "live %dx%d %.1f ms (cold)", i.width, i.height, Date().timeIntervalSince(t0) * 1000))
        writePNG(i, args[2])
    }
    print("ok"); exit(0)
}

// MARK: UI
// MARK: real NSGlassEffectView pane (private CAFilter "glassBackground" on its CABackdropLayer)
final class GlassPane: NSView {
    let bgView = NSImageView(frame: .zero)
    let glass = NSGlassEffectView(frame: .zero)
    var snap: [String: Any]?; var keys: [String] = []; var lastStyle = -1
    var lastApplyMs = 0.0
    override init(frame: NSRect) {
        super.init(frame: frame)
        bgView.imageScaling = .scaleAxesIndependently; bgView.frame = bounds; bgView.autoresizingMask = [.width, .height]
        addSubview(bgView); glass.contentView = NSView(); addSubview(glass)
        reloadBG(); layoutGlass(P())
    }
    required init?(coder: NSCoder) { fatalError() }
    func reloadBG() { bgView.image = NSImage(contentsOf: assets.appendingPathComponent("bg.png")) }
    func layoutGlass(_ p: P) {
        let u = bounds.width / 1024.0
        var w = 624.0, h = 424.0, r = 160.0
        switch p.shape { case "circle": w = 500; h = 500; r = 250; case "capsule": w = 784; h = 224; r = 112; default: break }
        let W = w * u * p.shapeScale, H = h * u * p.shapeScale
        glass.frame = NSRect(x: bounds.midX - W / 2 + p.offX * u, y: bounds.midY - H / 2 - p.offY * u, width: W, height: H)
        glass.cornerRadius = r * u * p.shapeScale
    }
    func backdrop(_ l: CALayer) -> CALayer? { if "\(type(of: l))" == "CABackdropLayer" { return l }; for s in l.sublayers ?? [] { if let r = backdrop(s) { return r } }; return nil }
    /// returns nil when layer tree is not ready (window not on screen yet)
    func apply(_ p: P, style: Int, variant: Int) {
        let t0 = CACurrentMediaTime()
        layoutGlass(p)
        if lastStyle != style { glass.style = NSGlassEffectView.Style(rawValue: style) ?? .clear; lastStyle = style; snap = nil }
        if SafeGet(glass, "_variant") as? Int != variant { _ = SafeSet(glass, "_variant", NSNumber(value: variant)); snap = nil }
        glass.tintColor = p.fillAlpha > 0 ? NSColor.white.withAlphaComponent(p.fillAlpha) : nil
        guard let layer = glass.layer, let bd = backdrop(layer), let f0 = (bd.filters as? [NSObject])?.first else { return }
        if (SafeGet(f0, "name") as? String) != "glassBackground" { return }
        if snap == nil { takeSnapshot() }
        guard let snap, !snap.isEmpty else { return }
        let cls = NSClassFromString("CAFilter")! as AnyObject
        let n = cls.perform(NSSelectorFromString("filterWithType:"), with: "glassBackground").takeUnretainedValue() as! NSObject
        for (k, v) in snap { _ = SafeSet(n, k, v) }
        func set(_ k: String, _ v: Double) { _ = SafeSet(n, "input" + k, NSNumber(value: v)) }
        set("InnerRefractionHeight", p.refrHeight * 60)           // refractionHeight (approx scale)
        set("InnerRefractionAmount", -p.refrStrength * 150)       // refractionStrength (approx scale)
        let bo = min(1, p.blur * 4)                               // blurStrength
        set("BlurRadius", p.blur * 30); for i in 0..<4 { set("BlurOpacity\(i)", bo) }
        set("BlurFillNormalOpacity", 0); set("BlurFillDarkenOpacity", 0); set("Clamp", 0)
        set("FaceOpacity", p.transEnabled ? 1 - p.translucency : 0)   // translucency (approx)
        set("KeyFillHighlightAmount", p.specular ? 3 : 0)             // hasSpecular (weak effect)
        set("ShadowOpacity", p.shadow == "none" ? 0 : p.shadowOpacity)  // shadow (weak effect)
        bd.filters = [n]
        lastApplyMs = (CACurrentMediaTime() - t0) * 1000
    }
    /// call once after the window is on screen to capture the pristine filter values
    func takeSnapshot() {
        guard let layer = glass.layer, let bd = backdrop(layer), let f0 = (bd.filters as? [NSObject])?.first else { return }
        let keys = SafeGet(f0, "inputKeys") as? [String] ?? []
        var d: [String: Any] = [:]
        for k in keys { if let v = SafeGet(f0, k), !(v is NSNull) { d[k] = v } }
        snap = d
    }
}

final class DropView: NSView {
    var onDrop: ((URL) -> Void)?
    var image: CGImage? { didSet { layer?.contents = image } }
    override init(frame: NSRect) {
        super.init(frame: frame); registerForDraggedTypes([.fileURL]); wantsLayer = true
        layer?.contentsGravity = .resizeAspect; layer?.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard let u = (s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL])?.first else { return false }
        onDrop?(u); return true
    }
}

final class App: NSObject, NSApplicationDelegate {
    var p = P()
    var win: NSWindow!
    let view = DropView(frame: .zero)
    let refView = DropView(frame: .zero)
    let gpane = GlassPane(frame: NSRect(x: 0, y: 0, width: 500, height: 500))
    var gStyle = 1, gVariant = 0
    let status = NSTextField(labelWithString: "")
    var pending = false, busy = false
    let q = DispatchQueue(label: "render")
    var outURL = work.deletingLastPathComponent().appendingPathComponent("out.png")
    var valueLabels: [String: NSTextField] = [:]

    func applicationDidFinishLaunching(_ n: Notification) {
        setupAssets(); gpane.reloadBG()
        view.onDrop = { [weak self] u in self?.loadBG(u) }
        let panel = NSStackView(); panel.orientation = .vertical; panel.alignment = .leading; panel.spacing = 6
        panel.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        let load = NSButton(title: "Load background...", target: self, action: #selector(openBG))
        let copy = NSButton(title: "Copy params", target: self, action: #selector(copyParams))
        let ref = NSButton(title: "Reference render (ictool)", target: self, action: #selector(refRender))
        let row = NSStackView(views: [load, copy]); panel.addArrangedSubview(row); panel.addArrangedSubview(ref)
        panel.addArrangedSubview(label("GlassMaterial (real renderer)", bold: true))
        panel.addArrangedSubview(toggle("hasSpecular", p.specular) { [unowned self] in p.specular = $0 })
        panel.addArrangedSubview(popup("shadowStyle", ["none", "neutral", "vibrant", "automatic"], p.shadow) { [unowned self] in p.shadow = $0 })
        panel.addArrangedSubview(slider("shadowOpacity", 0, 1, p.shadowOpacity) { [unowned self] in p.shadowOpacity = $0 })
        panel.addArrangedSubview(toggle("translucency enabled", p.transEnabled) { [unowned self] in p.transEnabled = $0 })
        panel.addArrangedSubview(slider("translucency", 0, 1, p.translucency) { [unowned self] in p.translucency = $0 })
        panel.addArrangedSubview(slider("blurStrength", 0, 1, p.blur) { [unowned self] in p.blur = $0 })
        panel.addArrangedSubview(slider("refractionHeight", 0, 1, p.refrHeight) { [unowned self] in p.refrHeight = $0 })
        panel.addArrangedSubview(slider("refractionStrength", 0, 1, p.refrStrength) { [unowned self] in p.refrStrength = $0 })
        panel.addArrangedSubview(popup("specularPlacement", ["automatic", "inside", "outside"], p.placement) { [unowned self] in p.placement = $0 })
        panel.addArrangedSubview(label("Group / layer extras (real renderer)", bold: true))
        panel.addArrangedSubview(slider("group opacity", 0, 1, p.opacity) { [unowned self] in p.opacity = $0 })
        panel.addArrangedSubview(popup("lighting", ["individual", "combined"], p.lighting) { [unowned self] in p.lighting = $0 })
        panel.addArrangedSubview(slider("layer fill alpha (white)", 0, 1, p.fillAlpha) { [unowned self] in p.fillAlpha = $0 })
        panel.addArrangedSubview(label("Real NSGlassEffectView pane (private)", bold: true))
        panel.addArrangedSubview(popup("NSGlass style", ["regular", "clear"], "clear") { [unowned self] in gStyle = $0 == "clear" ? 1 : 0 })
        panel.addArrangedSubview(popup("_variant (private)", (0...11).map(String.init), "0") { [unowned self] in gVariant = Int($0)! })
        panel.addArrangedSubview(label("Debug (not material; changes the view)", bold: true))
        panel.addArrangedSubview(popup("debugVisualizationMode", ["0", "1", "2", "3"], "0") { v in setDebugDefault("IconRendering_debugVisualizationMode", Int(v)!) })
        panel.addArrangedSubview(label("Shape", bold: true))
        panel.addArrangedSubview(popup("shape", ["roundrect", "circle", "capsule", "xenon-x"], p.shape) { [unowned self] in p.shape = $0 })
        panel.addArrangedSubview(slider("shape scale", 0.2, 1.5, p.shapeScale) { [unowned self] in p.shapeScale = $0 })
        panel.addArrangedSubview(slider("offset x (pt)", -400, 400, 0) { [unowned self] in p.offX = $0 })
        panel.addArrangedSubview(slider("offset y (pt)", -400, 400, 0) { [unowned self] in p.offY = $0 })
        panel.addArrangedSubview(status)
        status.textColor = .secondaryLabelColor; status.font = .systemFont(ofSize: 10)
        panel.widthAnchor.constraint(equalToConstant: 340).isActive = true

        refView.isHidden = true
        gpane.widthAnchor.constraint(equalToConstant: 500).isActive = true; gpane.heightAnchor.constraint(equalToConstant: 500).isActive = true
        let split = NSStackView(views: [view, refView, gpane, panel]); split.orientation = .horizontal; split.alignment = .top; split.spacing = 0
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.widthAnchor.constraint(greaterThanOrEqualToConstant: 600).isActive = true
        refView.widthAnchor.constraint(equalToConstant: 500).isActive = true; refView.heightAnchor.constraint(equalToConstant: 500).isActive = true
        view.heightAnchor.constraint(greaterThanOrEqualToConstant: 600).isActive = true
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1500, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        win.title = "GlassLab"; win.contentView = split
        // Position: see NOTES.md; do not activate.
        if ProcessInfo.processInfo.environment["GL_NOSHOW"] == nil { win.orderFrontRegardless() }
        changed()
        for d in [0.3, 1.0] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in self?.changed() } }   // layer tree builds after first display
    }
    func label(_ t: String, bold: Bool = false) -> NSTextField {
        let l = NSTextField(labelWithString: t); l.font = bold ? .boldSystemFont(ofSize: 12) : .systemFont(ofSize: 11); return l
    }
    final class Box { let f: (Double) -> Void; init(_ f: @escaping (Double) -> Void) { self.f = f } }
    var boxes: [Any] = []
    func slider(_ name: String, _ lo: Double, _ hi: Double, _ v: Double, _ set: @escaping (Double) -> Void) -> NSView {
        let l = label(name); l.widthAnchor.constraint(equalToConstant: 130).isActive = true
        let s = NSSlider(value: v, minValue: lo, maxValue: hi, target: nil, action: nil)
        let val = label(String(format: "%.3f", v)); val.widthAnchor.constraint(equalToConstant: 50).isActive = true
        val.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let t = Target { [unowned self] sl in let x = (sl as! NSSlider).doubleValue; val.stringValue = String(format: "%.3f", x); set(x); changed() }
        boxes.append(t); s.target = t; s.action = #selector(Target.go(_:)); s.isContinuous = true
        s.widthAnchor.constraint(equalToConstant: 140).isActive = true
        return NSStackView(views: [l, s, val])
    }
    func toggle(_ name: String, _ v: Bool, _ set: @escaping (Bool) -> Void) -> NSView {
        let b = NSButton(checkboxWithTitle: name, target: nil, action: nil); b.state = v ? .on : .off
        let t = Target { [unowned self] s in set((s as! NSButton).state == .on); changed() }
        boxes.append(t); b.target = t; b.action = #selector(Target.go(_:)); return b
    }
    func popup(_ name: String, _ items: [String], _ cur: String, _ set: @escaping (String) -> Void) -> NSView {
        let l = label(name); l.widthAnchor.constraint(equalToConstant: 130).isActive = true
        let b = NSPopUpButton(frame: .zero, pullsDown: false); b.addItems(withTitles: items); b.selectItem(withTitle: cur)
        let t = Target { [unowned self] s in set((s as! NSPopUpButton).titleOfSelectedItem!); changed() }
        boxes.append(t); b.target = t; b.action = #selector(Target.go(_:))
        return NSStackView(views: [l, b])
    }
    final class Target: NSObject { let f: (AnyObject) -> Void; init(_ f: @escaping (AnyObject) -> Void) { self.f = f }; @objc func go(_ s: AnyObject) { f(s) } }

    @objc func openBG() {
        let o = NSOpenPanel(); o.allowedContentTypes = [.image]; o.canChooseDirectories = false
        if o.runModal() == .OK, let u = o.url { loadBG(u) }
    }
    func loadBG(_ u: URL) {
        guard let i = NSImage(contentsOf: u) else { status.stringValue = "cannot load image"; return }
        writeBackground(i); gpane.reloadBG(); changed()
    }
    @objc func copyParams() {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(p.copyText(), forType: .string)
        status.stringValue = "params copied"
    }
    func changed() {
        gpane.apply(p, style: gStyle, variant: gVariant)
        pending = true
        if busy { return }
        busy = true; kick()
    }
    var frameMs = 0.0
    func kick() {
        pending = false
        let snap = p
        q.async { [self] in
            let t0 = Date()
            let img = renderLive(snap)
            let ms = Date().timeIntervalSince(t0) * 1000
            DispatchQueue.main.async { [self] in
                if let img { view.image = img; frameMs = frameMs == 0 ? ms : frameMs * 0.8 + ms * 0.2
                    status.stringValue = String(format: "icon render %.1f ms/frame | NSGlassEffectView update %.2f ms", frameMs, gpane.lastApplyMs) }
                else { status.stringValue = "live render error: \(liveError)" }
                if pending { kick() } else { busy = false }
            }
        }
    }
    @objc func refRender() {
        let snap = p
        status.stringValue = "reference render..."
        q.async { [self] in
            let u = outURL; let e = render(snap, to: u)
            DispatchQueue.main.async { [self] in
                if e == nil, let i = NSBitmapImageRep(data: (try? Data(contentsOf: u)) ?? Data())?.cgImage {
                    refView.image = i; refView.isHidden = false; status.stringValue = "reference (ictool process) shown at right; live at left"
                } else { status.stringValue = "ref error: \(e ?? "?")" }
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let del = App(); app.delegate = del
if args.count > 2 && args[1] == "--uitest" {   // builds the real UI, never shows a window; drives App like sliders do
    func pump(_ t: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: t)) }
    del.applicationDidFinishLaunching(Notification(name: .init("x")))
    pump(1.0)
    guard let a = del.view.image else { print("ERR no image", del.status.stringValue); exit(1) }
    writePNG(a, args[2] + "-a.png"); print("initial:", del.status.stringValue)
    del.p.refrHeight = 0.1; del.p.shape = "circle"; del.p.blur = 0.6; del.changed(); pump(1.0)
    writePNG(del.view.image!, args[2] + "-b.png"); print("after slider change:", del.status.stringValue)
    del.refRender(); pump(2.0); print(del.refView.image != nil ? "ref ok" : "ref FAIL", del.status.stringValue)
    NSPasteboard.general.clearContents(); del.copyParams(); print(NSPasteboard.general.string(forType: .string)?.prefix(120) ?? "copy FAIL")
    exit(0)
}
if args.count > 2 && args[1] == "--glasstest" {   // real window, ONLY on "Testing Display"; accessory policy, no activation
    app.setActivationPolicy(.accessory)
    guard let scr = NSScreen.screens.first(where: { $0.localizedName == "Testing Display" }) else { print("no Testing Display; abort"); exit(1) }
    func pump(_ t: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: t)) }
    del.applicationDidFinishLaunching(Notification(name: .init("x")))
    del.win.setFrame(NSRect(x: scr.frame.minX + 50, y: scr.frame.minY + 100, width: 1500, height: 720), display: true)
    del.win.orderFrontRegardless(); pump(1.5)
    typealias F = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    let cap = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")!, to: F.self)
    func shot(_ n: String) { if let i = cap(.null, 8, UInt32(del.win.windowNumber), 9)?.takeRetainedValue() { writePNG(i, args[2] + n + ".png") } }
    shot("-0")
    let tests: [(String, (inout P) -> Void)] = [("refr", { $0.refrHeight = 0.2; $0.refrStrength = 0.2 }), ("blur", { $0.blur = 0.8 }), ("translucency", { $0.transEnabled = true; $0.translucency = 0.2 }), ("circle", { $0.shape = "circle" })]
    for (i, (n, f)) in tests.enumerated() {
        f(&del.p); del.changed(); pump(0.6); shot("-\(i + 1)-\(n)")
        print(n, String(format: "NSGlassEffectView apply %.3f ms", del.gpane.lastApplyMs))
    }
    exit(0)
}
app.setActivationPolicy(.regular)
app.run()
