import AppKit
import ServiceManagement

final class Player: NSObject, NSApplicationDelegate, NSMenuDelegate {
    enum State { case stopped, starting, playing, paused }
    var state = State.stopped { didSet { if state != oldValue { refresh() } } }
    var queue: [Song] = []            // a copy of Pear's queue, empty when stopped
    var index = 0
    let engine = Engine()
    var position = -1.0, lastProgress = Date(), failures = 0, polling = false, run = 0
    var lastToggle = Date.distantPast // an answer from just before a pause must not undo it
    var announced = ""                // the song the last popup was for
    var quietUntil = Date.distantPast
    var popup: Popup!
    let search = SearchPanel()
    let taste = Taste()
    var listened = 0.0, counted = false   // how long the current song has really been heard
    var extendedFrom = ""                 // the last song that had a suggestion lined up after it
    var menuItem: NSStatusItem!

    var waitingForIdeas = false           // Play was pressed before the list was ready

    var song: Song { queue.indices.contains(index) ? queue[index] : Song(id: "", name: "Nothing playing") }
    /// The first song for you that isn't in the queue already.
    var idea: Song? { taste.songs.first { f in !queue.contains { $0.id == f.song.id } }?.song }
    var nextName: String { index + 1 < queue.count ? queue[index + 1].name : idea?.name ?? "a suggestion" }

    func applicationDidFinishLaunching(_ n: Notification) {
        popup = Popup(target: self, skip: #selector(skip), pause: #selector(toggle), stop: #selector(stop), search: #selector(openSearch))
        search.onSearch = { [weak self] q, done in self.map { $0.engine.search(q, stopped: $0.state == .stopped, done) } }
        search.onPlay = { [weak self] s in self?.play(found: s) }
        search.onClose = { [weak self] in self?.closeIdle() }
        taste.onChange = { [weak self] in
            guard let self = self else { return }
            if self.waitingForIdeas, !self.taste.loading { self.startIdeas() }
        }
        taste.startUp()
        // Makes copy, paste and select all work in the search box.
        let edit = NSMenu(title: "Edit"), holder = NSMenuItem(), main = NSMenu()
        for (t, a, k) in [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: t, action: a, keyEquivalent: k)
        }
        holder.submenu = edit
        main.addItem(holder)
        NSApp.mainMenu = main
        menuItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let m = NSMenu()
        m.delegate = self
        m.autoenablesItems = false
        menuItem.menu = m
        refresh()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)

        // Opening the app starts the music; being opened at login does not.
        let ev = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = ev?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        // macOS can also reopen apps by itself after a restart, without saying so. Anything
        // this soon after logging in is treated the same way: ready, but silent.
        let sinceLogin = secondsSinceLogin()
        if atLogin || sinceLogin < 120 || CommandLine.arguments.contains("--atlogin") {
            log("opened at login, staying silent (signal \(atLogin), \(Int(min(sinceLogin, 1e9))) s since login)")
            quietUntil = Date().addingTimeInterval(120)
        } else { startIdeas() }
    }
    func secondsSinceLogin() -> Double {
        var last = 0
        setutxent()
        while let e = getutxent() {
            let line = withUnsafeBytes(of: e.pointee.ut_line) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if e.pointee.ut_type == Int16(USER_PROCESS), line == "console" { last = max(last, Int(e.pointee.ut_tv.tv_sec)) }
        }
        endutxent()
        return last == 0 ? .infinity : Date().timeIntervalSince1970 - Double(last)
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool {
        // Opening the app again always brings up the controls, even if its icons are hidden.
        if state == .stopped || state == .paused { toggle() }
        if state == .playing { announce() }
        return false
    }
    func applicationWillTerminate(_ n: Notification) { engine.shutdown() }

    func refresh() {
        guard let b = menuItem?.button else { return }
        let sym = state == .playing || state == .starting ? "music.note" : state == .paused ? "pause.fill" : "music.note.list"
        b.image = NSImage(systemSymbolName: sym, accessibilityDescription: "Ad free player")
        b.toolTip = state == .stopped ? "Stopped" : song.name
    }

    /// Plays the first of the songs for you, waiting for the list if it is still being made.
    func startIdeas() {
        waitingForIdeas = false
        if let s = taste.songs.first?.song ?? (taste.loading ? nil : taste.favourite) { start(s); return }
        guard taste.loading else {
            stop()
            popup.show("Nothing to play yet", detail: "Search for a song to get started")
            return
        }
        waitingForIdeas = true
        state = .starting
        popup.show("Finding songs for you…", detail: "Music will start in a moment")
    }
    /// Opens Pear and plays a song.
    func start(_ first: Song) {
        waitingForIdeas = false
        let takingOver = engine.pear != nil && !engine.stopping && !engine.idle   // Pear is already playing something
        queue = [first]
        index = 0
        state = .starting
        failures = 0
        run += 1
        let r = run
        log("start \(song.name)")
        if !takingOver { announce() }
        engine.start(with: first) { [weak self] failure in
            guard let self = self, self.run == r, self.state == .starting else { return }
            if let f = failure {
                log("start failed: \(f)")
                self.stop()
                self.popup.show("Couldn't play music", detail: f == .notInstalled ? "The YouTube Music app (Pear) is missing" : "Check your internet connection, then choose Play")
                return
            }
            self.position = -1
            self.lastProgress = Date()
            self.state = .playing
        }
    }
    func announce() {
        if announced != song.id { listened = 0; counted = false; extendedFrom = "" }
        announced = song.id
        popup.show(song.name, detail: "Up next: \(nextName)")
    }

    /// Follows Pear: new songs, pauses from the keyboard's media keys, and stalls.
    func tick() {
        // macOS may reopen Pear after a restart, and Pear would start playing.
        if state == .stopped, Date() < quietUntil, !engine.idle, engine.pear != nil { log("closing Pear to stay silent"); engine.shutdown() }
        guard state == .playing || state == .paused, !polling else { return }
        polling = true
        let r = run
        engine.snapshot { [weak self] s in
            guard let self = self else { return }
            self.polling = false
            guard self.run == r, self.state == .playing || self.state == .paused else { return }
            guard self.engine.pear != nil else {
                log("Pear closed")
                self.stop()
                self.popup.show("Music stopped", detail: "Choose Play from the music note to restart")
                return
            }
            // Between songs, Pear's song and queue can briefly disagree. Wait until they match.
            if let s = s, s.queue.indices.contains(s.index), s.queue[s.index].id == s.id {
                self.queue = s.queue
                self.index = s.index
                // YouTube sometimes "suggests" a song that has already played. Ours are never in the queue twice.
                if s.id != self.announced, s.index == s.queue.count - 1, s.queue.dropLast().contains(where: { $0.id == s.id }) {
                    log("skipping repeat of \(self.song.name)")
                    self.announced = s.id
                    self.engine.next()
                    self.soon()
                    return
                }
                if s.id != self.announced {
                    log("play \(self.song.name)")
                    self.position = -1
                    self.lastProgress = Date()
                    self.announce()
                } else if self.popup.panel.isVisible { self.popup.next.stringValue = "Up next: \(self.nextName)" }
                self.refresh()
                self.learn(s)
                if s.time != self.position {
                    if s.time > 5 { self.failures = 0 }
                    self.position = s.time
                    self.lastProgress = Date()
                }
                let settled = Date().timeIntervalSince(self.lastToggle) > 2.5
                if settled, s.paused, self.state == .playing { log("paused"); self.state = .paused }
                if settled, !s.paused, self.state == .paused { log("resumed"); self.state = .playing }
            }
            if self.state == .paused { self.lastProgress = Date() }
            else if Date().timeIntervalSince(self.lastProgress) > 30 { self.stalled() }
        }
    }
    /// Counts a song as listened to after 30 seconds, and lines up a new one when the queue is ending.
    func learn(_ s: Engine.Snapshot) {
        let step = s.time - position
        if position >= 0, step > 0, step < 5 { listened += step }
        if listened >= 30, !counted { counted = true; taste.played(song) }
        if s.time > 0, index == queue.count - 1, extendedFrom != s.id, let next = idea {
            extendedFrom = s.id
            log("next suggestion: \(next.name)")
            engine.append([next])
        }
    }
    func stalled() {
        failures += 1
        log("stuck on \(song.name) at \(Int(position)) s")
        lastProgress = Date()
        if failures >= 3 {
            stop()
            popup.show("Couldn't play music", detail: "Check your internet connection, then choose Play")
        } else { engine.next() }
    }
    /// Looks at Pear soon after a command, so the popup follows quickly.
    func soon() { for d in [0.4, 0.9] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in self?.tick() } } }

    @objc func skip() {
        log("skip")
        if state == .playing, listened > 0, !counted { counted = true; taste.skipped(song) }
        if state == .stopped { startIdeas() }
        else if state == .starting { if !waitingForIdeas, let next = idea { engine.shutdown(); start(next) } }
        else { engine.next(); if state == .paused { engine.resume(); state = .playing; lastToggle = Date() }; soon() }
    }
    @objc func previous() { go(max(0, index - 1)) }
    @objc func pick(_ m: NSMenuItem) { go(m.tag) }
    func go(_ i: Int) {
        log("pick \(queue.indices.contains(i) ? queue[i].name : "?")")
        if state == .stopped { startIdeas() }
        else if state != .starting, queue.indices.contains(i) { engine.jump(to: i); state = .playing; lastToggle = Date(); lastProgress = Date(); soon() }
    }
    @objc func openSearch() { popup.close(); search.show(taste.songs) }
    @objc func pickIdea(_ m: NSMenuItem) { if let id = m.representedObject as? String, let f = taste.songs.first(where: { $0.song.id == id }) { play(found: f.song) } }
    @objc func noop() {}
    @objc func newIdeas() { log("new songs for you"); taste.renew() }
    @objc func playIdeas() {
        let all = taste.songs.map { $0.song }
        guard let first = all.first else { return }
        log("play all songs for you")
        play(found: first)
        engine.append(Array(all.dropFirst()))
    }
    func play(found s: Song) {
        log("picked \(s.name)")
        taste.picked(s)
        if state == .stopped || state == .starting { engine.shutdown(); start(s); return }
        engine.play(s) { [weak self] ok in
            guard let self = self else { return }
            if !ok { log("could not add \(s.name)"); self.popup.show("Couldn't play that song", detail: s.name) }
            self.lastProgress = Date()
            self.soon()
        }
        if state == .paused { state = .playing }
        lastToggle = Date()
        lastProgress = Date()
    }
    /// Searching while stopped opens Pear without music. Close it again if it isn't needed.
    func closeIdle() { if state == .stopped { engine.shutdown() } }
    @objc func toggle() {
        switch state {
        case .playing: engine.pause(); state = .paused; popup.close()
        case .paused: engine.resume(); lastProgress = Date(); state = .playing
        case .stopped: startIdeas()
        case .starting: stop()
        }
        log("toggle -> \(state)")
        lastToggle = Date()
    }
    @objc func stop() {
        run += 1
        polling = false
        waitingForIdeas = false
        queue = []
        index = 0
        announced = ""
        state = .stopped
        popup.close()
        engine.shutdown()
    }
    @objc func quit() { stop(); NSApp.terminate(nil) }
    @objc func login() {
        let s = SMAppService.mainApp
        do { if s.status == .enabled { try s.unregister() } else { try s.register() } } catch { log("login item \(error)") }
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        @discardableResult func add(_ t: String, _ a: Selector?, _ sym: String? = nil, key: String = "") -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: key)
            i.target = self
            i.isEnabled = a != nil
            if let sym = sym { i.image = NSImage(systemSymbolName: sym, accessibilityDescription: nil) }
            m.addItem(i)
            return i
        }
        add(state == .stopped ? "Stopped" : waitingForIdeas ? "Finding songs for you…" : (state == .playing ? "Now playing: " : state == .starting ? "Starting: " : "Paused: ") + song.name, nil)
        m.addItem(.separator())
        let on = state == .playing || state == .starting
        add(on ? "Pause" : "Play", #selector(toggle), on ? "pause.fill" : "play.fill")
        add("Next song", #selector(skip), "forward.end.fill")
        add("Search for a song…", #selector(openSearch), "magnifyingglass")
        add("Previous song", #selector(previous), "backward.end.fill")
        add("Stop", #selector(stop), "stop.fill")
        m.addItem(.separator())
        add(taste.songs.isEmpty ? (taste.loading ? "Finding songs for you…" : "Songs for you: none found, check your internet") : "Songs for you", nil)
        for f in taste.songs {
            let x = add(f.song.name, #selector(pickIdea(_:)))
            x.representedObject = f.song.id
            x.toolTip = f.detail
            let t = NSMutableAttributedString(string: f.song.name, attributes: [.font: NSFont.menuFont(ofSize: 0)])
            let from = f.detail.components(separatedBy: " • ")[0]
            t.append(NSAttributedString(string: "   " + (from.count > 26 ? String(from.prefix(25)) + "…" : from), attributes: [.font: NSFont.menuFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]))
            x.attributedTitle = t
        }
        if !taste.songs.isEmpty { add("Play all of these", #selector(playIdeas), "play.circle") }
        add("Show 10 different songs", #selector(newIdeas), "arrow.clockwise").isEnabled = !taste.loading
        m.addItem(.separator())
        if queue.count > 1 {
            let more = NSMenu()
            more.autoenablesItems = false
            for i in max(0, index - 10)..<min(queue.count, index + 15) {
                let x = NSMenuItem(title: queue[i].name, action: #selector(pick(_:)), keyEquivalent: "")
                x.target = self
                x.tag = i
                x.state = i == index ? .on : .off
                more.addItem(x)
            }
            add("Played and up next", #selector(noop)).submenu = more
            m.addItem(.separator())
        }
        add("Open at login", #selector(login)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        add("Quit", #selector(quit), key: "q")
    }
}
