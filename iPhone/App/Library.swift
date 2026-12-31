import SwiftUI

/// Reads the songs in an answer from YouTube Music, away from the screen: an answer can be a megabyte.
nonisolated func readSongs(_ d: Data) async -> [Item]? { (try? JSONSerialization.jsonObject(with: d)).map { songs(in: $0).map(Item.init) } }

/// A list of songs: a YouTube Music playlist or album, a singer ("artist:name"), or a year of Telugu
/// films ("year:2005"). `by` is the album's composer, used where songs don't name a singer.
struct SongList: Identifiable, Codable, Hashable { let id: String, name: String, art: String, star: Bool; var by: String?; var singer: Bool { id.hasPrefix("artist:") } }
struct Shelf: Codable, Identifiable { let name: String, lists: [SongList]; var id: String { name } }
struct Language: Codable, Identifiable { let language: String, shelves: [Shelf]; var id: String { language } }

/// Telugu, Hindi and English lists. The names of the lists come with the app (library.json);
/// the songs in them are loaded when a list is opened, so they stay up to date.
@MainActor final class Library: ObservableObject {
    struct Mix: Identifiable, Codable { let small: String, name: String, items: [Item]; var id: String { small + name } }
    let languages: [Language]
    /// Live stations by language (radio.json).
    let radio: [String: [Item]]
    private var rows = Saved<[Mix]>("rows", []), made = Saved<Date>("made", .distantPast)
    var mixes: [Mix] { rows.value }
    private static var names: [String: String] = [:]
    static func station(_ id: String) -> String? { names[id] }
    private var opened: [String: [Item]] = [:]
    private var asked = 0

    /// Songs from Telugu films, by year. They come with the app (telugu-years.json).
    nonisolated static let years: [String: [Item]] = {
        guard let u = Bundle.main.url(forResource: "telugu-years", withExtension: "json"), let d = try? Data(contentsOf: u),
              let y = try? JSONDecoder().decode([String: [[String]]].self, from: d) else { log("telugu-years.json couldn't be read"); return [:] }
        return y.mapValues { $0.filter { $0.count == 3 }.map { Item(id: $0[0], name: $0[1], detail: $0[2]) } }
    }()

    /// Gets the tables for searching ready, away from the screen, a moment after the app has opened.
    static func warm() { Task.detached(priority: .utility) { _ = byName.count + filmNames.count + Ask.names.count } }
    /// The films in that file, for finding one by name straight away.
    nonisolated static let films: [(list: SongList, key: String, items: [Item])] = years.sorted { $0.key > $1.key }.flatMap { year, songs in
        var order: [String] = [], by: [String: [Item]] = [:]
        for s in songs { let f = s.detail.components(separatedBy: " • ")[0]; if by[f] == nil { order.append(f) }; by[f, default: []].append(s) }
        return order.map { f in (SongList(id: "film:\(year):\(f)", name: f, art: "https://i.ytimg.com/vi/\(by[f]![0].id)/mqdefault.jpg", star: false, by: year), plain(f), by[f]!) }
    }
    /// "Race Gurram HD" is a film, not a song.
    static func isFilm(_ t: String) -> Bool { let k = Taste.key(t.precomposedStringWithCompatibilityMapping).lowercased().replacingOccurrences(of: "hd", with: ""); return filmNames.contains(k) }
    /// Every word in a film's or singer's name, so that none of them is taken for a spelling mistake.
    nonisolated static var nameWords: [String] { films.flatMap { f in ([f.list.name] + f.items.map { $0.name + " " + $0.detail }).flatMap { $0.lowercased().split { !$0.isLetter }.map(String.init) } } }
    nonisolated private static let filmNames = Set(films.map(\.key))
    /// The Telugu film a song is from, by the song's name.
    static func film(of song: String) -> SongList? { byName[Taste.key(song)] }
    nonisolated private static let byName: [String: SongList] = Dictionary(films.flatMap { f in f.items.map { (Taste.key($0.name), f.list) } }, uniquingKeysWith: { a, _ in a })
    nonisolated static func plain(_ t: String) -> String { String(t.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }
    /// Films and songs in the app's own file with these words in the name.
    static func local(_ q: String) -> (films: [SongList], songs: [Item]) {
        var k = plain(q)
        for w in ["telugu", "movie", "songs", "song", "album"] { k = k.replacingOccurrences(of: w, with: "") }
        guard k.count > 2 else { return ([], []) }
        let f = films.filter { $0.key.contains(k) }.sorted { ($0.key.hasPrefix(k) ? 0 : 1, $0.key.count) < ($1.key.hasPrefix(k) ? 0 : 1, $1.key.count) }
        let s = films.flatMap(\.items).filter { plain($0.name).hasPrefix(k) }
        return (Array(f.map(\.list).prefix(12)), Array((s + f.prefix(2).flatMap(\.items)).prefix(15)))
    }

    init() {
        languages = Bundle.main.url(forResource: "library", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([Language].self, from: $0) } ?? []
        radio = Bundle.main.url(forResource: "radio", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: [Item]].self, from: $0) } ?? [:]
        Library.names = Dictionary(radio.values.flatMap { $0 }.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        if radio.isEmpty { log("radio.json couldn't be read") }
        if languages.isEmpty { log("library.json couldn't be read") }
    }

    /// The songs in a list, or nil if it couldn't be loaded.
    func songs(in l: SongList) async -> [Item]? {
        if let s = opened[l.id] { return s }
        if l.id == Library.free.id { return await freeSongs() }
        if l.id.hasPrefix("mode:") { return await ModeSongs.songs(l, self) }
        if l.id.hasPrefix("film:") { return Library.films.first { $0.list.id == l.id }?.items }
        if l.id.hasPrefix("year:") {
            let y = String(l.id.dropFirst(5))
            if let s = Library.years[y] { return s }
            // The newest year isn't in the app's own file: YouTube Music's lists for it are.
            var out: [Item] = []
            for name in ["Telugu Hits \(y)", "New Music Telugu"] {
                if let p = languages.flatMap(\.shelves).flatMap(\.lists).first(where: { $0.name == name }), let s = await songs(in: p) { out += s.filter { n in !out.contains { $0.id == n.id } } }
            }
            return out.isEmpty ? nil : out
        }
        var r: URLRequest
        if l.singer { r = searchRequest(String(l.id.dropFirst(7))) } else {
            r = searchRequest("")
            r.url = URL(string: "https://music.youtube.com/youtubei/v1/browse?prettyPrint=false")
            r.httpBody = try? JSONSerialization.data(withJSONObject: [
                "context": ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20261201.01.00", "hl": "en"]], "browseId": l.id] as [String: Any])
        }
        r.timeoutInterval = 10; r.httpShouldHandleCookies = false
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let found = await readSongs(d) else { log("couldn't open \(l.name)"); return nil }
        let out = found.map { Item(id: $0.id, name: $0.name, detail: $0.detail.isEmpty ? l.by ?? "" : $0.detail) }
        log("opened \(l.name): \(out.count) songs")
        if !out.isEmpty { opened[l.id] = out }
        return out
    }

    /// Audius: songs that artists put out for free, with an open door for apps. No YouTube.
    static let free = SongList(id: "audius:month", name: "New artists", art: "", star: false, by: "Free songs from Audius")
    private func freeSongs() async -> [Item]? {
        struct Answer: Decodable {
            struct Song: Decodable { struct User: Decodable { let name: String }; struct Art: Decodable { let url: String?; enum CodingKeys: String, CodingKey { case url = "480x480" } }; let id: String, title: String, duration: Double, user: User, artwork: Art?, is_streamable: Bool?, is_stream_gated: Bool?, is_downloadable: Bool?, is_download_gated: Bool? }
            let data: [Song]
        }
        guard let u = URL(string: "https://api.audius.co/v1/tracks/trending?time=month&app_name=HellNO"), let (d, _) = try? await URLSession.shared.data(from: u),
              let a = try? JSONDecoder().decode(Answer.self, from: d) else { log("couldn't open Audius"); return nil }
        let out = a.data.filter { $0.is_streamable != false && $0.is_stream_gated != true && $0.duration > 60 && $0.duration < 600 }.map { s in
            Item(id: "audius:" + s.id, name: tidy(s.title), detail: s.user.name, url: "https://api.audius.co/v1/tracks/\(s.id)/stream?app_name=HellNO", art: s.artwork?.url, free: s.is_downloadable == true && s.is_download_gated != true)
        }
        out.forEach(Covers.know)
        log("opened Audius: \(out.count) songs")
        if !out.isEmpty { opened[Library.free.id] = out }
        return out
    }

    /// Makes the rows, the way the big music apps describe it: songs that go with your favourites (what other
    /// listeners play next to them), more points for a song that fits several favourites, for singers you
    /// play and pick, fewer for singers you skip. Songs you know are only in "On repeat".
    func recommend(from t: Taste, singers: [String: Double], force: Bool) async {
        if !force, !rows.value.isEmpty, Date().timeIntervalSince(made.value) < 6 * 3600 { return }
        asked += 1; let n = asked
        let all = t.favourites
        let seeds = Array(all.prefix(4)) + all.dropFirst(4).prefix(20).shuffled().prefix(4)
        // All favourites are looked up at the same time.
        let near = await withTaskGroup(of: (Int, [Item]).self) { g in
            for (i, s) in seeds.enumerated() {
                g.addTask { await withCheckedContinuation { c in
                    Taste.similar(to: s.id) { f in c.resume(returning: (i, f.map { Item(id: $0.pick.id, name: $0.pick.name, detail: $0.pick.detail) })) }
                } }
            }
            var out = [[Item]](repeating: [], count: seeds.count)
            for await (i, l) in g { out[i] = l }
            return out
        }
        let known = Set(t.store.heard.map { Taste.key($0.name) })
        func liking(_ i: Item) -> Double { max(-2, min(3, singers[i.singer] ?? 0)) }
        var points: [String: (item: Item, p: Double)] = [:]
        for (i, l) in near.enumerated() { for (rank, s) in l.enumerated() {
            points[Taste.key(s.name), default: (s, 0)].p += (i < 4 ? 1.5 : 1) / Double(rank + 8)
        } }
        let best = points.filter { !known.contains($0.key) }.values.sorted { $0.p * (1 + liking($0.item) * 0.2) > $1.p * (1 + liking($1.item) * 0.2) }.map(\.item)

        var used = Set<String>(), out: [Mix] = []
        /// Up to `count` songs that aren't in a row yet, at most three by one singer.
        func take(_ from: [Item], _ count: Int, each: Int = 3) -> [Item] {
            var by: [String: Int] = [:], r: [Item] = []
            for s in from where r.count < count {
                guard !known.contains(Taste.key(s.name)), !used.contains(Taste.key(s.name)), by[s.singer, default: 0] < each else { continue }
                used.insert(Taste.key(s.name)); by[s.singer, default: 0] += 1; r.append(s)
            }
            return r
        }
        func add(_ small: String, _ name: String, _ items: [Item]) { if items.count >= 4 { out.append(Mix(small: small, name: name, items: items)) } }

        add("Songs you haven't played yet", "Discover mix", take(best, 30))
        for i in [0, 1] + (4..<8).shuffled().prefix(2) where near.indices.contains(i) { add("Because you played", seeds[i].name, take(near[i], 20, each: 5)) }
        // New songs, most of them Telugu, singers you like first.
        var new: [[Item]] = []
        for (list, count) in [("New Music Telugu", 14), ("Hindi Hits 2026", 4), ("Pop Hits 2026", 2)] {
            guard let l = languages.flatMap(\.shelves).flatMap(\.lists).first(where: { $0.name == list }), let s = await songs(in: l) else { continue }
            new.append(take(s.enumerated().sorted { liking($0.element) * 5 - Double($0.offset) > liking($1.element) * 5 - Double($1.offset) }.map(\.element), count))
        }
        add("Just out", "New for you", new.flatMap { $0 })
        let often = t.store.heard.filter { $0.plays + $0.picks >= 2 && $0.skips < $0.plays + $0.picks && Date().timeIntervalSince($0.last) < 30 * 86400 }
            .sorted { $0.plays + $0.picks > $1.plays + $1.picks }.prefix(20)
        add("What you play most", "On repeat", often.map { Item(id: $0.id, name: $0.name, detail: "") })

        guard n == asked, !out.isEmpty else { return }
        objectWillChange.send()
        rows.value = out; made.value = Date()
        log("rows: " + out.map { "\($0.name) (\($0.items.count))" }.joined(separator: ", "))
    }
}

// MARK: Finding films and genres

/// Albums and song lists for some words, such as "pokiri" or "telugu folk".
enum Finder {
    static let genres = ["Love", "Folk", "Mass", "Melody", "Dance", "Sad", "Devotional", "Rock", "Hip hop", "Lo-fi", "Party", "Workout", "Classical", "Wedding", "90s", "Travel"]
    /// YouTube Music's own search filters.
    private static let albumsOnly = "EgWKAQIYAWoKEAkQBRAKEAMQBA==", listsOnly = "EgeKAQQoAEABagwQDhAKEAMQBRAJEAQ="
    static func albums(_ q: String) async -> [SongList]? { await find(q, albumsOnly) }
    static func lists(_ q: String) async -> [SongList]? { await find(q, listsOnly) }
    /// Lists by YouTube Music itself.
    static func featured(_ q: String) async -> [SongList]? { await find(q, "EgeKAQQoADgBagwQDhAKEAMQBRAJEAQ=") }
    /// What YouTube Music suggests while typing.
    static func suggest(_ q: String) async -> [String] {
        var r = searchRequest("")
        r.url = URL(string: "https://music.youtube.com/youtubei/v1/music/get_search_suggestions?prettyPrint=false")
        r.timeoutInterval = 5; r.httpShouldHandleCookies = false
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["context": ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20261201.01.00", "hl": "en"]], "input": q] as [String: Any])
        guard let (d, _) = try? await URLSession.shared.data(for: r), let j = try? JSONSerialization.jsonObject(with: d) else { return [] }
        var out: [String] = []
        func walk(_ o: Any) {
            if let l = o as? [Any] { l.forEach(walk); return }
            guard let m = o as? [String: Any] else { return }
            if let s = m["searchSuggestionRenderer"] as? [String: Any] { out.append(((s["suggestion"] as? [String: Any])?["runs"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()) } else { m.values.forEach(walk) }
        }
        walk(j)
        return out
    }

    private static func find(_ q: String, _ filter: String) async -> [SongList]? {
        var r = searchRequest(q, only: filter)
        r.timeoutInterval = 8; r.httpShouldHandleCookies = false
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200, let j = try? JSONSerialization.jsonObject(with: d) else { return nil }
        return read(j)
    }
    static func read(_ root: Any) -> [SongList] {
        var out: [SongList] = []
        func walk(_ o: Any) {
            if let l = o as? [Any] { l.forEach(walk); return }
            guard let m = o as? [String: Any] else { return }
            guard let v = m["musicResponsiveListItemRenderer"] as? [String: Any] else { m.values.forEach(walk); return }
            let cols = (v["flexColumns"] as? [[String: Any]] ?? []).map { c -> String in
                let t = (c["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"] as? [String: Any]
                return (t?["runs"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
            }
            let end = (v["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any]
            let pics = (((v["thumbnail"] as? [String: Any])?["musicThumbnailRenderer"] as? [String: Any])?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
            guard let id = end?["browseId"] as? String, let name = cols.first, !name.isEmpty, !out.contains(where: { $0.id == id }) else { return }
            // "Album • Mani Sharma • 2006" becomes "Mani Sharma • 2006".
            let by = cols.count > 1 ? cols[1].components(separatedBy: " • ").filter { !["Album", "EP", "Single"].contains($0) }.joined(separator: " • ") : ""
            let clean = name.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*(soundtrack|motion picture)[^\)\]]*[\)\]]"#, with: "", options: [.regularExpression, .caseInsensitive])
            out.append(SongList(id: id, name: clean, art: pics?.last?["url"] as? String ?? "", star: false, by: by))
        }
        walk(root)
        return out
    }
}

/// A row of albums or lists in the search results.
struct FoundRow: View {
    let title: String, lists: [SongList]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.weight(.bold)).padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(lists) { l in
                        NavigationLink(value: l) {
                            VStack(alignment: .leading, spacing: 4) {
                                Art(url: l.art).frame(width: 132, height: 132).clipShape(.rect(cornerRadius: 6))
                                Text(l.name).font(.footnote.weight(.semibold)).lineLimit(1)
                                Text(l.by ?? "").font(.caption).foregroundStyle(cream.opacity(0.65)).lineLimit(1)
                            }.frame(width: 132).contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel("\(l.name), \(l.by ?? "")").accessibilityAddTraits(.isButton)
                    }
                }
            }.contentMargins(.horizontal, 20, for: .scrollContent).scrollIndicators(.hidden).frame(height: 176)
        }
    }
}

/// A big year on a colour, for lists without a picture.
struct YearTile: View {
    let year: String
    var body: some View {
        let n = Int(year) ?? 0, c = [tomato, marigold, Color(red: 0, green: 0.5, blue: 0.42), Color(red: 0.9, green: 0.09, blue: 0.48), Color(red: 0.45, green: 0.12, blue: 0.3)][n % 5]
        GeometryReader { g in
            c.overlay { Text(year).font(.system(size: g.size.width * 0.52, weight: .black)).fontWidth(.compressed).foregroundStyle(n % 5 == 1 ? ink : cream) }
        }.accessibilityHidden(true)
    }
}

/// A picture from the web, for lists.
struct Art: View {
    let url: String
    var body: some View {
        AsyncImage(url: URL(string: url), transaction: Transaction(animation: .easeIn(duration: 0.2))) { p in
            if let i = p.image { i.resizable().scaledToFill() } else { Color.white.opacity(0.08) }
        }.accessibilityHidden(true)
    }
}

/// Language buttons, then rows of lists.
struct LibraryRows: View {
    @EnvironmentObject var library: Library
    @AppStorage("language") private var language = "Telugu"
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Library").poster(40).padding(.horizontal, 20)
            HStack(spacing: 8) {
                ForEach(library.languages) { l in
                    let on = l.language == language
                    Button { withAnimation(.snappy) { language = l.language } } label: {
                        Text(l.language).font(.headline).frame(maxWidth: .infinity).frame(height: 46)
                            .background(on ? marigold : cream.opacity(0.12), in: .capsule).foregroundStyle(on ? ink : cream)
                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }.padding(.horizontal, 20)
            if let r = library.radio[language] { RadioRow(stations: r) }
            if language == "English" { NavigationLink(value: Library.free) { tile(Library.free) }.buttonStyle(.plain).padding(.horizontal, 20) }
            ForEach(library.languages.first { $0.language == language }?.shelves ?? []) { s in
                VStack(alignment: .leading, spacing: 10) {
                    Text(s.name).font(.title3.weight(.bold)).padding(.horizontal, 20)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) { ForEach(s.lists) { l in NavigationLink(value: l) { tile(l) }.buttonStyle(.plain) } }
                    }.contentMargins(.horizontal, 20, for: .scrollContent).scrollIndicators(.hidden).frame(height: s.name == "Stars" ? 150 : s.name == "By year" ? 148 : 196)
                }.id(language + s.name)
            }
        }
    }
    private func tile(_ l: SongList) -> some View {
        let star = l.star, w: CGFloat = star ? 112 : 148
        return VStack(alignment: star ? .center : .leading, spacing: 7) {
            Group { if l.id == Library.free.id { StationTile(name: l.name) } else if l.art.isEmpty { YearTile(year: l.name) } else { Art(url: l.art) } }.frame(width: w, height: w).clipShape(star ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: 6)))
            if !l.art.isEmpty { Text(l.name).font(.footnote.weight(.semibold)).lineLimit(2).multilineTextAlignment(star ? .center : .leading) }
        }.frame(width: w).contentShape(.rect).accessibilityElement(children: .ignore).accessibilityLabel(l.name)
    }
}

/// One row of recommended songs.
struct MixRow: View {
    @EnvironmentObject var p: Player
    let row: Library.Mix
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(row.small).font(.subheadline.weight(.semibold)).foregroundStyle(cream.opacity(0.7))
                HStack {
                    Text(row.name).poster(28).lineLimit(1)
                    Spacer()
                    Button { p.play(row.items, at: 0) } label: { Image(systemName: "play.fill").foregroundStyle(ink).frame(width: 44, height: 44).background(marigold, in: .circle) }.buttonStyle(.plain).accessibilityLabel("Play all of \(row.name)")
                }
            }.padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(Array(row.items.enumerated()), id: \.element.id) { i, s in
                        Button { p.play(row.items, at: i, chosen: true) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Cover(id: s.id).frame(width: 132, height: 132).clipShape(.rect(cornerRadius: 6))
                                Text(s.name).font(.footnote.weight(.semibold)).lineLimit(1).foregroundStyle(s.id == p.current?.id ? marigold : cream)
                                Text(s.artist).font(.caption).foregroundStyle(cream.opacity(0.65)).lineLimit(1)
                            }.frame(width: 132)
                        }.buttonStyle(.plain).accessibilityLabel("Play \(s.name)")
                            .contextMenu { if !s.radio { SongOptions(item: s) } }
                            .overlay(alignment: .topTrailing) { Dots(item: s) }
                    }
                }
            }.contentMargins(.horizontal, 20, for: .scrollContent).scrollIndicators(.hidden).frame(height: 178)
        }
    }
}

/// The songs in one list.
struct ListPage: View {
    @EnvironmentObject var p: Player
    @EnvironmentObject var library: Library
    let list: SongList
    @EnvironmentObject var lists: Playlists
    @State private var kept = false
    @State private var items: [Item]?
    @State private var failed = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Group { if let m = Mode.of(list) { ModeTile(mode: m, mixed: list.id.hasSuffix("Hindi")) } else if list.id == Library.free.id { StationTile(name: list.name) } else if list.art.isEmpty { YearTile(year: list.name) } else { Art(url: list.art) } }.frame(width: 220, height: 220).clipShape(list.star ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: 6)))
                    .shadow(color: .black.opacity(0.5), radius: 18, y: 12).frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 2) {
                    Text(list.id.hasPrefix("year:") ? "Telugu \(list.name)" : list.name).poster(44).lineLimit(2).minimumScaleFactor(0.6)
                    if let by = list.by, !by.isEmpty { Text(by).font(.body.weight(.medium)).foregroundStyle(cream.opacity(0.75)) }
                }.padding(.horizontal, 20)
                if let items, !items.isEmpty {
                    HStack(spacing: 10) {
                        BigButton("Play \(items.count) songs", "play.fill", marigold, ink) { p.play(items, at: 0) }
                        BigButton("Mix", "shuffle", cream.opacity(0.14), cream) { p.play(items.shuffled(), at: 0) }.frame(width: 110)
                    }.padding(.horizontal, 20)
                    Button { lists.make(list.id.hasPrefix("year:") ? "Telugu \(list.name)" : list.id.hasSuffix("+Hindi") ? "\(list.name), Telugu + Hindi" : list.name, items); kept = true } label: {
                        Label(kept ? "In your playlists" : "Save as my playlist", systemImage: kept ? "checkmark" : "plus").font(.subheadline.weight(.semibold)).padding(.vertical, 6)
                    }.buttonStyle(.plain).disabled(kept).padding(.horizontal, 20)
                    LazyVStack(spacing: 4) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, s in Row(item: s, on: s.id == p.current?.id) { p.play(items, at: i, chosen: true) } }
                    }.padding(.horizontal, 12)
                } else if failed {
                    VStack(spacing: 12) {
                        Text("This list didn't load. Check your internet.")
                        Button("Try again") { Task { await load() } }.font(.headline).tint(marigold)
                    }.frame(maxWidth: .infinity).padding(.top, 20)
                } else { ProgressView().tint(cream).frame(maxWidth: .infinity).padding(.top, 30) }
            }.padding(.bottom, 24)
        }
        .clearOfBar()
        .scrollIndicators(.hidden)
        .foregroundStyle(cream)
        .background { LinearGradient(colors: [tomato.mix(with: ink, by: 0.35), ink], startPoint: .top, endPoint: .center).background(ink).ignoresSafeArea() }
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await load() }
    }
    private func load() async { failed = false; items = await library.songs(in: list); failed = items?.isEmpty ?? true }
}
