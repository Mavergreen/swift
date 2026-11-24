// selftest: also -swift-version 6
// selftest: needs the SDK view
// appkit_overlay_test.swift — the AppKit overlay (Swift 5.4's) on 10.9, through `import Cocoa`.
//
// libswiftAppKit.dylib's module over 10.9's own AppKit.framework, read through the AppKit view the overlay was
// built with. Each part runs for real: NSRect.fill() into an NSBitmapImageRep's context, and fill(using: .copy)
// with the clear colour (iTerm2's call); NSRect.frame(withWidth:), which sets an edge and leaves the centre; an
// NSView subclass's isFlipped and draw(_:) overrides, and an NSViewController subclass's loadView(); the nested
// Swift names a client leans on (NSWindow.StyleMask, NSWindow.BackingStoreType, NSEvent.ModifierFlags) and the font
// families NSFontManager lists. libswiftAppKit, which this program links for NSRect.fill(), is dlopened by its
// @rpath name too, and must come from the directory libswiftCore came from. It compiles with no warning in Swift 6
// mode too (the marker above). Exits non-zero on any failure.
// platform: drawing through display() needs a window, so this program decides, as tests/objc/appkit_headless
//           does, whether it has a usable window server session: CGSessionCopyCurrentDictionary gives one that
//           belongs to this user (kCGSessionUserIDKey == getuid()) and is on the console. Without one it prints
//           "skipped: subclassOverrides: display: no window server session" and still asserts the rest.
// platform: on 10.9 NSColor.red is a calibrated (Generic RGB) colour, which a fill into a device-RGB bitmap colour-
//           matches, to [255, 38, 0, 255] on 10.9.5: the byte-exact checks fill with device red, and one fill with
//           NSColor.red (iTerm2's colour path) asserts only that its pixel is reddish.
// platform: the 10.9 headers carry no nullability, so NSBitmapImageRep(bitmapDataPlanes:...) and the like import
//           as implicitly unwrapped, and declare -bitmapData and -bytesPerRow as methods (the AppKit view leaves
//           NSBitmapImageRep.h as 10.9 has it): each is written as a 10.9 client writes it. The AppKit view declares
//           +sharedApplication as a class property, as later SDKs do, so it is NSApplication.shared.

import Cocoa

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL: \(what)"); failures += 1 } }

// A 4x4 RGBA bitmap, zeroed, and its pixel (x, y) as bitmapData holds it (row 0 at the top).
func newRep() -> NSBitmapImageRep? {
  guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: NSDeviceRGBColorSpace, bytesPerRow: 0, bitsPerPixel: 32),
        let d = rep.bitmapData() else { return nil }
  for i in 0..<(rep.bytesPerRow() * rep.pixelsHigh()) { d[i] = 0 }
  return rep
}
func deviceRed() -> NSColor { NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1) }
func pixel(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> [UInt8] {
  let p = rep.bitmapData()! + y * rep.bytesPerRow() + x * 4
  return [p[0], p[1], p[2], p[3]]
}
// Runs body with rep's context current, and flushes it.
func drawing(into rep: NSBitmapImageRep, _ what: String, _ body: () -> Void) {
  guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { check(false, "\(what): a context for the bitmap"); return }
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = ctx
  body()
  ctx.flushGraphics()
  NSGraphicsContext.restoreGraphicsState()
}

// --- the overlay dylib, by its @rpath name, from libswiftCore's directory
func overlayDylib() {
  func dir(ofImage suffix: String) -> String? {
    for i in 0..<_dyld_image_count() {
      guard let p = _dyld_get_image_name(i) else { continue }
      let s = String(cString: p)
      if s.hasSuffix("/" + suffix) { return (s as NSString).deletingLastPathComponent }
    }
    return nil
  }
  let core = dir(ofImage: "libswiftCore.dylib")
  check(core != nil, "overlayDylib: libswiftCore.dylib is loaded")
  let h = dlopen("@rpath/libswiftAppKit.dylib", RTLD_NOW)
  check(h != nil, "overlayDylib: dlopen(@rpath/libswiftAppKit.dylib): \(h == nil ? String(cString: dlerror()) : "")")
  let d = dir(ofImage: "libswiftAppKit.dylib")
  check(d != nil && d == core, "overlayDylib: libswiftAppKit.dylib is from \(d ?? "nowhere"), not libswiftCore's \(core ?? "nowhere")")
}

// --- NSRect.fill(), then fill(using: .copy) with the clear colour: iTerm2's call
func fillUsed() {
  guard let rep = newRep() else { check(false, "fillUsed: a 4x4 bitmap"); return }
  drawing(into: rep, "fillUsed") {
    deviceRed().set()
    NSRect(x: 0, y: 0, width: 4, height: 4).fill()
  }
  check(pixel(rep, 1, 1) == [255, 0, 0, 255], "fillUsed: pixel (1,1) is \(pixel(rep, 1, 1)) after fill(), not device red")
  // NSColor.red, colour-matched into the device-RGB rep (see the header): reddish, not exact. A fresh, zeroed rep,
  // so a fill that drew nothing leaves [0, 0, 0, 0] and fails.
  guard let calibrated = newRep() else { check(false, "fillUsed: a second 4x4 bitmap"); return }
  check(pixel(calibrated, 1, 1) == [0, 0, 0, 0], "fillUsed: the second bitmap's pixel (1,1) is \(pixel(calibrated, 1, 1)), not cleared")
  drawing(into: calibrated, "fillUsed") {
    NSColor.red.set()
    NSRect(x: 0, y: 0, width: 4, height: 4).fill()
  }
  let p = pixel(calibrated, 1, 1)
  check(p[0] >= 200 && p[1] <= 64 && p[2] <= 64 && p[3] == 255, "fillUsed: pixel (1,1) is \(p) after NSColor.red's fill(), not reddish")
  drawing(into: rep, "fillUsed") {
    NSColor.clear.set()
    NSRect(x: 0, y: 0, width: 4, height: 4).fill(using: .copy)
  }
  check(pixel(rep, 1, 1)[3] == 0, "fillUsed: pixel (1,1) is \(pixel(rep, 1, 1)) after fill(using: .copy) with clear, alpha not 0")
}

// --- NSRect.frame(withWidth:): an edge pixel set, the centre left
func frameAndClip() {
  guard let rep = newRep() else { check(false, "frameAndClip: a 4x4 bitmap"); return }
  drawing(into: rep, "frameAndClip") {
    deviceRed().set()
    NSRect(x: 0, y: 0, width: 4, height: 4).frame(withWidth: 1)
  }
  check(pixel(rep, 0, 1) == [255, 0, 0, 255], "frameAndClip: edge pixel (0,1) is \(pixel(rep, 0, 1)), not red")
  check(pixel(rep, 1, 1) == [0, 0, 0, 0] && pixel(rep, 2, 2) == [0, 0, 0, 0],
        "frameAndClip: the centre is \(pixel(rep, 1, 1)) \(pixel(rep, 2, 2)), not untouched")
}

// --- `import Cocoa`, not AppKit: that this file compiles and reaches these is the check
func importCocoa() {
  let app: NSApplication = NSApplication.shared
  check(app === NSApplication.shared, "importCocoa: NSApplication.shared is not one application")
  let fill: (NSRect) -> () -> Void = { r in { r.fill() } }
  _ = fill
}

// Whether this process has a usable window server session (see the header).
func haveWindowSession() -> Bool {
  guard let session = CGSessionCopyCurrentDictionary()?.takeRetainedValue() as? [String: Any] else { return false }
  let uid = session[kCGSessionUserIDKey] as? Int
  let console = session[kCGSessionOnConsoleKey] as? Bool
  return uid == Int(getuid()) && console == true
}

// --- an NSView subclass's overrides, called by AppKit
final class V: NSView {
  var drew = false
  override var isFlipped: Bool { true }
  override func draw(_ r: NSRect) { drew = true }
}
func subclassOverrides() {
  check(V(frame: .zero).isFlipped, "subclassOverrides: isFlipped is not the override's")
  guard haveWindowSession() else {
    print("skipped: subclassOverrides: display: no window server session")
    return
  }
  let w = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 8, height: 8), styleMask: .borderless,
                   backing: .buffered, defer: false)
  let v = V(frame: NSRect(x: 0, y: 0, width: 8, height: 8))
  w.contentView = v
  v.display()
  check(v.drew, "subclassOverrides: display() in an offscreen window did not call draw(_:)")
}

// --- an NSViewController subclass's loadView()
final class C: NSViewController {
  override func loadView() { view = NSView(frame: .init(x: 0, y: 0, width: 10, height: 10)) }
}
func viewController() {
  guard let c = C(nibName: nil, bundle: nil) else { check(false, "viewController: C(nibName: nil, bundle: nil) is nil"); return }
  check(c.view.frame.width == 10, "viewController: the view is \(c.view.frame.width) wide, not 10")
}

// --- the profile facts a client leans on
func viewShapes() {
  check(NSWindow.StyleMask.resizable.rawValue != 0, "viewShapes: NSWindow.StyleMask.resizable is 0")
  check(NSWindow.BackingStoreType.buffered.rawValue == 2, "viewShapes: NSWindow.BackingStoreType.buffered is \(NSWindow.BackingStoreType.buffered.rawValue), not 2")
  check(NSEvent.ModifierFlags.command.rawValue == 1 << 20, "viewShapes: NSEvent.ModifierFlags.command is \(NSEvent.ModifierFlags.command.rawValue)")
  check(NSFontManager.shared.availableFontFamilies.contains("Helvetica"), "viewShapes: NSFontManager lists no Helvetica")
}

overlayDylib(); importCocoa(); fillUsed(); frameAndClip(); subclassOverrides(); viewController(); viewShapes()
if failures > 0 { print("appkit_overlay_test FAILED (\(failures))"); exit(1) }
print("appkit_overlay_test: OK")
