// Probe.swift — the Swift side of the AppKit probe. main.m makes the AppKit calls of its own, with or without a
// window server session, and asks this library that it loaded, and to fill a bitmap through the AppKit overlay's
// NSRect.fill(): +fillRed: makes the rep's context current, sets device red, and fills its left half (4 of 8 pixels
// across), with no window.
// selftest: needs the SDK view

import AppKit

@objc(HLProbe) public class Probe: NSObject {
    @objc public static func ok() -> Bool { return true }

    @objc public static func fillRed(_ rep: NSBitmapImageRep) {
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1).set()
        NSRect(x: 0, y: 0, width: 4, height: 8).fill()
        ctx.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
    }
}
