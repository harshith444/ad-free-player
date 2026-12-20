import AppKit
import ServiceManagement

func png(_ v: NSView, _ path: String) {
    let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: r)
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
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
    func menu() { let m = player.menuItem.menu!; player.menuNeedsUpdate(m); log("TEST menu: " + m.items.map { $0.isSeparatorItem ? "--" : $0.title }.joined(separator: " | ")) }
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
        player.menuNeedsUpdate(player.menuItem.menu!)
        log("UITEST menu: " + player.menuItem.menu!.items.map { $0.isSeparatorItem ? "--" : $0.title }.joined(separator: " | "))
    }
}
if args.count == 3, args[1] == "--searchbox" {
    let p = SearchPanel()
    p.field.stringValue = "Naatu Naatu"; p.status.stringValue = "Click a song to play it"
    p.set([Found(song: Song(id: "a", name: "Naatu Naatu"), detail: "Rahul Sipligunj & Kaala Bhairava • Rrr • 3:35"), Found(song: Song(id: "b", name: "Naatu Saruku"), detail: "Ranjith & Malathi • Soorya • 4:34")])
    p.panel.contentView!.layoutSubtreeIfNeeded()
    png(p.panel.contentView!, args[2])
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
        let m = player.menuItem.menu!
        player.menuNeedsUpdate(m)
        log("IDEATEST menu: " + m.items.map { $0.isSeparatorItem ? "--" : $0.title }.joined(separator: " | "))
        player.openSearch()
        log("IDEATEST search box shows \(player.search.results.count) ideas: \(player.search.status.stringValue)")
        player.search.cancel()
    }
    at(50) {
        let m = player.menuItem.menu!
        player.menuNeedsUpdate(m)
        let i = m.items.first { $0.action == #selector(Player.pickIdea(_:)) }!
        log("IDEATEST clicking \(i.title)")
        NSApp.sendAction(i.action!, to: i.target, from: i)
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
