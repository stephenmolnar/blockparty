import Foundation

struct LFUser: Codable, Hashable {
    var name: String
    var realname: String = ""
    var image: String = ""
    var playcount: Int = 0
    var artistCount: Int = 0
    var trackCount: Int = 0
    var lovedCount: Int? = nil
    var country: String = ""
    var registered: Date?
    var url: String = ""
}

struct LFArtist: Codable, Hashable {
    var name: String
    var playcount: Int
}

struct LFTrack: Codable, Hashable {
    var artist: String
    var name: String
    var album: String = ""
    var playcount: Int = 0
    var image: String = ""
    var url: String = ""
    var date: Date?
    var nowPlaying = false

    var key: String { TrackKey.make(artist, name) }
}

enum TrackKey {
    static func make(_ artist: String, _ title: String) -> String {
        norm(artist) + "\u{1F}" + norm(title)
    }
    static func norm(_ s: String) -> String {
        var t = s.lowercased()
        for cut in [" - remaster", " - remastered", " (remaster", " - live", " - single version", " - radio edit", " (feat.", " [feat.", " feat. "] {
            if let r = t.range(of: cut) { t = String(t[..<r.lowerBound]) }
        }
        return t.folding(options: [.diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }
}

/// Loose JSON helpers for PAGE_JS output.
enum J {
    static func arr(_ a: Any?) -> [[String: Any]] {
        if let x = a as? [[String: Any]] { return x }
        if let x = a as? [String: Any] { return [x] }
        return []
    }
    static func str(_ a: Any?) -> String {
        if let s = a as? String { return s }
        if let d = a as? [String: Any] { return (d["#text"] as? String) ?? (d["name"] as? String) ?? "" }
        if let n = a as? NSNumber { return n.stringValue }
        return ""
    }
    static func int(_ a: Any?) -> Int {
        if let n = a as? Int { return n }
        if let s = a as? String { return Int(s) ?? 0 }
        if let n = a as? NSNumber { return n.intValue }
        return 0
    }
    /// Largest non-placeholder image. Last.fm serves a blank star placeholder
    /// for most track/artist art since 2019 — skip it.
    static func image(_ a: Any?) -> String {
        let urls = arr(a).map { str($0["#text"]) }.filter { !$0.isEmpty && !$0.contains("2a96cbd8b46e442fc41c2b86b821562f") }
        return urls.last ?? ""
    }
}
