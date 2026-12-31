import SwiftUI

struct Playlist: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var items: [Item] = []
    static func == (a: Playlist, b: Playlist) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// The user's own playlists, kept on the phone.
@MainActor final class Playlists: ObservableObject {
    private var saved = Saved<[Playlist]>("playlists", [])
    var all: [Playlist] { saved.value }
    subscript(id: UUID) -> Playlist? { all.first { $0.id == id } }
    private func change(_ f: (inout [Playlist]) -> Void) { objectWillChange.send(); f(&saved.value) }

    @discardableResult func make(_ name: String, _ items: [Item] = []) -> UUID {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines), p = Playlist(name: n.isEmpty ? "My playlist" : n, items: items)
        change { $0.insert(p, at: 0) }
        log("made playlist \(p.name) with \(items.count) songs")
        return p.id
    }
    /// The heart keeps its songs in a playlist of its own, newest first.
    static let liked = UUID(uuidString: "11CED000-0000-4000-8000-000000000001")!
    func isLiked(_ s: Item) -> Bool { has(s, in: Playlists.liked) }
    /// True when the song is liked now.
    func like(_ s: Item) -> Bool {
        if isLiked(s) { toggle(s, in: Playlists.liked); return false }
        if self[Playlists.liked] == nil { change { $0.insert(Playlist(id: Playlists.liked, name: "Liked songs"), at: 0) } }
        edit(Playlists.liked) { $0.items.insert(s, at: 0) }
        return true
    }
    private func edit(_ id: UUID, _ f: (inout Playlist) -> Void) { change { l in if let i = l.firstIndex(where: { $0.id == id }) { f(&l[i]) } } }
    func has(_ s: Item, in id: UUID) -> Bool { self[id]?.items.contains { $0.id == s.id } ?? false }
    /// Adds the song, or takes it out if it is already there.
    func toggle(_ s: Item, in id: UUID) { edit(id) { p in if let i = p.items.firstIndex(where: { $0.id == s.id }) { p.items.remove(at: i) } else { p.items.append(s) } } }
    func rename(_ id: UUID, _ name: String) { let n = name.trimmingCharacters(in: .whitespacesAndNewlines); if !n.isEmpty { edit(id) { $0.name = n } } }
    func move(_ id: UUID, _ from: IndexSet, _ to: Int) { edit(id) { $0.items.move(fromOffsets: from, toOffset: to) } }
    func remove(_ id: UUID, at o: IndexSet) { edit(id) { $0.items.remove(atOffsets: o) } }
    func delete(_ id: UUID) { change { $0.removeAll { $0.id == id } } }
}

/// Four covers in a square, or a note when there are fewer.
struct PlaylistArt: View {
    let list: Playlist
    var body: some View {
        if list.items.count >= 4 {
            GeometryReader { g in
                let h = g.size.width / 2
                VStack(spacing: 0) { ForEach(0..<2) { r in HStack(spacing: 0) { ForEach(0..<2) { c in Cover(id: list.items[r * 2 + c].id).frame(width: h, height: h) } } } }
            }
        } else if let f = list.items.first { Cover(id: f.id) } else { tomato.overlay { Image(systemName: "music.note").font(.largeTitle).foregroundStyle(cream) } }
    }
}

/// "Your playlists" on the first screen.
struct PlaylistRow: View {
    @EnvironmentObject var lists: Playlists
    @State private var naming = false
    @State private var name = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your playlists").poster(30).padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    Button { name = ""; naming = true } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            RoundedRectangle(cornerRadius: 6).strokeBorder(cream.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [7, 6])).frame(width: 132, height: 132)
                                .overlay { Image(systemName: "plus").font(.largeTitle.weight(.semibold)) }
                            Text("New playlist").font(.footnote.weight(.semibold))
                        }.contentShape(.rect)
                    }.buttonStyle(.plain)
                    ForEach(lists.all) { l in
                        NavigationLink(value: l) {
                            VStack(alignment: .leading, spacing: 5) {
                                PlaylistArt(list: l).frame(width: 132, height: 132).clipShape(.rect(cornerRadius: 6))
                                Text(l.name).font(.footnote.weight(.semibold)).lineLimit(1)
                                Text("\(l.items.count) \(l.items.count == 1 ? "song" : "songs")").font(.caption).foregroundStyle(cream.opacity(0.65))
                            }.frame(width: 132, alignment: .leading).contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel("Playlist \(l.name)").accessibilityAddTraits(.isButton)
                    }
                }
            }.contentMargins(.horizontal, 20, for: .scrollContent).scrollIndicators(.hidden).frame(height: 178)
        }
        .alert("New playlist", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Make") { lists.make(name) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// One playlist: play, change the order, take songs out.
struct PlaylistPage: View {
    @EnvironmentObject var p: Player
    @EnvironmentObject var lists: Playlists
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var naming = false
    @State private var deleting = false
    @State private var name = ""
    var body: some View {
        if let l = lists[id] {
            List {
                VStack(alignment: .leading, spacing: 16) {
                    PlaylistArt(list: l).frame(width: 200, height: 200).clipShape(.rect(cornerRadius: 6)).shadow(color: .black.opacity(0.5), radius: 18, y: 12).frame(maxWidth: .infinity)
                    Text(l.name).poster(44).lineLimit(2).minimumScaleFactor(0.6)
                    if l.items.isEmpty { Text("No songs yet. Press ··· next to any song, then Add to playlist.").foregroundStyle(cream.opacity(0.8)) } else {
                        HStack(spacing: 10) {
                            BigButton(l.items.count == 1 ? "Play 1 song" : "Play \(l.items.count) songs", "play.fill", marigold, ink) { p.play(l.items, at: 0) }
                            BigButton("Mix", "shuffle", cream.opacity(0.14), cream) { p.play(l.items.shuffled(), at: 0) }.frame(width: 110)
                        }
                    }
                }.listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 10, trailing: 20))
                ForEach(Array(l.items.enumerated()), id: \.element.id) { i, s in
                    Row(item: s, on: s.id == p.current?.id) { p.play(l.items, at: i, chosen: true) }
                }
                .onMove { lists.move(id, $0, $1) }
                .onDelete { lists.remove(id, at: $0) }
                .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 12))
            }
            .listStyle(.plain).clearOfBar().scrollContentBackground(.hidden).scrollIndicators(.hidden)
            .foregroundStyle(cream)
            .background { LinearGradient(colors: [tomato.mix(with: ink, by: 0.35), ink], startPoint: .top, endPoint: .center).background(ink).ignoresSafeArea() }
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if !l.items.isEmpty { EditButton() }
                Menu {
                    Button("Rename", systemImage: "pencil") { name = l.name; naming = true }
                    Button("Delete playlist", systemImage: "trash", role: .destructive) { deleting = true }
                } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Playlist options")
            }
            .alert("Rename playlist", isPresented: $naming) {
                TextField("Name", text: $name)
                Button("Save") { lists.rename(id, name) }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete \(l.name)?", isPresented: $deleting, titleVisibility: .visible) { Button("Delete playlist", role: .destructive) { dismiss(); lists.delete(id) } }
        }
    }
}

/// Picks the playlists a song goes in.
struct AddSheet: View {
    @EnvironmentObject var lists: Playlists
    @Environment(\.dismiss) private var dismiss
    let song: Item
    @State private var name = ""
    var body: some View {
        NavigationStack {
            List {
                HStack {
                    TextField("New playlist name", text: $name).submitLabel(.done).onSubmit(make)
                    Button("Make", action: make).font(.headline).foregroundStyle(marigold).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }.listRowBackground(cream.opacity(0.1))
                ForEach(lists.all) { l in
                    let there = lists.has(song, in: l.id)
                    Button { lists.toggle(song, in: l.id) } label: {
                        HStack(spacing: 14) {
                            PlaylistArt(list: l).frame(width: 46, height: 46).clipShape(.rect(cornerRadius: 5))
                            Text(l.name).font(.body.weight(.semibold))
                            Spacer()
                            Image(systemName: there ? "checkmark.circle.fill" : "plus.circle").font(.title2).foregroundStyle(there ? marigold : cream.opacity(0.6))
                        }.contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityLabel(there ? "Remove from \(l.name)" : "Add to \(l.name)").listRowBackground(cream.opacity(0.06))
                }
            }
            .scrollContentBackground(.hidden).background(ink).foregroundStyle(cream)
            .navigationTitle(song.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.font(.headline) }
        }.tint(cream).presentationDetents([.medium, .large]).preferredColorScheme(.dark)
    }
    private func make() { guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }; lists.make(name, [song]); name = ""; dismiss() }
}

struct BigButton: View {
    let text: String, icon: String, back: Color, front: Color, tap: () -> Void
    init(_ t: String, _ i: String, _ b: Color, _ f: Color, _ tap: @escaping () -> Void) { text = t; icon = i; back = b; front = f; self.tap = tap }
    var body: some View {
        Button(action: tap) { Label(text, systemImage: icon).font(.headline).lineLimit(1).frame(maxWidth: .infinity).frame(height: 52).background(back, in: .capsule).foregroundStyle(front) }.buttonStyle(.plain)
    }
}

/// Live stations, which play without YouTube.
struct RadioRow: View {
    @EnvironmentObject var p: Player
    let stations: [Item]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Live radio").font(.title3.weight(.bold))
                Text("Works without YouTube").font(.footnote).foregroundStyle(cream.opacity(0.65))
            }.padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(Array(stations.enumerated()), id: \.element.id) { i, s in
                        Button { p.play(stations, at: i, chosen: true) } label: {
                            StationTile(name: s.name).frame(width: 132, height: 132).clipShape(.rect(cornerRadius: 6))
                                .overlay { if s.id == p.current?.id { RoundedRectangle(cornerRadius: 6).strokeBorder(marigold, lineWidth: 4) } }
                        }.buttonStyle(.plain).accessibilityLabel("Play \(s.name) radio")
                    }
                }
            }.contentMargins(.horizontal, 20, for: .scrollContent).scrollIndicators(.hidden).frame(height: 132)
        }
    }
}
struct StationTile: View {
    let name: String
    static let colours = [tomato, Color(red: 0, green: 0.5, blue: 0.42), Color(red: 0.8, green: 0.08, blue: 0.42), Color(red: 0.62, green: 0.34, blue: 0.05), Color(red: 0.45, green: 0.12, blue: 0.3)]
    static func colour(_ n: String) -> Color { colours[n.unicodeScalars.reduce(0) { $0 + Int($1.value) } % colours.count] }
    var body: some View {
        GeometryReader { g in
            StationTile.colour(name).overlay(alignment: .bottomLeading) {
                Text(name).font(.system(size: g.size.width * 0.19, weight: .black)).fontWidth(.compressed).textCase(.uppercase).minimumScaleFactor(0.5).multilineTextAlignment(.leading).foregroundStyle(cream).padding(g.size.width * 0.08)
            }.overlay(alignment: .topTrailing) { Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: g.size.width * 0.15, weight: .bold)).foregroundStyle(cream.opacity(0.8)).padding(g.size.width * 0.08) }
        }
    }
    /// The same tile as a picture, for the player and the lock screen.
    @MainActor static func picture(_ name: String) -> UIImage? { let r = ImageRenderer(content: StationTile(name: name).frame(width: 320, height: 320)); r.scale = 2; return r.uiImage }
}
