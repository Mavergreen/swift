// Probe.swift — the Swift side of the AppKit probe: Foundation only, so it needs no AppKit view. main.m makes
// every AppKit call, with or without a window server session, and asks this library only that it loaded.

import Foundation

@objc(HLProbe) public class Probe: NSObject {
    @objc public static func ok() -> Bool { return true }
}
