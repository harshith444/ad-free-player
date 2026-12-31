import Foundation

/// Remembers what was listened to, and keeps a list of new songs based on it. The list grows as you scroll.
///
/// Everything is stored in one file on this device (listening.json). To get ideas, the IDs of a few
/// favourite songs are sent to YouTube Music, with no account, asking for songs like them.
final class Taste {
    struct Entry: Codable { var id: String; var name: String; var plays = 0, picks = 0, skips = 0; var last = Date() }
    struct Pick: Codable { var id: String; var name: String; var detail: String; var key: String }
    struct Store: Codable { var heard: [Entry] = []; var list: [Pick] = []; var shown: [String] = []; var made = Date.distantPast }

    static let size = 20
    private var stale = false
    private var target = Taste.size       // how long the list should be now
    private(set) var store = Store()
    private(set) var loading = false
    var onChange: (() -> Void)?
    private let file: URL

    init(file: URL? = nil) {
        self.file = file ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/Ad free player/listening.json")
        if let d = try? Data(contentsOf: self.file), let s = try? JSONDecoder().decode(Store.self, from: d) { store = s }
    }
    private func save() {
        let e = JSONEncoder()
        e.outputFormatting = .prettyPrinted
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? e.encode(store).write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    var songs: [Found] { store.list.map { Found(song: Song(id: $0.id, name: $0.name), detail: $0.detail) } }

    // MARK: Learning

    private func update(_ s: Song, _ change: (inout Entry) -> Void) {
        var e = store.heard.first { $0.id == s.id } ?? Entry(id: s.id, name: s.name)
        change(&e)
        e.last = Date()
        store.heard.removeAll { $0.id == s.id }
        store.heard.append(e)
        // A song that has been played or skipped leaves the list, and a new one takes its place.
        store.list.removeAll { $0.id == s.id || $0.key == Taste.key(s.name) }
        save()
    }
    func picked(_ s: Song) { update(s) { $0.picks += 1 }; fill() }
    func played(_ s: Song) { update(s) { $0.plays += 1 }; fill() }
    func skipped(_ s: Song) { update(s) { $0.skips += 1 }; fill() }

    /// Songs to base ideas on: chosen ones count most, recent ones count more, skipped ones count against.
    private func seeds() -> [(id: String, weight: Double)] {
        let scored = store.heard.map { e -> (id: String, weight: Double) in
            let days = Date().timeIntervalSince(e.last) / 86400
            return (e.id, (Double(min(e.picks, 5)) * 3 + Double(min(e.plays, 5)) - Double(e.skips) * 2) * pow(0.5, days / 14))
        }.filter { $0.weight > 0 }.sorted { $0.weight > $1.weight }
        return scored
    }

    /// The favourites right now, best first.
    var favourites: [Song] { seeds().compactMap { s in store.heard.first { $0.id == s.id } }.map { Song(id: $0.id, name: $0.name) } }

    /// The song to fall back on when there are no new ideas, such as without internet.
    var favourite: Song? { seeds().first.flatMap { s in store.heard.first { $0.id == s.id } }.map { Song(id: $0.id, name: $0.name) } }

    // MARK: The list

    /// Replaces the whole list. Songs from the old one won't be offered again.
    func renew() {
        if loading { stale = true; return }   // as soon as the songs on their way are here
        store.shown += store.list.map { $0.key }
        store.shown = Array(store.shown.suffix(3000))
        store.list = []
        store.made = Date()
        target = Taste.size
        save()
        fill()
    }
    /// Makes the list longer, for whoever scrolls near its end.
    func more() {
        guard !loading else { return }
        target = store.list.count + Taste.size
        fill()
    }
    func startUp() {
        guard Date().timeIntervalSince(store.made) > 6 * 3600 else { fill(); return }
        guard store.list.count >= 16 else { renew(); return }
        // The songs from last time make way, but the rest is there at once while new ones are looked for.
        store.shown = Array((store.shown + store.list.prefix(10).map { $0.key }).suffix(3000))
        store.list.removeFirst(10)
        store.made = Date()
        save()
        fill()
    }

    private func fill() {
        guard !loading, store.list.count < target else { onChange?(); return }
        let all = seeds()
        guard !all.isEmpty else { onChange?(); return }   // nothing has been listened to yet
        loading = true
        onChange?()
        // The strongest few, plus some others at random so the ideas keep moving.
        // A long list has used up what is close to them, so then songs from the list itself lead on.
        let onward = store.list.count >= Taste.size ? store.list.suffix(20).shuffled().prefix(4).map { (id: $0.id, weight: all[0].weight / 2) } : []
        fetch(Array(all.prefix(onward.isEmpty ? 4 : 2)) + all.dropFirst(4).shuffled().prefix(onward.isEmpty ? 3 : 2) + onward, again: true)
    }
    private func fetch(_ from: [(id: String, weight: Double)], again: Bool) {
        var ideas: [String: (pick: Pick, film: String, score: Double)] = [:]
        let group = DispatchGroup()
        for s in from {
            group.enter()
            Taste.similar(to: s.id) { found in
                for (rank, f) in found.enumerated() {
                    ideas[f.pick.key, default: (f.pick, f.film, 0)].score += s.weight / Double(rank + 8)
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [self] in
            let ids = Set(store.heard.map { $0.id } + store.list.map { $0.id })
            var keys = Set(store.heard.map { Taste.key($0.name) } + store.list.map { $0.key } + store.shown)
            var films: [String: Int] = [:]
            let ranked = ideas.values.sorted { $0.score > $1.score }
            for limit in [2, 100] {   // at most two from one film, unless there aren't enough songs
                for i in ranked where store.list.count < target {
                    guard !ids.contains(i.pick.id), !keys.contains(i.pick.key), films[i.film, default: 0] < limit else { continue }
                    keys.insert(i.pick.key)
                    if !i.film.isEmpty { films[i.film, default: 0] += 1 }
                    store.list.append(i.pick)
                }
            }
            save()
            // Everything close by has been used: look further, starting from what was just found.
            if store.list.count < target, again, !ranked.isEmpty {
                fetch(ranked.shuffled().prefix(6).map { ($0.pick.id, 1) }, again: false)
                return
            }
            loading = false
            if stale { stale = false; renew(); return }
            log("songs for you: " + store.list.map { $0.name }.joined(separator: ", "))
            onChange?()
        }
    }

    /// "Aarambhame Le (From "Jersey")" and "AARAMBHAME LE" are the same song.
    static func key(_ t: String) -> String {
        if let k = keys.object(forKey: t as NSString) { return k as String }
        let k = makeKey(t)
        keys.setObject(k as NSString, forKey: t as NSString)
        return k
    }
    /// The same names are looked at again and again, and making a key is slow.
    private static let keys: NSCache<NSString, NSString> = { let c = NSCache<NSString, NSString>(); c.countLimit = 20000; return c }()
    private static func makeKey(_ t: String) -> String {
        let s = tidy(t).replacingOccurrences(of: #"[\(\[].*"#, with: "", options: .regularExpression)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let k = String(s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        return k.isEmpty ? t : k
    }

    /// YouTube Music's radio for a song. Calls back on the main thread.
    static func similar(to id: String, _ done: @escaping ([(pick: Pick, film: String)]) -> Void) {
        var r = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/next?prettyPrint=false")!, timeoutInterval: 15)
        r.httpMethod = "POST"
        r.httpShouldHandleCookies = false
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        r.httpBody = try? JSONSerialization.data(withJSONObject: [
            "context": ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20261201.01.00", "hl": "en"]],
            "videoId": id, "playlistId": "RDAMVM\(id)", "isAudioOnly": true] as [String: Any])
        URLSession.shared.dataTask(with: r) { d, _, e in
            var out: [(pick: Pick, film: String)] = []
            func text(_ v: Any?) -> String { ((v as? [String: Any])?["runs"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined() }
            func walk(_ o: Any) {
                if let l = o as? [Any] { l.forEach(walk); return }
                guard let m = o as? [String: Any] else { return }
                guard let v = m["playlistPanelVideoRenderer"] as? [String: Any] else { m.values.forEach(walk); return }
                let title = text(v["title"]), low = title.lowercased()
                let secs = text(v["lengthText"]).split(separator: ":").compactMap { Int($0) }.reduce(0) { $0 * 60 + $1 }
                guard let id = v["videoId"] as? String, secs >= 90, secs <= 480, !title.contains("|"),
                      !["instrumental", "karaoke", "violin", "flute", "ringtone", "full album", "jukebox", "theme", "slowed", "8d ", "bgm", "original back", " scene"].contains(where: low.contains) else { return }
                let parts = text(v["longBylineText"]).components(separatedBy: " • ")
                let film = parts.count > 2 && !parts[1].hasSuffix("views") ? parts[1].components(separatedBy: " (")[0] : ""
                if film.lowercased().contains("bgm") { return }
                out.append((Pick(id: id, name: tidy(title), detail: film.isEmpty || key(film) == key(title) ? parts[0] : "\(film) • \(parts[0])", key: key(title)), film))
            }
            if let d = d, let j = try? JSONSerialization.jsonObject(with: d) { walk(j) }
            if out.isEmpty { log("no ideas from \(id): \(e?.localizedDescription ?? "empty answer")") }
            DispatchQueue.main.async { done(out) }
        }.resume()
    }
}
