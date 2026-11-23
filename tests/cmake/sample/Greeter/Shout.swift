import Foundation

extension Greeter {
  // GRShoutLevel is declared only in Greeter.h, the underlying module's umbrella header.
  @objc public func shout() -> String { greeting().uppercased() + String(repeating: "!", count: Int(GRShoutLevel())) }
}
