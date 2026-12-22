import Foundation

enum RecipeKind: String, Codable, CaseIterable, Identifiable {
    case radio, topOfBlock, yearOnBlock, classics, consensus, loved, freshToYou, spotlight
    var id: String { rawValue }

    var title: String {
        switch self {
        case .radio: return "Block Party Radio"
        case .topOfBlock: return "Top of the Block"
        case .yearOnBlock: return "Year on the Block"
        case .classics: return "Block Classics"
        case .consensus: return "Block Consensus"
        case .loved: return "Loved on the Block"
        case .freshToYou: return "Fresh to You"
        case .spotlight: return "Spotlight"
        }
    }

    var blurb: String {
        switch self {
        case .radio: return "What your neighbours are spinning right now — latest scrobbles, interleaved so no one hogs the aux."
        case .topOfBlock: return "The block's most-played tracks of the last 30 days, weighted by play count and how close each neighbour is to you."
        case .yearOnBlock: return "Everyone's top played tracks of the past 12 months, blended into one year-in-review."
        case .classics: return "All-time most-played tracks across your neighbours — the songs that define the block."
        case .consensus: return "Tracks that two or more neighbours have in heavy rotation. The block agrees."
        case .loved: return "Recently ❤️'d tracks across the neighbourhood."
        case .freshToYou: return "Neighbour favourites by artists you've never scrobbled. Discovery mode."
        case .spotlight: return "One neighbour's essentials: top played this month, this year and all time, plus their loves."
        }
    }

    var symbol: String {
        switch self {
        case .radio: return "dot.radiowaves.left.and.right"
        case .topOfBlock: return "crown.fill"
        case .yearOnBlock: return "calendar"
        case .classics: return "trophy.fill"
        case .consensus: return "person.3.fill"
        case .loved: return "heart.fill"
        case .freshToYou: return "sparkles"
        case .spotlight: return "flashlight.on.fill"
        }
    }
}

enum SyncMode: String, Codable, CaseIterable, Identifiable {
    case replace, append
    var id: String { rawValue }
    var label: String { self == .replace ? "Refresh (replace)" : "Grow (append new)" }
}

struct Recipe: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var kind: RecipeKind
    var neighbour: String?
    var size = 50
    var mode: SyncMode = .replace
    var auto = false
    var isPublic = false
    var playlistID: String?
    var appleMusicID: String?         // library playlist id (iPhone, MusicKit)
    var lastRun: Date?
    var lastSummary = ""

    var name: String {
        if kind == .spotlight, let n = neighbour { return "Spotlight: \(n)" }
        return kind.title
    }
    var playlistURL: URL? { playlistID.flatMap { URL(string: "https://open.spotify.com/playlist/\($0)") } }

    static let defaults: [Recipe] = [
        Recipe(kind: .radio, size: 50),
        Recipe(kind: .topOfBlock, size: 60),
        Recipe(kind: .yearOnBlock, size: 75),
        Recipe(kind: .classics, size: 75),
        Recipe(kind: .consensus, size: 40),
        Recipe(kind: .loved, size: 40),
        Recipe(kind: .freshToYou, size: 40, mode: .append),
    ]
}

struct Candidate {
    var artist: String
    var title: String
    var weight: Double
    var neighbours: [String]
    var reason: String
    var key: String { TrackKey.make(artist, title) }
}

enum RecipeEngine {
    /// `library`: every artist you've ever scrobbled (normalized), for Fresh to You.
    static func candidates(for r: Recipe, neighbours: [Neighbour], me: Me?, library: Set<String> = []) -> [Candidate] {
        var map: [String: Candidate] = [:]
        func add(_ t: LFTrack, _ n: Neighbour, _ w: Double, _ reason: String) {
            guard !t.artist.isEmpty, !t.name.isEmpty else { return }
            let k = t.key
            if var c = map[k] {
                c.weight += w
                if !c.neighbours.contains(n.user.name) { c.neighbours.append(n.user.name) }
                map[k] = c
            } else {
                map[k] = Candidate(artist: t.artist, title: t.name, weight: w, neighbours: [n.user.name], reason: reason)
            }
        }
        let ns = neighbours.filter { !$0.user.name.isEmpty }

        switch r.kind {
        case .radio:
            // Round-robin by recency so every neighbour gets airtime.
            var out: [Candidate] = []
            var seen = Set<String>()
            let byRecency = ns.sorted { ($0.lastScrobble ?? .distantPast) > ($1.lastScrobble ?? .distantPast) }
            for i in 0..<50 {
                for n in byRecency where i < n.recent.count {
                    let t = n.recent[i]
                    guard seen.insert(t.key).inserted, !t.artist.isEmpty else { continue }
                    out.append(Candidate(artist: t.artist, title: t.name, weight: 1, neighbours: [n.user.name],
                                         reason: t.nowPlaying ? "now playing" : "recent scrobble"))
                }
            }
            return out

        case .topOfBlock, .yearOnBlock, .classics:
            let label = r.kind == .topOfBlock ? "top played · 30 days" : r.kind == .yearOnBlock ? "top played · 12 months" : "all-time top played"
            let top = neighbours.map(\.score).max() ?? 0
            for n in ns {
                let list = r.kind == .topOfBlock ? n.topTracks : r.kind == .yearOnBlock ? n.topYear : n.topAllTime
                let maxPlays = Double(max(list.map(\.playcount).max() ?? 1, 1))
                let closeness = top > 0 ? 0.5 + 0.5 * n.score / top : 1
                // Share of the neighbour's own #1 track, so heavy scrobblers don't drown everyone out.
                for (i, t) in list.enumerated() {
                    add(t, n, closeness * (Double(max(t.playcount, 1)) / maxPlays + 1.0 / Double(i + 2)), label)
                }
            }
        case .consensus:
            for n in ns {
                for t in n.topTracks { add(t, n, 1.5, "shared favourite") }
                for t in n.topYear.prefix(50) { add(t, n, 1.0, "shared favourite") }
                for t in n.topAllTime.prefix(50) { add(t, n, 0.8, "shared favourite") }
                for t in n.loved.prefix(20) { add(t, n, 0.7, "shared favourite") }
                for t in n.recent { add(t, n, 0.3, "shared favourite") }
            }
            let multi = map.values.filter { $0.neighbours.count >= 2 }
            return multi.sorted { ($0.neighbours.count, $0.weight) > ($1.neighbours.count, $1.weight) }
        case .loved:
            for n in ns {
                for (i, t) in n.loved.enumerated() {
                    let age = t.date.map { -$0.timeIntervalSinceNow / 86_400 } ?? 365
                    add(t, n, n.score * (1.0 / (1 + age / 30)) + 0.01 / Double(i + 1), "loved")
                }
            }
        case .freshToYou:
            let known = library.union((me?.topArtists.map(\.name) ?? []).map(TrackKey.norm))
                .union((me?.recent.map(\.artist) ?? []).map(TrackKey.norm))
            for n in ns {
                for t in n.topTracks where !known.contains(TrackKey.norm(t.artist)) { add(t, n, n.score + Double(t.playcount) / 100, "new artist for you") }
                for t in n.topYear.prefix(50) where !known.contains(TrackKey.norm(t.artist)) { add(t, n, n.score + Double(t.playcount) / 200, "new artist for you") }
                for t in n.loved where !known.contains(TrackKey.norm(t.artist)) { add(t, n, n.score * 0.8, "new artist for you") }
            }
        case .spotlight:
            guard let n = ns.first(where: { $0.user.name == r.neighbour }) else { return [] }
            for (i, t) in n.topTracks.prefix(25).enumerated() { add(t, n, 120 - Double(i), "\(n.user.name)'s top track this month") }
            for (i, t) in n.topYear.prefix(25).enumerated() { add(t, n, 90 - Double(i), "\(n.user.name)'s top track this year") }
            for (i, t) in n.topAllTime.prefix(25).enumerated() { add(t, n, 80 - Double(i), "\(n.user.name)'s all-time favourite") }
            for (i, t) in n.loved.prefix(20).enumerated() { add(t, n, 60 - Double(i), "\(n.user.name) loved it") }
            for (i, t) in n.recent.prefix(20).enumerated() { add(t, n, 40 - Double(i), "\(n.user.name) played it recently") }
        }
        return map.values.sorted { $0.weight > $1.weight }
    }

    /// Keeps a playlist from turning into one artist's discography.
    static func diversify(_ cs: [Candidate], perArtist: Int) -> [Candidate] {
        var count: [String: Int] = [:]
        return cs.filter {
            let a = TrackKey.norm($0.artist)
            count[a, default: 0] += 1
            return count[a]! <= perArtist
        }
    }
}
