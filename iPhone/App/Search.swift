import SwiftUI

/// What a search is about. Most searches name something: a song, a film, a singer. The others are open:
/// "mass songs", "telugu melody", "90s love songs". The big music apps treat those two differently, and so
/// does this app: a name is looked up, an open search is answered from many people's playlists.
@MainActor struct Ask {
    struct Mood {
        let name: String, words: [String], also: [String]
        /// More words that a fitting playlist can have in its name.
        var lists: [String] = []
        /// How to ask for it, when the name itself isn't what people call their playlists.
        var ask: String?
    }
    static let moods: [Mood] = [
        Mood(name: "Mass", words: ["mass", "massy", "maas", "teenmaar", "teenmar", "elevation", "hero entry", "beat", "beats"], also: ["mass beats", "hero elevation songs"]),
        Mood(name: "Melody", words: ["melody", "melodies", "melodious", "soothing", "soft", "calm", "relaxing"], also: ["melodies", "soothing melodies"]),
        Mood(name: "Love", words: ["love", "romantic", "romance", "prema", "valentine", "valentines"], also: ["romantic songs", "love hits"]),
        Mood(name: "Folk", words: ["folk", "janapada", "janapadalu", "palle", "village"], also: ["folk hits", "janapada songs"]),
        Mood(name: "Dance", words: ["dance", "dj", "item", "kuthu", "steps"], also: ["dance hits", "dj songs"]),
        Mood(name: "Sad", words: ["sad", "breakup", "break up", "heartbreak", "emotional", "pain"], also: ["breakup songs", "emotional songs"]),
        Mood(name: "Devotional", words: ["devotional", "bhakti", "bhakthi", "god", "devudu"], also: ["bhakti songs", "devotional hits"]),
        Mood(name: "Rock", words: ["rock"], also: ["rock hits"]),
        Mood(name: "Hip hop", words: ["hip hop", "hiphop", "rap"], also: ["rap songs"]),
        Mood(name: "Lo-fi", words: ["lo fi", "lofi", "chill"], also: ["lofi chill"]),
        Mood(name: "Party", words: ["party", "club", "pub"], also: ["party hits"]),
        Mood(name: "Workout", words: ["workout", "gym", "motivational", "motivation", "running"], also: ["gym songs", "motivational songs"]),
        Mood(name: "Classical", words: ["classical", "carnatic", "semi classical"], also: ["classical film songs"]),
        Mood(name: "Wedding", words: ["wedding", "marriage", "pelli", "sangeet"], also: ["pelli songs", "marriage songs"]),
        Mood(name: "Travel", words: ["travel", "road trip", "roadtrip", "driving", "drive", "journey", "long drive"], also: ["road trip songs", "long drive songs"]),
        Mood(name: "Low", words: ["low", "feeling low", "lonely", "alone", "mood off"], also: ["heart touching songs"], lists: ["sad", "emotional", "heart touching", "breakup", "feel", "pain", "sentiment"], ask: "emotional sad"),
        Mood(name: "Slow day", words: ["slow day", "slow", "lazy", "sunday", "peaceful", "cozy"], also: ["relaxing songs"], lists: ["soothing", "melody", "melodies", "relaxing", "chill", "calm", "soft", "lofi", "unwind"], ask: "soothing melody"),
        Mood(name: "Rain", words: ["rain", "rainy", "vaana", "monsoon"], also: ["rain songs"]),
        Mood(name: "Sleep", words: ["sleep", "night", "lullaby"], also: ["night songs"]),
        Mood(name: "Kids", words: ["kids", "children", "rhymes"], also: ["kids songs"]),
        Mood(name: "Happy", words: ["happy", "feel good", "feelgood", "cheerful"], also: ["feel good songs"]),
        Mood(name: "Duet", words: ["duet", "duets"], also: ["love duets"]),
        Mood(name: "Patriotic", words: ["patriotic", "desh bhakti", "independence day", "republic day"], also: ["desh bhakti songs"]),
        Mood(name: "Birthday", words: ["birthday"], also: ["happy birthday songs"]),
        Mood(name: "Mother", words: ["mother", "amma", "maa"], also: ["amma songs", "mother sentiment songs"]),
        Mood(name: "Father", words: ["father", "nanna"], also: ["nanna songs", "father sentiment songs"]),
        Mood(name: "Sankranthi", words: ["sankranthi", "sankranti", "pongal", "bhogi"], also: ["sankranti festival songs"]),
        Mood(name: "Bathukamma", words: ["bathukamma", "batukamma"], also: ["batukamma songs"]),
        Mood(name: "Bonalu", words: ["bonalu", "bonala"], also: ["bonala patalu"]),
        Mood(name: "Ganesh", words: ["ganesh", "vinayaka", "ganpati", "vinayaka chavithi"], also: ["vinayaka chavithi songs"]),
        Mood(name: "Ayyappa", words: ["ayyappa"], also: ["ayyappa swamy songs"]),
        Mood(name: "Holi", words: ["holi"], also: ["holi festival songs"]),
        Mood(name: "Diwali", words: ["diwali", "deepavali"], also: ["diwali festival songs"]),
        Mood(name: "New year", words: ["new year"], also: ["new year party songs"]),
        Mood(name: "Christmas", words: ["christmas"], also: ["christmas hits"]),
        Mood(name: "Friendship", words: ["friendship", "friends", "friend"], also: ["friendship songs"]),
    ]
    /// Languages by every name people use. The first one is what the app calls it.
    static let tongues: [(String, [String])] = [
        ("Telugu", ["telugu", "tollywood"]), ("Hindi", ["hindi", "bollywood"]), ("English", ["english"]), ("Tamil", ["tamil", "kollywood"]), ("Kannada", ["kannada", "sandalwood"]),
        ("Malayalam", ["malayalam", "mollywood"]), ("Punjabi", ["punjabi"]), ("Bengali", ["bengali", "bangla"]), ("Marathi", ["marathi"]), ("Bhojpuri", ["bhojpuri"]), ("Gujarati", ["gujarati"]),
    ]
    private static let filler: Set<String> = ["song", "songs", "music", "hits", "hit", "best", "top", "playlist", "playlists", "all", "time", "super", "good", "great", "nice", "popular", "trending", "famous", "the", "of", "and", "some", "play", "movie", "movies", "film", "films", "cinema", "mix", "collection", "list", "for", "me", "in", "from", "audio", "video", "mode", "mood"]

    var mood: Mood?
    var tongue: String?
    /// "new", "old", "90s", "2000s", "2015"
    var time: String?
    var rest: [String] = []
    /// The words without the language: the name, if it is one. "Love Story" is a film, not a mood.
    var name = ""
    /// "songs like buttabomma"
    var like: String?
    /// Who it is about, as people write it: "mahesh babu" in "mahesh babu mass songs".
    var who: String { rest.joined(separator: " ") }
    /// A name together with a mood, a time or the word "songs": playlists about that person have the answer.
    private(set) var many = false
    var about: Bool { like == nil && !rest.isEmpty && rest.count < 5 && (mood != nil || time != nil || many) }
    /// It names nothing: an open search.
    var open: Bool { rest.isEmpty && (mood != nil || tongue != nil || time != nil) }

    init(_ text: String) {
        var t = " " + text.lowercased().replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression) + " "
        if let r = t.range(of: #"^ (play |find )?(some )?(songs?|music) (like|similar to|same as) "#, options: .regularExpression) { like = t[r.upperBound...].trimmingCharacters(in: .whitespaces); name = Taste.key(like!); rest = [like!]; return }
        many = [" songs ", " hits ", " playlist ", " music ", " best of "].contains { t.contains($0) }
        t = " " + t.split(separator: " ").map { Ask.spelled(String($0)) }.joined(separator: " ") + " "
        func cut(_ w: String) -> Bool { guard t.contains(" \(w) ") else { return false }; t = t.replacingOccurrences(of: " \(w) ", with: " "); return true }
        for (name, words) in Ask.tongues { for w in words where cut(w) { tongue = tongue ?? name } }
        name = Taste.key(t.split(separator: " ").map(String.init).filter { !["song", "songs", "movie", "film", "album"].contains($0) }.joined(separator: " "))
        for (w, m) in Ask.moods.flatMap({ m in m.words.map { ($0, m) } }).sorted(by: { $0.0.count > $1.0.count }) where mood == nil || mood!.name == m.name { if cut(w) { mood = m } }
        for w in ["new", "latest", "recent", "newest"] where cut(w) { time = "new" }
        for w in ["old", "evergreen", "golden", "retro", "classic", "classics"] where cut(w) { time = time ?? "old" }
        if let r = t.range(of: #" (19|20)?\d0 ?s "#, options: .regularExpression) { time = t[r].replacingOccurrences(of: " ", with: ""); t.replaceSubrange(r, with: " ") }
        else if let r = t.range(of: #" (19[5-9]|20[0-3])\d "#, options: .regularExpression) { time = t[r].trimmingCharacters(in: .whitespaces); t.replaceSubrange(r, with: " ") }
        rest = t.split(separator: " ").map(String.init).filter { !Ask.filler.contains($0) }
        // Still typing "mass son…"
        if rest.count == 1, rest[0].count < 5, "songs".hasPrefix(rest[0]) { rest = [] }
    }

    /// "telgu" is telugu and "melodi" is melody: one letter wrong in a longer word is forgiven, unless it is a name the app knows.
    private static let known: [String] = (moods.flatMap(\.words) + tongues.flatMap(\.1)).filter { $0.count > 4 && !$0.contains(" ") }
    static func spelled(_ w: String) -> String {
        guard w.count > 4, !known.contains(w), !filler.contains(w), !["songs", "movie", "latest"].contains(w), !names.contains(w) else { return w }
        return known.first { $0.first == w.first && near(Array(w), Array($0)) } ?? w
    }
    nonisolated static let names = Set(Library.nameWords)
    /// At most one letter added, missing, different or swapped with the next one.
    private static func near(_ a: [Character], _ b: [Character]) -> Bool {
        guard abs(a.count - b.count) < 2 else { return false }
        var i = 0
        while i < a.count, i < b.count, a[i] == b[i] { i += 1 }
        let x = a[i...], y = b[i...]
        return x.dropFirst().elementsEqual(y.dropFirst()) || x.dropFirst().elementsEqual(y) || x.elementsEqual(y.dropFirst()) || (x.count > 1 && y.count > 1 && x[i] == y[i + 1] && x[i + 1] == y[i] && x.dropFirst(2).elementsEqual(y.dropFirst(2)))
    }

    /// The language a text says it is in: by a word, or by its letters.
    static func tongue(of s: String) -> Set<String> {
        let words = Set(s.lowercased().split { !$0.isLetter }.map(String.init))
        var out = Set(tongues.filter { $0.1.contains(where: words.contains) }.map(\.0))
        for u in s.unicodeScalars {
            switch u.value {
            case 0x0C00...0x0C7F: out.insert("Telugu")
            case 0x0B80...0x0BFF: out.insert("Tamil")
            case 0x0C80...0x0CFF: out.insert("Kannada")
            case 0x0D00...0x0D7F: out.insert("Malayalam")
            case 0x0980...0x09FF: out.insert("Bengali")
            case 0x0A00...0x0A7F: out.insert("Punjabi")
            case 0x0900...0x097F: out.formUnion(["Hindi", "Marathi", "Bhojpuri"])
            default: break
            }
        }
        return out
    }
    /// True for something that says it is in another language than the wanted one.
    static func foreign(_ s: String, _ wanted: String) -> Bool { let t = tongue(of: s); return !t.isEmpty && !t.contains(wanted) }
}

/// Answers an open search. It looks for playlists by many different people, keeps the ones that really are
/// about it, and puts a song higher the more of them have it.
@MainActor struct Blend {
    struct Answer: Codable { let title: String, lists: [SongList], films: [SongList], songs: [Item] }
    /// YouTube didn't answer: no internet, or asked too much.
    private(set) static var busy = false
    private static let junk = ["karaoke", "instrumental", "jukebox", "ringtone", "bgm", "slowed", "8d ", "status", "nonstop", "non stop", "back to back", "full songs", "all songs", "dialogue", "trailer", "teaser", "shorts", "cover song", "mashup", "reaction"]
    /// A whole collection in one long video isn't a song.
    private static let long = [" songs", " hits", "playlist", "geethalu", " movie", "best of", "1 hour", " hours", "minutes", " vol.", "lofi mix"]
    /// Named after a channel instead of a singer: a video somebody uploaded.
    private static func channel(_ s: Item) -> Bool { let t = s.singer.lowercased(), n = s.name.lowercased(); return t.isEmpty || n.hasPrefix("#") || ["lyr", "song with", "youtube", " hd", "4k"].contains(where: n.contains) || ["music", "record", "production", "movie", "film", "video", "audio", "studio", "channel", "official", "telugu", "hindi", "club", "topic", "cinema", "entertainment", "tv", "series", "pictures", "playback", "creations", "paata", " arts"].contains(where: t.contains) }
    /// "Mass" is also a church service.
    private static let church = ["church", "catholic", "latin mass", "tagalog", "holy mass", "liturg", "gregorian", "jesus", "christ", "requiem", "choir", "ordinary time", "opm"]

    static func answer(_ a: Ask, language: String, library: Library, singers: [String: Double]) async -> Answer? {
        busy = false
        // A singer can be from anywhere, so then only a language that was asked for counts.
        let who = a.about ? a.who : "", spoken = a.tongue ?? (who.isEmpty ? language : nil), tongue = spoken ?? ""
        func foreign(_ s: String) -> Bool { spoken.map { Ask.foreign(s, $0) } ?? false }
        let time = a.time.map { $0 + " " } ?? "", what = a.mood?.name.lowercased() ?? "", mood = what.isEmpty ? "" : (a.mood?.ask ?? what) + " "
        var asks = ["\(tongue) \(time)\(mood)songs"]
        if !who.isEmpty { let l = spoken.map { " " + $0 } ?? ""; asks = ["\(who)\(l) \(time)\(mood)songs", "\(who)\(l) \(mood.isEmpty ? "hits" : mood + "hits")", "best of \(who)\(l)"]; if spoken == nil { asks[1] = "\(who) \(language) \(mood)songs" } }
        else if let m = a.mood { asks += m.also.map { "\(tongue) \(time)\($0)" }; if a.time != nil { asks.append("\(tongue) \(time)songs") } } else { asks += ["\(tongue) \(time)hit songs", "best \(time)\(tongue) songs"] }

        // Everybody's lists for two ways of asking, and YouTube Music's own. Not more: YouTube stops
        // answering for a while when it is asked too much.
        asks = Array(asks.prefix(2))
        typealias Hit = (l: SongList, rank: Int, own: Bool)
        let hits = await withTaskGroup(of: [Hit]?.self) { g in
            for (i, q) in asks.enumerated() {
                g.addTask { await Finder.lists(q)?.enumerated().map { ($0.element, $0.offset + i * 4, false) } }
                if i == 0, who.isEmpty { g.addTask { await Finder.featured(q)?.enumerated().map { ($0.element, $0.offset, true) } } }
            }
            var all: [Hit]?
            for await h in g { if let h { all = (all ?? []) + h } }
            return all
        }
        guard let hits else { busy = true; return nil }
        // Years that fit, for songs from films the app knows.
        let now = Calendar.current.component(.year, from: Date())
        func fits(_ s: Item) -> Bool {
            guard let w = a.time, tongue == "Telugu", let y = Library.film(of: s.name)?.by.flatMap({ Int($0) }) else { return true }
            if w == "new" { return y >= now - 2 }
            if w == "old" { return y < 2005 }
            let n = Int(w.filter(\.isNumber)) ?? 0
            if w.hasSuffix("s") { let from = n > 1900 ? n : n < 40 ? 2000 + n : 1900 + n; return (from..<from + 10).contains(y) }
            return y == n
        }
        let names = Set((a.mood?.words ?? []) + (a.mood?.lists ?? []) + (a.mood.map { [$0.name.lowercased()] } ?? []))
        func about(_ s: String) -> Bool {
            let t = " " + s.lowercased().replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression) + " "
            return named(t) && (names.isEmpty || names.contains { t.contains(" \($0) ") }) && inTime(t)
        }
        func named(_ t: String) -> Bool { a.rest.allSatisfy { t.contains(" \($0)") } }
        /// Lists that are only half about it: the right person or years, but not the mood.
        func half(_ s: String) -> Bool {
            let t = " " + s.lowercased().replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression) + " "
            return who.isEmpty ? a.time != nil && inTime(t) : named(t)
        }
        func inTime(_ t: String) -> Bool {
            guard let w = a.time else { return true }
            let year = String(Calendar.current.component(.year, from: Date()))
            return (w == "new" ? ["new", "latest", "trending", year, String(Int(year)! - 1)] : w == "old" ? ["old", "evergreen", "golden", "classic", "80s", "90s", "retro"] : [w, String(w.suffix(3))]).contains { t.contains(" \($0) ") }
        }
        var seen = Set<String>(), ranked: [(l: SongList, p: Double)] = []
        for h in hits where seen.insert(h.l.id).inserted {
            let n = h.l.name, low = n.lowercased()
            guard !foreign(n), !junk.contains(where: low.contains), !(a.mood?.name == "Mass" && church.contains(where: low.contains)) else { continue }
            var p = about(n) ? 4.0 : half(n) ? 2 : 0
            // "Motivational songs 2026" isn't an answer to "new songs".
            if a.mood == nil, Ask(n).mood != nil { p -= 3 }
            if Ask.tongue(of: n).contains(spoken ?? language) { p += 1.5 }
            p += log10(views(h.l.by ?? "") + 1) * 0.5 - Double(h.rank) * 0.08 + (h.own ? 1 : 0)
            ranked.append((h.l, p))
        }
        ranked.sort { $0.p > $1.p }
        // One list per person, so the answer isn't one person's taste.
        var by: [String: Int] = [:], picked: [SongList] = [], spare: [SongList] = []
        for (l, _) in ranked {
            let who = (l.by ?? "").components(separatedBy: " • ")[0]
            guard by[who, default: 0] < (who == "YouTube Music" ? 2 : 1) else { continue }
            by[who, default: 0] += 1
            if about(l.name) { picked.append(l) } else { spare.append(l) }
        }
        picked = Array(picked.prefix(8))
        if picked.count < 5 { picked += spare.filter { (who.isEmpty && a.time == nil) || half($0.name) }.prefix(5 - picked.count) }
        // One playlist with a name in it says little: that is looked up as a name.
        guard picked.count >= (who.isEmpty ? 1 : 3) else { return nil }

        var songs: [String: (item: Item, p: Double, lists: Int, first: Int)] = [:], n = 0
        await withTaskGroup(of: (Int, [Item]).self) { g in
            for (i, l) in picked.enumerated() { g.addTask { (i, await library.songs(in: l) ?? []) } }
            for await (i, items) in g {
                let good = items.prefix(150).filter { s in guard fits(s) else { return false }; let t = (s.name + " " + s.detail).lowercased(); return !foreign(s.name + " " + s.detail) && !junk.contains(where: t.contains) && !long.contains(where: s.name.lowercased().contains) && Taste.key(s.name) != Taste.key(s.singer) && (Library.film(of: s.name) != nil || !Library.isFilm(s.name)) }
                var own = Set<String>()
                for (r, s) in good.enumerated() {
                    let k = Taste.key(s.name)
                    guard own.insert(k).inserted else { continue }
                    n += 1
                    // The top of a long list says more than its end.
                    let p = (1 - 0.5 * Double(r) / Double(max(20, good.count))) / (1 + 0.08 * Double(i))
                    if let old = songs[k] { songs[k] = (channel(old.item) && !channel(s) ? s : old.item, old.p + p, old.lists + 1, min(old.first, i * 200 + r)) } else { songs[k] = (s, p, 1, i * 200 + r) }
                }
            }
        }
        func points(_ v: (item: Item, p: Double, lists: Int, first: Int)) -> Double { v.p - (channel(v.item) ? 0.45 : 0) + (spoken == nil && (language == "Telugu" && Library.film(of: v.item.name) != nil || Ask.tongue(of: v.item.name + v.item.detail).contains(language)) ? 0.4 : 0) + max(-1, min(3, singers[v.item.singer] ?? 0)) * 0.12 }
        let order = songs.values.sorted { let x = points($0), y = points($1); return x == y ? $0.first < $1.first : x > y }
        var each: [String: Int] = [:], out: [Item] = []
        for v in order where out.count < 60 {
            guard !who.isEmpty || each[v.item.singer, default: 0] < 6 else { continue }
            each[v.item.singer, default: 0] += 1
            out.append(v.item)
        }
        // The films these songs come from, the ones with the most of them first.
        var films: [String: (SongList, Double)] = [:]
        if tongue == "Telugu" || !who.isEmpty { for v in order.prefix(150) { if let f = Library.film(of: v.item.name) { films[f.id, default: (f, 0)].1 += v.p } } }
        let common = order.filter { $0.lists > 1 }.count
        log("blend \(tongue) \(time)\(what): \(picked.count) lists by \(Set(picked.map { ($0.by ?? "").components(separatedBy: " • ")[0] }).count) people, \(n) songs, \(common) in more than one")
        let title = [who.isEmpty ? nil : who, spoken, a.time, a.mood?.name.lowercased(), "songs"].compactMap { $0 }.joined(separator: " ")
        return Answer(title: title, lists: picked, films: films.values.sorted { $0.1 > $1.1 }.prefix(12).map(\.0), songs: out)
    }
    /// "songs like buttabomma": what people play next to it.
    static func like(_ name: String) async -> Answer? {
        busy = true
        var r = searchRequest(name); r.timeoutInterval = 8; r.httpShouldHandleCookies = false
        guard let (d, _) = try? await URLSession.shared.data(for: r), let j = try? JSONSerialization.jsonObject(with: d), let s = AdFreePlayer.songs(in: j).first else { return nil }
        busy = false
        let near: [Item] = await withCheckedContinuation { c in Taste.similar(to: s.song.id) { f in c.resume(returning: f.map { Item(id: $0.pick.id, name: $0.pick.name, detail: $0.pick.detail) }) } }
        let key = Taste.key(s.song.name)
        return Answer(title: "Songs like \(s.song.name)", lists: [], films: [], songs: near.filter { Taste.key($0.name) != key })
    }
    /// "Aditya Music • 1.6M views"
    private static func views(_ s: String) -> Double {
        guard let r = s.range(of: #"[\d.]+[KMB]? views"#, options: .regularExpression) else { return 0 }
        let t = s[r].dropLast(6), n = Double(t.filter { $0.isNumber || $0 == "." }) ?? 0
        return n * (t.hasSuffix("K") ? 1e3 : t.hasSuffix("M") ? 1e6 : t.hasSuffix("B") ? 1e9 : 1)
    }
}

/// Puts what was found for a name in a better order: the name itself first, then your language and singers.
@MainActor enum Order {
    static func songs(_ l: [Item], for a: Ask, text: String, language: String, singers: [String: Double]) -> [Item] {
        let q = a.name, wanted = a.tongue ?? language
        var seen = Set<String>()
        return l.enumerated().map { i, s -> (Item, Double) in
            let k = Taste.key(s.name), t = Ask.tongue(of: s.name + " " + s.detail)
            var p = 10 / Double(i + 4)
            if k == q { p += 1.6 } else if k.hasPrefix(q) { p += 0.4 }
            if t.contains(wanted) || (wanted == "Telugu" && Library.film(of: s.name) != nil) { p += 0.9 }
            else if !t.isEmpty { p -= a.tongue == nil ? 0.9 : 2 }
            return (s, p + max(-1, min(3, singers[s.singer] ?? 0)) * 0.15)
        }.sorted { $0.1 > $1.1 }.map(\.0).filter { seen.insert(Taste.key($0.name) + $0.singer).inserted }
    }
    static func films(_ l: [SongList], for a: Ask, language: String) -> [SongList] {
        let wanted = a.tongue ?? language
        return l.enumerated().map { i, f -> (SongList, Double) in (f, 10 / Double(i + 4) + (Ask.tongue(of: f.name).contains(wanted) ? 1.2 : Ask.foreign(f.name, wanted) ? -1.2 : 0)) }.sorted { $0.1 > $1.1 }.map(\.0)
    }
}

/// Words to choose while typing, in one row.
struct Chips: View {
    let words: [String], tap: (String) -> Void
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(words, id: \.self) { w in
                    Button { tap(w) } label: { Text(w).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 14).frame(height: 40).background(cream.opacity(0.14), in: .capsule).contentShape(.capsule) }.buttonStyle(.plain)
                }
            }
        }.contentMargins(.horizontal, 20, for: .scrollContent).scrollIndicators(.hidden)
    }
}

/// How much room the player and the search bar take at the bottom. Pages scroll past it.
private struct BarSpace: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues { var barSpace: CGFloat { get { self[BarSpace.self] } set { self[BarSpace.self] = newValue } } }
private struct ClearOfBar: ViewModifier {
    @Environment(\.barSpace) private var space
    func body(content: Content) -> some View { content.contentMargins(.bottom, space + 12, for: .scrollContent) }
}
extension View { func clearOfBar() -> some View { modifier(ClearOfBar()) } }
