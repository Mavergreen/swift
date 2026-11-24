import Foundation

@objc(GRGreeter) public class Greeter: NSObject {
  @objc public func greeting() -> String { "Hello, 10.9" }
  // A Foundation generic: the generated header says NSArray<NSString *>, which only the SDK view's NSArray takes.
  @objc public func names() -> [String] { ["10.9"] }
  // BRIDGE_VALUE comes from the bridging header alone.
  @objc public var bridgeValue: Int { Int(BRIDGE_VALUE) }
}

// Its raw value reaches Objective-C only through the generated header.
@objc(GRMood) public enum Mood: Int { case calm = 1 }
