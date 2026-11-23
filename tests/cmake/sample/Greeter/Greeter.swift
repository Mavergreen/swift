import Foundation

@objc(GRGreeter) public class Greeter: NSObject {
  @objc public func greeting() -> String { "Hello, 10.9" }
  // BRIDGE_VALUE comes from the bridging header alone.
  @objc public var bridgeValue: Int { Int(BRIDGE_VALUE) }
}
