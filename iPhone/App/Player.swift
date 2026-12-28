import SwiftUI
import AVFoundation

struct Item: Identifiable, Codable, Equatable {
    var id: String, name: String, detail: String
    /// Only for radio and free songs, which don't come from YouTube.
    var url: String?, art: String?
    /// The artist lets people download it.
    var free: Bool?
    var radio: Bool { id.hasPrefix("radio:") }
    var stream: Bool { url != nil }
    init(_ f: Found) { id = f.song.id; name = f.song.name; detail = f.detail }
    init(id: String, name: String, detail: String, url: String? = nil, art: String? = nil, free: Bool? = nil) { self.id = id; self.name = name; self.detail = detail; self.url = url; self.art = art; self.free = free }
    var song: Song { Song(id: id, name: name) }
    /// The first singer, to learn who is liked. Search says "singer • film • 3:40", ideas say "film • singer".
    var singer: String {
        let parts = detail.components(separatedBy: " • ").filter { !$0.isEmpty }
        let timed = parts.last?.range(of: #"^\d+:\d\d"#, options: .regularExpression) != nil
        return (timed ? parts.first : parts.last)?.components(separatedBy: CharacterSet(charactersIn: ",&")).first?.trimmingCharacters(in: .whitespaces) ?? ""
    }
    /// "Suresh Bobbili • Srilatha • 4:03" without the length.
    var artist: String { detail.components(separatedBy: " • ").filter { $0.range(of: #"^\d+:\d\d"#, options: .regularExpression) == nil }.prefix(2).joined(separator: " • ") }
}

@MainActor final class Player: ObservableObject {
    enum State { case stopped, loading, playing, paused }
    @Published private(set) var state = State.stopped
    @Published private(set) var queue: [Item] = []
    @Published private(set) var index = 0
    @Published private(set) var time = 0.0
    @Published private(set) var length = 0.0
    @Published private(set) var cover: UIImage?
    @Published private(set) var colour = Color(red: 0.62, green: 0.16, blue: 0.13)
    @Published private(set) var ideas: [Item] = []
    @Published private(set) var recent: [Item] = []
    @Published private(set) var finding = false
    @Published var problem: String?
    /// A short line after something was queued.
    @Published var said: String?
    private var mine = Saved<Set<String>>("mine", [])
    /// The song being put in a playlist.
    @Published var adding: Item?

    /// The song a radio station says it is playing.
    @Published private(set) var onAir: String?
    let page = Page(), taste = Taste(), library = Library(), playlists = Playlists(), offline = Offline(), stream = Stream()
    var current: Item? { queue.indices.contains(index) ? queue[index] : nil }
    private var heard = 0.0, counted = false, asked = Date.distantPast, moved = Date.distantPast, since = Date.distantPast, tries = 0, failures = 0
    private(set) var ads = 0
    private var filling = false, begun = Date()
    private var starters = Saved<[String: [Item]]>("starters", [:]), offered = Saved<[String]>("offered", []), singers = Saved<[String: Double]>("singers", [:])
    private(set) var tick = Page.Tick()

    init() {
        if let d = UserDefaults.standard.data(forKey: "queue"), let q = try? JSONDecoder().decode([Item].self, from: d), !q.isEmpty {
            queue = q
            index = min(UserDefaults.standard.integer(forKey: "index"), q.count - 1)
        }
        page.onReady = { [weak self] in self?.pageReady() }
        page.onTick = { [weak self] in self?.got($0) }
        page.onEnded = { [weak self] in self?.ended(next: $0) }
        page.onCommand = { [weak self] in self?.command($0, $1) }
        page.onLost = { [weak self] in
            guard let self else { return }
            if self.state == .stopped { self.warmUp() } else { self.begin(at: self.time, playing: self.state != .paused) }
        }
        stream.onTime = { [weak self] t, d in self?.streamed(t, d) }
        stream.onEnd = { [weak self] in self?.next() }
        stream.onFail = { [weak self] in self?.stuck() }
        stream.onPause = { [weak self] in guard let self, self.state == .playing else { return }; self.state = .paused; log("paused by the phone") }
        stream.onTitle = { [weak self] in guard let self, self.current?.radio == true, self.onAir != $0 else { return }; self.onAir = $0; log("on air: \($0)"); self.dress() }
        stream.onCommand = { [weak self] in self?.command($0, $1) }
        taste.onChange = { [weak self] in self?.refresh() }
        refresh()
        taste.startUp()
        recommend()
        dress()
        warmUp()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.watch() } }
    }
    private func recommend(force: Bool = false) { Task { await library.recommend(from: taste, singers: singers.value, force: force) } }
    /// Playing a song through, picking it and skipping it change how much its singer counts.
    private func like(_ i: Item, _ by: Double) { guard !i.singer.isEmpty else { return }; singers.value[i.singer] = max(-4, min(8, (singers.value[i.singer] ?? 0) + by)) }
    /// The heart: into "Liked songs", counts for the taste, and onto the phone when the artist allows that.
    func heart(_ i: Item) {
        guard !i.radio else { return }
        let now = playlists.like(i)
        log("\(now ? "liked" : "not liked any more"): \(i.name)")
        if !i.stream { like(i, now ? 2 : -2) }
        if now, i.free == true, offline.file(i.id) == nil { Task { await offline.save(i) } }
    }
    /// Loads the page quietly, so the first song starts quickly.
    private func warmUp() { page.open([current, ideas.first].compactMap { $0 }.first { !$0.stream }?.id ?? "I2MVpRQ4fAw") }
    private func refresh() {
        mix()
        finding = taste.loading || filling
        recent = taste.store.heard.suffix(12).reversed().map { Item(id: $0.id, name: $0.name, detail: "") }
        if state != .stopped { lineUp() }
    }

    // MARK: For you

    /// Until 60 songs have been listened to, every ten are 7 Telugu, 2 Hindi and 1 English.
    /// The Telugu ones come from what was played, if anything was. After that, all of them follow the listening.
    private static let share = [("Telugu", 14), ("Hindi", 4), ("English", 2)]
    private static let order = ["Telugu", "Telugu", "Hindi", "Telugu", "Telugu", "English", "Telugu", "Hindi", "Telugu", "Telugu"]
    private var wanted = Taste.size, grew = Date.distantPast
    private var dry: Set<String> = []      // languages with nothing new left
    private var gone: Set<String> = []     // songs from before the reload symbol was pressed
    /// Makes the list longer. What is on screen stays where it is.
    private func mix() {
        let own = taste.songs.map(Item.init).filter { !gone.contains(Taste.key($0.name)) }
        guard taste.store.heard.count < 60 else { ideas = own; return }
        let heard = Set(taste.store.heard.map { Taste.key($0.name) })
        var out = ideas.filter { !heard.contains(Taste.key($0.name)) }
        var seen = gone.union(out.map { Taste.key($0.name) })
        var pool = starters.value.mapValues { $0.filter { !heard.contains(Taste.key($0.name)) } }
        if pool != starters.value { starters.value = pool }
        pool["Telugu"] = own + (pool["Telugu"] ?? [])
        pool = pool.mapValues { $0.filter { !seen.contains(Taste.key($0.name)) } }
        while out.count < wanted {
            // A language that has run out is left out; one that is being looked for is waited for.
            var l = Player.order[out.count % 10]
            if pool[l, default: []].isEmpty, dry.contains(l) { l = Player.share.map(\.0).first { !pool[$0, default: []].isEmpty } ?? l }
            guard let i = pool[l]?.first else { break }
            pool[l]!.removeFirst()
            if seen.insert(Taste.key(i.name)).inserted { out.append(i) }
        }
        if out != ideas { ideas = out }
        let short = Player.share.filter { l, n in (pool[l]?.count ?? 0) < n && !dry.contains(l) }.map(\.0)
        if !short.isEmpty { fill(short) }
    }
    /// Called near the end of the list, so it never ends.
    func moreIdeas() {
        wanted = max(wanted, ideas.count + Taste.size)
        // Songs are on their way already: the list grows when they are here.
        guard !taste.loading, !filling, Date().timeIntervalSince(grew) > 1 else { return }
        grew = Date()
        dry = []
        taste.more()
        refresh()
    }
    /// Picks songs from the library's newest and biggest lists, never the same one twice.
    private func fill(_ languages: [String]) {
        guard !filling else { return }
        filling = true
        Task {
            var got = 0
            for l in languages {
                let before = got
                let used = Set(offered.value + taste.store.heard.map { Taste.key($0.name) })
                let shelves = library.languages.first { $0.language == l }?.shelves ?? []
                // For Telugu, one of the lists is any year since 2000.
                let year = shelves.first { $0.name == "By year" }?.lists.randomElement()
                let hits = shelves.first?.lists.prefix(6).shuffled() ?? []
                for list in (year.map { [$0] } ?? []) + hits.prefix(year == nil ? 3 : 2) {
                    let new = (await library.songs(in: list) ?? []).filter { !used.contains(Taste.key($0.name)) }.shuffled().prefix(5)
                    let have = Set((starters.value[l] ?? []).map(\.id))
                    let add = new.filter { !have.contains($0.id) }
                    starters.value[l, default: []] += add
                    got += add.count
                }
                if got == before { dry.insert(l) }
                offered.value = Array((offered.value + (starters.value[l] ?? []).map { Taste.key($0.name) }).suffix(2000))
            }
            filling = false
            refresh()
        }
    }

    // MARK: Choosing songs

    func play(_ list: [Item], at i: Int, chosen: Bool = false) {
        guard list.indices.contains(i) else { return }
        countSkip()
        // Queued songs aren't lost when another song or list is started: they come right after it.
        let keep = waiting.filter { $0.id != list[i].id }, ids = Set(keep.map(\.id))
        queue = list.prefix(i + 1).filter { !ids.contains($0.id) } + keep + list.dropFirst(i + 1).filter { !ids.contains($0.id) }
        index = queue.firstIndex { $0.id == list[i].id } ?? 0
        mine.value = ids
        begin()
        if chosen, !list[i].stream { like(list[i], 0.5); taste.picked(list[i].song) }
    }
    /// A song from search: plays now, then goes on with suggestions.
    func play(found: Item) { play([found], at: 0, chosen: true) }
    func jump(to i: Int) { guard queue.indices.contains(i), i != index else { return }; countSkip(); index = i; begin() }
    func next() {
        countSkip()
        lineUp()
        guard index + 1 < queue.count else { if !queue.isEmpty { index = 0; begin() }; return }
        index += 1
        begin()
    }
    func previous() {
        if time > 4 || index == 0 { seek(0); if state == .paused { resume() }; return }
        index -= 1
        begin()
    }
    func toggle() {
        switch state {
        case .playing, .loading: pause()
        case .paused: resume()
        case .stopped: if current != nil { begin() } else if !ideas.isEmpty { play(ideas, at: 0) }
        }
    }
    /// Puts a song right after this one.
    func playNext(_ s: Item) {
        // Also when nothing plays: the queue from last time is still there.
        guard current != nil else { play([s], at: 0, chosen: true); return }
        if let i = queue.firstIndex(where: { $0.id == s.id }) { if i == index { return }; queue.remove(at: i); if i < index { index -= 1 } }
        queue.insert(s, at: index + 1)
        mine.value.insert(s.id)
        lineUp(); remember()
        said = "Plays next: \(s.name)"; log("play next: \(s.name)")
    }
    /// Puts a song after the others the user queued, and before the rest of the list and the suggestions.
    func addToQueue(_ s: Item) {
        // Also when nothing plays: the queue from last time is still there.
        guard current != nil else { play([s], at: 0, chosen: true); return }
        if let i = queue.firstIndex(where: { $0.id == s.id }) { if i == index { return }; queue.remove(at: i); if i < index { index -= 1 } }
        var to = index + 1
        while to < queue.count, mine.value.contains(queue[to].id) { to += 1 }
        queue.insert(s, at: to)
        mine.value.insert(s.id)
        lineUp(); remember()
        said = "Added to queue: \(s.name)"; log("queued: \(s.name), place \(to - index)")
    }
    /// Takes a song that hasn't played yet out of the queue.
    func unqueue(_ s: Item) {
        guard let i = queue.lastIndex(where: { $0.id == s.id }), i > index else { return }
        queue.remove(at: i); mine.value.remove(s.id)
        lineUp(); remember()
        said = "Out of the queue: \(s.name)"
    }
    /// Songs the user queued that are still to come.
    private var waiting: [Item] { queue.dropFirst(index + 1).filter { mine.value.contains($0.id) } }
    func pause() { if stream.on { stream.pause() } else { page.call("pause") }; state = .paused; log("paused") }
    func resume() {
        if let c = current, c.stream {
            // Radio goes on live, not from where it stopped.
            guard stream.on, !c.radio else { begin(at: c.radio ? 0 : time); return }
            wake(); moved = Date(); state = .playing; stream.resume(); log("resumed"); return
        }
        guard page.ready, tick.id == current?.id else { begin(at: time); return }
        wake(); asked = Date(); moved = Date(); state = .playing; page.call("resume"); log("resumed")
    }
    func seek(_ t: Double) {
        if current?.radio == true { return }
        time = t
        if stream.on { stream.seek(t); dress(); return }
        page.call("seek", t) }
    func renew() {
        // Drop what is on screen, so different songs come up.
        let old = Set(ideas.map(\.id))
        starters.value = starters.value.mapValues { $0.filter { !old.contains($0.id) } }
        gone.formUnion(ideas.map { Taste.key($0.name) })
        ideas = []; wanted = Taste.size; dry = []
        taste.renew(); recommend(force: true)
    }

    // MARK: Playing

    private func wake() {
        do { try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio); try AVAudioSession.sharedInstance().setActive(true) }
        catch { log("audio: \(error.localizedDescription)") }
    }
    private func begin(at t: Double = 0, playing: Bool = true) {
        guard let c = current else { return }
        problem = nil
        if mine.value.contains(c.id) { mine.value.remove(c.id) }
        fresh(at: t)
        let kept = offline.file(c.id)
        if playing, kept == nil, !offline.online, goOffline() { return }
        if let u = kept ?? c.url.flatMap(URL.init) {
            guard playing else { state = .paused; return }
            page.call("pause")
            wake()
            state = .loading; begun = Date()
            log("start \(c.name) [\(c.id)]")
            stream.play(u, from: t)
            dress()
            return
        }
        stream.stop()
        guard playing else { state = .paused; page.open(c.id); return }
        wake()
        state = .loading; begun = Date()
        log("start \(c.name) [\(c.id)]")
        if page.ready { page.call("start", c.id, t) } else { page.open(c.id) }   // pageReady() starts it
    }
    /// No internet: play what is on the phone.
    private func goOffline() -> Bool {
        let s = offline.songs
        guard !s.isEmpty else { return false }
        log("no internet, going to offline songs")
        counted = true
        play(s, at: 0)
        problem = "No internet, so here are your offline songs."
        return true
    }
    private func fresh(at t: Double) {
        tick = Page.Tick()
        onAir = nil
        time = t; length = 0; heard = 0; counted = false; asked = Date(); moved = Date(); since = Date(); tries = 0
        dress(); lineUp(); remember()
    }
    private func pageReady() {
        log("page ready")
        dress(); lineUp()
        if state == .loading, let c = current, !c.stream { page.call("start", c.id, time) }
    }
    /// Makes sure there is always a next song, and tells the page which.
    private func lineUp() {
        guard let c = current else { return }
        if index + 1 >= queue.count, !c.radio, offline.file(c.id) == nil {
            let have = Set(queue.map { Taste.key($0.name) })
            if let n = ideas.first(where: { !have.contains(Taste.key($0.name)) }) { queue.append(n); remember() }
            // Played nearly to the end of the list: make it longer.
            if ideas.filter({ !have.contains(Taste.key($0.name)) }).count < 4 { DispatchQueue.main.async { [weak self] in self?.moreIdeas() } }
        }
        page.call("next", index + 1 < queue.count && !queue[index + 1].stream ? queue[index + 1].id : NSNull())
    }
    private func remember() {
        // Only the last few played songs are kept, so the list can't grow forever.
        if index > 50 { queue.removeFirst(index - 50); index = 50 }
        UserDefaults.standard.set(try? JSONEncoder().encode(queue), forKey: "queue")
        UserDefaults.standard.set(index, forKey: "index")
    }
    /// Cover, colour, and what the lock screen and car show.
    private func dress() {
        guard let c = current else { return }
        func show(_ art: UIImage?) {
            if c.stream { stream.about(onAir ?? c.name, onAir == nil ? c.artist : c.name, art, live: c.radio, length: length, time: time); return }
            let small = art?.preparingThumbnail(of: CGSize(width: 512, height: 512))?.jpegData(compressionQuality: 0.8)
            page.call("about", c.name, c.artist, small.map { "data:image/jpeg;base64," + $0.base64EncodedString() } ?? "")
        }
        func paint(_ i: UIImage) { withAnimation(.easeInOut(duration: 0.6)) { cover = i; colour = Color(Covers.colour(i)) } }
        if c.radio { if let i = StationTile.picture(c.name) { cover = i; colour = StationTile.colour(c.name).mix(with: ink, by: 0.2); show(i) }; return }
        Covers.know(c)
        if let i = Covers.ready(c.id) { paint(i); show(i); return }
        show(nil)
        Task { if let i = await Covers.get(c.id), current?.id == c.id { paint(i); show(i) } }
    }

    // MARK: What the page says

    private func got(_ t: Page.Tick) {
        guard let c = current, !c.stream, t.id == c.id else { return }
        tick = t
        ads = t.removed
        if t.ad { log("an ad got through, skipping it"); return }
        guard state != .stopped else { return }
        if t.length > 0 { length = t.length }
        if !t.paused, t.time > time, t.time - time < 3 {
            heard += t.time - time
            moved = Date()
            if state != .playing, t.want { state = .playing; failures = 0; log("playing \(c.name) after \(String(format: "%.1f", Date().timeIntervalSince(begun) - t.time)) s") }
        }
        if !t.paused || t.time > 0 { time = t.time }
        // Paused by something else, like a call or unplugged headphones.
        if t.paused, state == .playing, t.time > 0, t.length - t.time > 1, Date().timeIntervalSince(asked) > 2 { state = .paused; log("paused by the phone") }
        if heard > 30, !counted { counted = true; like(c, 0.5); taste.played(c.song) }
    }
    private func streamed(_ t: Double, _ d: Double) {
        guard let c = current, c.stream, state != .stopped, state != .paused else { return }
        time = t; moved = Date()
        if d > 0, length != d { length = d; dress() }
        if state != .playing { state = .playing; failures = 0; log("playing \(c.name) after \(String(format: "%.1f", Date().timeIntervalSince(begun))) s") }
    }
    private func ended(next id: String?) {
        guard current?.stream != true else { return }
        log("ended \(current?.name ?? "-")")
        if let id, index + 1 < queue.count, queue[index + 1].id == id {
            index += 1                                  // the page has already started it
            state = .loading; begun = Date()
            log("start \(queue[index].name) [\(id)]")
            fresh(at: 0)
        } else { counted = true; next() }
    }
    private func command(_ c: String, _ at: Double) {
        log("button: \(c)")
        switch c {
        case "play": if state == .paused || state == .stopped { resume() }
        case "pause":
            // The iPhone sends a "pause" of its own when a song is started after a pause.
            if state == .loading, Date().timeIntervalSince(begun) < 1.5 { log("not a real pause"); return }
            if state != .paused { pause() }
        case "next": next()
        case "previous": previous()
        case "seek": seek(at)
        default: break
        }
    }
    private func countSkip() { if state == .playing || state == .paused, !counted, heard > 1, let c = current, !c.stream { like(c, -0.5); taste.skipped(c.song) } }

    /// Once a second: a song that doesn't move gets one more try, then the next song plays.
    private func watch() {
        // A song that hasn't started counts from the press: the page can look busy without playing it.
        let still = Date().timeIntervalSince(state == .loading ? since : moved)
        guard state == .loading || state == .playing, still > (state == .loading && page.ready ? 10 : 15) else { return }
        stuck()
    }
    private func stuck() {
        moved = Date(); since = Date()
        if let c = current, offline.file(c.id) == nil, !offline.online, goOffline() { return }
        if tries == 0, failures == 0, let c = current, !c.stream {
            tries = 1; log("stuck, loading the page again")
            state = .loading
            tick = Page.Tick()
            page.open(c.id)
        } else {
            failures += 1; log("can't play \(current?.name ?? "-")")
            // Two YouTube songs in a row: it is YouTube, not the song.
            if failures >= (current?.stream == true ? 3 : 2) {
                failures = 0
                if current?.stream == true { pause(); problem = "Nothing plays. Check your internet, then press play." } else { toRadio() }
            }
            else { counted = true; next() }
        }
    }

    /// YouTube isn't playing: go on with a station in the chosen language instead of silence.
    private func toRadio() {
        let l = UserDefaults.standard.string(forKey: "language") ?? "Telugu"
        guard let r = library.radio[l] ?? library.radio["Telugu"], !r.isEmpty else { pause(); problem = "Nothing plays. Check your internet, then press play."; return }
        log("YouTube doesn't play, going to \(l) radio")
        tick = Page.Tick(); counted = true
        play(r, at: 0)
        problem = "YouTube isn't working now, so here is \(l) radio."
    }

    // MARK: Voice search

    @Published private(set) var listening = false
    private let voice = Voice()
    private var hushed = false
    /// Listens for a song name. `words` gets what was heard so far, and the final words at the end.
    func listen(_ recording: URL? = nil, words: @escaping (String) -> Void) {
        if listening { voice.stop(); return }
        listening = true
        // The music waits while the microphone is open, so only you are heard.
        voice.changed = { [weak self] on in
            guard let self else { return }
            if on { if self.state == .playing || self.state == .loading { self.hushed = true; self.pause() }; return }
            // Back from talking to playing, or the sound stays phone-like.
            do { let s = AVAudioSession.sharedInstance(); try s.setActive(false, options: .notifyOthersOnDeactivation); try s.setCategory(.playback, mode: .default, policy: .longFormAudio) } catch { log("audio: \(error.localizedDescription)") }
            if self.hushed { self.hushed = false; if self.state == .paused { self.resume() } }
        }
        let names = (ideas + (playlists[Playlists.liked]?.items ?? [])).map(\.name) + Library.films.map(\.list.name)
        voice.listen(hints: names, file: recording, heard: words) { [weak self] heard, wrong in
            self?.listening = false
            if let heard { log("voice search: \(heard)"); words(heard) } else if !wrong.isEmpty { log("voice: \(wrong)"); self?.said = wrong }
        }
    }
    func stopListening() { if listening { voice.cancel(); listening = false } }

    // MARK: Search

    @Published private(set) var results: [Item] = []
    @Published private(set) var searching = false
    @Published private(set) var note = ""
    @Published private(set) var films: [SongList] = []
    @Published private(set) var lists: [SongList] = []
    private var searchNo = 0, answers: [String: [Item]] = [:], more: [String: ([SongList], [SongList])] = [:]
    func search(_ text: String) async {
        searchNo += 1; let n = searchNo
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count > 1 else { results = []; films = []; lists = []; note = ""; searching = false; return }
        let key = q.lowercased()
        // What the app knows itself shows up at once.
        let own = Library.local(q)
        if answers[key] == nil { films = own.films; lists = []; if !own.songs.isEmpty { results = own.songs; note = "" } }
        // A short wait, so YouTube isn't asked for every letter.
        if answers[key] == nil { try? await Task.sleep(for: .milliseconds(250)) }
        guard n == searchNo else { return }
        if let r = answers[key] { results = r; note = ""; searching = false } else {
            searching = true
            let began = Date()
            var r = searchRequest(q); r.timeoutInterval = 8; r.httpShouldHandleCookies = false
            var out: [Item]?, code = 0
            if let (d, resp) = try? await URLSession.shared.data(for: r) {
                code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200, let j = try? JSONSerialization.jsonObject(with: d) { out = songs(in: j).map(Item.init) }
            }
            guard n == searchNo else { return }
            searching = false
            results = out ?? own.songs
            if let out, !out.isEmpty { answers[key] = out }
            log("search \"\(q)\": \(results.count) songs in \(Int(Date().timeIntervalSince(began) * 1000)) ms (\(code))")
            note = out == nil && !own.songs.isEmpty ? "" : [403, 429].contains(code) ? "YouTube Music is busy. Try again in a few minutes." : out == nil ? "Search didn't work. Check your internet." : results.isEmpty ? "No songs found" : ""
        }
        // Films and lists come once typing has really stopped.
        if let m = more[key] { (films, lists) = m; return }
        films = own.films; lists = []
        guard answers[key] != nil else { return }
        try? await Task.sleep(for: .milliseconds(350))
        guard n == searchNo else { return }
        async let a = Finder.albums(q), l = Finder.lists(q)
        let (f, g) = await (a, l)
        guard n == searchNo else { return }
        // The same film from YouTube Music isn't shown twice.
        let have = Set(own.films.map { Library.plain($0.name) })
        films = own.films + (f ?? []).filter { !have.contains(Library.plain($0.name.components(separatedBy: " (")[0])) }
        lists = g ?? []
        log("found \(films.count) films, \(lists.count) lists for \"\(q)\"")
        if f != nil, g != nil { more[key] = (films, lists) }
    }
}

/// A value that is still there the next time the app opens.
struct Saved<T: Codable> {
    private let key: String
    var value: T { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key) } }
    init(_ key: String, _ empty: T) {
        self.key = key
        value = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } ?? empty
    }
}
