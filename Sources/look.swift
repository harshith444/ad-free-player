import AppKit

// The look shared by the menu, the popup and the search box: graphite with orange.

let graphite = NSColor(red: 0.105, green: 0.108, blue: 0.115, alpha: 1)
let orange = NSColor(red: 1, green: 0.44, blue: 0.1, alpha: 1)
let steel = NSColor(white: 0.62, alpha: 1)

func heading(_ s: String, _ size: CGFloat = 15, _ c: NSColor = orange) -> NSTextField { words(s, .systemFont(ofSize: size, weight: .black, width: .condensed), c) }
func words(_ s: String, _ f: NSFont, _ c: NSColor) -> NSTextField {
    let l = NSTextField(labelWithString: s)
    l.font = f; l.textColor = c
    l.lineBreakMode = .byTruncatingTail
    l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return l
}
/// The dark box with round corners.
func box(_ size: NSSize) -> NSView {
    let bg = NSView(frame: NSRect(origin: .zero, size: size))
    bg.wantsLayer = true
    bg.layer?.backgroundColor = graphite.cgColor
    bg.layer?.cornerRadius = 18
    bg.layer?.borderWidth = 1
    bg.layer?.borderColor = NSColor(white: 1, alpha: 0.12).cgColor
    bg.layer?.masksToBounds = true
    return bg
}
/// Floats above everything without making this the front app.
class DarkPanel: NSPanel {
    convenience init(_ size: NSSize) {
        self.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        appearance = NSAppearance(named: .darkAqua)
        contentView = box(size)
    }
}
/// Takes typing without making this the front app.
final class KeyPanel: DarkPanel {
    override var canBecomeKey: Bool { true }
    var onEscape: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    override func cancelOperation(_ s: Any?) { onEscape?() }
    /// Caught here, because a text field keeps Esc for itself. While a word is being composed, Esc belongs to the typing.
    override func sendEvent(_ e: NSEvent) {
        if e.type == .keyDown, e.keyCode == 53, (firstResponder as? NSTextView)?.hasMarkedText() != true { onEscape?(); return }
        if e.type == .keyDown, onKey?(e) == true { return }
        super.sendEvent(e)
    }
}
/// A small button without a frame: a symbol or a word.
final class Tap: NSButton {
    private var run: () -> Void = {}
    convenience init(_ sym: String, _ tip: String, size: CGFloat = 14, color: NSColor = NSColor(white: 0.85, alpha: 1), _ f: @escaping () -> Void) {
        self.init(image: NSImage(systemSymbolName: sym, accessibilityDescription: tip) ?? NSImage(), target: nil, action: nil)
        symbolConfiguration = .init(pointSize: size, weight: .semibold)
        contentTintColor = color
        ready(tip, f)
        let side = max(28, size + 12)
        widthAnchor.constraint(equalToConstant: side).isActive = true
        heightAnchor.constraint(equalToConstant: side).isActive = true
    }
    convenience init(text: String, font: NSFont, color: NSColor, _ f: @escaping () -> Void) {
        self.init(title: text, target: nil, action: nil)
        attributedTitle = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        ready(text, f)
    }
    private func ready(_ tip: String, _ f: @escaping () -> Void) { run = f; isBordered = false; target = self; action = #selector(go); toolTip = tip; setAccessibilityLabel(tip) }
    @objc private func go() { run() }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
}
/// A filled button with round ends.
final class Pill: NSButton {
    convenience init(_ t: String, fill: NSColor, ink: NSColor, target: AnyObject, action: Selector) {
        self.init(title: t, target: target, action: action)
        attributedTitle = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold), .foregroundColor: ink])
        isBordered = false
        wantsLayer = true
        layer?.backgroundColor = fill.cgColor
        layer?.cornerRadius = 15
        heightAnchor.constraint(equalToConstant: 30).isActive = true
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
}
/// Tells when you move on: a click outside this app, another app in front, or another desktop.
final class Away {
    private var clicks: Any?, seen: [NSObjectProtocol] = []
    func watch(_ left: @escaping () -> Void) {
        stop()
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { _ in left() }
        let c = NSWorkspace.shared.notificationCenter
        seen = [
            c.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
                let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                // Pear starting in the background isn't you moving on.
                if a?.bundleIdentifier != "com.github.th-ch.youtube-music", a?.processIdentifier != getpid() { left() }
            },
            c.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in left() },
        ]
    }
    func stop() {
        if let m = clicks { NSEvent.removeMonitor(m) }
        clicks = nil
        seen.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        seen = []
    }
    deinit { stop() }
}
