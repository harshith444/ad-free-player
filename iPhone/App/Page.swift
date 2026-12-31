import UIKit
import WebKit
import AVFoundation

private let logFile = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("player.log")
func log(_ s: String) {
    NSLog("ADFREE %@", s)
    let line = Data("\(Date()) \(s)\n".utf8)
    DispatchQueue.main.async {
        if let size = try? logFile.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 500_000 { try? FileManager.default.removeItem(at: logFile) }
        if let h = try? FileHandle(forWritingTo: logFile) { _ = try? h.seekToEnd(); try? h.write(contentsOf: line); try? h.close() }
        else { try? line.write(to: logFile) }
    }
}

/// Milliseconds since iOS started the app.
func sinceStart() -> Int {
    var i = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    guard sysctl(&name, 4, &i, &size, nil, 0) == 0 else { return -1 }
    let t = i.kp_proc.p_starttime
    return Int((Date().timeIntervalSince1970 - Double(t.tv_sec) - Double(t.tv_usec) / 1e6) * 1000)
}
private var said: Set<String> = []
/// Writes once how long something took from the start, to see if the app still starts fast.
@MainActor func speed(_ what: String) { if said.insert(what).inserted { log("SPEED \(what) \(sinceStart()) ms") } }

/// The app was started by check.sh, which looks if everything from YouTube still works. Never true in the app on your iPhone.
#if DEBUG
let checking = CommandLine.arguments.contains("-healthcheck")
/// To try the check itself: "-break page" or "-break search" pretends that YouTube changed that.
let pretend = CommandLine.arguments.firstIndex(of: "-break").flatMap { CommandLine.arguments.indices.contains($0 + 1) ? CommandLine.arguments[$0 + 1] : nil }
#else
let checking = false, pretend: String? = nil
#endif

/// The hidden YouTube Music page that does the playing. No account, and the page is the ordinary phone one.
final class Page: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    struct Tick { var id = "", time = 0.0, length = 0.0, paused = true, want = false, ad = false, removed = 0 }
    var onReady: (() -> Void)?
    var onTick: ((Tick) -> Void)?
    var onEnded: ((String?) -> Void)?
    var onCommand: ((String, Double) -> Void)?
    private(set) var ready = false
    private(set) var web: WKWebView!

    /// The page is made when it is first needed, so that the app's own screen comes first.
    private weak var window: UIWindow?
    func make() {
        guard web == nil else { return }
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        c.allowsPictureInPictureMediaPlayback = false
        let js = (checking ? "window.AFPquiet=true;" : "") + (try! String(contentsOf: Bundle.main.url(forResource: "page", withExtension: "js")!, encoding: .utf8)).replacingOccurrences(of: "#movie_player", with: pretend == "page" ? "#gone" : "#movie_player")
        c.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        c.userContentController.add(self, name: "player")
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: c)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isUserInteractionEnabled = false
        web.accessibilityElementsHidden = true
        #if DEBUG
        web.isInspectable = true
        #endif
        let ads = ["doubleclick\\\\.net", "googlesyndication\\\\.com", "googleadservices\\\\.com", "youtube\\\\.com/pagead", "youtube\\\\.com/api/stats/ads", "youtube\\\\.com/get_midroll"]
        let rules = "[" + ads.map { "{\"trigger\":{\"url-filter\":\"\($0)\"},\"action\":{\"type\":\"block\"}}" }.joined(separator: ",") + "]"
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "ads", encodedContentRuleList: rules) { list, e in
            if let list { c.userContentController.add(list) } else { log("ad rules failed: \(String(describing: e))") }
        }
        if let window { attach(to: window) }
    }
    /// The page has to be in a window to play, so it sits underneath the app's own screen.
    func attach(to w: UIWindow) {
        window = w
        guard web != nil, web.superview == nil else { return }
        web.frame = w.bounds
        w.insertSubview(web, at: 0)
    }
    func open(_ id: String) {
        ready = false
        make()
        web.load(URLRequest(url: URL(string: "https://music.youtube.com/watch?v=\(id)")!, timeoutInterval: 20))
    }
    /// Runs one of page.js's functions.
    func call(_ f: String, _ args: Any...) {
        guard web != nil else { return }
        let list = args.map { a -> String in
            (try? JSONSerialization.data(withJSONObject: a, options: .fragmentsAllowed)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
        }.joined(separator: ",")
        web.evaluateJavaScript("window.AFP&&AFP.\(f)(\(list));1") { _, e in if let e { log("page \(f): \(e.localizedDescription)") } }
    }

    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let b = m.body as? [String: Any], let t = b["t"] as? String else { return }
        switch t {
        case "ready": ready = true; MainActor.assumeIsolated { speed("player ready") }; onReady?()
        case "tick":
            onTick?(Tick(id: b["id"] as? String ?? "", time: b["time"] as? Double ?? 0, length: b["dur"] as? Double ?? 0, paused: b["paused"] as? Bool ?? true,
                         want: b["want"] as? Bool ?? false, ad: b["ad"] as? Bool ?? false, removed: b["removed"] as? Int ?? 0))
        case "ended": onEnded?(b["next"] as? String)
        case "astray": log("page went to \(b["id"] as? String ?? "?"), bringing it back")
        case "cmd": onCommand?(b["c"] as? String ?? "", b["at"] as? Double ?? 0)
        default: break
        }
    }
    var onLost: (() -> Void)?
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { log("page was closed by iOS"); ready = false; onLost?() }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { log("page didn't load: \(e.localizedDescription)") }
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard a.targetFrame?.isMainFrame != false else { return .allow }
        let host = a.request.url?.host ?? ""
        return host == "music.youtube.com" || host == "consent.youtube.com" || host == "consent.google.com" ? .allow : .cancel
    }
}

/// Square song covers, kept in memory.
enum Covers {
    private static let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 60; return c }()
    /// Where the pictures of songs that aren't from YouTube are.
    private static var other: [String: String] = [:]
    @MainActor static func know(_ i: Item) { if let a = i.art { other[i.id] = a } }
    @MainActor static func know(_ id: String, _ art: String) { other[id] = art }
    private static let folder: URL = {
        let f = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("covers")
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }()
    /// Keeps the 600 newest covers, about 50 MB.
    static func tidyUp() {
        let k: [URLResourceKey] = [.contentModificationDateKey]
        guard let l = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: k), l.count > 700 else { return }
        let old = l.map { ($0, (try? $0.resourceValues(forKeys: Set(k)).contentModificationDate) ?? .distantPast) }.sorted { $0.1 > $1.1 }.dropFirst(600)
        for (u, _) in old { try? FileManager.default.removeItem(at: u) }
    }
    static func ready(_ id: String) -> UIImage? { cache.object(forKey: id as NSString) }
    static func get(_ id: String) async -> UIImage? {
        if let i = ready(id) { return i }
        if id.contains(":") {
            guard let a = other[id], let u = URL(string: a), let (d, _) = try? await URLSession.shared.data(from: u), let i = UIImage(data: d) else { return nil }
            cache.setObject(i, forKey: id as NSString); return i
        }
        // Seen before: from the phone, also without internet.
        let kept = folder.appendingPathComponent(id + ".jpg")
        if let d = try? Data(contentsOf: kept), let i = UIImage(data: d)?.preparingForDisplay() { cache.setObject(i, forKey: id as NSString); return i }
        for size in ["maxresdefault", "hqdefault"] {
            guard let u = URL(string: "https://i.ytimg.com/vi/\(id)/\(size).jpg"), let (d, r) = try? await URLSession.shared.data(from: u),
                  (r as? HTTPURLResponse)?.statusCode == 200, let i = UIImage(data: d) else { continue }
            // YouTube puts the square cover in the middle of a wide picture.
            let side: CGFloat = 640, s = side / min(i.size.width, i.size.height)
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
            // hqdefault has black bars above and below: the picture itself is 16:9.
            let k = size == "hqdefault" ? s * 4 / 3 : s
            let w = i.size.width * k, h = i.size.height * k
            let out = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).image { _ in
                i.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
            }
            cache.setObject(out, forKey: id as NSString)
            try? out.jpegData(compressionQuality: 0.8)?.write(to: kept)
            return out
        }
        return nil
    }
    /// The cover's main colour, made strong enough for a background and dark enough for white text.
    static func colour(_ i: UIImage) -> UIColor {
        let n = 24; var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let cg = i.cgImage, let c = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .systemRed }
        c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        var bins = [(w: CGFloat, x: CGFloat, y: CGFloat)](repeating: (0, 0, 0), count: 12)
        for p in 0..<n * n {
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
            UIColor(red: CGFloat(px[p * 4]) / 255, green: CGFloat(px[p * 4 + 1]) / 255, blue: CGFloat(px[p * 4 + 2]) / 255, alpha: 1).getHue(&h, saturation: &s, brightness: &b, alpha: nil)
            let w = s * b, k = min(11, Int(h * 12)); bins[k].w += w; bins[k].x += cos(h * 2 * .pi) * w; bins[k].y += sin(h * 2 * .pi) * w
        }
        let top = bins.max { $0.w < $1.w }!
        guard top.w > 12 else { return UIColor(red: 0.62, green: 0.16, blue: 0.13, alpha: 1) }
        let a = atan2(top.y, top.x) / (2 * .pi)
        // Blue covers get plum instead.
        var hue = a < 0 ? a + 1 : a
        if hue > 0.5, hue < 0.75 { hue = 0.9 }
        return UIColor(hue: hue, saturation: 0.78, brightness: 0.56, alpha: 1)
    }
}
