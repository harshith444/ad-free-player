import Foundation

// Used by both the Mac app and the iPhone app.

struct Song { let id: String; let name: String }
struct Found { let song: Song; let detail: String }

/// Limits YouTube Music's search results to songs.
let songsOnly = "EgWKAQIIAWoKEAkQBRAKEAMQBA=="

/// Asks YouTube Music's search for `text`, without an account.
func searchRequest(_ text: String, only filter: String = songsOnly) -> URLRequest {
    var r = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/search?prettyPrint=false")!)
    r.httpMethod = "POST"
    r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    r.httpBody = try? JSONSerialization.data(withJSONObject: [
        "context": ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20261201.01.00", "hl": "en"]],
        "query": text, "params": filter] as [String: Any])
    return r
}

/// The songs in a search answer.
func songs(in root: Any) -> [Found] {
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
