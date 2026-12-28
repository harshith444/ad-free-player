import AppKit
import Carbon.HIToolbox

/// Listens for Esc in any app, but only while it is on. Needs no permission. The app in front doesn't get that Esc.
final class EscKey {
    private var key: EventHotKeyRef?, handler: EventHandlerRef?
    var pressed: (() -> Void)?
    var on: Bool { key != nil }
    init() {
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, me in
            Unmanaged<EscKey>.fromOpaque(me!).takeUnretainedValue().pressed?()
            return noErr
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    deinit { stop(); if let h = handler { RemoveEventHandler(h) } }
    func start() {
        guard key == nil else { return }
        let e = RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: 0x41444650, id: 1), GetApplicationEventTarget(), 0, &key)
        if e != noErr { key = nil; log("Esc can't be used: \(e)") }
    }
    func stop() { if let k = key { UnregisterEventHotKey(k) }; key = nil }
}

final class Popup: NSObject {
    let panel: NSPanel
    let title = NSTextField(labelWithString: "")
    let next = NSTextField(labelWithString: "")
    let xmark = NSButton()
    var hide: Timer?
    let esc = EscKey()
    private let away = Away()

    init(target: AnyObject, skip: Selector, pause: Selector, stop: Selector, search: Selector) {
        panel = DarkPanel(NSSize(width: 340, height: 116))
        super.init()
        esc.pressed = { [weak self] in self?.close() }
        let bg = panel.contentView!

        let icon = NSImageView(image: NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)!)
        icon.symbolConfiguration = .init(pointSize: 24, weight: .semibold)
        icon.contentTintColor = orange
        title.font = .systemFont(ofSize: 16, weight: .bold)
        title.textColor = .white
        next.font = .systemFont(ofSize: 12)
        next.textColor = steel
        let text = NSStackView(views: [title, next])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        for l in [title, next] { l.lineBreakMode = .byTruncatingTail; l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let top = NSStackView(views: [icon, text])
        top.spacing = 12

        let dim = NSColor(white: 1, alpha: 0.12)
        let s = Pill("Next song", fill: orange, ink: graphite, target: target, action: skip)
        let x = Pill("Stop", fill: dim, ink: .white, target: target, action: stop)
        let k = Pill("Pause", fill: dim, ink: .white, target: target, action: pause)
        let row = NSStackView(views: [x, k, s])
        // The X only hides the popup. The music carries on.
        xmark.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")
        xmark.symbolConfiguration = .init(pointSize: 17, weight: .medium)
        xmark.contentTintColor = steel
        xmark.isBordered = false
        xmark.imagePosition = .imageOnly
        xmark.toolTip = "Close"
        xmark.target = self
        xmark.action = #selector(close)
        row.distribution = .fillEqually
        row.spacing = 8

        let find = NSButton(image: NSImage(systemSymbolName: "magnifyingglass.circle.fill", accessibilityDescription: "Search for a song")!, target: target, action: search)
        find.symbolConfiguration = .init(pointSize: 17, weight: .medium)
        find.contentTintColor = steel
        find.isBordered = false
        find.toolTip = "Search for a song"
        for v in [top, row, xmark, find] { v.translatesAutoresizingMaskIntoConstraints = false; bg.addSubview(v) }
        NSLayoutConstraint.activate([
            top.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 16),
            top.trailingAnchor.constraint(lessThanOrEqualTo: find.leadingAnchor, constant: -8),
            find.trailingAnchor.constraint(equalTo: xmark.leadingAnchor),
            find.centerYAnchor.constraint(equalTo: xmark.centerYAnchor),
            find.widthAnchor.constraint(equalToConstant: 26),
            xmark.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -8),
            xmark.topAnchor.constraint(equalTo: bg.topAnchor, constant: 8),
            xmark.widthAnchor.constraint(equalToConstant: 26),
            xmark.heightAnchor.constraint(equalToConstant: 26),
            top.topAnchor.constraint(equalTo: bg.topAnchor, constant: 14),
            row.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -14),
            row.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -14),
        ])
    }
    func show(_ song: String, detail: String) {
        title.stringValue = song
        next.stringValue = detail
        if let f = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: f.maxX - 354, y: f.maxY - 130))
        }
        panel.orderFrontRegardless()
        esc.start()
        away.watch { [weak self] in self?.close() }
        hide?.invalidate()
        hide = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in self?.close() }
    }
    @objc func close() { hide?.invalidate(); esc.stop(); away.stop(); panel.orderOut(nil) }
}
