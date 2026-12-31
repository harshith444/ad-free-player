import SwiftUI

/// Ready-made playlists for a moment: in Telugu, and mixed with Hindi. Their songs come with the app
/// (modes.json, made with "-makemodes"), so they open at once. New songs and party songs are looked for again
/// after a week, when one of those is opened.
struct Mode: Identifiable {
    let name: String, small: String, sign: String, ask: String, colour: Color
    var id: String { ask }
    var ages: Bool { ["new", "party"].contains(ask) }
    static let forest = Color(red: 0, green: 0.42, blue: 0.35), earth = Color(red: 0.55, green: 0.29, blue: 0.05), coal = Color(red: 0.2, green: 0.19, blue: 0.2), wine = Color(red: 0.42, green: 0.08, blue: 0.13)
    static let moments = [
        Mode(name: "Drive mode", small: "Songs for the road", sign: "car.fill", ask: "drive", colour: forest),
        Mode(name: "Low mode", small: "For when you feel low", sign: "cloud.rain.fill", ask: "feeling low", colour: coal),
        Mode(name: "Party mode", small: "Loud and fast", sign: "speaker.wave.3.fill", ask: "party", colour: tomato),
        Mode(name: "Devotional mode", small: "Bhakti songs", sign: "flame.fill", ask: "devotional", colour: earth),
        Mode(name: "Slow day", small: "Soft and easy", sign: "cup.and.saucer.fill", ask: "slow day", colour: wine),
    ]
    static let more = [
        Mode(name: "New songs", small: "Just out", sign: "bolt.fill", ask: "new", colour: forest),
        Mode(name: "Love", small: "Romantic songs", sign: "heart.fill", ask: "love", colour: wine),
        Mode(name: "90s", small: "The old favourites", sign: "radio.fill", ask: "90s", colour: earth),
    ]
    static let all = moments + more
    var telugu: SongList { SongList(id: "mode:\(ask):Telugu", name: name, art: "", star: false, by: "Telugu • \(small)") }
    var mixed: SongList { SongList(id: "mode:\(ask):Telugu+Hindi", name: name, art: "", star: false, by: "Telugu + Hindi • \(small)") }
    static func of(_ l: SongList) -> Mode? { l.id.hasPrefix("mode:") ? all.first { l.id.hasPrefix("mode:\($0.ask):") } : nil }
}

/// The songs of the modes, by "drive Telugu".
@MainActor enum ModeSongs {
    struct Kept: Codable { var made: Date, songs: [Item] }
    private static let own: [String: Kept] = Bundle.main.url(forResource: "modes", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: Kept].self, from: $0) } ?? [:]
    private static var newer = Saved<[String: Kept]>("modes", [:])
    private static var looking = false

    static func songs(_ l: SongList, _ library: Library) async -> [Item]? {
        guard let m = Mode.of(l) else { return nil }
        let tongues = l.id.components(separatedBy: ":").last!.components(separatedBy: "+")
        var parts: [[Item]] = [], old: [String] = []
        for t in tongues {
            let key = "\(m.ask) \(t)"
            let kept = [own[key], newer.value[key]].compactMap { $0 }.max { $0.made < $1.made }
            if let kept { parts.append(kept.songs); if m.ages, Date().timeIntervalSince(kept.made) > 7 * 86400 { old.append(t) } }
            else if let s = await look(m, t, library) { parts.append(s) }
        }
        if !old.isEmpty, !looking { looking = true; Task { for t in old { _ = await look(m, t, library) }; looking = false } }
        let all = weave(parts)
        return all.isEmpty ? nil : all
    }
    /// One Telugu, one Hindi, and so on. No song twice.
    private static func weave(_ p: [[Item]]) -> [Item] {
        var out: [Item] = [], seen = Set<String>()
        for i in 0..<(p.map(\.count).max() ?? 0) { for l in p where i < l.count { if seen.insert(Taste.key(l[i].name)).inserted { out.append(l[i]) } } }
        return Array(out.prefix(80))
    }
    static func look(_ m: Mode, _ tongue: String, _ library: Library) async -> [Item]? {
        guard let a = await Blend.answer(Ask("\(tongue) \(m.ask) songs"), language: tongue, library: library, singers: [:]), a.songs.count >= 15 else { return nil }
        // Some people's playlists mix languages: a song that is known from the other language's list goes.
        let others = Set(own.filter { !$0.key.hasSuffix(tongue) }.flatMap { $0.value.songs.map { Taste.key($0.name) } })
        let songs = a.songs.filter { !others.contains(Taste.key($0.name)) }
        newer.value["\(m.ask) \(tongue)"] = Kept(made: Date(), songs: songs)
        return songs
    }
}

struct ModeTile: View {
    let mode: Mode, mixed: Bool
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .topLeading) {
                mode.colour
                Image(systemName: mode.sign).font(.system(size: w * 0.62, weight: .black)).foregroundStyle(.black.opacity(0.2)).rotationEffect(.degrees(-10)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).offset(x: w * 0.12, y: w * 0.1)
                Image(systemName: mode.sign).font(.system(size: w * 0.17, weight: .bold)).foregroundStyle(marigold).padding(w * 0.09).frame(maxWidth: .infinity, alignment: .trailing)
                VStack(alignment: .leading, spacing: 0) {
                    Text(mode.name).font(.system(size: w * 0.21, weight: .black)).fontWidth(.compressed).textCase(.uppercase).lineLimit(2).minimumScaleFactor(0.6).lineSpacing(-w * 0.04)
                    Text(mixed ? "Telugu + Hindi" : "Telugu").font(.system(size: max(12, w * 0.085), weight: .semibold)).opacity(0.85)
                }.foregroundStyle(cream).padding(w * 0.09).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }.clipped()
        }.accessibilityHidden(true)
    }
}

struct ModeRow: View {
    let title: String, modes: [Mode], mixed: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).poster(30).padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(modes) { m in
                        NavigationLink(value: mixed ? m.mixed : m.telugu) { ModeTile(mode: m, mixed: mixed).frame(width: 150, height: 150).clipShape(.rect(cornerRadius: 8)).contentShape(.rect) }
                            .buttonStyle(.plain).accessibilityLabel("\(m.name), \(mixed ? "Telugu and Hindi" : "Telugu")")
                    }
                }
            }.contentMargins(.horizontal, 20, for: .scrollContent).scrollIndicators(.hidden).frame(height: 150)
        }
    }
}
