import SwiftUI
import AVKit

let ink = Color(red: 0.11, green: 0.04, blue: 0.04), cream = Color(red: 1, green: 0.95, blue: 0.87)
let tomato = Color(red: 0.93, green: 0.27, blue: 0.16), marigold = Color(red: 1, green: 0.70, blue: 0.12)
extension View {
    func poster(_ size: CGFloat) -> some View { font(.system(size: size, weight: .black)).fontWidth(.compressed).textCase(.uppercase) }
}
func clock(_ t: Double) -> String { let s = Int(max(0, t.isFinite ? t : 0)); return "\(s / 60):" + String(format: "%02d", s % 60) }

struct Cover: View {
    let id: String
    @State private var image: UIImage?
    var body: some View {
        Color.white.opacity(0.08)
            .overlay { if let n = Library.station(id) { StationTile(name: n) } else if let i = image ?? Covers.ready(id) { Image(uiImage: i).resizable().scaledToFill() } else { Image(systemName: "music.note").foregroundStyle(cream.opacity(0.3)) } }
            .clipped()
            .task(id: id) { image = await Covers.get(id); if image != nil { speed("first cover") } }
            .accessibilityHidden(true)
    }
}

struct Home: View {
    @EnvironmentObject var offline: Offline
    @EnvironmentObject var p: Player
    @EnvironmentObject var library: Library
    @State private var text = ""
    @State private var full = false
    @State private var path = NavigationPath()
    @State private var keys: CGFloat = 0          // the keyboard's height
    @State private var room: CGFloat = 0          // for the player and the search bar
    @State private var place = ScrollPosition(edge: .top)
    @AppStorage("language") private var language = "Telugu"
    @FocusState private var typing: Bool
    private var isSearch: Bool { typing || p.listening || !text.isEmpty }

    var body: some View {
        NavigationStack(path: $path) { main.navigationDestination(for: SongList.self) { ListPage(list: $0) }.navigationDestination(for: OfflinePage.Way.self) { _ in OfflinePage() }.navigationDestination(for: Playlist.self) { PlaylistPage(id: $0.id) } }
            .tint(cream)
            .overlay(alignment: .top) { Said() }
            // Always within reach of the thumb, on every page and while scrolling.
            .environment(\.barSpace, room)
            .onAppear { DispatchQueue.main.async { speed("screen") } }
            .overlay(alignment: .bottom) {
                VStack(spacing: 6) {
                    if p.current != nil, !typing { bar }
                    searchBar
                }
                .padding(.top, 12).padding(.bottom, typing && keys > 0 ? keys + 8 : 2)
                .background { LinearGradient(colors: [ink.opacity(0), ink.opacity(0.92), ink], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false) }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
            }
            // The bar follows the keyboard itself: iOS loses track of it when a page closes at the same moment.
            .ignoresSafeArea(.keyboard)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
                guard let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                      let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first else { return }
                withAnimation(.snappy) { keys = max(0, w.bounds.height - f.minY - w.safeAreaInsets.bottom) }
            }
            .onChange(of: typing) { if typing { p.stopListening(); path = NavigationPath() } }
            .onChange(of: p.listening) { if p.listening { path = NavigationPath() } }
            .foregroundStyle(cream)
            .sheet(isPresented: $full) { NowPlaying().environmentObject(p).environmentObject(p.playlists).environmentObject(p.offline) }
            .alert("Offline songs", isPresented: Binding(get: { offline.message != nil }, set: { if !$0 { offline.message = nil } })) { Button("OK") {} } message: { Text(offline.message ?? "") }
            .sheet(item: $p.adding) { AddSheet(song: $0).environmentObject(p.playlists) }
    }
    private var main: some View {
        ScrollView {
            // Only what is on the screen is made.
            LazyVStack(alignment: .leading, spacing: 22) {
                if !isSearch { Text("Hell NO").font(.system(size: 64, weight: .black)).fontWidth(.compressed).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(cream).padding(.horizontal, 20).padding(.top, 8) }
                if isSearch { found.padding(.top, 8) } else {
                    forYou
                    ModeRow(title: "Modes", modes: Mode.moments, mixed: false)
                    PlaylistRow()
                    ModeRow(title: "Telugu + Hindi", modes: Mode.all, mixed: true)
                    OfflineCard()
                    ForEach(library.mixes.prefix(2)) { MixRow(row: $0) }
                    LibraryRows().padding(.top, 8)
                    ForEach(library.mixes.dropFirst(2)) { MixRow(row: $0) }
                    lately
                    Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")").font(.footnote).foregroundStyle(cream.opacity(0.5)).padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 24)
        }
        .clearOfBar()
        .scrollPosition($place)
        // Results start at the top, also when you were further down the page.
        .onChange(of: isSearch) { place.scrollTo(edge: .top) }
        .onChange(of: text) { place.scrollTo(edge: .top) }
        .scrollDismissesKeyboard(.immediately)
        .scrollIndicators(.hidden)
        .background { LinearGradient(colors: [p.colour.opacity(0.95), ink], startPoint: .top, endPoint: .center).background(ink).ignoresSafeArea() }
        .foregroundStyle(cream)
        .animation(.snappy, value: isSearch)
        .task(id: text) { await p.search(text) }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.headline)
            TextField("", text: $text, prompt: Text(p.listening ? "Listening… say a song or movie" : "Song, movie or genre").foregroundStyle(ink.opacity(0.55)))
                .focused($typing).submitLabel(.search).onSubmit { p.remember(search: text) }.autocorrectionDisabled().tint(tomato)
                .accessibilityIdentifier("search")
            Button {
                if !p.listening { text = ""; typing = false }
                p.listen { text = $0 }
            } label: { Image(systemName: p.listening ? "waveform" : "mic.fill").font(.title3).symbolEffect(.variableColor.iterative, isActive: p.listening).foregroundStyle(p.listening ? tomato : ink).frame(width: 36, height: 44) }
                .accessibilityLabel(p.listening ? "Stop listening" : "Search with your voice")
            if isSearch { Button { p.stopListening(); text = ""; typing = false } label: { Image(systemName: "xmark.circle.fill").font(.title3) }.accessibilityLabel("Close search") }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 16).frame(height: 52)
        .background(cream, in: .capsule)
        .padding(.horizontal, 12)
    }

    @ViewBuilder private var found: some View {
        if typing || text.isEmpty, !p.offers.isEmpty { Chips(words: p.offers) { text = $0; typing = false; p.remember(search: $0) } }
        if p.searching && p.results.isEmpty { ProgressView().tint(cream).frame(maxWidth: .infinity).padding(.top, 40) }
        else if !p.note.isEmpty {
            Text(p.note).frame(maxWidth: .infinity).padding(.top, 40)
            if let r = library.radio[language] { RadioRow(stations: r) }
        }
        if text.isEmpty { genres }
        if let m = p.mixed, !p.results.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(m).poster(34)
                    Text(p.lists.isEmpty ? "What people play next to it" : "Mixed from \(p.lists.count) playlists by different people").font(.subheadline.weight(.medium)).foregroundStyle(cream.opacity(0.75))
                }
                HStack(spacing: 10) {
                    BigButton("Play \(p.results.count) songs", "play.fill", marigold, ink) { chose(); p.play(p.results, at: 0) }
                    BigButton("Mix", "shuffle", cream.opacity(0.14), cream) { chose(); p.play(p.results.shuffled(), at: 0) }.frame(width: 110)
                }
            }.padding(.horizontal, 20)
            star
            songs
            if !p.lists.isEmpty { FoundRow(title: "The playlists", lists: p.lists) }
            if !p.films.isEmpty { FoundRow(title: "Movies with these songs", lists: p.films) }
        } else {
            star
            if !p.films.isEmpty { FoundRow(title: "Movies and albums", lists: p.films) }
            if !p.results.isEmpty { Text("Songs").font(.title3.weight(.bold)).padding(.horizontal, 20) }
            songs
            if !p.lists.isEmpty { FoundRow(title: "Playlists", lists: p.lists) }
        }
    }
    @ViewBuilder private var star: some View {
        if let s = p.singer {
            NavigationLink(value: s) {
                HStack(spacing: 14) {
                    Art(url: s.art).frame(width: 72, height: 72).clipShape(.circle)
                    VStack(alignment: .leading, spacing: 0) { Text(s.name).poster(26).lineLimit(1); Text("Singer").font(.subheadline).foregroundStyle(cream.opacity(0.7)) }
                    Spacer(); Image(systemName: "chevron.right").font(.headline).foregroundStyle(cream.opacity(0.7))
                }.contentShape(.rect)
            }.buttonStyle(.plain).padding(.horizontal, 20)
        }
    }
    private var songs: some View {
        LazyVStack(spacing: 4) {
            // In a mix the next song is the next one of the mix.
            ForEach(Array(p.results.enumerated()), id: \.element.id) { i, s in Row(item: s, on: s.id == p.current?.id) { chose(); if p.mixed != nil { p.play(p.results, at: i, chosen: true) } else { p.play(found: s) } } }
        }.padding(.horizontal, 12)
    }
    private func chose() { typing = false; p.remember(search: text) }
    private var genres: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Genres").poster(30)
            Picker("Language", selection: $language) { ForEach(library.languages) { Text($0.language).tag($0.language) } }.pickerStyle(.segmented)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                ForEach(Array(Finder.genres.enumerated()), id: \.element) { i, g in
                    Button { text = "\(language) \(g)"; typing = false } label: {
                        Text(g).poster(24).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 60)
                            .background([tomato, Color(red: 0, green: 0.5, blue: 0.42), Color(red: 0.8, green: 0.08, blue: 0.42), Color(red: 0.62, green: 0.34, blue: 0.05)][(i + i / 2) % 4], in: .rect(cornerRadius: 8)).foregroundStyle(cream)
                    }.buttonStyle(.plain)
                }
            }
        }.padding(.horizontal, 20)
    }

    @ViewBuilder private var forYou: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("For you").poster(30)
            Spacer()
            if !p.ideas.isEmpty {
                Button { p.renew() } label: { Image(systemName: "arrow.clockwise").font(.title3.weight(.bold)).frame(width: 44, height: 44) }.disabled(p.finding).accessibilityLabel("Show different songs")
            }
        }.padding(.horizontal, 20)
        if p.ideas.isEmpty {
            Text(p.finding ? "Finding songs…" : "Search for a song and play it. Songs like it will show up here.")
                .font(.title3).foregroundStyle(cream.opacity(0.8)).padding(.horizontal, 20)
        } else {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(Array(p.ideas.enumerated()), id: \.element.id) { i, s in
                        Button { p.play(p.ideas, at: i, chosen: true) } label: { card(s, i) }
                            .onAppear { if i >= p.ideas.count - 6 { p.moreIdeas() } }
                            .buttonStyle(.plain).accessibilityLabel("Play \(s.name)")
                            .contextMenu { if !s.radio { SongOptions(item: s) } }
                            .overlay(alignment: .topTrailing) { Dots(item: s) }
                            .containerRelativeFrame(.horizontal) { w, _ in w * 0.66 }
                            .scrollTransition(.interactive, axis: .horizontal) { v, ph in
                                v.rotation3DEffect(.degrees(ph.value * -38), axis: (0, 1, 0), perspective: 0.6)
                                    .scaleEffect(1 - abs(ph.value) * 0.14).offset(x: ph.value * -34)
                            }
                    }
                    if p.finding { ProgressView().tint(cream).frame(width: 120, height: 200) }
                }.scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
            .contentMargins(.horizontal, 66, for: .scrollContent)
            .scrollIndicators(.hidden)
            .frame(height: 262)
        }
    }
    private func card(_ s: Item, _ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Cover(id: s.id).aspectRatio(1, contentMode: .fit).clipShape(.rect(cornerRadius: 6))
                .overlay(alignment: .bottomTrailing) { Image(systemName: "play.fill").font(.title3).foregroundStyle(ink).frame(width: 48, height: 48).background(marigold, in: .circle).padding(10) }
                .shadow(color: .black.opacity(0.45), radius: 16, y: 12)
            Text(s.name).poster(24).lineLimit(1).padding(.top, 8)
            Text(s.artist).font(.footnote).foregroundStyle(cream.opacity(0.75)).lineLimit(1)
        }
    }

    @ViewBuilder private var lately: some View {
        if !p.recent.isEmpty {
            Text("Played lately").poster(30).padding(.horizontal, 20).padding(.top, 8)
            LazyVStack(spacing: 4) {
                ForEach(Array(p.recent.enumerated()), id: \.element.id) { i, s in Row(item: s, on: s.id == p.current?.id) { p.play(p.recent, at: i, chosen: true) } }
            }.padding(.horizontal, 12)
        }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            Button { full = true } label: {
                HStack(spacing: 12) {
                    Cover(id: p.current!.id).frame(width: 46, height: 46).clipShape(.rect(cornerRadius: 5))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.current!.name).font(.subheadline.weight(.bold)).lineLimit(1)
                        Text(p.problem ?? (p.state == .loading ? "Starting…" : p.onAir ?? p.current!.artist)).font(.caption).opacity(0.75).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(.rect)
            }.buttonStyle(.plain).accessibilityLabel("Open player")
            Button { p.toggle() } label: { PlayIcon().font(.title2).frame(width: 44, height: 46) }.accessibilityLabel(p.state == .playing || p.state == .loading ? "Pause" : "Play")
            Button { p.next() } label: { Image(systemName: "forward.fill").font(.title3).frame(width: 40, height: 46) }.accessibilityLabel("Next song")
        }
        .padding(8)
        .background { RoundedRectangle(cornerRadius: 14).fill(p.colour).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(cream.opacity(0.18))).shadow(color: .black.opacity(0.5), radius: 14, y: 6) }
        .foregroundStyle(cream)
        .padding(.horizontal, 12)
    }
}

struct PlayIcon: View {
    @EnvironmentObject var p: Player
    var body: some View {
        if p.state == .loading { ProgressView().tint(.primary) }
        else { Image(systemName: p.state == .playing ? "pause.fill" : "play.fill").contentTransition(.symbolEffect(.replace)) }
    }
}

/// Says for a moment what was queued.
struct Said: View {
    @EnvironmentObject var p: Player
    var body: some View {
        ZStack {
            if let s = p.said {
                Text(s).font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(ink).padding(.horizontal, 18).padding(.vertical, 12).background(marigold, in: .capsule).padding(.horizontal, 20).padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: s) { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { p.said = nil } }
            }
        }.animation(.snappy, value: p.said)
    }
}

/// Likes the song. A small arrow shows that it is also on the phone.
struct Heart: View {
    @EnvironmentObject var p: Player
    @EnvironmentObject var lists: Playlists
    @EnvironmentObject var offline: Offline
    let item: Item
    var body: some View {
        let on = lists.isLiked(item)
        Button { p.heart(item) } label: {
            Image(systemName: on ? "heart.fill" : "heart").font(.system(size: 30, weight: .semibold)).foregroundStyle(on ? tomato : cream).frame(width: 44, height: 48)
                .overlay(alignment: .bottomTrailing) {
                    if offline.saving.contains(item.id) { ProgressView().controlSize(.mini) }
                    else if offline.file(item.id) != nil { Image(systemName: "arrow.down.circle.fill").font(.caption.weight(.bold)).foregroundStyle(marigold) }
                }
        }.buttonStyle(.plain).sensoryFeedback(.impact, trigger: on).accessibilityLabel(on ? "Unlike" : "Like")
    }
}

/// What can be done with a song: the same everywhere in the app.
struct SongOptions: View {
    @EnvironmentObject var p: Player
    @EnvironmentObject var offline: Offline
    @EnvironmentObject var lists: Playlists
    let item: Item
    var queued = false
    var add: ((Item) -> Void)?
    var body: some View {
        if offline.file(item.id) != nil { Button("Remove from phone", systemImage: "trash", role: .destructive) { offline.remove(item.id) } }
        else if item.free == true { Button(offline.saving.contains(item.id) ? "Saving…" : "Save offline", systemImage: "arrow.down.circle") { Task { await offline.save(item) } } }
        Button(lists.isLiked(item) ? "Unlike" : "Like", systemImage: lists.isLiked(item) ? "heart.slash" : "heart") { p.heart(item) }
        Button("Add to playlist", systemImage: "text.badge.plus") { if let add { add(item) } else { p.adding = item } }
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") { p.playNext(item) }
        if queued { Button("Remove from queue", systemImage: "minus.circle") { p.unqueue(item) } }
        else { Button("Add to queue", systemImage: "text.append") { p.addToQueue(item) } }
    }
}
/// The three dots on a cover. Holding the cover opens the same.
struct Dots: View {
    let item: Item
    var body: some View {
        if !item.radio {
            Menu { SongOptions(item: item) } label: {
                Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(cream).frame(width: 34, height: 34).background(ink.opacity(0.72), in: .circle).padding(5).contentShape(.rect)
            }.accessibilityLabel("Options for \(item.name)")
        }
    }
}

struct Row: View {
    @EnvironmentObject var p: Player
    @EnvironmentObject var offline: Offline
    @EnvironmentObject var lists: Playlists
    let item: Item, on: Bool, tap: () -> Void
    /// In "Up next": the song can be taken out instead of put in.
    var queued = false
    var add: ((Item) -> Void)?
    var body: some View {
        HStack(spacing: 0) {
            play
            if !item.radio {
                Menu {
                    SongOptions(item: item, queued: queued, add: add)
                } label: { Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(cream.opacity(0.75)).frame(width: 44, height: 54).contentShape(.rect) }
                    .accessibilityLabel("Options for \(item.name)")
            }
        }
    }
    private var play: some View {
        Button(action: tap) {
            HStack(spacing: 14) {
                Cover(id: item.id).frame(width: 54, height: 54).clipShape(.rect(cornerRadius: 5))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.body.weight(.semibold)).lineLimit(1).foregroundStyle(on ? marigold : cream)
                    if !item.detail.isEmpty { Text(item.detail).font(.footnote).foregroundStyle(cream.opacity(0.65)).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if offline.saving.contains(item.id) { ProgressView() } else if offline.file(item.id) != nil { Image(systemName: "arrow.down.circle.fill").foregroundStyle(cream.opacity(0.75)).accessibilityLabel("Offline") }
                if on { Image(systemName: "waveform").foregroundStyle(marigold) }
            }.padding(8).contentShape(.rect)
        }.buttonStyle(.plain)
    }
}

/// The big player: a record that slides out of its sleeve and turns while the song plays.
struct NowPlaying: View {
    @EnvironmentObject var p: Player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var drag: Double?
    @State private var adding: Item?
    private var playing: Bool { p.state == .playing }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Capsule().fill(cream.opacity(0.35)).frame(width: 40, height: 5).padding(.top, 10)
                record.padding(.top, 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .top) {
                        Text(p.onAir ?? p.current?.name ?? "").poster(46).lineLimit(2).minimumScaleFactor(0.6)
                        Spacer(minLength: 8)
                        if let c = p.current, !c.radio {
                            Heart(item: c)
                            Button { adding = c } label: { Image(systemName: "plus.circle").font(.system(size: 30, weight: .semibold)).frame(width: 44, height: 48) }.buttonStyle(.plain).accessibilityLabel("Add to playlist")
                        }
                    }
                    Text(p.onAir != nil ? p.current?.name ?? "" : p.current?.artist ?? "").font(.body.weight(.medium)).foregroundStyle(cream.opacity(0.8)).lineLimit(2)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 34)
                if p.current?.radio == true { Label("Live", systemImage: "dot.radiowaves.left.and.right").font(.headline).foregroundStyle(marigold).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 18) } else { line.padding(.top, 18) }
                controls.padding(.top, 14)
                if let e = p.problem { Text(e).font(.footnote.weight(.semibold)).foregroundStyle(marigold).padding(.top, 12) }
                upNext.padding(.top, 34)
            }.padding(.horizontal, 24).padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .foregroundStyle(cream)
        .background { LinearGradient(colors: [p.colour, p.colour.mix(with: ink, by: 0.75)], startPoint: .top, endPoint: .bottom).ignoresSafeArea() }
        .overlay(alignment: .top) { Said() }
        .presentationDetents([.large]).presentationCornerRadius(28)
        .sheet(item: $adding) { AddSheet(song: $0).environmentObject(p.playlists) }
    }

    private var record: some View {
        GeometryReader { g in
            let s = g.size.height
            ZStack(alignment: .leading) {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing || still)) { t in
                    Disc(cover: p.cover).rotationEffect(.degrees(still ? 0 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) * 60))
                }
                .frame(width: s * 0.94, height: s * 0.94)
                .offset(x: p.state == .playing || p.state == .loading ? g.size.width - s * 0.94 : s * 0.04)
                .animation(.spring(duration: 0.8, bounce: 0.18), value: p.state)
                Group { if let c = p.cover { Image(uiImage: c).resizable().scaledToFill() } else { cream.opacity(0.1) } }
                    .frame(width: s, height: s).clipShape(.rect(cornerRadius: 4)).shadow(color: .black.opacity(0.5), radius: 18, x: 6, y: 12)
            }
        }
        .frame(height: 268)
        .gesture(DragGesture(minimumDistance: 30).onEnded { d in
            if d.translation.width < -60 { p.next() } else if d.translation.width > 60 { p.previous() }
        })
        .accessibilityHidden(true)
    }

    private var line: some View {
        VStack(spacing: 4) {
            Slider(value: Binding(get: { drag ?? min(p.time, max(p.length, 1)) }, set: { drag = $0 }), in: 0...max(p.length, 1)) { on in
                if !on, let d = drag { p.seek(d); drag = nil }
            }.tint(marigold).disabled(p.length == 0).accessibilityLabel("Place in the song")
            HStack { Text(clock(drag ?? p.time)); Spacer(); Text(clock(p.length)) }.font(.caption.monospacedDigit()).foregroundStyle(cream.opacity(0.75))
        }
    }

    private var controls: some View {
        HStack {
            AirPlay().frame(width: 48, height: 48).accessibilityLabel("Choose speaker")
            Spacer()
            Button { p.previous() } label: { Image(systemName: "backward.fill").font(.title).frame(width: 56, height: 56) }.accessibilityLabel("Previous song")
            Button { p.toggle() } label: { PlayIcon().font(.largeTitle).foregroundStyle(ink).tint(ink).frame(width: 80, height: 80).background(cream, in: .circle) }
                .accessibilityLabel(p.state == .playing || p.state == .loading ? "Pause" : "Play").padding(.horizontal, 6)
            Button { p.next() } label: { Image(systemName: "forward.fill").font(.title).frame(width: 56, height: 56) }.accessibilityLabel("Next song")
            Spacer()
            Button { dismiss() } label: { Image(systemName: "chevron.down").font(.title3.weight(.semibold)).frame(width: 48, height: 48) }.accessibilityLabel("Close player")
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var upNext: some View {
        let rest = Array(p.queue.enumerated().dropFirst(p.index + 1).prefix(20))
        if !rest.isEmpty {
            Text("Up next").poster(28).frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 2) { ForEach(rest, id: \.offset) { i, s in Row(item: s, on: false, tap: { p.jump(to: i) }, queued: true, add: { adding = $0 }) } }.padding(.horizontal, -8)
        }
    }
}

struct Disc: View {
    let cover: UIImage?
    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.07))
            ForEach(0..<9) { i in Circle().strokeBorder(.white.opacity(i % 3 == 0 ? 0.13 : 0.05), lineWidth: 1).padding(CGFloat(i) * 9 + 6) }
            Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.16), .clear, .clear, .white.opacity(0.12), .clear], center: .center))
            Group { if let cover { Image(uiImage: cover).resizable().scaledToFill() } else { tomato } }.clipShape(.circle).padding(84)
            Circle().fill(Color(white: 0.07)).frame(width: 12)
        }
    }
}

/// Apple's own speaker picker: AirPlay, Bluetooth, car.
struct AirPlay: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView { let v = AVRoutePickerView(); v.tintColor = UIColor(cream); v.activeTintColor = UIColor(marigold); v.prioritizesVideoDevices = false; return v }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}
