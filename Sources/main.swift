import AppKit
import Carbon.HIToolbox
import ServiceManagement

func png(_ v: NSView, _ path: String) {
    let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: r)
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
// Orange highlights and text cursors in this app, whatever the Mac's own colour is.
UserDefaults.standard.set(1, forKey: "AppleAccentColor")
UserDefaults.standard.set("1.000000 0.440000 0.100000 Orange", forKey: "AppleHighlightColor")
let app = NSApplication.shared
let args = CommandLine.arguments
// Times searches without playing anything or showing anything.
if args.contains("--speedtest") {
    let e = Engine()
    let words = ["naatu naatu", "samajavaragamana", "srilatha song", "arijit singh", "buttabomma", "kesariya"]
    var i = 0
    func next() {
        guard i < words.count * 2 else { exit(0) }
        let q = words[i % words.count], stopped = i < words.count, t = Date()
        i += 1
        e.search(q, stopped: stopped) { f in
            print("\(stopped ? "stopped" : "playing")  \(q): \(f?.count ?? -1) songs in \(Int(Date().timeIntervalSince(t) * 1000)) ms, first: \(f?.first?.song.name ?? "-")")
            next()
        }
    }
    next()
    RunLoop.main.run(until: Date().addingTimeInterval(60))
    print("timed out"); exit(1)
}
// Types into a hidden search box and checks songs show up without pressing Return.
if args.contains("--typetest") {
    let e = Engine(), p = SearchPanel()
    p.onSearch = { q, done in e.search(q, stopped: true, done) }
    let t = Date()
    for part in ["s", "sr", "sril", "srilatha"] {      // fast typing: only the last word should be searched
        p.field.stringValue = part
        p.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    }
    RunLoop.main.run(until: Date().addingTimeInterval(3))
    print("while typing: \(p.results.count) songs, status \"\(p.status.stringValue)\", first \(p.results.first?.song.name ?? "-"), within \(Int(Date().timeIntervalSince(t) * 1000)) ms window")
    p.search()
    print("after Return: status \"\(p.status.stringValue)\"")
    p.field.stringValue = ""
    p.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    print("after clearing: \(p.results.count) songs, status \"\(p.status.stringValue)\"")
    exit(0)
}
// Checks that Esc closes the popup and the search box. Shows and plays nothing.
if args.contains("--esctest") {
    final class T: NSObject { @objc func no() {} }
    let t = T(), n = #selector(T.no)
    var bad = 0
    func check(_ s: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", s); if !ok { bad += 1 } }
    func pause(_ s: Double) { let end = Date().addingTimeInterval(s); while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } } }
    app.setActivationPolicy(.accessory)
    let p = Popup(target: t, skip: n, pause: n, stop: n, search: n)
    p.panel.alphaValue = 0
    check("no popup: Esc is left alone", !p.esc.on)
    p.show("Test", detail: ""); check("popup open: listens for Esc", p.panel.isVisible && p.esc.on)
    if CGPreflightPostEventAccess() {
        for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap) }
        pause(1); check("real Esc press closes it", !p.panel.isVisible)
    } else {
        print("--   real Esc press: this Mac doesn't let the test press keys")
        var e: EventRef?; CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &e)
        SendEventToEventTarget(e, GetApplicationEventTarget()); check("Esc closes it", !p.panel.isVisible)
    }
    check("popup closed: Esc is left alone again", !p.esc.on)
    p.show("Test", detail: ""); p.close(); check("the X also lets go of Esc", !p.esc.on)
    // The list of songs in the menu keeps going.
    let long = Deck()
    long.panel.alphaValue = 0
    var made = 20, asked = 0
    long.info = { Deck.Info(heading: "NOW PLAYING", title: "x", songs: (0..<made).map { Found(song: Song(id: "s\($0)", name: "Song \($0)"), detail: "d") }) }
    long.act = { if case .more = $0 { asked += 1; made += 20 } }
    let under = NSView()
    var did = ""
    let grow = long.act
    long.act = { switch $0 { case .playNext(let f): did = "next \(f.song.id)"; case .enqueue(let f): did = "queue \(f.song.id)"; case .song(let f): did = "play \(f.song.id)"; default: grow($0) } }
    long.open(under: under)
    long.press(1, "Play next"); check("Play next on a song in the menu", did == "next s1" && long.isOpen && long.text.contains("Plays next: Song 1"))
    long.press(2, "Add to queue"); check("Add to queue on a song in the menu", did == "queue s2" && long.isOpen && long.text.contains("Added to queue: Song 2"))
    check("Add to playlist is there too, and all of it with a right click", long.text.contains("Add to playlist") && long.rightClick(0) == ["Play now", "Play next", "Add to queue", "Add to playlist"])
    long.close()
    long.open(under: under); check("menu lists 20 songs", long.count == 20 && asked == 0)
    long.scrollToEnd(); pause(0.2); long.update()
    check("scrolling to the end loads more, and stays there", asked >= 1 && long.count == made && long.offset > 200)
    for _ in 0..<5 { long.scrollToEnd(); pause(0.1); long.update() }
    check("and again, without an end (\(long.count) songs)", long.count >= 120 && long.count == made)
    long.close()
    let b = SearchPanel(lists: Playlists(file: FileManager.default.temporaryDirectory.appendingPathComponent("adfree-esc-\(getpid()).json")))
    b.panel.alphaValue = 0
    for (name, m) in [("search", SearchPanel.Mode.search), ("queue", .queue), ("playlists", .lists)] {
        var closed = false; b.onClose = { closed = true }
        b.show([], m); b.field.stringValue = "naatu"
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: b.panel.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        b.panel.sendEvent(e); check("Esc closes \(name) while typing", closed && !b.panel.isVisible)
    }
    let d = Deck()
    d.panel.alphaValue = 0
    let anchor = NSView()
    func moveOn(_ id: String) { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil, userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.runningApplications(withBundleIdentifier: id).first as Any]) }
    d.open(under: anchor); check("menu opens", d.isOpen)
    d.panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: d.panel.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
    check("Esc closes the menu", !d.isOpen)
    d.open(under: anchor); b.show(); p.show("Test", detail: "")
    moveOn("com.github.th-ch.youtube-music"); pause(0.2); check("the hidden player starting closes nothing", d.isOpen && b.panel.isVisible && p.panel.isVisible)
    moveOn("com.apple.finder"); pause(0.2); check("another app in front closes all three", !d.isOpen && !b.panel.isVisible && !p.panel.isVisible)
    d.open(under: anchor); b.show(); p.show("Test", detail: "")
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil); pause(0.2)
    check("another desktop closes all three", !d.isOpen && !b.panel.isVisible && !p.panel.isVisible)
    print(bad == 0 ? "ALL OK" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
}
// Voice search with recordings instead of the microphone: --voicetest <recordings>. Shows and plays nothing.
if let v = args.firstIndex(of: "--voicetest") {
    app.setActivationPolicy(.accessory)
    let e = Engine(), b = SearchPanel(lists: Playlists(file: FileManager.default.temporaryDirectory.appendingPathComponent("adfree-voice-\(getpid()).json")))
    b.onSearch = { q, done in e.search(q, stopped: false, done) }
    for f in args.dropFirst(v + 1) {
        b.set([]); b.speak(URL(fileURLWithPath: f))
        let end = Date().addingTimeInterval(45)
        while Date() < end, b.voice.on || b.status.stringValue == "Searching…" { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        log("VOICETEST \((f as NSString).lastPathComponent): heard \"\(b.field.stringValue)\", first \(b.results.first?.song.name ?? "-"), \(b.status.stringValue)")
    }
    log("VOICETEST done"); exit(0)
}
// Checks playlists and the box around them, in a file of its own. Plays and shows nothing.
if args.contains("--listtest") {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("adfree-lists-\(getpid()).json")
    var bad = 0
    func check(_ s: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", s); if !ok { bad += 1 } }
    func f(_ n: String) -> Found { Found(song: Song(id: n, name: "Song " + n), detail: "x") }
    let l = Playlists(file: file), p = SearchPanel(lists: l)
    var did = ""
    p.onPlay = { did = "play \($0.id)" }; p.onNext = { did = "next \($0.id)" }; p.onQueue = { did = "queue \($0.id)" }
    p.onPlayAll = { did = "all " + $0.map(\.id).joined() }; p.onJump = { did = "jump \($0)" }; p.onDrop = { did = "drop \($0.id)" }
    p.queue = { (["q", "r", "s", "t"].map { Song(id: $0, name: $0) }, 1) }
    func choose(_ row: Int, _ title: String, _ sub: String? = nil) {
        guard var m = p.menu(for: row) else { return check("menu \(title)", false) }
        guard var i = m.items.first(where: { $0.title == title }) else { return check("menu has \(title)", false) }
        if let s = sub { m = i.submenu!; guard let j = m.items.first(where: { $0.title == s }) else { return check("menu has \(s)", false) }; i = j }
        NSApp.sendAction(i.action!, to: i.target, from: i)
    }
    func type(_ s: String) { p.field.stringValue = s; p.search() }
    p.set([f("a"), f("b"), f("c")])
    choose(1, "Play next"); check("play next", did == "next b" && p.status.stringValue == "Song b plays next")
    choose(2, "Add to queue"); check("add to queue", did == "queue c")
    choose(0, "Add to playlist", "New playlist…"); type("Car"); check("new playlist from a song", l.all.count == 1 && l.all[0].name == "Car" && l.all[0].items.map(\.id) == ["a"])
    p.go(.search); check("search results are still there", p.numberOfRows(in: NSTableView()) == 3)
    choose(1, "Add to playlist", "Car"); choose(2, "Add to playlist", "Car"); check("add to it", l.all[0].items.map(\.id) == ["a", "b", "c"])
    choose(1, "Add to playlist", "Car"); check("choosing again takes it out", l.all[0].items.map(\.id) == ["a", "c"])
    l.add(f("b"), to: l.all[0].id); l.move(l.all[0].id, 2, 0); check("move up", l.all[0].items.map(\.id) == ["b", "a", "c"])
    l.move(l.all[0].id, 0, 3); check("move to the end", l.all[0].items.map(\.id) == ["a", "c", "b"])
    p.go(.lists); type("Empty"); check("new empty playlist opens", l.all.count == 2 && p.mode == .list(l.all[0].id))
    p.go(.lists); choose(1, "Play all"); check("play all", did == "all acb")
    p.go(.list(l.all[1].id)); p.play(1); check("play from the second song", did == "all cb")
    choose(0, "Remove from playlist"); check("remove a song", l.all[1].items.map(\.id) == ["c", "b"])
    p.go(.lists); choose(1, "Rename…"); type("Road"); check("rename", l.all[1].name == "Road")
    check("saved in the file", Playlists(file: file).all.map(\.name) == ["Empty", "Road"])
    p.go(.lists); choose(0, "Delete playlist", "Yes, delete Empty"); check("delete", l.all.map(\.name) == ["Road"])
    p.go(.queue); check("queue shows this song and what follows", p.numberOfRows(in: NSTableView()) == 3)
    p.play(1); check("play from the queue", did == "jump 2")
    choose(2, "Remove from queue"); check("take out of the queue", did == "drop t")
    try? "broken".write(to: file, atomically: true, encoding: .utf8)
    check("a broken file is kept", Playlists(file: file).all.isEmpty && ((try? FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path))?.contains { $0.hasPrefix("adfree-lists-\(getpid()).unreadable") } ?? false))
    print(bad == 0 ? "ALL OK" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
}
// Checks the real queue, on a Pear made for tests (ADFREE_TEST_DIR, ADFREE_TEST_PORT) that is already playing.
if args.contains("--queuetest") {
    guard ProcessInfo.processInfo.environment["ADFREE_TEST_PORT"] != nil else { print("needs a Pear for tests"); exit(1) }
    let e = Engine()
    var bad = 0
    func pause(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func now() -> Engine.Snapshot { var out: Engine.Snapshot?; for _ in 0..<20 where out == nil { e.snapshot { out = $0 }; pause(0.5) }; return out ?? .init() }
    let a = Song(id: "TTGQX0CXlL0", name: "A"), b = Song(id: "zetG0UJtzrY", name: "B"), c = Song(id: "lwz5bMN8jX8", name: "C"), d = Song(id: "K1BQVb1PzWg", name: "D"), g = Song(id: "AbaAxgufFA8", name: "G")
    let names = [a.id: "A", b.id: "B", c.id: "C", d.id: "D", g.id: "G"]
    func check(_ what: String, _ want: String) {
        let s = now(), after = s.queue.dropFirst(s.index).map { names[$0.id] ?? "-" }.joined()
        let ok = after.hasPrefix(want); if !ok { bad += 1 }
        print(ok ? "ok  " : "FAIL", what, after.prefix(12), "wanted", want, "songs", s.queue.count)
    }
    func put(_ s: Song, last: Bool) { var done = false; e.insert(s, last: last) { if !$0 { print("insert said no") }; done = true }; for _ in 0..<60 where !done { pause(0.3) } }
    let start = now(); print("playing \(start.id), queue \(start.queue.count)")
    put(a, last: true); check("add to queue", "-A")
    put(b, last: true); check("add another", "-AB")
    put(c, last: false); check("play next", "-CAB")
    put(c, last: true); check("moved, not doubled", "-ABC")
    e.remove(b); pause(2); check("take out", "-AC")
    var done = false; e.play(d) { _ in done = true }; for _ in 0..<60 where !done { pause(0.3) }; pause(3); check("picking a song keeps queued ones", "DAC")
    done = false; e.play(g, atEnd: true) { _ in done = true }; for _ in 0..<60 where !done { pause(0.3) }
    e.append([b, a, c], again: true); pause(9); check("play a playlist", "GBAC")
    print(bad == 0 ? "ALL OK" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
}
let player = Player()
if args.count == 3, args[1] == "--icon" {
    let img = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { _ in
        let p = NSBezierPath(roundedRect: NSRect(x: 50, y: 50, width: 412, height: 412), xRadius: 92, yRadius: 92)
        NSGradient(starting: NSColor(red: 0.96, green: 0.55, blue: 0.14, alpha: 1), ending: NSColor(red: 0.76, green: 0.13, blue: 0.24, alpha: 1))!.draw(in: p, angle: -90)
        let c = NSImage.SymbolConfiguration(pointSize: 210, weight: .semibold).applying(.init(paletteColors: [.white]))
        let n = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)!.withSymbolConfiguration(c)!
        n.draw(in: NSRect(x: 256 - n.size.width / 2, y: 256 - n.size.height / 2, width: n.size.width, height: n.size.height))
        return true
    }
    let v = NSImageView(frame: NSRect(x: 0, y: 0, width: 512, height: 512))
    v.image = img
    png(v, args[2])
    exit(0)
}
if args.count == 3, args[1] == "--deck" {
    let d = Deck(), l = [("Moti Veraana", "Amit Trivedi & Osman Mir"), ("Alaakaa Loova", "Sai Abhyankkar, Chandra Bose"), ("Shri Krishna Govind Hare Murari", "Jubin Nautiyal"), ("Shiv Kailasho Ke Vasi", "Anupam Amod, Raahi & Traditional"), ("Kabira Encore", "Best Of Arijit Singh"), ("Jaan Nisaar (Arijit)", "Kedarnath"), ("Saudebazi (Encore)", "Aakrosh"), ("Qaafirana", "Kedarnath"), ("Ram Stuti", "Mohit Chauhan"), ("Tum Prem Ho (Reprise)", "Mohit Lalwani")]
    d.info = { Deck.Info(heading: "NOW PLAYING", title: "Naatu Naatu", next: "Up next: Buttabomma", on: true, active: true, songs: l.map { Found(song: Song(id: $0.0, name: $0.0), detail: $0.1) }, login: true, version: "3.0") }
    d.addTo = { NSMenu() }; d.played = { NSMenu() }
    d.update(force: true)
    d.press(4, "")
    d.panel.contentView!.layoutSubtreeIfNeeded()
    png(d.panel.contentView!, args[2])
    print(d.text)
    exit(0)
}
if args.count == 3, args[1] == "--popup" {
    let p = Popup(target: player, skip: #selector(Player.skip), pause: #selector(Player.toggle), stop: #selector(Player.stop), search: #selector(Player.openSearch))
    p.title.stringValue = "Baraat Beat"; p.next.stringValue = "Up next: Gogulu Gogulu"
    p.panel.contentView!.layoutSubtreeIfNeeded()
    png(p.panel.contentView!, args[2])
    exit(0)
}
// Presses every control from a fresh start and logs the results.
if args.contains("--fulltest") {
    func at(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
    func note(_ s: String) { log("TEST \(s): \(player.song.name) \(player.state) at \(Int(player.position)) s, next \(player.nextName), front app \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")") }
    func menu() { player.deck.update(force: true); log("TEST menu: " + player.deck.text) }
    at(16) { note("after opening"); menu(); player.skip() }
    at(24) { note("after skip"); player.previous() }
    at(32) { note("after previous"); player.toggle() }
    at(37) { note("after pause"); player.toggle() }
    at(42) { note("after resume"); player.stop() }
    at(48) { note("after stop"); menu(); player.toggle() }
    at(62) { note("after Play"); player.playIdeas() }
    at(85) { note("after Play all"); log("TEST queue: " + player.queue.map { $0.name }.joined(separator: ", ")) }
}
// Checks the popup's X and the menu without changing what is playing.
if args.contains("--uitest") {
    DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
        for (n, i) in [("main", player.menuItem!)] {
            let w = i.button?.window
            log("UITEST \(n) icon: x \(Int(w?.frame.minX ?? -1)), shown \(w?.occlusionState.contains(.visible) ?? false)")
        }
        player.announce()
        log("UITEST popup visible: \(player.popup.panel.isVisible)")
        player.popup.xmark.performClick(nil)
        log("UITEST after X: popup visible \(player.popup.panel.isVisible), music \(player.state)")
        player.deck.update(force: true)
        log("UITEST menu: " + player.deck.text)
    }
}
if args.count == 3, args[1] == "--searchbox" {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("adfree-shot-\(getpid()).json")
    let l = Playlists(file: file)
    let car = l.make("Car songs"); l.make("Morning")
    for (i, n) in [("a", "Naatu Naatu"), ("b", "Buttabomma"), ("c", "Samajavaragamana")] { l.add(Found(song: Song(id: i, name: n), detail: "Telugu"), to: car) }
    l.delete(l.all[0].id); l.make("Morning")
    l.move(car, 0, 0)
    let p = SearchPanel(lists: l)
    p.field.stringValue = "Naatu Naatu"; p.status.stringValue = "Click a song to play it"
    p.set([Found(song: Song(id: "a", name: "Naatu Naatu"), detail: "Rahul Sipligunj & Kaala Bhairava • Rrr • 3:35"), Found(song: Song(id: "b", name: "Naatu Saruku"), detail: "Ranjith & Malathi • Soorya • 4:34")])
    func shot(_ n: String) { p.panel.contentView!.layoutSubtreeIfNeeded(); png(p.panel.contentView!, args[2].replacingOccurrences(of: ".png", with: n + ".png")) }
    shot("")
    p.queue = { ([Song(id: "a", name: "Naatu Naatu"), Song(id: "b", name: "Buttabomma"), Song(id: "c", name: "Samajavaragamana")], 0) }
    p.go(.queue); shot("-queue")
    p.go(.lists); shot("-lists")
    if let l = p.lists.all.first { p.go(.list(l.id)); shot("-list") }
    exit(0)
}
// Searches and plays while music is on, then again from stopped.
if args.contains("--searchtest") {
    func at(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
    func note(_ s: String) { log("SEARCHTEST \(s): \(player.song.name) \(player.state) at \(Int(player.position)) s, front app \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")") }
    func ask(_ q: String) { player.openSearch(); player.search.field.stringValue = q; log("SEARCHTEST box takes typing: \(player.search.panel.isKeyWindow)"); player.search.search() }
    func got() { log("SEARCHTEST \(player.search.status.stringValue): " + player.search.results.prefix(3).map { "\($0.song.name) [\($0.detail)]" }.joined(separator: "; ")) }
    at(8) { note("before"); ask("Naatu Naatu") }
    at(12) { got(); player.search.play(0) }
    at(22) { note("10 s after pick"); player.stop() }
    at(26) { ask("samajavaragamana") }
    at(46) { got(); note("searched while stopped"); player.search.play(0) }
    at(70) { note("24 s after pick from stopped") }
}
// Turns "Open at login" on, then exits.
if args.contains("--login-on") {
    do { try SMAppService.mainApp.register() } catch { print("error: \(error)") }
    print("open at login:", SMAppService.mainApp.status == .enabled ? "on" : "not on (status \(SMAppService.mainApp.status.rawValue))")
    exit(0)
}
// Opens the menu and search box lists, then clicks the first suggestion.
if args.contains("--pickideatest") {
    func at(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
    at(12) {
        player.deck.update(force: true)
        log("IDEATEST menu: " + player.deck.text)
        player.openSearch()
        log("IDEATEST search box shows \(player.search.results.count) ideas: \(player.search.status.stringValue)")
        player.search.cancel()
    }
    at(50) {
        let f = player.taste.songs[0]
        log("IDEATEST clicking \(f.song.name)")
        player.act(.song(f))
    }
    at(62) {
        log("IDEATEST 12 s later: \(player.song.name) \(player.state) at \(Int(player.position)) s, list has \(player.taste.songs.count), still lists it: \(player.taste.songs.contains { $0.song.id == player.song.id })")
    }
}
// Changes its mind several times while starting. Only the last song should play.
if args.contains("--hurrytest") {
    func at(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
    at(1) { player.skip() }
    at(1.5) { player.play(found: Song(id: "AbaAxgufFA8", name: "Naatu Naatu")) }
    at(4) { player.play(found: Song(id: "peLhDdjKUWU", name: "Samajavaragamana")) }
    at(24) { log("HURRYTEST wanted Samajavaragamana, got \(player.song.name) \(player.state) at \(Int(player.position)) s") }
}
// Makes the list longer and longer, from a copy of the listening file. Plays nothing.
if args.count == 3, args[1] == "--endlesstest" {
    let t = Taste(file: URL(fileURLWithPath: args[2]))
    var bad = 0
    func settle() { let end = Date().addingTimeInterval(14); while Date() < end, t.loading { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) } }
    func check(_ what: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", what); if !ok { bad += 1 } }
    let heard = Set(t.store.heard.map { Taste.key($0.name) })
    t.renew(); settle(); check("starts with \(t.store.list.count)", t.store.list.count == 20)
    for _ in 1...5 {
        let before = t.store.list.map(\.key)
        t.more(); settle()
        let now = t.store.list.map(\.key)
        check("more: \(before.count) -> \(now.count), different \(Set(now).count), heard before \(heard.intersection(now).count)", now.count >= before.count + 10 && Set(now).count == now.count && heard.isDisjoint(with: now) && now.starts(with: before))
    }
    let old = Set(t.store.list.map(\.key))
    t.renew(); settle(); check("reload: \(t.store.list.count), seen before \(old.intersection(t.store.list.map(\.key)).count)", t.store.list.count == 20 && old.isDisjoint(with: t.store.list.map(\.key)))
    print(t.store.list.prefix(8).map(\.name).joined(separator: ", "))
    print(bad == 0 ? "ALL OK" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
}
// Makes several lists from a copy of the listening file and looks for repeats. Plays nothing.
if args.count == 3, args[1] == "--ideatest" {
    let t = Taste(file: URL(fileURLWithPath: args[2]))
    var seen: [String] = t.store.heard.map { Taste.key($0.name) }, round = 0
    t.onChange = {
        guard !t.loading else { return }
        round += 1
        let keys = t.store.list.map { $0.key }
        let again = keys.filter { seen.contains($0) }
        print("list \(round): \(keys.count) songs, repeats: \(again.count) \(again)")
        for p in t.store.list { print("   \(p.name)  [\(p.detail.prefix(60))]") }
        seen += keys
        if round == 4 { exit(0) }
        DispatchQueue.main.async { t.renew() }
    }
    t.renew()
    RunLoop.main.run(until: Date().addingTimeInterval(80))
    print("timed out"); exit(1)
}
app.setActivationPolicy(.accessory)
app.delegate = player
app.run()
