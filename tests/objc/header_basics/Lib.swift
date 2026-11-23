// Lib.swift — a Swift library an Objective-C program calls through the header swiftc generates for it
// (-emit-objc-header-path): a class with a bridged String property, a method returning a bridged array, one
// returning nil, a throwing method (an NSError ** parameter in ObjC), one taking a block, a class property
// (one instance), and an enum. main.m, compiled as MRC, ARC and ObjC++, with and without modules, checks each
// from ObjC. The thrown E reaches ObjC as an NSError whose domain is its qualified name, header_basics.E, and
// whose code is the one the caller passed.

import Foundation

enum E: CustomNSError {
  case bad(Int)
  var errorCode: Int { switch self { case .bad(let code): return code } }
}

@objc(HBKind) public enum Kind: Int { case a, b }

@objc(HBThing) public class Thing: NSObject {
  @objc public var name: String = ""
  private static let one = Thing()

  @objc public override init() { super.init() }
  @objc public static var shared: Thing { return one }
  @objc public func items() -> [String] { return ["a", "b"] }
  @objc public func lookup(_ k: String) -> NSNumber? { return k == "one" ? NSNumber(value: 1) : nil }
  @objc public func fail(_ code: Int) throws -> Thing { throw E.bad(code) }
  @objc public func run(_ block: @escaping (Int) -> Void) { block(42) }
}
