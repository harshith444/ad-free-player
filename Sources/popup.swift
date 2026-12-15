import AppKit

final class Popup: NSObject {
    let panel: NSPanel
    let title = NSTextField(labelWithString: "")
    let next = NSTextField(labelWithString: "")
    let xmark = NSButton()
    var hide: Timer?

    init(target: AnyObject, skip: Selector, pause: Selector, stop: Selector, search: Selector) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 116),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false

        let bg = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 340, height: 116))
        bg.material = .popover
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 16
        bg.layer?.masksToBounds = true
        panel.contentView = bg

        let icon = NSImageView(image: NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)!)
        icon.symbolConfiguration = .init(pointSize: 24, weight: .semibold)
        icon.contentTintColor = .controlAccentColor
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        next.font = .systemFont(ofSize: 12)
        next.textColor = .secondaryLabelColor
        let text = NSStackView(views: [title, next])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        for l in [title, next] { l.lineBreakMode = .byTruncatingTail; l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let top = NSStackView(views: [icon, text])
        top.spacing = 12

        let s = NSButton(title: "Next song", target: target, action: skip)
        s.bezelColor = .controlAccentColor
        let x = NSButton(title: "Stop", target: target, action: stop)
        let k = NSButton(title: "Pause", target: target, action: pause)
        for b in [s, x, k] { b.bezelStyle = .rounded; b.controlSize = .large }
        let row = NSStackView(views: [x, k, s])
        // The X only hides the popup. The music carries on.
        xmark.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")
        xmark.symbolConfiguration = .init(pointSize: 17, weight: .medium)
        xmark.contentTintColor = .secondaryLabelColor
        xmark.isBordered = false
        xmark.imagePosition = .imageOnly
        xmark.toolTip = "Close"
        xmark.target = self
        xmark.action = #selector(close)
        row.distribution = .fillProportionally
        row.spacing = 8

        let find = NSButton(image: NSImage(systemSymbolName: "magnifyingglass.circle.fill", accessibilityDescription: "Search for a song")!, target: target, action: search)
        find.symbolConfiguration = .init(pointSize: 17, weight: .medium)
        find.contentTintColor = .secondaryLabelColor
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
        hide?.invalidate()
        hide = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in self?.close() }
    }
    @objc func close() { hide?.invalidate(); panel.orderOut(nil) }
}
