import AppKit

/// What opens when the music note in the menu bar is clicked.
final class Deck: NSObject {
    enum Act { case toggle, next, previous, stop, search, voice, queue, lists, song(Found), playNext(Found), enqueue(Found), playAll, renew, more, login, quit }
    struct Info {
        var heading = "", title = "", next = "", on = false, active = false
        var songs: [Found] = [], loading = false, login = false, version = ""
    }
    /// A song in the list. Lights up under the mouse or with the arrow keys.
    private final class Line: NSView {
        var run: () -> Void = {}, over: () -> Void = {}
        /// While lit, the buttons take the place of the singer.
        var lit = false { didSet { if lit != oldValue { needsDisplay = true; if lit, buttons.isEmpty { buttons = make(); buttons.forEach { row.addArrangedSubview($0) } }; buttons.forEach { $0.isHidden = !lit }; singer?.isHidden = lit } } }
        let row = NSStackView()
        var singer: NSView?, buttons: [Tap] = [], make: () -> [Tap] = { [] }, options: () -> NSMenu? = { nil }
        override func menu(for e: NSEvent) -> NSMenu? { options() }
        override func draw(_ r: NSRect) {
            guard lit else { return }
            orange.withAlphaComponent(0.28).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        }
        override func mouseEntered(with e: NSEvent) { over() }
        override func mouseExited(with e: NSEvent) { lit = false }
        override func mouseDown(with e: NSEvent) {}
        override func mouseUp(with e: NSEvent) { if bounds.contains(convert(e.locationInWindow, from: nil)) { run() } }
        override func hitTest(_ p: NSPoint) -> NSView? {
            guard frame.contains(p) else { return nil }
            let v = super.hitTest(p)
            return v is Tap ? v : self
        }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func accessibilityPerformPress() -> Bool { run(); return true }
    }

    static let wide: CGFloat = 360
    let panel = KeyPanel(NSSize(width: Deck.wide, height: 400))
    var info: () -> Info = { Info() }
    var act: (Act) -> Void = { _ in }
    var playlists: () -> NSMenu = { NSMenu() }
    var addTo: () -> NSMenu? = { nil }          // playlists for the song that is playing
    var played: () -> NSMenu? = { nil }         // played and up next
    var lists: (Found) -> NSMenu = { _ in NSMenu() }   // playlists for a song in the list
    var replaced: () -> Bool = { false }        // the search box has opened, to name a new playlist
    private var said = ""
    private weak var button: NSView?
    private var lines: [Line] = [], at = -1
    private var shown = ""
    private let away = Away()

    override init() {
        super.init()
        panel.onEscape = { [weak self] in self?.close() }
        panel.onKey = { [weak self] in self?.key($0) ?? false }
    }
    var isOpen: Bool { panel.isVisible }
    func toggle(under b: NSView) { isOpen ? close() : open(under: b) }
    func open(under b: NSView) {
        button = b
        shown = ""
        update(force: true)
        panel.makeKeyAndOrderFront(nil)
        // A click anywhere else closes it, except on the music note, which does that itself.
        away.watch { [weak self] in
            guard let self, !(self.button?.window?.frame.contains(NSEvent.mouseLocation) ?? false) else { return }
            self.close()
        }
    }
    func close() {
        away.stop()
        panel.orderOut(nil)
    }
    private func pick(_ a: Act) {
        switch a { case .toggle, .next, .previous, .stop, .renew, .more, .login, .playNext, .enqueue: break; default: close() }
        act(a)
        update()
    }
    private func key(_ e: NSEvent) -> Bool {
        switch e.keyCode {
        case 125: light(min(at + 1, lines.count - 1))
        case 126: light(max(at - 1, 0))
        case 36, 76: if lines.indices.contains(at) { lines[at].run() }
        case 49: pick(.toggle)
        default:
            guard e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "q" else { return false }
            pick(.quit)
        }
        return true
    }
    /// Says for a moment what was done, above the songs.
    func say(_ s: String) {
        guard isOpen else { return }
        said = s
        update(force: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in if let self, self.said == s { self.said = ""; self.update() } }
    }
    private func playNext(_ f: Found) { pick(.playNext(f)); say("Plays next: \(f.song.name)") }
    private func enqueue(_ f: Found) { pick(.enqueue(f)); say("Added to queue: \(f.song.name)") }
    private func options(_ f: Found) -> NSMenu {
        let m = NSMenu(), p = NSMenuItem(title: "Add to playlist", action: nil, keyEquivalent: "")
        m.addItem(Pick("Play now", "play.fill") { [weak self] in self?.pick(.song(f)) })
        m.addItem(Pick("Play next", "text.insert") { [weak self] in self?.playNext(f) })
        m.addItem(Pick("Add to queue", "text.append") { [weak self] in self?.enqueue(f) })
        p.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: nil)
        p.submenu = lists(f)
        m.addItem(p)
        return m
    }
    private func buttons(_ f: Found) -> [Tap] {
        [Tap("text.insert", "Play next", size: 13) { [weak self] in self?.playNext(f) },
         Tap("text.append", "Add to queue", size: 13) { [weak self] in self?.enqueue(f) },
         Tap("plus.circle", "Add to playlist", size: 13) { [weak self] in
            guard let self else { return }
            self.lists(f).popUp(positioning: nil, at: self.panel.convertPoint(fromScreen: NSEvent.mouseLocation), in: self.panel.contentView)
            if self.replaced() { self.close() }
         }]
    }
    private func light(_ i: Int, show: Bool = true) {
        at = i
        for (n, l) in lines.enumerated() { l.lit = n == i }
        if show, lines.indices.contains(i) { lines[i].scrollToVisible(lines[i].bounds.insetBy(dx: 0, dy: -20)) }
    }

    // MARK: The songs, a list that keeps going

    private final class Rows: NSStackView { override var isFlipped: Bool { true } }
    private let rows = Rows()
    private var ids: [String] = []
    private lazy var scroll: NSScrollView = {
        let s = NSScrollView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 0
        rows.translatesAutoresizingMaskIntoConstraints = false
        s.documentView = rows
        s.drawsBackground = false
        s.hasVerticalScroller = true
        s.scrollerStyle = .overlay
        s.heightAnchor.constraint(equalToConstant: 260).isActive = true
        rows.widthAnchor.constraint(equalTo: s.contentView.widthAnchor).isActive = true
        rows.topAnchor.constraint(equalTo: s.contentView.topAnchor).isActive = true
        s.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: s.contentView)
        return s
    }()
    /// Asks for more songs a little before the end is reached.
    @objc private func scrolled() { if isOpen, !ids.isEmpty, scroll.contentView.bounds.maxY > rows.frame.height - 200 { act(.more) } }
    private func fill(_ songs: [Found]) {
        let new = songs.map(\.song.id)
        guard new != ids else { return }
        // Longer than before: add to it, so the scrolling isn't disturbed.
        let same = new.starts(with: ids) ? ids.count : 0
        if same == 0 {
            // A completely different list starts at the top. If one song left it, you stay where you are.
            if Set(ids).isDisjoint(with: new) { scroll.contentView.scroll(to: .zero) }
            lines.forEach { $0.removeFromSuperview() }
            lines = []; at = -1
        }
        ids = new
        for (n, f) in songs.enumerated().dropFirst(same) {
            let l = Line(), s = l.row, gap = NSView()
            let name = words(f.song.name, .systemFont(ofSize: 13, weight: .semibold), .white), from = words(f.detail.components(separatedBy: " • ")[0], .systemFont(ofSize: 11), steel)
            name.setContentCompressionResistancePriority(.init(400), for: .horizontal)
            from.setContentCompressionResistancePriority(.init(200), for: .horizontal)
            gap.setContentHuggingPriority(.init(1), for: .horizontal)
            for v in [name, from, gap] { s.addArrangedSubview(v) }
            s.translatesAutoresizingMaskIntoConstraints = false
            l.addSubview(s)
            rows.addArrangedSubview(l)
            NSLayoutConstraint.activate([l.widthAnchor.constraint(equalTo: rows.widthAnchor), l.heightAnchor.constraint(equalToConstant: 26), s.leadingAnchor.constraint(equalTo: l.leadingAnchor, constant: 8), s.trailingAnchor.constraint(equalTo: l.trailingAnchor, constant: -8), s.centerYAnchor.constraint(equalTo: l.centerYAnchor)])
            s.spacing = 6
            l.singer = from
            l.make = { [weak self] in self?.buttons(f) ?? [] }
            l.options = { [weak self] in self?.options(f) }
            l.toolTip = f.detail
            l.setAccessibilityElement(true); l.setAccessibilityRole(.button); l.setAccessibilityLabel("Play \(f.song.name)")
            l.run = { [weak self] in self?.pick(.song(f)) }
            l.over = { [weak self] in self?.light(n, show: false) }
            lines.append(l)
        }
    }
    /// For the tests: puts the mouse on a song and presses one of its buttons.
    func press(_ i: Int, _ tip: String) { light(i); lines[i].buttons.first { $0.toolTip == tip }?.performClick(nil) }
    func rightClick(_ i: Int) -> [String] { options(for: i).items.map(\.title) }
    private func options(for i: Int) -> NSMenu { lines[i].options() ?? NSMenu() }
    /// For the tests: how many songs are listed, and scrolling to the end.
    var count: Int { lines.count }
    func scrollToEnd() { panel.contentView!.layoutSubtreeIfNeeded(); scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, rows.frame.height - 260))) }
    var offset: CGFloat { scroll.contentView.bounds.minY }

    /// Draws it again if something it shows has changed.
    func update(force: Bool = false) {
        guard force || isOpen else { return }
        let i = info(), now = "\(i)" + said
        guard now != shown else { return }
        shown = now
        draw(i)
    }
    private func draw(_ i: Info) {
        let bg = panel.contentView!
        bg.subviews.forEach { $0.removeFromSuperview() }
        func small(_ t: String, _ c: NSColor = orange, _ f: @escaping () -> Void) -> Tap { Tap(text: t, font: .systemFont(ofSize: 12, weight: .bold), color: c, f) }
        func tab(_ t: String, _ f: @escaping () -> Void) -> Tap { Tap(text: t, font: .systemFont(ofSize: 15, weight: .black, width: .condensed), color: NSColor(white: 0.8, alpha: 1), f) }
        func menu(_ make: @escaping () -> NSMenu?) -> () -> Void {
            { [weak self] in
                guard let self, let m = make() else { return }
                m.popUp(positioning: nil, at: self.panel.convertPoint(fromScreen: NSEvent.mouseLocation), in: self.panel.contentView)
                self.close()
            }
        }
        func across(_ l: [NSView], _ gap: CGFloat = 8) -> NSStackView { let s = NSStackView(views: l); s.spacing = gap; return s }
        func space() -> NSView { let v = NSView(); v.setContentHuggingPriority(.init(1), for: .horizontal); return v }
        func rule() -> NSView {
            let v = NSView(); v.wantsLayer = true; v.layer?.backgroundColor = NSColor(white: 1, alpha: 0.1).cgColor
            v.heightAnchor.constraint(equalToConstant: 1).isActive = true
            return v
        }
        let all = NSStackView()
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 10
        func add(_ v: NSView, after: CGFloat = 10, edge: CGFloat = 18) {
            all.addArrangedSubview(v)
            v.leadingAnchor.constraint(equalTo: all.leadingAnchor, constant: edge).isActive = true
            v.trailingAnchor.constraint(equalTo: all.trailingAnchor, constant: -edge).isActive = true
            all.setCustomSpacing(after, after: v)
        }

        add(heading(i.heading), after: 2)
        add(words(i.title, .systemFont(ofSize: 17, weight: .bold), .white), after: i.next.isEmpty ? 12 : 2)
        if !i.next.isEmpty { add(words(i.next, .systemFont(ofSize: 12), steel), after: 12) }
        let play = Tap(i.on ? "pause.circle.fill" : "play.circle.fill", i.on ? "Pause" : "Play", size: 42, color: orange) { [weak self] in self?.pick(.toggle) }
        let sides = [("backward.end.fill", "Previous song", Act.previous), ("forward.end.fill", "Next song", .next), ("stop.fill", "Stop", .stop)].map { s, t, a in
            Tap(s, t, size: 17, color: NSColor(white: 0.9, alpha: 1)) { [weak self] in self?.pick(a) }
        }
        sides[0].isEnabled = i.active; sides[2].isEnabled = i.active
        add(across([space(), sides[0], play, sides[1], sides[2], space()], 16), after: 12)
        let buttons = all.arrangedSubviews.last as! NSStackView
        buttons.arrangedSubviews.first!.widthAnchor.constraint(equalTo: buttons.arrangedSubviews.last!.widthAnchor, constant: 45).isActive = true   // Play sits in the middle

        // Looks like the field it opens.
        let field = NSView(), look = Tap("magnifyingglass", "Search for a song", size: 13, color: steel) { [weak self] in self?.pick(.search) }
        let ask = Tap(text: "Search for any song", font: .systemFont(ofSize: 14), color: steel) { [weak self] in self?.pick(.search) }
        ask.alignment = .left
        ask.setContentHuggingPriority(.init(1), for: .horizontal)
        let mic = Tap("mic.fill", "Search with your voice", size: 14, color: orange) { [weak self] in self?.pick(.voice) }
        field.wantsLayer = true
        field.layer?.backgroundColor = NSColor(white: 0.06, alpha: 1).cgColor
        field.layer?.cornerRadius = 16
        field.layer?.borderWidth = 1
        field.layer?.borderColor = NSColor(white: 1, alpha: 0.1).cgColor
        let inside = across([look, ask, mic], 2)
        inside.translatesAutoresizingMaskIntoConstraints = false
        field.addSubview(inside)
        NSLayoutConstraint.activate([field.heightAnchor.constraint(equalToConstant: 32), inside.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 4), inside.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: -4), inside.centerYAnchor.constraint(equalTo: field.centerYAnchor)])
        add(field, after: 14, edge: 14)

        let again = Tap("arrow.clockwise", "Show different songs", size: 13, color: orange) { [weak self] in self?.pick(.renew) }
        again.isEnabled = !i.loading
        add(across([said.isEmpty ? heading("SONGS FOR YOU") : words(said, .systemFont(ofSize: 12, weight: .semibold), .white)] + [space()] + (i.songs.isEmpty ? [] : [small("Play all") { [weak self] in self?.pick(.playAll) }]) + [again], 8), after: 4)
        if i.songs.isEmpty { add(words(i.loading ? "Finding songs for you…" : "None found. Check your internet.", .systemFont(ofSize: 12), steel)) }
        else { fill(i.songs); add(scroll, after: 10, edge: 10) }
        add(rule())
        var tabs: [NSView] = [tab("QUEUE") { [weak self] in self?.pick(.queue) }, tab("PLAYLISTS", menu { [weak self] in self?.playlists() })]
        if addTo() != nil { tabs.append(tab("+ PLAYLIST", menu { [weak self] in self?.addTo() })); tabs.last!.toolTip = "Add this song to a playlist" }
        if played() != nil { tabs.append(tab("PLAYED", menu { [weak self] in self?.played() })); tabs.last!.toolTip = "Played and up next" }
        add(across(tabs + [space()], 18))
        add(rule())
        let login = small(i.login ? "✓ Open at login" : "Open at login", i.login ? orange : steel) { [weak self] in self?.pick(.login) }
        login.setAccessibilityLabel(i.login ? "Open at login, on" : "Open at login, off")
        add(across([login, space(), words("Version \(i.version)", .systemFont(ofSize: 11), steel), small("Quit", NSColor(white: 0.85, alpha: 1)) { [weak self] in self?.pick(.quit) }], 14), after: 0)

        all.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(all)
        NSLayoutConstraint.activate([all.topAnchor.constraint(equalTo: bg.topAnchor, constant: 16), all.leadingAnchor.constraint(equalTo: bg.leadingAnchor), all.widthAnchor.constraint(equalToConstant: Deck.wide)])
        let size = NSSize(width: Deck.wide, height: all.fittingSize.height + 30)
        // Under the music note, but never off the screen.
        let note = button?.window?.frame ?? .zero
        let f = (NSScreen.screens.first { $0.frame.intersects(note) } ?? NSScreen.main)?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: min(max(note.midX - size.width / 2, f.minX + 8), f.maxX - size.width - 8), y: f.maxY - size.height - 6, width: size.width, height: size.height), display: true)
    }
    /// The words on it, for the tests.
    var text: String {
        func walk(_ v: NSView) -> [String] { ((v as? NSButton)?.accessibilityLabel() ?? (v as? NSTextField)?.stringValue).map { [$0] } ?? v.subviews.flatMap(walk) }
        return walk(panel.contentView!).joined(separator: " | ")
    }
}
