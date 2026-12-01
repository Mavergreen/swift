// foundation_providers_test.swift — the Foundation methods 10.9 lacks, from the runtime alone.
//
// The SDK view declares Foundation methods later OS X releases added over 10.9's classes. On 10.9 their bodies
// are Recaulk's Objective-C providers, which libswiftFoundation carries and adds, from a constructor, to each
// class that lacks them. This program links none of those providers itself (the toolchains' link line names
// librecaulk.a, never librecaulk-objc.a), so without the overlay's each call died with "unrecognized selector".
// Each method is held to where it must live: below the release that introduced it, libswiftFoundation; from that
// release on, the OS's own. Then each is called, with a known answer:
//   - NSTimer's +scheduledTimerWithTimeInterval:repeats:block: and +timerWithTimeInterval:repeats:block: (10.12),
//     through Swift's Timer.scheduledTimer(withTimeInterval:repeats:block:) and Timer(timeInterval:repeats:block:):
//     a one-shot scheduled timer fires once on the current run loop, and a repeating one added to it fires until it
//     invalidates itself, each block handed its own timer;
//   - NSString's -containsString: and -localizedCaseInsensitiveContainsString: (10.10), and NSLocale's
//     -languageCode and -countryCode (10.12), called through their selectors (the view marks each with its
//     release, so a Swift call would need #available): "Hello" contains "ell" and not "ELL", contains "ELL"
//     ignoring case and not "xyz", and en_US's language and country codes are "en" and "US".
// The 10.9 headers carry no nullability, so the timers and each block's argument import as implicitly unwrapped,
// and are written as a 10.9 client writes them. Exits non-zero on any failure, after at most 10 s of run loop.

import Foundation

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL: \(what)"); failures += 1 } }

// --- where each implementation lives: libswiftFoundation below its OS release, the OS's from it on
func lives(_ cls: AnyClass, _ name: String, classMethod: Bool = false, osHasIt: Bool) {
  let sel = Selector(name)
  let what = "\(classMethod ? "+" : "-")[\(cls) \(name)]"
  guard let m = classMethod ? class_getClassMethod(cls, sel) : class_getInstanceMethod(cls, sel) else {
    check(false, "no \(what)"); return
  }
  var info = Dl_info()
  guard dladdr(unsafeBitCast(method_getImplementation(m), to: UnsafeRawPointer.self), &info) != 0,
        let file = info.dli_fname else { check(false, "dladdr knows no image for \(what)"); return }
  let image = String(cString: file)
  let overlay = image.hasSuffix("/libswiftFoundation.dylib")
  if osHasIt {
    check(!overlay, "\(what) is the overlay's (\(image)), where the OS has its own")
  } else {
    check(overlay, "\(what) is \(image)'s, not libswiftFoundation's")
  }
}
var os1010 = false, os1012 = false
if #available(macOS 10.10, *) { os1010 = true }
if #available(macOS 10.12, *) { os1012 = true }
lives(Timer.self, "scheduledTimerWithTimeInterval:repeats:block:", classMethod: true, osHasIt: os1012)
lives(Timer.self, "timerWithTimeInterval:repeats:block:", classMethod: true, osHasIt: os1012)
lives(NSString.self, "containsString:", osHasIt: os1010)
lives(NSString.self, "localizedCaseInsensitiveContainsString:", osHasIt: os1010)
lives(NSLocale.self, "languageCode", osHasIt: os1012)
lives(NSLocale.self, "countryCode", osHasIt: os1012)

// --- NSString's two, through their selectors, on a string of the class cluster's (which inherits them)
typealias Contains = @convention(c) (AnyObject, Selector, AnyObject) -> ObjCBool
func contains(_ name: String, _ s: String, _ needle: String) -> Bool? {
  let sel = Selector(name)
  let receiver = NSString(string: s), other = NSString(string: needle)
  guard let m = class_getInstanceMethod(object_getClass(receiver), sel) else { check(false, "\"\(s)\" answers no -\(name)"); return nil }
  return unsafeBitCast(method_getImplementation(m), to: Contains.self)(receiver, sel, other).boolValue
}
check(contains("containsString:", "Hello", "ell") == true, "\"Hello\" containsString: \"ell\" is not YES")
check(contains("containsString:", "Hello", "ELL") == false, "\"Hello\" containsString: \"ELL\" is not NO")
check(contains("localizedCaseInsensitiveContainsString:", "Hello", "ELL") == true,
      "\"Hello\" localizedCaseInsensitiveContainsString: \"ELL\" is not YES")
check(contains("localizedCaseInsensitiveContainsString:", "Hello", "xyz") == false,
      "\"Hello\" localizedCaseInsensitiveContainsString: \"xyz\" is not NO")

// --- NSLocale's two, through their selectors, on en_US
typealias Code = @convention(c) (AnyObject, Selector) -> AnyObject?
func code(_ name: String) -> String? {
  let sel = Selector(name)
  guard let locale: NSLocale = NSLocale(localeIdentifier: "en_US") else { check(false, "no en_US locale"); return nil }
  guard let m = class_getInstanceMethod(object_getClass(locale), sel) else { check(false, "en_US answers no -\(name)"); return nil }
  guard let s = unsafeBitCast(method_getImplementation(m), to: Code.self)(locale, sel) as? NSString else { return nil }
  return String(s)
}
check(code("languageCode") == "en", "en_US's languageCode is \(code("languageCode") ?? "nil"), not en")
check(code("countryCode") == "US", "en_US's countryCode is \(code("countryCode") ?? "nil"), not US")

// --- NSTimer's two, fired on the current run loop
nonisolated(unsafe) var once = 0
nonisolated(unsafe) var repeated = 0
nonisolated(unsafe) var onceTimerSeen = false
nonisolated(unsafe) var repeatedTimerSeen = false
let scheduled: Timer = Timer.scheduledTimer(withTimeInterval: 0.001, repeats: false) { t in
  once += 1
  onceTimerSeen = onceTimerSeen || t != nil
}
let repeating: Timer = Timer(timeInterval: 0.001, repeats: true) { t in
  repeated += 1
  repeatedTimerSeen = repeatedTimerSeen || t != nil
  if repeated == 3 { t?.invalidate() }
}
RunLoop.current.add(repeating, forMode: NSDefaultRunLoopMode)
let deadline = Date(timeIntervalSinceNow: 10)
while (once < 1 || repeated < 3) && Date() < deadline {
  RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.002))
}
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.005))   // a one-shot that fired again, or a fourth repeat, shows here
check(once == 1, "the scheduled one-shot fired \(once) times, not once")
check(repeated == 3, "the repeating timer fired \(repeated) times, not 3")
check(onceTimerSeen && repeatedTimerSeen, "a block was not handed its timer")
check(!scheduled.isValid, "the one-shot is still valid after firing")
check(!repeating.isValid, "the repeating timer is still valid after invalidating itself")

if failures > 0 { print("foundation_providers_test FAILED (\(failures))"); exit(1) }
print("foundation_providers_test: OK")
