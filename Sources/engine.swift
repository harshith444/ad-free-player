import AppKit

struct Song { let id: String; let name: String }

func log(_ s: String) {
    let url = URL(fileURLWithPath: "/tmp/ad-free-player.log")
    let line = "\(Date()) \(s)\n".data(using: .utf8)!
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() }
    else { try? line.write(to: url) }
}

/// Remote control for Pear Desktop (github.com/pear-devs/pear-desktop), which does the playing.
///
/// Pear runs hidden, with no Dock icon or window. It is controlled through its "API server"
/// plugin, which is set to accept connections from this Mac only, and only with the random
/// client ID stored in Pear's own settings file.
///
/// Pear's queue is the real one: it moves to the next song and adds suggestions by itself.
final class Engine {
    struct Snapshot { var id = "", time = 0.0, paused = false; var queue: [Song] = []; var index = -1 }
    enum Failure: Error { case notInstalled, noAnswer }

    private let bundleID = "com.github.th-ch.youtube-music"
    private let base = "http://127.0.0.1:26538"
    private let work = DispatchQueue(label: "adfree.pear")   // one request at a time, in order
    private var token: String?
    private var generation = 0, active = 0                   // a newer start or stop cancels an older start
    private var cancelled: Bool { active != generation }
    private(set) var idle = false                                 // Pear was opened only for a search, with no music
    private(set) var stopping = false                             // Pear was told to quit and may still be closing
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 6
        c.connectionProxyDictionary = [:]
        return URLSession(configuration: c)
    }()

    private var settings: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/YouTube Music/config.json")
    }
    var pear: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first { !$0.isTerminated }
    }

    // MARK: Requests (always on `work`)

    private func request(_ method: String, _ path: String, _ body: [String: Any]? = nil) -> (code: Int, json: Any?) {
        var r = URLRequest(url: URL(string: base + path)!)
        r.httpMethod = method
        if let t = token { r.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        if let b = body {
            r.httpBody = try? JSONSerialization.data(withJSONObject: b)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        var out: (Int, Any?) = (0, nil)
        let done = DispatchSemaphore(value: 0)
        session.dataTask(with: r) { d, resp, _ in
            out = ((resp as? HTTPURLResponse)?.statusCode ?? 0, d.flatMap { try? JSONSerialization.jsonObject(with: $0) })
            done.signal()
        }.resume()
        done.wait()
        return out
    }
    private func readSettings() -> [String: Any] {
        (try? Data(contentsOf: settings)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
    }
    private func login() -> Bool {
        let api = (readSettings()["plugins"] as? [String: Any])?["api-server"] as? [String: Any]
        guard let id = (api?["authorizedClients"] as? [String])?.first(where: { $0.hasPrefix("adfree-") }) else { return false }
        token = nil
        token = (request("POST", "/auth/\(id)").json as? [String: Any])?["accessToken"] as? String
        return token != nil
    }
    private func readSong() -> (id: String, time: Double, paused: Bool)? {
        guard let s = request("GET", "/api/v1/song").json as? [String: Any], let id = s["videoId"] as? String, !id.isEmpty else { return nil }
        return (id, (s["elapsedSeconds"] as? NSNumber)?.doubleValue ?? 0, s["isPaused"] as? Bool ?? false)
    }
    private func readQueue() -> (songs: [Song], index: Int) {
        let q = request("GET", "/api/v1/queue").json as? [String: Any]
        var songs: [Song] = [], index = -1
        for (i, item) in (q?["items"] as? [[String: Any]] ?? []).enumerated() {
            let wrapped = (item["playlistPanelVideoWrapperRenderer"] as? [String: Any])?["primaryRenderer"] as? [String: Any]
            let v = (item["playlistPanelVideoRenderer"] ?? wrapped?["playlistPanelVideoRenderer"]) as? [String: Any]
            let id = v?["videoId"] as? String ?? ""
            let title = ((v?["title"] as? [String: Any])?["runs"] as? [[String: Any]])?.first?["text"] as? String ?? "Song"
            songs.append(Song(id: id, name: tidy(title)))
            if v?["selected"] as? Bool == true { index = i }
        }
        return (songs, index)
    }
    /// Checks `test` until it is true, or `seconds` have passed, or the start is cancelled.
    private func wait(_ seconds: Double, _ test: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !cancelled {
            if test() { return true }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return false
    }

    // MARK: Starting and stopping

    /// Pear reads these settings when it opens.
    private func prepareSettings(first id: String?) throws {
        var c = readSettings()
        c["url"] = "https://music.youtube.com/" + (id.map { "watch?v=\($0)" } ?? "")
        var o = c["options"] as? [String: Any] ?? [:]
        o["appVisible"] = false       // no window, no Dock icon
        o["resumeOnStart"] = true     // open `url` above
        o["autoUpdates"] = false      // its update message would come to the front
        c["options"] = o
        var p = c["plugins"] as? [String: Any] ?? [:]
        var api = p["api-server"] as? [String: Any] ?? [:]
        func random() -> String { (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
        api["enabled"] = true
        api["hostname"] = "127.0.0.1"
        api["port"] = 26538
        api["authStrategy"] = "AUTH_AT_FIRST"
        if (api["secret"] as? String ?? "").count < 32 { api["secret"] = random() }
        var clients = api["authorizedClients"] as? [String] ?? []
        if !clients.contains(where: { $0.hasPrefix("adfree-") }) { clients.append("adfree-" + random()) }
        api["authorizedClients"] = clients
        p["api-server"] = api
        var ads = p["do-not-track"] as? [String: Any] ?? [:]
        ads["enabled"] = true         // Pear's ad blocking
        p["do-not-track"] = ads
        c["plugins"] = p
        if c["__internal__"] == nil { c["__internal__"] = ["migrations": ["version": "3.12.1"]] }
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: c, options: .prettyPrinted).write(to: settings, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settings.path)
    }

    /// Opens Pear on `first`. If Pear is already playing something, it just carries on with that.
    func start(with first: Song, _ done: @escaping (Failure?) -> Void) {
        generation += 1
        let g = generation, wasStopping = stopping || idle
        stopping = false
        idle = false
        let finish = { (f: Failure?) in DispatchQueue.main.async { done(f) } }
        work.async { [self] in
            active = g
            if cancelled { return }
            if wasStopping || pear == nil || !login() {
                guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { finish(.notInstalled); return }
                // Now and then Pear opens but the song never begins. Opening it again fixes that.
                for attempt in 1...3 {
                    pear?.terminate()
                    _ = wait(8) { pear == nil }
                    guard !cancelled else { return }
                    do { try prepareSettings(first: first.id) } catch { log("settings: \(error)"); finish(.noAnswer); return }
                    open(app)
                    let playing = { (self.readSong()?.time ?? 0) > 0 }
                    if wait(25, { login() }) {
                        var ok = wait(7, playing)
                        if !ok, !cancelled { _ = request("POST", "/api/v1/play"); ok = wait(7, playing) }
                        if ok {
                            if readSong()?.id != first.id { _ = playNow(first) }   // an earlier start got there first
                            finish(nil)
                            return
                        }
                    }
                    if cancelled { return }
                    log("no music from Pear, attempt \(attempt)")
                }
                finish(.noAnswer)
            } else {
                if let now = readSong(), !now.paused { finish(nil); return }
                let ok = playNow(first)
                if !cancelled { finish(ok ? nil : .noAnswer) }
            }
        }
    }
    private func open(_ app: URL) {
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false
        c.hides = true
        c.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: app, configuration: c) { _, e in if let e = e { log("open Pear: \(e)") } }
    }
    func shutdown() {
        generation += 1
        stopping = pear != nil
        idle = false
        pear?.terminate()
    }

    // MARK: Controls

    private func command(_ method: String, _ path: String, _ body: [String: Any]? = nil) {
        work.async { [self] in
            let r = request(method, path, body)
            if r.code == 401, login() { _ = request(method, path, body) }
            else if r.code != 204, r.code != 200 { log("\(method) \(path) -> \(r.code)") }
        }
    }
    func next() { command("POST", "/api/v1/next") }
    func pause() { command("POST", "/api/v1/pause") }
    func resume() { command("POST", "/api/v1/play") }
    func jump(to i: Int) {
        command("PATCH", "/api/v1/queue", ["index": i])
        resume()   // in case it was paused
    }

    /// Adds a song after everything else in the queue, and plays it now.
    func play(_ s: Song, _ done: @escaping (Bool) -> Void) {
        work.async { [self] in
            let ok = playNow(s)
            DispatchQueue.main.async { done(ok) }
        }
    }
    private func playNow(_ s: Song) -> Bool {
        // A song is never in the queue twice, or it would play twice.
        for _ in 0..<5 {
            let q = readQueue()
            guard let i = q.songs.firstIndex(where: { $0.id == s.id }) else { break }
            if i == q.index, q.songs.filter({ $0.id == s.id }).count == 1 {   // already playing: start it again
                _ = request("POST", "/api/v1/seek-to", ["seconds": 0])
                _ = request("POST", "/api/v1/play")
                return true
            }
            let remove = i == q.index ? q.songs.lastIndex(where: { $0.id == s.id })! : i
            _ = request("DELETE", "/api/v1/queue/\(remove)")
            _ = wait(3) { readQueue().songs.count < q.songs.count }
        }
        _ = request("POST", "/api/v1/queue", ["videoId": s.id, "insertPosition": "INSERT_AT_END"])
        var last = -1
        let ok = wait(8) { let q = readQueue().songs; last = q.count - 1; return q.last?.id == s.id }
        if ok {
            _ = request("PATCH", "/api/v1/queue", ["index": last])
            _ = request("POST", "/api/v1/play")
        }
        return ok
    }

    /// Adds songs after everything else in the queue, without changing what is playing.
    func append(_ songs: [Song]) {
        work.async { [self] in
            for s in songs where !cancelled && !readQueue().songs.contains(where: { $0.id == s.id }) {
                _ = request("POST", "/api/v1/queue", ["videoId": s.id, "insertPosition": "INSERT_AT_END"])
                if !wait(8, { readQueue().songs.last?.id == s.id }) { log("could not queue \(s.name)") }
            }
        }
    }

    /// Songs matching `text`, or nil if the search failed. If nothing is playing, Pear is opened silently first.
    /// Searches YouTube Music straight away, without waiting for Pear or for other Pear jobs.
    /// Pear is only asked when the direct search fails and Pear is already open.
    private let finder: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 5
        c.httpShouldSetCookies = false
        return URLSession(configuration: c)
    }()
    // "params" limits the results to songs.
    private static let songsOnly = "EgWKAQIIAWoKEAkQBRAKEAMQBA=="
    func search(_ text: String, stopped: Bool, _ done: @escaping ([Found]?) -> Void) {
        let began = Date(), pearOpen = pear != nil && !stopped
        var r = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/search?prettyPrint=false")!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: [
            "context": ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20261201.01.00", "hl": "en"]],
            "query": text, "params": Engine.songsOnly] as [String: Any])
        finder.dataTask(with: r) { [weak self] d, resp, _ in
            var out: [Found]?
            if (resp as? HTTPURLResponse)?.statusCode == 200, let d = d, let j = try? JSONSerialization.jsonObject(with: d) {
                out = Engine.songs(in: j)
            }
            let ms = Int(Date().timeIntervalSince(began) * 1000)
            if let out = out {
                log("search \"\(text)\": \(out.count) songs in \(ms) ms")
                DispatchQueue.main.async { done(out) }
            } else if let self = self, pearOpen {
                log("search \"\(text)\": direct failed after \(ms) ms, asking Pear")
                self.searchPear(text, began, done)
            } else {
                log("search \"\(text)\": failed after \(ms) ms")
                DispatchQueue.main.async { done(nil) }
            }
        }.resume()
    }
    private func searchPear(_ text: String, _ began: Date, _ done: @escaping ([Found]?) -> Void) {
        work.async { [self] in
            var out: [Found]?
            let body = ["query": text, "params": Engine.songsOnly]
            _ = wait(5) {
                let r = request("POST", "/api/v1/search", body)
                if r.code == 401 { _ = login() }
                if r.code == 200, let j = r.json as? [String: Any] { out = Engine.songs(in: j) }
                return out != nil
            }
            log("search \"\(text)\": Pear gave \(out?.count ?? -1) songs in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
            DispatchQueue.main.async { done(out) }
        }
    }
    private static func songs(in root: Any) -> [Found] {
        var out: [Found] = []
        func walk(_ o: Any) {
            if let l = o as? [Any] { l.forEach(walk); return }
            guard let m = o as? [String: Any] else { return }
            guard let v = m["musicResponsiveListItemRenderer"] as? [String: Any] else { m.values.forEach(walk); return }
            let cols = (v["flexColumns"] as? [[String: Any]] ?? []).map { c -> String in
                let t = (c["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"] as? [String: Any]
                return (t?["runs"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
            }
            if let id = (v["playlistItemData"] as? [String: Any])?["videoId"] as? String, let title = cols.first, !title.isEmpty,
               !out.contains(where: { $0.song.id == id }) {
                out.append(Found(song: Song(id: id, name: tidy(title)), detail: cols.count > 1 ? cols[1] : ""))
            }
        }
        walk(root)
        return out
    }

    /// What Pear is doing now, or nil if it isn't answering.
    func snapshot(_ done: @escaping (Snapshot?) -> Void) {
        work.async { [self] in
            var s: Snapshot?
            if token == nil { _ = login() }
            if let now = readSong() {
                let q = readQueue()
                s = Snapshot(id: now.id, time: now.time, paused: now.paused, queue: q.songs, index: q.index)
            } else if request("GET", "/api/v1/song").code == 401 { token = nil }
            DispatchQueue.main.async { done(s) }
        }
    }
}

/// "Premalo - Lyrical | Court | ..." becomes "Premalo".
func tidy(_ t: String) -> String {
    var s = t.components(separatedBy: "|")[0]
    for p in ["(From", "(feat", " - Lyrical", " - Video", " Lyrical", " Full Video", " Video Song", " Video Lyrics", " Full Song"] {
        if let r = s.range(of: p, options: .caseInsensitive) { s = String(s[..<r.lowerBound]) }
    }
    s = s.trimmingCharacters(in: .whitespaces)
    if s.isEmpty { s = t }
    return s.count > 34 ? String(s.prefix(33)) + "…" : s
}
