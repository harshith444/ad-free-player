import AVFoundation
import Network
import SwiftUI
import UniformTypeIdentifiers

/// Songs kept on the phone: the user's own files, and Audius songs whose artist allows downloads.
@MainActor final class Offline: ObservableObject {
    struct Kept: Codable { var item: Item, file: String }
    private var saved = Saved<[Kept]>("offline", [])
    @Published private(set) var saving: Set<String> = []
    @Published var message: String?
    private(set) var online = true
    private let net = NWPathMonitor()
    private let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Offline")

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for k in saved.value { picture(k) }
        net.pathUpdateHandler = { [weak self] p in
            let yes = p.status == .satisfied
            Task { @MainActor in guard let self, self.online != yes else { return }; self.online = yes; log(yes ? "internet is back" : "no internet") }
        }
        net.start(queue: .main)
    }
    var songs: [Item] { saved.value.map(\.item) }
    /// Where the song is on this phone. The app's folder moves with every install, so it is never stored.
    func file(_ id: String) -> URL? { saved.value.first { $0.item.id == id }.map { folder.appending(path: $0.file) } }
    private func picture(_ k: Kept) {
        let u = folder.appending(path: k.file + ".jpg")
        if FileManager.default.fileExists(atPath: u.path) { Covers.know(k.item.id, u.absoluteString) }
    }
    private func keep(_ k: Kept) { objectWillChange.send(); saved.value.insert(k, at: 0); picture(k); log("kept offline: \(k.item.name)") }

    #if DEBUG
    /// For the self test: act as if the internet were gone.
    func pretend(online o: Bool) { online = o }
    #endif

    func add(_ files: [URL]) async {
        var bad = 0
        for f in files {
            let open = f.startAccessingSecurityScopedResource()
            defer { if open { f.stopAccessingSecurityScopedResource() } }
            let name = UUID().uuidString + "." + f.pathExtension, to = folder.appending(path: name)
            do { try FileManager.default.copyItem(at: f, to: to) } catch { log("couldn't copy a file: \(error.localizedDescription)"); bad += 1; continue }
            let a = AVURLAsset(url: to)
            guard (try? await a.load(.isPlayable)) == true else { try? FileManager.default.removeItem(at: to); bad += 1; continue }
            let tags = (try? await a.load(.commonMetadata)) ?? []
            func text(_ k: AVMetadataIdentifier) async -> String {
                guard let i = AVMetadataItem.metadataItems(from: tags, filteredByIdentifier: k).first else { return "" }
                return ((try? await i.load(.stringValue)) ?? nil) ?? ""
            }
            if let i = AVMetadataItem.metadataItems(from: tags, filteredByIdentifier: .commonIdentifierArtwork).first, let d = (try? await i.load(.dataValue)) ?? nil { try? d.write(to: folder.appending(path: name + ".jpg")) }
            let title = await text(.commonIdentifierTitle), by = await text(.commonIdentifierArtist), film = await text(.commonIdentifierAlbumName)
            keep(Kept(item: Item(id: "file:" + name, name: title.isEmpty ? f.deletingPathExtension().lastPathComponent : title, detail: [film, by].filter { !$0.isEmpty }.joined(separator: " • "), url: "offline:"), file: name))
        }
        if bad > 0 { message = bad == 1 ? "One file couldn't be added. It may be locked or not a song." : "\(bad) files couldn't be added. They may be locked or not songs." }
    }
    /// Only for songs whose artist turned downloads on (`free`).
    func save(_ s: Item) async {
        guard s.free == true, s.id.hasPrefix("audius:"), file(s.id) == nil, !saving.contains(s.id) else { return }
        saving.insert(s.id); defer { saving.remove(s.id) }
        let id = String(s.id.dropFirst(7)), name = "audius-\(id).mp3", to = folder.appending(path: name)
        guard let u = URL(string: "https://api.audius.co/v1/tracks/\(id)/download?app_name=HellNO"),
              let (t, r) = try? await URLSession.shared.download(from: u), (r as? HTTPURLResponse)?.statusCode == 200 else { message = "Couldn't save \(s.name). Try again."; return }
        try? FileManager.default.removeItem(at: to)
        guard (try? FileManager.default.moveItem(at: t, to: to)) != nil, (try? await AVURLAsset(url: to).load(.isPlayable)) == true else { try? FileManager.default.removeItem(at: to); message = "Couldn't save \(s.name)."; return }
        if let c = await Covers.get(s.id), let d = c.jpegData(compressionQuality: 0.9) { try? d.write(to: folder.appending(path: name + ".jpg")) }
        keep(Kept(item: s, file: name))
    }
    func remove(_ id: String) {
        guard let i = saved.value.firstIndex(where: { $0.item.id == id }) else { return }
        objectWillChange.send()
        let k = saved.value.remove(at: i)
        for f in [k.file, k.file + ".jpg"] { try? FileManager.default.removeItem(at: folder.appending(path: f)) }
    }
}

/// The way to the offline songs on the first screen.
struct OfflineCard: View {
    @EnvironmentObject var offline: Offline
    var body: some View {
        NavigationLink(value: OfflinePage.Way()) {
            HStack(spacing: 16) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 34, weight: .bold))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Offline songs").poster(26)
                    Text(offline.songs.isEmpty ? "Add your own song files" : "\(offline.songs.count) \(offline.songs.count == 1 ? "song" : "songs"), no internet needed").font(.footnote.weight(.semibold))
                }
                Spacer()
                Image(systemName: "chevron.right").font(.headline)
            }.foregroundStyle(cream).padding(18).background(tomato, in: .rect(cornerRadius: 6)).contentShape(.rect)
        }.buttonStyle(.plain).padding(.horizontal, 20)
    }
}

struct OfflinePage: View {
    struct Way: Hashable {}
    @EnvironmentObject var p: Player
    @EnvironmentObject var offline: Offline
    @State private var picking = false
    var body: some View {
        let songs = offline.songs
        List {
            VStack(alignment: .leading, spacing: 16) {
                Text("Offline songs").poster(44)
                Text(songs.isEmpty ? "Add MP3 or M4A files you have on this iPhone or in iCloud Drive. They play without internet." : "These play without internet.").foregroundStyle(cream.opacity(0.8))
                if !songs.isEmpty {
                    HStack(spacing: 10) {
                        BigButton(songs.count == 1 ? "Play 1 song" : "Play \(songs.count) songs", "play.fill", marigold, ink) { p.play(songs, at: 0) }
                        BigButton("Mix", "shuffle", cream.opacity(0.14), cream) { p.play(songs.shuffled(), at: 0) }.frame(width: 110)
                    }
                }
                BigButton("Add song files", "plus", songs.isEmpty ? marigold : cream.opacity(0.14), songs.isEmpty ? ink : cream) { picking = true }
            }.listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 10, trailing: 20))
            ForEach(Array(songs.enumerated()), id: \.element.id) { i, s in
                Row(item: s, on: s.id == p.current?.id) { p.play(songs, at: i) }
            }
            .onDelete { o in o.map { songs[$0].id }.forEach(offline.remove) }
            .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 12))
        }
        .listStyle(.plain).clearOfBar().scrollContentBackground(.hidden).scrollIndicators(.hidden).foregroundStyle(cream)
        .background { LinearGradient(colors: [tomato.mix(with: ink, by: 0.35), ink], startPoint: .top, endPoint: .center).background(ink).ignoresSafeArea() }
        .toolbarBackground(.hidden, for: .navigationBar)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio], allowsMultipleSelection: true) { r in if let f = try? r.get() { Task { await offline.add(f) } } }
    }
}
