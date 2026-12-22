import Foundation

/// `--demo [page]` runs on invented listeners, artists and builds in a throwaway
/// folder. Nothing real is read: no Last.fm, Spotify, Vault, Keychain or saved settings.
/// `page` is block, neighbour, playlists, history or settings.
enum Demo {
    static let on = CommandLine.arguments.contains("--demo")
    static let page: String = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--demo"), i + 1 < a.count else { return "block" }
        return a[i + 1]
    }()
    static let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BlockPartyDemo-\(getpid())", isDirectory: true)
    static let defaults: UserDefaults = {
        guard on else { return .standard }
        let d = UserDefaults(suiteName: "blockparty.demo")!
        d.removePersistentDomain(forName: "blockparty.demo")
        return d
    }()

    private struct RNG: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 {
            s &+= 0x9E3779B97F4A7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    private static let artists = [
        "Paper Harbour", "Velvet Transit", "Low Tide Club", "Nora Fenwick", "The Slow Lanterns", "Glass Orchard",
        "Marlo & the Fjords", "Static Garden", "Juniper Vale", "Cassette Summer", "Night Bus Choir", "Oslo Parade",
        "Ivory Motel", "Kite Season", "Tomas Arlen", "Soft Machinery", "Pale Arcade", "Winter Fruit",
        "The Copper Rooms", "Hana Reyes", "Distant Pools", "Saint Avenue", "Neon Farmland", "Little Meridian",
        "Echo Bakery", "Mira Solent", "Golden Hour Radio", "Concrete Ferns", "Ada Loom", "Sundial Kids",
    ]
    private static let first = ["Midnight", "Paper", "Slow", "Golden", "Hollow", "Electric", "Quiet", "Second", "Violet", "Distant", "Summer", "Broken", "Silver", "Little"]
    private static let second = ["Avenue", "Weather", "Signals", "Rooms", "Letters", "Motion", "Harbour", "Season", "Mirrors", "Parade", "Hours", "Rivers", "Satellites", "Gardens"]
    private static let people = [
        "marigold_fm", "tapehiss77", "quietcoast", "junebugplays", "northlineradio", "velvetowl", "softstatic", "papermoons",
        "lofi_lena", "bassmentcat", "reelsix", "driftwood_dj", "coralsounds", "sundayvinyl", "pixelchoir", "oakandecho",
        "nightshift_nia", "fernweh_fm", "looplibrary", "tinroofs", "halcyon_hal", "mossandmono", "bluecassette", "echoparkway",
    ]

    private static func track(_ artist: String, _ i: Int) -> LFTrack {
        let a = artists.firstIndex(of: artist) ?? 0
        return LFTrack(artist: artist, name: "\(first[(a * 5 + i * 3) % first.count]) \(second[(a * 3 + i * 5) % second.count])")
    }

    private static func tracks(_ from: [String], _ n: Int, top: Int, _ g: inout RNG) -> [LFTrack] {
        var seen = Set<String>(), out: [LFTrack] = []
        while out.count < n {
            var t = track(from[Int.random(in: 0..<from.count, using: &g)], Int.random(in: 0..<8, using: &g))
            guard seen.insert(t.key).inserted else { continue }
            t.playcount = max(1, top - out.count * top / (n + 2))
            out.append(t)
        }
        return out
    }

    @MainActor
    static func fill(_ s: AppStore) {
        var g = RNG(s: 42)
        let mine = Array(artists.prefix(14))
        s.lastfmUser = "alex"
        s.extendedBlock = false
        var u = LFUser(name: "alex")
        u.playcount = 84_312; u.artistCount = 2_967
        u.registered = Date(timeIntervalSince1970: 1_362_000_000)
        var np = track("Paper Harbour", 2); np.nowPlaying = true
        s.me = Me(user: u, topArtists: mine.enumerated().map { LFArtist(name: $1, playcount: 1_940 - $0 * 118) }, recent: [np])
        s.library = Set(mine.map(TrackKey.norm))

        s.neighbours = people.enumerated().map { i, name in
            let shared = Array(mine.shuffled(using: &g).prefix(max(4, 12 - i / 3)))
            let taste = shared + artists.suffix(16).shuffled(using: &g).prefix(7)
            var n = Neighbour(user: LFUser(name: name), score: 0.71 - Double(i) * 0.018, shared: shared, via: "your Last.fm neighbour")
            n.user.playcount = Int.random(in: 9_000...210_000, using: &g)
            n.user.artistCount = Int.random(in: 600...5_200, using: &g)
            n.user.registered = Date(timeIntervalSince1970: Double.random(in: 1_200_000_000...1_650_000_000, using: &g))
            n.topArtists = taste.shuffled(using: &g).enumerated().map { LFArtist(name: $1, playcount: 1_500 - $0 * 90) }
            var clock = Date().addingTimeInterval(-Double(i * 340 + 120))
            n.recent = tracks(taste, 40, top: 1, &g).map { var t = $0; t.date = clock; clock.addTimeInterval(-230); return t }
            if i % 5 == 1 { n.recent[0].nowPlaying = true; n.recent[0].date = nil }
            n.topTracks = tracks(taste, 30, top: 46, &g)
            n.topYear = tracks(taste, 40, top: 170, &g)
            n.topAllTime = tracks(taste, 40, top: 420, &g)
            n.loved = tracks(taste, 14, top: 1, &g)
            n.user.lovedCount = n.loved.count * 9
            n.updated = Date().addingTimeInterval(-240)
            n.rank = i + 1
            n.pinned = i == 2
            return n
        }

        s.recipes = Recipe.defaults
        for i in s.recipes.indices { s.recipes[i].auto = true; s.recipes[i].playlistID = "demo\(i)" }
        s.db.transaction {
            for n in s.neighbours {
                for d in stride(from: 28, through: 0, by: -2) {
                    s.db.snapshot([{ var x = n; x.score += 0.03 * sin(Double(d) / 4); return x }()], at: Date().addingTimeInterval(-Double(d) * 86_400))
                }
            }
            for day in stride(from: 13, through: 0, by: -1) {
                for (i, r) in s.recipes.enumerated() {
                    let ts = Date().addingTimeInterval(-Double(day) * 86_400 - 5_400 + Double(i) * 70)
                    let picks = s.preview(r).shuffled(using: &g).prefix(24)
                    let fresh = Int.random(in: 3...15, using: &g), missing = Int.random(in: 0...6, using: &g)
                    let dropped = r.mode == .replace ? fresh : 0
                    let run = s.db.insertRun(recipeID: r.id, recipeName: r.name, playlistID: r.playlistID!, added: fresh,
                                             removed: dropped, unresolved: missing, error: "", at: ts)
                    for (k, c) in picks.enumerated() {
                        let t = SpotifyTrack(uri: "demo:track:\(c.key)", id: c.key, name: c.title, artist: c.artist, album: "", image: "")
                        s.db.insertAddition(runID: run, recipeID: r.id, playlistID: r.playlistID!, playlistName: r.name, track: t,
                                            lfArtist: c.artist, lfTitle: c.title, neighbours: c.neighbours, reason: c.reason, isNew: k < fresh, at: ts)
                    }
                    if day == 0 {
                        s.recipes[i].lastRun = ts
                        s.recipes[i].lastSummary = "\(r.size) tracks · \(fresh) new · \(dropped) dropped · \(missing) not on Spotify"
                    }
                }
            }
        }

        s.lastDiscovery = Date().addingTimeInterval(-7_200)
        s.lastActivity = Date().addingTimeInterval(-240)
        s.lastfmLoggedIn = true
        s.spotifyConnected = true
        s.spotifyMe = SpotifyMe(id: "alex", displayName: "Alex", image: "", product: "premium")
        #if os(iOS)
        s.useAppleMusic = true
        s.appleMusicReady = true
        #endif
    }
}
