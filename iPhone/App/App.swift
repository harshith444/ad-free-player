import SwiftUI

@main struct AdFreePlayerApp: App {
    @StateObject private var player = Player()
    var body: some Scene {
        WindowGroup {
            Home().environmentObject(player).environmentObject(player.library).environmentObject(player.playlists).environmentObject(player.offline).preferredColorScheme(.dark)
                .background(Under(page: player.page))
                #if DEBUG
                .task { await selfTest(player) }
                #endif
        }
    }
}
/// Puts the hidden page underneath this app's screen as soon as there is a window.
private struct Under: UIViewRepresentable {
    let page: Page
    final class V: UIView { var page: Page?; override func didMoveToWindow() { if let w = window { page?.attach(to: w) } } }
    func makeUIView(context: Context) -> V { let v = V(); v.page = page; v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: V, context: Context) {}
}

#if DEBUG
/// Run with "-healthcheck" by check.sh: does everything the app gets from YouTube still work? Makes no sound.
@MainActor func healthCheck(_ p: Player) async {
    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    func until(_ s: Double, _ ok: () -> Bool) async -> Bool { let end = Date().addingTimeInterval(s); while !ok() { if Date() > end { return false }; await wait(0.25) }; return true }
    func say(_ ok: Bool, _ what: String, _ more: String) { log("HEALTH \(ok ? "ok" : "FAIL") \(what): \(more)") }

    // Searching and suggestions, asked the same way the app does.
    var code = 0, found = 0
    var r = searchRequest("naatu naatu"); r.timeoutInterval = 12; r.httpShouldHandleCookies = false
    if let (d, a) = try? await URLSession.shared.data(for: r) {
        code = (a as? HTTPURLResponse)?.statusCode ?? 0
        found = (try? JSONSerialization.jsonObject(with: d)).map { songs(in: $0).count } ?? 0
    }
    if pretend == "search" { found = 0 }
    if [403, 429].contains(code) { log("HEALTH limited search: YouTube answered \(code)") } else { say(found >= 5, "search", "\(found) songs, answer \(code)") }
    let films = await Finder.albums("pushpa")?.count ?? 0, lists = await Finder.lists("telugu folk songs")?.count ?? 0
    say(films > 0 && lists > 0, "movie and list search", "\(films) movies, \(lists) lists")
    let like: Int = await withCheckedContinuation { c in Taste.similar(to: "AbaAxgufFA8") { c.resume(returning: $0.count) } }
    say(like >= 5, "songs for you", "\(like) songs")
    var inList = 0
    for l in p.library.languages.flatMap({ $0.shelves.first?.lists.prefix(1) ?? [] }) { inList = max(inList, await p.library.songs(in: l)?.count ?? 0) }
    say(inList > 0, "library lists", "\(inList) songs")
    var cover = false
    for id in ["AbaAxgufFA8", "TTGQX0CXlL0"] where !cover { cover = await Covers.get(id) != nil }
    say(cover, "covers", cover ? "loaded" : "no picture")

    // Playing. One song can disappear from YouTube, three at once mean that playing is broken.
    say(await until(30) { p.page.ready }, "player page", p.page.ready ? "found the player" : "the page has no player the app knows")
    let songs = [("AbaAxgufFA8", "Naatu Naatu"), ("TTGQX0CXlL0", "Mr. Perfect"), ("I2MVpRQ4fAw", "Baby Shake Your Body")].map { Item(id: $0.0, name: $0.1, detail: "") }
    var plays = false, tried = 0
    for i in songs.indices where !plays {
        tried += 1
        p.play(songs, at: i)
        plays = await until(28) { p.current?.id == songs[i].id && p.state == .playing && p.time > 4 }
    }
    say(plays, "playing songs", plays ? "\(p.current?.name ?? "") played, try \(tried)" : "none of \(tried) songs started")
    if plays {
        // Playing in the background isn't tried: iOS pauses a muted song there, and this has to be silent.
        let was = p.current?.id
        p.next()
        let on = await until(28) { p.current?.id != was && p.state == .playing && p.time > 2 }
        say(on, "next song", on ? "\(p.current?.name ?? "") played" : "it didn't start")
        let second = p.current?.id
        p.seek(max(0, p.length - 6))
        let after = await until(35) { p.current?.id != second && p.state == .playing && p.time > 1 }
        say(after, "going on by itself", after ? "yes" : "nothing played after the song ended")
        say(p.adsSeen == 0, "ad blocking", p.adsSeen == 0 ? "\(p.ads) taken out" : "ads got through")
    }
    p.pause()
    log("HEALTH done")
}
/// Run with "-offlinetest <file> <not a song>": own file, saved free song, both in the background.
@MainActor func offlineTest(_ p: Player) async {
    func note(_ s: String) { log("TEST \(s): \(p.current?.name ?? "-") / \(p.current?.detail ?? "") \(p.state) at \(Int(p.time))/\(Int(p.length)) s, cover \(p.cover != nil), from \(p.current.flatMap { p.offline.file($0.id) } != nil ? "phone" : "internet")") }
    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    let a = CommandLine.arguments
    await wait(2)
    await p.offline.add([URL(filePath: a[a.count - 2]), URL(filePath: a[a.count - 1])])
    log("TEST added \(p.offline.songs.map(\.name)), message: \(p.offline.message ?? "-")")
    if let f = await p.library.songs(in: Library.free)?.first(where: { $0.free == true }) {
        await p.offline.save(f)
        log("TEST saved free song: \(p.offline.file(f.id) != nil)")
    }
    if let f = await p.library.songs(in: Library.free)?.last(where: { $0.free == true }) {
        let y = Item(id: "TTGQX0CXlL0", name: "Mr. Perfect", detail: "")
        let before = p.playlists[Playlists.liked]?.items ?? []
        p.heart(f); p.heart(y); await wait(9)
        log("TEST liked \(p.playlists[Playlists.liked]!.items.map(\.name)), free one on phone: \(p.offline.file(f.id) != nil), YouTube one on phone: \(p.offline.file(y.id) != nil)")
        p.heart(f); p.heart(y)
        log("TEST unliked: \(p.playlists[Playlists.liked]!.items.count == before.count), file stays: \(p.offline.file(f.id) != nil)")
    }
    p.play(p.offline.songs, at: 0); await wait(14); note("saved free song")
    p.next(); await wait(4); note("own file")
    p.seek(p.length - 3); await wait(7); note("after the end, back to the first")
    #if DEBUG
    p.offline.pretend(online: false)
    p.play([Item(id: "TTGQX0CXlL0", name: "Mr. Perfect", detail: "")], at: 0); await wait(4); note("no internet"); log("TEST message: \(p.problem ?? "-")")
    p.offline.pretend(online: true)
    #endif
    // Looking for a film that isn't in the app, a genre and a year.
    await p.search("sita ramam"); await wait(1)
    log("TEST film search: \(p.films.prefix(3).map(\.name)), \(p.results.count) songs")
    if let f = p.films.first { log("TEST film opened: \(await p.library.songs(in: f)?.prefix(4).map(\.name) ?? [])") }
    await wait(3)
    if let g = await Finder.lists("telugu folk songs") { log("TEST genre: \(g.count) lists, \(g.prefix(3).map(\.name))"); await wait(2); if let one = g.first { log("TEST genre list: \(await p.library.songs(in: one)?.count ?? 0) songs") } } else { log("TEST genre: no answer") }
    if let y = p.library.languages.flatMap(\.shelves).flatMap(\.lists).first(where: { $0.name == "2006" }), let s = await p.library.songs(in: y) { log("TEST year 2006: \(s.count) songs, \(s.prefix(3).map(\.name))"); p.play(s, at: 0); await wait(9); note("song from 2006") } else { log("TEST year 2006: not opened") }
    p.pause(); p.offline.songs.forEach { p.offline.remove($0.id) }
    log("TEST left after deleting: \(p.offline.songs.count)"); log("TEST done")
}
/// Run with "-voicetest <recordings>": voice search with recordings instead of the microphone. Makes no sound.
@MainActor func voiceTest(_ p: Player) async {
    let a = CommandLine.arguments
    for f in a.dropFirst(a.firstIndex(of: "-voicetest")! + 1) {
        var words = ""
        p.listen(URL(filePath: f)) { words = $0 }
        for _ in 0..<120 where p.listening { try? await Task.sleep(for: .milliseconds(250)) }
        await p.search(words)
        log("TEST voice \(URL(filePath: f).lastPathComponent): heard \"\(words)\", first \(p.results.first?.name ?? "-"), \(p.said ?? "")")
    }
    log("TEST done")
}
/// Run with "-endlesstest": the list of songs for you keeps growing, without repeats. Makes no sound.
@MainActor func endlessTest(_ p: Player) async {
    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    for _ in 0..<40 where p.ideas.count < 20 { await wait(0.5) }
    let first = p.ideas
    log("TEST \(first.count == 20 ? "ok  " : "FAIL") starts with \(first.count)")
    for n in 1...5 {
        let before = p.ideas
        p.moreIdeas()
        for _ in 0..<24 where p.ideas.count < before.count + 20 { await wait(0.5) }
        let keys = Set(p.ideas.map { Taste.key($0.name) })
        log("TEST \(p.ideas.count >= before.count + 10 && Array(p.ideas.prefix(before.count)) == before && keys.count == p.ideas.count ? "ok  " : "FAIL") more \(n): \(before.count) -> \(p.ideas.count), different \(keys.count)")
        await wait(1)
    }
    let old = Set(p.ideas.map { Taste.key($0.name) })
    p.renew()
    for _ in 0..<40 where p.ideas.count < 20 { await wait(0.5) }
    log("TEST \(p.ideas.count == 20 && old.isDisjoint(with: p.ideas.map { Taste.key($0.name) }) ? "ok  " : "FAIL") reload: \(p.ideas.count) songs, seen before \(p.ideas.filter { old.contains(Taste.key($0.name)) }.count)")
    log("TEST done")
}
/// Run with "-searchtest <words> <words>…": what the search finds. Makes no sound.
@MainActor func searchTest(_ p: Player) async {
    let a = CommandLine.arguments
    try? await Task.sleep(for: .seconds(2))
    for q in a.dropFirst(a.firstIndex(of: "-searchtest")! + 1) {
        let began = Date()
        await p.search(q)
        log("TEST === \(q): \(p.mixed ?? "a name")\(p.singer.map { ", singer \($0.name)" } ?? ""), \(p.results.count) songs, \(String(format: "%.1f", Date().timeIntervalSince(began))) s, \(p.note)")
        log("TEST songs: " + p.results.prefix(14).map { "\($0.name) [\($0.singer)]" }.joined(separator: " | "))
        log("TEST films: " + p.films.prefix(7).map(\.name).joined(separator: " | "))
        log("TEST lists: " + p.lists.prefix(10).map { "\($0.name) {\($0.by ?? "")}" }.joined(separator: " | "))
        try? await Task.sleep(for: .milliseconds(500))
        log("TEST offers: " + p.offers.joined(separator: " | "))
    }
    log("TEST done")
}
/// Run with "-makemodes <seconds>": looks for the songs of every mode, with a pause in between, and writes modes.json.
@MainActor func makeModes(_ p: Player) async {
    let pause = Double(CommandLine.arguments.last ?? "") ?? 45
    let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("modes.json")
    var out = (try? JSONDecoder().decode([String: ModeSongs.Kept].self, from: Data(contentsOf: file))) ?? [:]
    for m in Mode.all { for t in ["Telugu", "Hindi"] where out["\(m.ask) \(t)"] == nil {
        let s = await ModeSongs.look(m, t, p.library)
        log("TEST mode \(m.ask) \(t): \(s?.count ?? 0) songs: " + (s ?? []).prefix(12).map { "\($0.name) [\($0.singer)]" }.joined(separator: " | "))
        if s == nil, Blend.busy { log("TEST YouTube is busy, stopping"); log("TEST done"); return }
        if let s { out["\(m.ask) \(t)"] = .init(made: Date(), songs: s); try? JSONEncoder().encode(out).write(to: file) }
        try? await Task.sleep(for: .seconds(pause))
    } }
    log("TEST done")
}
/// Run with "-queuetest": the order of the queue. Makes no sound.
@MainActor func queueTest(_ p: Player) async {
    p.page.make()
    await p.page.web.setAllMediaPlaybackSuspended(true)
    func item(_ i: Int) -> Item { let s = Library.films.flatMap(\.items)[i]; return Item(id: s.id, name: "S\(i)", detail: "") }
    func order() -> String { p.queue.dropFirst(p.index).map(\.name).joined(separator: " ") }
    func check(_ what: String, _ want: String) { log("TEST \(order().hasPrefix(want) ? "ok  " : "FAIL") \(what): \(order().prefix(60)) (wanted \(want))") }
    let saved = p.current?.name ?? "-"
    p.addToQueue(item(30)); log("TEST \((p.current?.name ?? "-") == saved && p.state == .stopped && p.queue.contains { $0.id == item(30).id } ? "ok  " : "FAIL") add with nothing playing: \(p.state), \(order().prefix(40))")
    for s in p.queue.dropFirst(p.index + 1) { p.unqueue(s) }   // what an earlier test left
    p.play([item(0), item(1), item(2)], at: 0); check("list", "S0 S1 S2")
    p.addToQueue(item(10)); check("add to queue", "S0 S10 S1 S2")
    p.addToQueue(item(11)); check("add another", "S0 S10 S11 S1 S2")
    p.playNext(item(12)); check("play next", "S0 S12 S10 S11 S1 S2")
    p.addToQueue(item(12)); check("same song is moved, not doubled", "S0 S10 S11 S12 S1 S2")
    p.addToQueue(item(0)); check("song that is playing", "S0 S10 S11 S12 S1 S2")
    p.unqueue(item(11)); check("take out", "S0 S10 S12 S1 S2")
    p.next(); check("next", "S10 S12 S1 S2")
    p.play([item(20), item(21), item(12)], at: 1); check("another list keeps queued songs", "S21 S12")
    log("TEST message: \(p.said ?? "-"), songs twice: \(p.queue.count - Set(p.queue.map(\.id)).count)")
    p.pause(); log("TEST done")
}
/// Run with "-radiotest": radio, a free song, playlists, then YouTube again, without searching.
@MainActor func radioTest(_ p: Player) async {
    func note(_ s: String) { log("TEST \(s): \(p.current?.name ?? "-") \(p.state) at \(Int(p.time))/\(Int(p.length)) s, app \(["open", "closing", "in background"][UIApplication.shared.applicationState.rawValue])") }
    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    await wait(3)
    if !CommandLine.arguments.contains("-short") { for (l, r) in p.library.radio.sorted(by: { $0.key > $1.key }) { p.play(r, at: 0); await wait(7); note("\(l) radio") }
    p.next(); await wait(7); note("next station")
    if let t = p.library.radio["Telugu"] { for i in t.indices { p.play(t, at: i); for _ in 0..<12 where p.state != .playing { await wait(1) }; await wait(1); note("Telugu \(i + 1)") } } }
    p.pause(); await wait(1); note("pause"); p.resume(); await wait(5); note("resume")
    if let f = await p.library.songs(in: Library.free), let one = f.first, let film = Library.films.first(where: { $0.list.name == "Arya 2" }) {
        let id = p.playlists.make("Test", [one, film.items[0], film.items[1]])
        p.playlists.toggle(film.items[1], in: id); p.playlists.toggle(film.items[2], in: id)
        log("TEST playlist: \(p.playlists[id]!.items.map(\.name))")
        p.play(p.playlists[id]!.items, at: 0); await wait(7); note("free song in playlist")
        p.seek(p.length - 4); await wait(5); for _ in 0..<45 where p.state != .playing { await wait(1) }; await wait(4); note("free song ended, YouTube song next")
        p.seek(p.length - 4); await wait(9); note("next YouTube song")
        p.playlists.delete(id)
    }
    // Three songs that don't exist: the app has to go on with radio by itself.
    p.play((1...4).map { Item(id: "nosuchsong\($0)", name: "Missing \($0)", detail: "Nobody") }, at: 0)
    for _ in 0..<75 where p.current?.radio != true || p.state != .playing { await wait(1) }
    note("YouTube broken"); log("TEST message: \(p.problem ?? "-")")
    p.pause(); log("TEST done")
}
/// Run with "-selftest": plays, then changes songs by itself, writing what happens to the log.
@MainActor private func selfTest(_ p: Player) async {
    if checking { await healthCheck(p); return }
    if CommandLine.arguments.contains("-makemodes") { await makeModes(p); return }
    if CommandLine.arguments.contains("-searchtest") { await searchTest(p); return }
    if CommandLine.arguments.contains("-endlesstest") { await endlessTest(p); return }
    if CommandLine.arguments.contains("-voicetest") { await voiceTest(p); return }
    if CommandLine.arguments.contains("-queuetest") { await queueTest(p); return }
    if CommandLine.arguments.contains("-offlinetest") { await offlineTest(p); return }
    if CommandLine.arguments.contains("-radiotest") { await radioTest(p); return }
    guard CommandLine.arguments.contains("-selftest") else { return }
    func note(_ s: String) { log("TEST \(s): \(p.current?.name ?? "-") \(p.state) at \(Int(p.time))/\(Int(p.length)) s, app \(["open", "closing", "in background"][UIApplication.shared.applicationState.rawValue]), ads removed \(p.ads)") }
    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    await wait(5)
    log("TEST ten: " + p.ideas.map { "\($0.name) [\($0.detail)]" }.joined(separator: " | "))
    p.renew(); await wait(6)
    log("TEST ten more: " + p.ideas.map { "\($0.name) [\($0.detail)]" }.joined(separator: " | "))
    for l in p.library.languages { if let a = l.shelves.first?.lists.first { log("TEST \(l.language) list \(a.name): \(await p.library.songs(in: a)?.count ?? -1) songs") } }
    await p.search("srilatha idupu kayitham")
    log("TEST search: \(p.results.count) songs, first \(p.results.first?.name ?? "-")")
    guard let f = p.results.first else { return }
    p.play(found: f); await wait(6); note("picked")
    await wait(9); note("after leaving")
    p.next(); await wait(5); note("next")
    p.seek(p.length - 5); await wait(12); note("song ended by itself")
    p.pause(); await wait(2); note("pause"); p.resume(); await wait(3); note("resume")
    p.previous(); await wait(4); note("previous")
    log("TEST done")
}
#endif
