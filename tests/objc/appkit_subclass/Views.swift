// Views.swift — the Swift side of tests/objc/appkit_subclass: AppKit subclasses an Objective-C program makes and
// calls through the generated header, and subclasses at run time. ASView overrides NSView's two initializers and nothing else,
// as a view a nib or a frame makes does; ASController's -loadView makes an ASView, 10 wide, as one made with no nib
// must.
// selftest: needs the SDK view

import AppKit

@objc(ASView) public class V: NSView {
    public override init(frame: NSRect) { super.init(frame: frame) }
    public required init?(coder: NSCoder) { super.init(coder: coder) }
}

@objc(ASController) public class C: NSViewController {
    public override func loadView() { view = V(frame: NSRect(x: 0, y: 0, width: 10, height: 10)) }
}
