// timer_block_test.swift — Timer's block-based initializers on 10.9, from the runtime alone.
//
// Timer.scheduledTimer(withTimeInterval:repeats:block:) and Timer(timeInterval:repeats:block:) are NSTimer's
// +scheduledTimerWithTimeInterval:repeats:block: and +timerWithTimeInterval:repeats:block:, macOS 10.12 methods
// the SDK view declares over 10.9's NSTimer. On 10.9 their bodies are Recaulk's, which libswiftFoundation carries
// and adds to NSTimer when it loads. This program links none of Recaulk's Objective-C providers itself (the
// toolchains' link line names librecaulk.a, never librecaulk-objc.a), so without the overlay's each call died
// with "unrecognized selector". Below macOS 10.12 each method's implementation must come from
// libswiftFoundation (above it, the OS's own); a one-shot scheduled timer must fire once on the current run loop,
// and a repeating one added to it must fire until it invalidates itself, each block handed its own timer.
// The 10.9 headers carry no nullability, so the timers and each block's argument import as implicitly unwrapped,
// and are written as a 10.9 client writes them. Exits non-zero on any failure, after at most 10 s of run loop.

import Foundation

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL: \(what)"); failures += 1 } }

// --- where each class method's implementation lives
for name in ["scheduledTimerWithTimeInterval:repeats:block:", "timerWithTimeInterval:repeats:block:"] {
  guard let m = class_getClassMethod(Timer.self, NSSelectorFromString(name)) else {
    check(false, "NSTimer has no +\(name)"); continue
  }
  var info = Dl_info()
  guard dladdr(unsafeBitCast(method_getImplementation(m), to: UnsafeRawPointer.self), &info) != 0,
        let file = info.dli_fname else { check(false, "dladdr knows no image for +\(name)"); continue }
  let image = String(cString: file)
  if #available(macOS 10.12, *) {
    check(!image.hasSuffix("/libswiftFoundation.dylib"), "+\(name) is the overlay's (\(image)), where the OS has its own")
  } else {
    check(image.hasSuffix("/libswiftFoundation.dylib"), "+\(name) is \(image)'s, not libswiftFoundation's")
  }
}

// --- both initializers, fired on the current run loop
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

if failures > 0 { print("timer_block_test FAILED (\(failures))"); exit(1) }
print("timer_block_test: OK")
