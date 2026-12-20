import AppKit

struct Found { let song: Song; let detail: String }

/// Takes typing without making this the front app.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var onEscape: (() -> Void)?
    override func cancelOperation(_ s: Any?) { onEscape?() }
}
private final class ResultTable: NSTableView {
    var onReturn: (() -> Void)?
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 36 || e.keyCode == 76 { onReturn?() } else { super.keyDown(with: e) }
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
}

/// A small search box: songs show up while you type. Click one, or press Return to pick and Return again to play.
final class SearchPanel: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let panel: NSPanel
    let field = NSSearchField()
    let status = NSTextField(labelWithString: "")
    private let table = ResultTable()
    private let size = NSSize(width: 380, height: 420)
    private(set) var results: [Found] = []
    private var asked = 0
    private var shownFor = ""                // the words the shown songs are for
    private var ideas: [Found] = []
    private var typing: DispatchWorkItem?
    var onSearch: ((String, @escaping ([Found]?) -> Void) -> Void)?
    var onPlay: ((Song) -> Void)?
    var onClose: (() -> Void)?

    override init() {
        let p = KeyPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel = p
        super.init()
        p.onEscape = { [weak self] in self?.cancel() }
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hidesOnDeactivate = false

        let bg = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        bg.material = .popover
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 16
        bg.layer?.masksToBounds = true
        p.contentView = bg

        field.placeholderString = "Search for any song"
        field.controlSize = .large
        field.font = .systemFont(ofSize: 14)
        field.sendsWholeSearchString = true
        field.target = self
        field.action = #selector(search)
        field.delegate = self
        let x = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")!, target: self, action: #selector(cancel))
        x.isBordered = false
        x.symbolConfiguration = .init(pointSize: 17, weight: .medium)
        x.contentTintColor = .secondaryLabelColor
        x.toolTip = "Close"
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor

        table.addTableColumn(NSTableColumn(identifier: .init("song")))
        table.headerView = nil
        table.rowHeight = 44
        table.backgroundColor = .clear
        table.style = .inset
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(playClicked)
        table.onReturn = { [weak self] in self?.play(self?.table.selectedRow ?? -1) }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true

        for v in [field, x, status, scroll] { v.translatesAutoresizingMaskIntoConstraints = false; bg.addSubview(v) }
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 14),
            field.topAnchor.constraint(equalTo: bg.topAnchor, constant: 14),
            field.trailingAnchor.constraint(equalTo: x.leadingAnchor, constant: -8),
            x.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -10),
            x.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            x.widthAnchor.constraint(equalToConstant: 26),
            status.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 18),
            status.trailingAnchor.constraint(lessThanOrEqualTo: bg.trailingAnchor, constant: -18),
            status.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 8),
            scroll.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -8),
        ])
    }

    /// Shows `ideas` until something is typed.
    func show(_ ideas: [Found] = []) {
        if field.stringValue.isEmpty || results.isEmpty {
            field.stringValue = ""
            self.ideas = ideas
            shownFor = ""
            set(ideas)
            status.stringValue = ideas.isEmpty ? "Type a song name and press Return" : "Songs for you, or type a song name and press Return"
        }
        if let f = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: f.maxX - size.width - 14, y: f.maxY - size.height - 14))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        field.selectText(nil)
    }
    func close() { asked += 1; typing?.cancel(); panel.orderOut(nil) }
    @objc func cancel() { close(); onClose?() }

    private var typed: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Return in the search field.
    @objc func search() {
        typing?.cancel()
        let q = typed
        if !q.isEmpty, q == shownFor, !results.isEmpty { pickFirst(); return }
        run(q, live: false)
    }
    /// Searches a moment after typing stops.
    func controlTextDidChange(_ n: Notification) {
        typing?.cancel()
        let q = typed
        if q.isEmpty {
            asked += 1
            shownFor = ""
            set(ideas)
            status.stringValue = ideas.isEmpty ? "Type a song name" : "Songs for you, or type a song name"
            return
        }
        guard q.count >= 2 else { return }
        let w = DispatchWorkItem { [weak self] in self?.run(q, live: true) }
        typing = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }
    private func run(_ q: String, live: Bool) {
        asked += 1
        let n = asked
        guard !q.isEmpty else { set([]); status.stringValue = "Type a song name and press Return"; return }
        if !live { set([]) }
        status.stringValue = "Searching…"
        onSearch?(q) { [weak self] found in
            guard let self = self, self.asked == n else { return }
            self.shownFor = q
            self.set(found ?? [])
            if found == nil { self.status.stringValue = "Search didn't work. Check your internet connection." }
            else if self.results.isEmpty { self.status.stringValue = "No songs found" }
            else if live { self.status.stringValue = "Click a song to play it, or press Return" }
            else { self.pickFirst() }
        }
    }
    private func pickFirst() {
        status.stringValue = "Click a song to play it"
        table.selectRowIndexes([0], byExtendingSelection: false)
        panel.makeFirstResponder(table)
    }
    func set(_ r: [Found]) { results = r; table.reloadData() }
    @objc private func playClicked() { play(table.clickedRow) }
    func play(_ i: Int) {
        guard results.indices.contains(i) else { return }
        close()
        onPlay?(results[i].song)
    }

    func numberOfRows(in t: NSTableView) -> Int { results.count }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        let a = NSTextField(labelWithString: results[row].song.name), b = NSTextField(labelWithString: results[row].detail)
        a.font = .systemFont(ofSize: 13, weight: .semibold)
        b.font = .systemFont(ofSize: 11)
        b.textColor = .secondaryLabelColor
        for l in [a, b] { l.lineBreakMode = .byTruncatingTail; l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let s = NSStackView(views: [a, b])
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = 1
        s.edgeInsets = NSEdgeInsets(top: 5, left: 4, bottom: 5, right: 4)
        return s
    }
}
