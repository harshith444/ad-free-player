import Foundation

/// A playlist, written the same way as the iPhone app's.
struct Playlist: Codable {
    struct Item: Codable { var id: String, name: String, detail: String }
    var id = UUID()
    var name: String
    var items: [Item] = []
    var songs: [Found] { items.map { Found(song: Song(id: $0.id, name: $0.name), detail: $0.detail) } }
    var count: String { items.count == 1 ? "1 song" : "\(items.count) songs" }
}

/// The user's playlists, kept in one file on this Mac.
final class Playlists {
    private let file: URL
    private(set) var all: [Playlist] = []
    var onChange: (() -> Void)?

    init(file: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Ad free player/playlists.json")) {
        self.file = file
        guard let d = try? Data(contentsOf: file) else { return }
        if let l = try? JSONDecoder().decode([Playlist].self, from: d) { all = l; return }
        // Never write over a file that can't be read: keep it next to the new one.
        log("playlists.json can't be read, keeping a copy")
        try? FileManager.default.copyItem(at: file, to: file.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json"))
    }
    subscript(id: UUID) -> Playlist? { all.first { $0.id == id } }
    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(all).write(to: file, options: .atomic)
        } catch { log("playlists: \(error)") }
        onChange?()
    }
    private func edit(_ id: UUID, _ f: (inout Playlist) -> Void) { if let i = all.firstIndex(where: { $0.id == id }) { f(&all[i]); save() } }
    @discardableResult func make(_ name: String, with s: Found? = nil) -> UUID {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines), p = Playlist(name: n.isEmpty ? "My playlist" : n)
        all.insert(p, at: 0); save()
        if let s = s { add(s, to: p.id) }
        return p.id
    }
    func has(_ s: Song, in id: UUID) -> Bool { self[id]?.items.contains { $0.id == s.id } ?? false }
    func add(_ s: Found, to id: UUID) { if !has(s.song, in: id) { edit(id) { $0.items.append(.init(id: s.song.id, name: s.song.name, detail: s.detail)) } } }
    func remove(_ s: Song, from id: UUID) { edit(id) { $0.items.removeAll { $0.id == s.id } } }
    func rename(_ id: UUID, _ name: String) { let n = name.trimmingCharacters(in: .whitespacesAndNewlines); if !n.isEmpty { edit(id) { $0.name = n } } }
    func delete(_ id: UUID) { all.removeAll { $0.id == id }; save() }
    /// `to` is the gap the song is dropped in, counted before it is taken out.
    func move(_ id: UUID, _ from: Int, _ to: Int) {
        edit(id) { p in
            guard p.items.indices.contains(from), (0...p.items.count).contains(to) else { return }
            let s = p.items.remove(at: from)
            p.items.insert(s, at: to > from ? to - 1 : to)
        }
    }
}
