import Foundation

/// `BlockParty --selftest <lastfm-user>` — runs neighbour discovery against
/// the live Last.fm site, prints the result, then exits.
enum SelfTest {
    static var user: String? {
        guard let i = CommandLine.arguments.firstIndex(of: "--selftest"), i + 1 < CommandLine.arguments.count else { return nil }
        return CommandLine.arguments[i + 1]
    }

    @MainActor
    static func run(user: String) async {
        defer { exit(0) }
        if CommandLine.arguments.contains("--whoami") {
            NSLog("SELFTEST %@", "signed in as: \(await LastFMWeb(workers: 1).signedInUser() ?? "nil")")
            return
        }
        if CommandLine.arguments.contains("--dom") {
            let w = WebWorker()
            do {
                let o = try await w.fetch(URL(string: "https://www.last.fm/user/\(user)/library/tracks?date_preset=LAST_365_DAYS")!, js: """
                JSON.stringify({rows: Array.from(document.querySelectorAll('tr.chartlist-row')).slice(0,3).map(r => r.outerHTML.replace(/\\s+/g,' ').slice(0,2500)), n: document.querySelectorAll('tr.chartlist-row').length, tables: Array.from(document.querySelectorAll('table')).map(t => t.className).join(' | ')})
                """)
                NSLog("SELFTEST %@", "n=\(J.str(o["n"])) tables=\(J.str(o["tables"]))")
                for r in (o["rows"] as? [String]) ?? [] { NSLog("SELFTEST ROW %@", r) }
            } catch { NSLog("SELFTEST %@", "ERR \(error)") }
            return
        }
        if CommandLine.arguments.contains("--page") {
            let web = LastFMWeb(workers: 1)
            for path in ["/user/\(user)/library", "/user/\(user)/library/tracks", "/user/\(user)/library/tracks?date_preset=LAST_365_DAYS", "/user/\(user)/library/tracks?date_preset=LAST_30_DAYS"] {
                try? await Task.sleep(for: .seconds(2))
                do {
                    let o = try await web.page(path)
                    let rows = J.arr(o["rows"])
                    NSLog("SELFTEST %@", "\(path) title=\(J.str(o["title"])) rows=\(rows.count) body=\(J.str(o["body"]).prefix(160)) first=\(rows.prefix(2).map { "\(J.str($0["name"]))|\(J.str($0["artist"]))|\(J.str($0["count"]))" })")
                } catch { NSLog("SELFTEST %@", "\(path) ERROR \(error.localizedDescription)") }
            }
            return
        }
        do {
            NSLog("SELFTEST start")
            let src = LastFMSource()
            NSLog("SELFTEST cookie=\(String(describing: await LastFMWeb.sessionCookie()))")
            await src.checkLogin(user)
            NSLog("SELFTEST loggedIn=\(src.loggedIn)")
            let t0 = Date()
            let me = try await Discovery.me(src, user)
            NSLog("SELFTEST %@", "me: \(me.user.name) plays=\(me.user.playcount) artists=\(me.topArtists.count) recent=\(me.recent.count) since=\(me.user.registered.map { "\($0)" } ?? "-") now=\(me.recent.first(where: \.nowPlaying)?.name ?? "-")")
            let list = try await Discovery.list(src, user, extended: false)
            NSLog("SELFTEST %@", "neighbours: \(list.count) — \(list.prefix(8).map(\.0.name).joined(separator: ", "))")
            let mine = Discovery.weights(Discovery.vector(top: me.topArtists, recent: me.recent))
            var ns: [Neighbour] = []
            await withTaskGroup(of: Neighbour.self) { g in
                for (s, via, rank) in list.prefix(6) {
                    var n = Neighbour(user: LFUser(name: s.name), score: 0, shared: s.shared, via: via)
                    n.rank = rank; n.user.image = s.avatar
                    g.addTask { @MainActor in await Discovery.hydrate(src, n, mine: mine, full: true) }
                }
                for await n in g { ns.append(n) }
            }
            for n in ns.sorted(by: { ($0.rank ?? 0) < ($1.rank ?? 0) }) {
                NSLog("SELFTEST %@", "  #\(n.rank ?? 0) \(n.user.name) \(n.matchPercent)% plays=\(n.user.playcount) recent=\(n.recent.count) top30=\(n.topTracks.count) topYear=\(n.topYear.count) topAll=\(n.topAllTime.count) top1=\(n.topAllTime.first.map { "\($0.name) (\($0.playcount))" } ?? "-") loved=\(n.loved.count) artists=\(n.topArtists.count) last=\(n.lastScrobble.map { $0.ago } ?? "-") shared=\(n.shared.prefix(3).joined(separator: "/"))")
            }
            for k in RecipeKind.allCases where k != .spotlight {
                let c = RecipeEngine.candidates(for: Recipe(kind: k), neighbours: ns, me: me)
                NSLog("SELFTEST %@", "recipe \(k.rawValue): \(c.count) candidates; first: \(c.first.map { "\($0.artist) — \($0.title)" } ?? "-")")
            }
            NSLog("SELFTEST %@", "OK in \(Int(Date().timeIntervalSince(t0)))s")
        } catch { NSLog("SELFTEST %@", "FAIL \(error.localizedDescription)") }
    }
}
