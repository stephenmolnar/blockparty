import Foundation

struct Neighbour: Codable, Identifiable, Hashable {
    var id: String { user.name }
    var user: LFUser
    var score: Double                 // 0…1 cosine taste match vs your top artists
    var shared: [String]              // shared artists, Last.fm's picks first
    var via: String                   // how we found them
    var topArtists: [LFArtist] = []
    var recent: [LFTrack] = []
    var topTracks: [LFTrack] = []     // top played, last 30 days (heavy rotation from recent scrobbles if logged out)
    var topYear: [LFTrack] = []       // top played, last 365 days
    var topAllTime: [LFTrack] = []    // top played, all time
    var loved: [LFTrack] = []
    var updated = Date.distantPast
    var pinned = false
    var rank: Int?                    // position on Last.fm's neighbours page

    var nowPlaying: LFTrack? { recent.first(where: \.nowPlaying) }
    var lastScrobble: Date? { recent.first(where: { $0.date != nil })?.date }
    var matchPercent: Int { Int((score * 100).rounded()) }
    var hydrated: Bool { updated > .distantPast }
}

struct Me: Codable {
    var user: LFUser
    var topArtists: [LFArtist]
    var recent: [LFTrack] = []
    var updated = Date()
}

/// One front door for Last.fm data: the website, read through WebKit. The
/// REST API is no use here — user.* methods need Last.fm Pro (error 33) and
/// the neighbours method was removed.
@MainActor
final class LastFMSource {
    let web = LastFMWeb(workers: 2)
    var loggedIn = false

    func profile(_ user: String) async throws -> (LFUser, [LFTrack]) {
        try await web.profile(user)
    }

    /// Latest ~100 scrobbles.
    func recent(_ user: String) async throws -> [LFTrack] {
        // Library pagination needs a login; page 1 = latest 50 scrobbles.
        let p1 = try await web.recent(user, page: 1)
        guard loggedIn, p1.count >= 50 else { return p1 }
        return p1 + ((try? await web.recent(user, page: 2)) ?? [])
    }

    func checkLogin(_ user: String) async {
        loggedIn = user.isEmpty ? false : await web.isLoggedIn(probeUser: user)
        Log.line("last.fm session check → \(loggedIn ? "signed in" : "signed out")")
    }

    func topArtists(_ user: String, deep: Bool) async throws -> [LFArtist] {
        if loggedIn {
            do { return try await web.topArtists(user, preset: "LAST_365_DAYS", pages: deep ? 4 : 2) }
            catch let e as WebError where e.kind == .login { loggedIn = false }
        }
        return try await web.topArtists(user)
    }

    enum Period { case month, year, allTime
        var preset: String { switch self { case .month: return "LAST_30_DAYS"; case .year: return "LAST_365_DAYS"; case .allTime: return "ALL" } }
    }

    /// Top played tracks. Nil when the period needs a Last.fm login we don't have.
    func topTracks(_ user: String, _ period: Period) async throws -> [LFTrack]? {
        if loggedIn {
            do { return try await web.topTracks(user, preset: period.preset, pages: 2) }
            catch let e as WebError where e.kind == .login { Log.line("login wall on \(user) \(period.preset)"); loggedIn = false; return nil }   // session expired → store re-logs in
            catch { Log.line("top tracks \(user) \(period.preset) failed: \(error.localizedDescription)"); throw error }
        }
        return period == .allTime ? try await web.topTracks(user) : nil
    }

    func loved(_ user: String) async throws -> [LFTrack] {
        try await web.loved(user)
    }

    func neighbours(of user: String) async throws -> [ScrapedNeighbour] {
        try await web.neighbours(of: user)
    }
}

enum Discovery {
    /// Cosine similarity over log-scaled artist playcounts. Log scaling keeps
    /// one obsessive artist from dominating the score.
    static func score(mine: [String: Double], theirs: [LFArtist]) -> (Double, [String]) {
        let t = weights(theirs)
        guard !mine.isEmpty, !t.isEmpty else { return (0, []) }
        var dot = 0.0
        var sharedW: [(String, Double)] = []
        for (k, w) in t { if let m = mine[k] { dot += m * w; sharedW.append((k, m * w)) } }
        let nm = sqrt(mine.values.reduce(0) { $0 + $1 * $1 })
        let nt = sqrt(t.values.reduce(0) { $0 + $1 * $1 })
        let names = Dictionary(theirs.map { ($0.name.lowercased(), $0.name) }, uniquingKeysWith: { a, _ in a })
        let shared = sharedW.sorted { $0.1 > $1.1 }.prefix(12).compactMap { names[$0.0] }
        return (dot / (nm * nt), shared)
    }

    static func weights(_ artists: [LFArtist]) -> [String: Double] {
        var m: [String: Double] = [:]
        for a in artists { m[a.name.lowercased(), default: 0] += log1p(Double(a.playcount)) }
        return m
    }

    /// Taste vector = all-time top artists blended with what's in the latest
    /// scrobbles (Last.fm's own neighbour matching leans on recent listening).
    static func vector(top: [LFArtist], recent: [LFTrack]) -> [LFArtist] {
        var counts: [String: (String, Double)] = [:]
        for a in top { counts[a.name.lowercased()] = (a.name, Double(a.playcount)) }
        let maxTop = Double(top.map(\.playcount).max() ?? 1)
        var recentCounts: [String: (String, Int)] = [:]
        for t in recent where !t.artist.isEmpty {
            let k = t.artist.lowercased()
            recentCounts[k] = (t.artist, (recentCounts[k]?.1 ?? 0) + 1)
        }
        // A recent play counts like ~2% of your #1 artist's lifetime plays.
        for (k, v) in recentCounts {
            let boost = Double(v.1) * max(maxTop * 0.02, 5)
            counts[k] = (counts[k]?.0 ?? v.0, (counts[k]?.1 ?? 0) + boost)
        }
        return counts.values.map { LFArtist(name: $0.0, playcount: Int($0.1)) }
    }

    /// Most-repeated tracks in a run of scrobbles.
    static func rotation(_ recent: [LFTrack]) -> [LFTrack] {
        var counts: [String: (LFTrack, Int)] = [:]
        for t in recent where !t.nowPlaying {
            if let c = counts[t.key] { counts[t.key] = (c.0, c.1 + 1) } else { counts[t.key] = (t, 1) }
        }
        return counts.values.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : ($0.0.date ?? .distantPast) > ($1.0.date ?? .distantPast) }
            .prefix(50).map { var t = $0.0; t.playcount = $0.1; t.date = nil; return t }
    }

    @MainActor
    static func me(_ src: LastFMSource, _ user: String) async throws -> Me {
        let (u, prof) = try await src.profile(user)
        var info = u
        let artists = try await src.topArtists(user, deep: true)
        info.artistCount = max(info.artistCount, artists.count)
        let recent = (try? await src.recent(user)) ?? prof
        return Me(user: info, topArtists: artists, recent: recent.isEmpty ? prof : recent)
    }

    /// Last.fm's neighbours for `user`, plus (optionally) the neighbours of
    /// the closest few. Order = Last.fm's ranking.
    @MainActor
    static func list(_ src: LastFMSource, _ user: String, extended: Bool) async throws -> [(ScrapedNeighbour, String, Int?)] {
        let direct = try await src.neighbours(of: user)
        var out: [(ScrapedNeighbour, String, Int?)] = direct.enumerated().map { ($0.element, "Last.fm neighbour #\($0.offset + 1)", $0.offset + 1) }
        guard extended else { return out }
        var seen = Set(direct.map { $0.name.lowercased() } + [user.lowercased()])
        for hub in direct.prefix(5) {
            guard let theirs = try? await src.neighbours(of: hub.name) else { continue }
            for n in theirs.prefix(15) where seen.insert(n.name.lowercased()).inserted {
                out.append((n, "neighbour of \(hub.name)", nil))
            }
        }
        return out
    }

    @MainActor
    static func hydrate(_ src: LastFMSource, _ n: Neighbour, mine: [String: Double], full: Bool) async -> Neighbour {
        let name = n.user.name
        async let prof = try? src.profile(name)
        async let rec = try? src.recent(name)
        async let lov = try? src.loved(name)
        async let month = try? src.topTracks(name, .month)
        async let art: [LFArtist]? = full ? (try? src.topArtists(name, deep: false)) : nil
        async let year: [LFTrack]?? = full ? (try? src.topTracks(name, .year)) : nil
        async let all: [LFTrack]?? = full ? (try? src.topTracks(name, .allTime)) : nil
        let (p, r, l, m, a, y, at) = await (prof, rec, lov, month, art, year, all)
        var n = n
        if let (u, pr) = p {
            let avatar = n.user.image
            n.user = u
            if n.user.image.isEmpty { n.user.image = avatar }
            if r == nil { n.recent = pr }
        }
        if let r, !r.isEmpty { n.recent = r }
        if let l { n.loved = l }
        if let a, !a.isEmpty { n.topArtists = Array(a.prefix(100)) }
        if let y = y ?? nil { n.topYear = y }
        if let at = at ?? nil { n.topAllTime = at }
        let monthAvailable = src.loggedIn
        if let m, !m.isEmpty { n.topTracks = m }
        else if m != nil || !monthAvailable { n.topTracks = rotation(n.recent) }   // nothing in 30 days, or logged out
        else if n.topTracks.isEmpty { n.topTracks = rotation(n.recent) }          // fetch failed: keep what we had
        if !n.topArtists.isEmpty {
            let (s, computed) = score(mine: mine, theirs: vector(top: n.topArtists, recent: n.recent))
            n.score = s
            for x in computed where !n.shared.contains(where: { $0.lowercased() == x.lowercased() }) { n.shared.append(x) }
        }
        n.updated = Date()
        return n
    }
}
