import AppKit

private final class ResultTable: NSTableView {
    var onReturn: (() -> Void)?, onMenu: ((Int) -> NSMenu?)?
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 36 || e.keyCode == 76 { onReturn?() } else { super.keyDown(with: e) }
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func menu(for e: NSEvent) -> NSMenu? { onMenu?(row(at: convert(e.locationInWindow, from: nil))) }
}
/// Orange, not the Mac's own highlight colour.
private final class OrangeRow: NSTableRowView {
    override func drawSelection(in r: NSRect) {
        orange.withAlphaComponent(0.28).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 1), xRadius: 7, yRadius: 7).fill()
    }
    override var isEmphasized: Bool { get { false } set {} }
}
final class Pick: NSMenuItem {
    private var run: () -> Void = {}
    convenience init(_ t: String, _ sym: String? = nil, _ f: @escaping () -> Void) {
        self.init(title: t, action: #selector(go), keyEquivalent: "")
        run = f; target = self
        if let s = sym { image = NSImage(systemSymbolName: s, accessibilityDescription: nil) }
    }
    @objc private func go() { run() }
}

/// The box with search, the queue and playlists. In search, songs show up while you type:
/// click one, or press Return to pick and Return again to play.
final class SearchPanel: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    enum Mode: Equatable { case search, queue, lists, list(UUID) }
    private enum Naming { case new(Found?), rename(UUID) }
    private enum Line { case song(Found, at: Int), list(Playlist) }

    let panel: NSPanel
    let field = NSSearchField()
    let status = NSTextField(labelWithString: "")
    let lists: Playlists
    private let table = ResultTable(), tabs = NSStackView(), extras = NSStackView()
    private let size = NSSize(width: 460, height: 520)
    private(set) var results: [Found] = []
    private(set) var mode = Mode.search
    private var naming = Naming.new(nil)
    private var lines: [Line] = []
    private var asked = 0
    private var shownFor = ""                // the words the shown songs are for
    private var ideas: [Found] = []
    private var typing: DispatchWorkItem?
    private var shownQueue = ""
    var onSearch: ((String, @escaping ([Found]?) -> Void) -> Void)?
    var onPlay: ((Song) -> Void)?
    var onNext: ((Song) -> Void)?            // play next
    var onQueue: ((Song) -> Void)?           // add to queue
    var onJump: ((Int) -> Void)?             // play this place in the queue
    var onDrop: ((Song) -> Void)?            // take out of the queue
    var onPlayAll: (([Song]) -> Void)?
    var queue: () -> (songs: [Song], index: Int) = { ([], 0) }
    var onClose: (() -> Void)?
    var onSay: ((String) -> Void)?           // what was done, when this box isn't open to show it
    let voice = Voice()
    private let away = Away()
    var onListen: ((Bool) -> Void)?          // the microphone opens or closes
    var hints: () -> [String] = { [] }
    private var mic: Tap!

    init(lists: Playlists = Playlists()) {
        self.lists = lists
        let p = KeyPanel(size)
        panel = p
        super.init()
        p.onEscape = { [weak self] in self?.cancel() }
        let bg = p.contentView!

        field.controlSize = .large
        field.font = .systemFont(ofSize: 14)
        field.focusRingType = .none
        field.sendsWholeSearchString = true
        field.target = self
        field.action = #selector(search)
        field.delegate = self
        let x = Tap("xmark.circle.fill", "Close", size: 17, color: steel) { [weak self] in self?.cancel() }
        mic = Tap("mic.fill", "Search with your voice", size: 15) { [weak self] in self?.speak() }
        voice.changed = { [weak self] on in self?.onListen?(on) }
        status.font = .systemFont(ofSize: 12)
        status.textColor = steel
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tabs.spacing = 18
        extras.spacing = 14

        table.addTableColumn(NSTableColumn(identifier: .init("song")))
        table.headerView = nil
        table.rowHeight = 46
        table.backgroundColor = .clear
        table.style = .fullWidth
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.registerForDraggedTypes([.string])
        table.onReturn = { [weak self] in self?.play(self?.table.selectedRow ?? -1) }
        table.onMenu = { [weak self] in self?.menu(for: $0) }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true

        for v in [tabs, x, field, mic!, status, extras, scroll] { v.translatesAutoresizingMaskIntoConstraints = false; bg.addSubview(v) }
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 18),
            tabs.topAnchor.constraint(equalTo: bg.topAnchor, constant: 14),
            x.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -12),
            x.centerYAnchor.constraint(equalTo: tabs.centerYAnchor),
            field.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 16),
            field.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: mic.leadingAnchor, constant: -6),
            mic.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -12),
            mic.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            status.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 18),
            status.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 10),
            extras.leadingAnchor.constraint(greaterThanOrEqualTo: status.trailingAnchor, constant: 10),
            extras.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -18),
            extras.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -10),
        ])
        lists.onChange = { [weak self] in self?.reload() }
        go(.search)
    }

    // MARK: Opening and closing

    /// Shows `ideas` until something is typed.
    func show(_ ideas: [Found] = [], _ m: Mode = .search) {
        self.ideas = ideas
        if m == .search, results.isEmpty || shownFor.isEmpty { field.stringValue = ""; shownFor = ""; results = ideas }
        go(m)
        if let f = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: f.maxX - size.width - 14, y: f.maxY - size.height - 14))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        if m == .search { field.selectText(nil) }
        watch()
    }
    /// Moving on to something else closes the box, but answering "allow the microphone?" doesn't.
    private func watch() { away.watch { [weak self] in if let self, !self.voice.asking { self.cancel() } } }
    func close() { away.stop(); hush(); asked += 1; typing?.cancel(); panel.orderOut(nil) }
    @objc func cancel() { close(); onClose?() }

    /// Changes what the box shows.
    func go(_ m: Mode) {
        hush()
        let from = mode
        mode = m
        typing?.cancel()
        asked += 1
        naming = .new(nil)
        for v in tabs.arrangedSubviews { v.removeFromSuperview() }
        for (t, to, on) in [("SEARCH", Mode.search, m == .search), ("QUEUE", .queue, m == .queue), ("PLAYLISTS", .lists, m != .search && m != .queue)] {
            tabs.addArrangedSubview(Tap(text: t, font: .systemFont(ofSize: 19, weight: .black, width: .condensed), color: on ? orange : NSColor(white: 0.55, alpha: 1)) { [weak self] in
                self?.go(to)
                self?.panel.makeFirstResponder(self?.field)
            })
        }
        if m != .search { field.stringValue = "" } else if from != .search { field.stringValue = shownFor }
        field.placeholderString = m == .lists ? "New playlist name, then press Return" : "Search for any song"
        (field.cell as? NSSearchFieldCell)?.searchButtonCell?.image = NSImage(systemSymbolName: m == .lists ? "plus" : "magnifyingglass", accessibilityDescription: nil)
        reload()
        say()
    }
    /// The line above the songs.
    private func say(_ s: String? = nil) {
        if let s = s { status.stringValue = s; if !panel.isVisible { onSay?(s) }; return }
        switch mode {
        case .search: status.stringValue = !shownFor.isEmpty ? "Click a song to play it" : ideas.isEmpty ? "Type a song name" : "Songs for you, or type a song name"
        case .queue: status.stringValue = lines.isEmpty ? "Nothing in the queue. Play a song first." : "Playing now and up next"
        case .lists: status.stringValue = lines.isEmpty ? "No playlists yet. Type a name above." : "Click a playlist to open it"
        case .list(let id): status.stringValue = lists[id].map { $0.items.isEmpty ? "\($0.name): empty. Add songs from Search." : "\($0.name), \($0.count)" } ?? ""
        }
    }
    /// The queue moved on by itself.
    func queueChanged() {
        guard mode == .queue, panel.isVisible else { return }
        let q = queue(), now = "\(q.index) " + q.songs.map(\.id).joined(separator: ",")
        if now != shownQueue { reload(); say() }
    }
    private func reload() {
        for v in extras.arrangedSubviews { v.removeFromSuperview() }
        func extra(_ t: String, _ f: @escaping () -> Void) { extras.addArrangedSubview(Tap(text: t, font: .systemFont(ofSize: 12, weight: .bold), color: orange, f)) }
        switch mode {
        case .search: lines = results.enumerated().map { .song($1, at: $0) }
        case .queue:
            let q = queue()
            shownQueue = "\(q.index) " + q.songs.map(\.id).joined(separator: ",")
            lines = q.songs.enumerated().dropFirst(max(0, q.index)).map { .song(Found(song: $1, detail: $0 == q.index ? "Playing now" : ""), at: $0) }
        case .lists: lines = lists.all.map { .list($0) }
        case .list(let id):
            guard let l = lists[id] else { go(.lists); return }
            lines = l.songs.enumerated().map { .song($1, at: $0) }
            if !l.items.isEmpty {
                extra("Play all") { [weak self] in self?.playAll(l.songs) }
                extra("Mix") { [weak self] in self?.playAll(l.songs.shuffled()) }
            }
            extra("Back") { [weak self] in self?.go(.lists) }
        }
        table.reloadData()
    }

    // MARK: Search

    private var typed: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Listens, shows the words while you speak, then searches. Pressing it again stops listening.
    func speak(_ recording: URL? = nil) {
        if voice.on { voice.stop(); return }
        go(.search)
        field.stringValue = ""
        field.placeholderString = "Listening…"
        mic.contentTintColor = orange
        say("Say a song, movie or singer")
        voice.listen(hints: hints(), file: recording, heard: { [weak self] in self?.field.stringValue = $0 }) { [weak self] words, problem in
            guard let self else { return }
            self.quiet()
            guard let w = words else { self.say(problem); return }
            log("voice search: \(w)")
            self.field.stringValue = w
            self.run(w, live: true)
        }
    }
    private func quiet() { mic.contentTintColor = NSColor(white: 0.85, alpha: 1); field.placeholderString = "Search for any song" }
    private func hush() { if voice.on { voice.cancel(); quiet() } }

    /// Return in the field.
    @objc func search() {
        if voice.on { voice.stop(); return }
        typing?.cancel()
        let q = typed
        if mode == .lists {
            guard !q.isEmpty else { return }
            field.stringValue = ""
            switch naming {
            case .rename(let id): lists.rename(id, q); go(.lists); say("Renamed to \(q)")
            case .new(let s): let id = lists.make(q, with: s); if s == nil { go(.list(id)) } else { go(.lists) }; say(s.map { "Added \($0.song.name) to \(q)" } ?? "\(q) is ready. Add songs from Search.")
            }
            return
        }
        if mode != .search { if q.isEmpty { return }; toSearch() }
        if !q.isEmpty, q == shownFor, !results.isEmpty { pickFirst(); return }
        run(q, live: false)
    }
    /// Typing while the queue or a playlist is open starts a search.
    private func toSearch() { let t = field.stringValue; shownFor = ""; go(.search); field.stringValue = t; field.currentEditor()?.selectedRange = NSRange(location: (t as NSString).length, length: 0) }
    /// Searches a moment after typing stops.
    func controlTextDidChange(_ n: Notification) {
        hush()
        typing?.cancel()
        let q = typed
        if mode == .lists { return }
        if mode != .search { if q.isEmpty { return }; toSearch() }
        if q.isEmpty {
            asked += 1
            shownFor = ""
            set(ideas)
            say()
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
    func set(_ r: [Found]) { results = r; if mode == .search { reload() } }

    // MARK: What a row can do

    @objc private func clicked() { play(table.clickedRow) }
    func play(_ i: Int) {
        guard lines.indices.contains(i) else { return }
        switch lines[i] {
        case .list(let l): go(.list(l.id))
        case .song(let s, let at):
            switch mode {
            case .queue: if at != queue().index { onJump?(at); say("Playing \(s.song.name)") }
            case .list(let id): playAll(Array((lists[id]?.songs ?? []).dropFirst(at)))
            default: close(); onPlay?(s.song)
            }
        }
    }
    private func playAll(_ l: [Found]) { guard !l.isEmpty else { return }; close(); onPlayAll?(l.map(\.song)) }
    func playNext(_ s: Found) { onNext?(s.song); say("\(s.song.name) plays next") }
    func addToQueue(_ s: Found) { onQueue?(s.song); say("Added \(s.song.name) to the queue") }
    private func ask(_ n: Naming, _ line: String, _ text: String = "") {
        go(.lists)
        naming = n
        field.stringValue = text
        say(line)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        field.selectText(nil)
        watch()
    }
    func nameNew(for s: Found?) { ask(.new(s), s.map { "Name the new playlist for \($0.song.name)" } ?? "Name the new playlist") }
    /// The playlists a song can go in. A tick means it is in there: choosing that takes it out.
    func listMenu(for s: Found) -> NSMenu {
        let m = NSMenu()
        m.addItem(Pick("New playlist…", "plus") { [weak self] in self?.nameNew(for: s) })
        if !lists.all.isEmpty { m.addItem(.separator()) }
        for l in lists.all {
            let there = lists.has(s.song, in: l.id)
            let i = Pick(l.name) { [weak self] in
                guard let self = self else { return }
                if there { self.lists.remove(s.song, from: l.id) } else { self.lists.add(s, to: l.id) }
                self.say(there ? "Took \(s.song.name) out of \(l.name)" : "Added \(s.song.name) to \(l.name)")
            }
            i.state = there ? .on : .off
            m.addItem(i)
        }
        return m
    }
    func menu(for row: Int) -> NSMenu? {
        guard lines.indices.contains(row) else { return nil }
        let m = NSMenu()
        switch lines[row] {
        case .list(let l):
            m.addItem(Pick("Play all", "play.fill") { [weak self] in self?.playAll(l.songs) })
            m.addItem(Pick("Mix", "shuffle") { [weak self] in self?.playAll(l.songs.shuffled()) })
            m.addItem(.separator())
            m.addItem(Pick("Rename…", "pencil") { [weak self] in self?.ask(.rename(l.id), "New name for \(l.name)", l.name) })
            let d = NSMenuItem(title: "Delete playlist", action: nil, keyEquivalent: ""), sure = NSMenu()
            d.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
            sure.addItem(Pick("Yes, delete \(l.name)") { [weak self] in self?.lists.delete(l.id); self?.say("Deleted \(l.name)") })
            d.submenu = sure
            m.addItem(d)
        case .song(let s, let at):
            let now = mode == .queue && at == queue().index
            if !now {
                m.addItem(Pick("Play now", "play.fill") { [weak self] in self?.play(row) })
                m.addItem(Pick("Play next", "text.insert") { [weak self] in self?.playNext(s) })
                if mode != .queue { m.addItem(Pick("Add to queue", "text.append") { [weak self] in self?.addToQueue(s) }) }
            }
            let p = NSMenuItem(title: "Add to playlist", action: nil, keyEquivalent: "")
            p.image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: nil)
            p.submenu = listMenu(for: s)
            m.addItem(p)
            if mode == .queue, !now { m.addItem(Pick("Remove from queue", "minus.circle") { [weak self] in self?.onDrop?(s.song); self?.say("Took \(s.song.name) out of the queue") }) }
            if case .list(let id) = mode { m.addItem(Pick("Remove from playlist", "minus.circle") { [weak self] in self?.lists.remove(s.song, from: id); self?.say() }) }
        }
        return m
    }

    // MARK: Table

    func numberOfRows(in t: NSTableView) -> Int { lines.count }
    func tableView(_ t: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { OrangeRow() }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        var name = "", detail = "", buttons: [NSView] = [], lit = false
        func pop(_ sym: String, _ tip: String, _ m: @escaping () -> NSMenu?) -> Tap {
            var b: Tap!
            b = Tap(sym, tip) { [weak self] in
                guard self != nil, let m = m() else { return }
                m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 4), in: b)
            }
            return b
        }
        switch lines[row] {
        case .list(let l):
            name = l.name; detail = l.count
            if !l.items.isEmpty { buttons.append(Tap("play.fill", "Play all", color: orange) { [weak self] in self?.playAll(l.songs) }) }
            buttons.append(pop("ellipsis", "More") { [weak self] in self?.menu(for: row) })
        case .song(let s, let at):
            name = s.song.name; detail = s.detail
            lit = mode == .queue && at == queue().index
            if !lit { buttons.append(Tap("text.insert", "Play next") { [weak self] in self?.playNext(s) }) }
            if mode == .queue { if !lit { buttons.append(Tap("minus.circle", "Remove from queue") { [weak self] in self?.onDrop?(s.song); self?.say("Took \(s.song.name) out of the queue") }) } }
            else { buttons.append(Tap("text.append", "Add to queue") { [weak self] in self?.addToQueue(s) }) }
            buttons.append(pop("plus.circle", "Add to playlist") { [weak self] in self?.listMenu(for: s) })
        }
        let a = NSTextField(labelWithString: name), b = NSTextField(labelWithString: detail)
        a.font = .systemFont(ofSize: 13, weight: .semibold)
        a.textColor = lit ? orange : .white
        b.font = .systemFont(ofSize: 11)
        b.textColor = steel
        for l in [a, b] { l.lineBreakMode = .byTruncatingTail; l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let words = NSStackView(views: detail.isEmpty ? [a] : [a, b])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 1
        words.setHuggingPriority(.defaultLow, for: .horizontal)
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let s = NSStackView(views: [words, gap] + buttons)
        s.spacing = 4
        s.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 12)
        return s
    }
    // Drag songs up and down in a playlist.
    func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        if case .list = mode { return "\(row)" as NSString }
        return nil
    }
    func tableView(_ t: NSTableView, validateDrop i: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        if case .list = mode, op == .above, i.draggingSource as? NSTableView === t { return .move }
        return []
    }
    func tableView(_ t: NSTableView, acceptDrop i: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard case .list(let id) = mode, let s = i.draggingPasteboard.string(forType: .string), let from = Int(s) else { return false }
        lists.move(id, from, row)
        return true
    }
}
