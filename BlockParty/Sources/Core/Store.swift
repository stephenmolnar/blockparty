import Foundation
import SwiftUI
import WebKit

@MainActor
@Observable
final class AppStore {
    // Settings
    var lastfmUser: String {
        didSet {
            Demo.defaults.set(lastfmUser, forKey: "lastfmUser")
            guard lastfmUser.lowercased() != oldValue.lowercased() else { return }
            me = nil; neighbours = []; lastDiscovery = nil; lastActivity = nil
            persist()
            Task { await tick() }
        }
    }
    var extendedBlock: Bool { didSet { Demo.defaults.set(extendedBlock, forKey: "extendedBlock"); lastDiscovery = nil; Task { await tick() } } }
    var autoHours: Int { didSet { Demo.defaults.set(autoHours, forKey: "autoHours") } }
    var activityMinutes: Int { didSet { Demo.defaults.set(activityMinutes, forKey: "activityMinutes") } }
    var perArtistCap: Int { didSet { Demo.defaults.set(perArtistCap, forKey: "perArtistCap") } }
    var hidden: [String] { didSet { Demo.defaults.set(hidden, forKey: "hiddenNeighbours") } }
    /// Where playlists go. The Mac is Spotify-only (MusicKit can't write the library on macOS).
    var useSpotify: Bool { didSet { Demo.defaults.set(useSpotify, forKey: "useSpotify") } }
    var useAppleMusic: Bool { didSet { Demo.defaults.set(useAppleMusic, forKey: "useAppleMusic") } }

    // State
    var me: Me?
    var neighbours: [Neighbour] = []
    var recipes: [Recipe] = []
    var spotifyMe: SpotifyMe?
    var spotifyConnected = false
    var appleMusicReady = false
    var lastfmLoggedIn = false
    var showLogin = false

    var busy = false
    var progressText = ""
    var progress = 0.0
    var building: Set<String> = []
    var banner: String?
    var lastError: String?
    var historyVersion = 0
    var lastDiscovery: Date? { didSet { Demo.defaults.set(lastDiscovery, forKey: "lastDiscovery") } }
    var lastActivity: Date? { didSet { Demo.defaults.set(lastActivity, forKey: "lastActivity") } }
    /// Every artist you've ever scrobbled (normalized names), refreshed weekly.
    var library: Set<String> = []
    var libraryUpdated: Date? { didSet { Demo.defaults.set(libraryUpdated, forKey: "libraryUpdated") } }

    let db = HistoryDB()
    let spotify = Spotify()
    let source = LastFMSource()
    private var loopTask: Task<Void, Never>?
    private var autoConnectTried = false
    private var lastCredCheck = Date.distantPast

    private let neighboursURL = AppPaths.dir.appendingPathComponent("neighbours.json")
    private let meURL = AppPaths.dir.appendingPathComponent("me.json")
    private let recipesURL = AppPaths.dir.appendingPathComponent("recipes.json")
    private let libraryURL = AppPaths.dir.appendingPathComponent("library.json")
    /// Touched by the daily LaunchAgent (launchd/daily.plist).
    private let updateRequestURL = AppPaths.dir.appendingPathComponent("update-requested")
    private var updateRequested: Date {
        didSet { Demo.defaults.set(updateRequested, forKey: "updateRequested") }
    }

    init() {
        let d = Demo.defaults
        lastfmUser = d.string(forKey: "lastfmUser") ?? ""
        extendedBlock = d.bool(forKey: "extendedBlock")
        autoHours = d.object(forKey: "autoHours") as? Int ?? 6
        activityMinutes = d.object(forKey: "activityMinutes") as? Int ?? 30
        perArtistCap = d.object(forKey: "perArtistCap") as? Int ?? 2
        hidden = d.stringArray(forKey: "hiddenNeighbours") ?? []
        useSpotify = d.object(forKey: "useSpotify") as? Bool ?? true
        #if os(iOS)
        useAppleMusic = d.object(forKey: "useAppleMusic") as? Bool ?? false
        #else
        useAppleMusic = false
        #endif
        lastDiscovery = d.object(forKey: "lastDiscovery") as? Date
        lastActivity = d.object(forKey: "lastActivity") as? Date
        updateRequested = d.object(forKey: "updateRequested") as? Date ?? .distantPast

        let dec = JSONDecoder()
        if let x = try? Data(contentsOf: neighboursURL), let v = try? dec.decode([Neighbour].self, from: x) { neighbours = v }
        if let x = try? Data(contentsOf: meURL), let v = try? dec.decode(Me.self, from: x) { me = v }
        if let x = try? Data(contentsOf: recipesURL), let v = try? dec.decode([Recipe].self, from: x) { recipes = v }
        if let x = try? Data(contentsOf: libraryURL), let v = try? dec.decode(Set<String>.self, from: x) { library = v }
        libraryUpdated = d.object(forKey: "libraryUpdated") as? Date
        if recipes.isEmpty { recipes = Recipe.defaults }
        // Never-built recipes default to automatic.
        for i in recipes.indices where recipes[i].lastRun == nil { recipes[i].auto = true }
        for d in Recipe.defaults where !recipes.contains(where: { $0.kind == d.kind }) { recipes.append(d) }
        if neighbours.isEmpty { lastDiscovery = nil }
        if Demo.on { Demo.fill(self) }
    }

    var spotifyClientID: String? { Secrets.spotifyClientId }

    /// Closeness relative to the best match on the block (0…1).
    func closeness(_ n: Neighbour) -> Double {
        let top = neighbours.map(\.score).max() ?? 0
        return top > 0 ? n.score / top : 0
    }

    func start() async {
        guard !Demo.on else { return }
        Log.line("start")
        spotifyConnected = await spotify.isConnected
        if spotifyConnected { await loadSpotifyMe() }
        #if os(iOS)
        appleMusicReady = useAppleMusic && AppleMusic.authorized
        #endif
        await ensureLastfmSession()
        Log.line("session ready: loggedIn=\(lastfmLoggedIn)")
        loopTask?.cancel()
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func persist() {
        let enc = JSONEncoder()
        try? enc.encode(neighbours).write(to: neighboursURL, options: .atomic)
        if let me { try? enc.encode(me).write(to: meURL, options: .atomic) }
        try? enc.encode(recipes).write(to: recipesURL, options: .atomic)
    }

    func saveRecipes() { persist() }

    // MARK: Automatic pipeline

    /// Runs every minute: map the block daily, refresh activity every
    /// `activityMinutes`, connect Spotify once a Client ID exists, then build
    /// any auto playlist that's older than `autoHours` or never built.
    func tick() async {
        guard !Demo.on, !lastfmUser.isEmpty, !busy else { return }
        Log.line("tick")
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Updating playlists")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        if let asked = (try? FileManager.default.attributesOfItem(atPath: updateRequestURL.path))?[.modificationDate] as? Date,
           asked > updateRequested {
            Log.line("daily update requested")
            updateRequested = asked
            if (lastDiscovery ?? .distantPast) < asked { lastDiscovery = nil }
        }
        if lastfmLoggedIn, !source.loggedIn { await ensureLastfmSession() }   // a scrape hit the login wall
        if !lastfmLoggedIn, !showLogin, Date().timeIntervalSince(lastCredCheck) > 300 {
            // Credentials may have just been added (Vault approval on the Mac).
            lastCredCheck = Date()
            Secrets.forget("lastfmPassword"); Secrets.forget("lastfmUsername")
            if Secrets.lastfmPassword != nil { await ensureLastfmSession() }
        }
        if neighbours.isEmpty || (lastDiscovery ?? .distantPast) < Date().addingTimeInterval(-86_400) {
            await discover()
        } else if (lastActivity ?? .distantPast) < Date().addingTimeInterval(-Double(activityMinutes) * 60) || hasGaps {
            await refreshActivity()
        }

        if lastfmLoggedIn, (libraryUpdated ?? .distantPast) < Date().addingTimeInterval(-7 * 86_400) {
            await refreshLibrary()
        }

        if useSpotify, !spotifyConnected {
            if spotifyClientID == nil { Secrets.forget("spotifyClientId") }
            if spotifyClientID != nil, !autoConnectTried {
                autoConnectTried = true
                await connectSpotify()
            }
        }
        guard hasDestination, !neighbours.filter(\.hydrated).isEmpty else { return }
        if spotifyActive, spotifyClientID == nil {
            Secrets.forget("spotifyClientId")
            guard spotifyClientID != nil else {
                Log.line("builds waiting: no Spotify Client ID from Vault")
                return
            }
        }
        let cutoff = max(Date().addingTimeInterval(-Double(autoHours) * 3600), updateRequested)
        for r in recipes where r.auto && (r.lastRun ?? .distantPast) < cutoff {
            await build(r.id)
        }
    }

    var spotifyActive: Bool { useSpotify && spotifyConnected }
    var appleMusicActive: Bool { useAppleMusic && appleMusicReady }
    var hasDestination: Bool { spotifyActive || appleMusicActive }

    /// Neighbours left half-filled (interrupted run, failed page) that
    /// haven't been retried in the last hour.
    private var hasGaps: Bool {
        let stale = Date().addingTimeInterval(-3600)
        return neighbours.contains { n in
            n.updated < stale && (n.topArtists.isEmpty || n.topAllTime.isEmpty || (source.loggedIn && n.topYear.isEmpty))
        }
    }

    private func setProgress(_ text: String, _ p: Double) {
        progressText = text
        progress = p
    }

    func discover() async {
        guard !busy, !lastfmUser.isEmpty else { return }
        busy = true; defer { busy = false }
        let user = lastfmUser
        do {
            setProgress("Reading your Last.fm profile…", 0.02)
            let m = try await Discovery.me(source, user)
            me = m
            persist()

            setProgress("Fetching your Last.fm neighbours…", 0.08)
            let list = try await Discovery.list(source, user, extended: extendedBlock)
                .filter { item in !hidden.contains { $0.lowercased() == item.0.name.lowercased() } }
            guard !list.isEmpty else {
                lastError = "Last.fm shows no neighbours for \(user) yet."
                lastDiscovery = Date().addingTimeInterval(-86_400 + 900)   // look again in 15 min
                return
            }

            // Show the block immediately, keeping any data we already had.
            let old = Dictionary(neighbours.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
            var fresh: [Neighbour] = list.map { s, via, rank in
                var n = old[s.name.lowercased()] ?? Neighbour(user: LFUser(name: s.name), score: 0, shared: [], via: via)
                if n.user.image.isEmpty { n.user.image = s.avatar }
                n.shared = s.shared + n.shared.filter { x in !s.shared.contains(x) }
                n.via = via
                n.rank = rank
                return n
            }
            for p in neighbours where p.pinned && !fresh.contains(where: { $0.id.lowercased() == p.id.lowercased() }) { fresh.append(p) }
            neighbours = fresh
            persist()

            await hydrateAll(withArtists: true, base: 0.12)
            if extendedBlock {
                // Extended neighbours only stay if they out-match your weakest direct one.
                let floor = neighbours.filter { $0.rank != nil }.map(\.score).min() ?? 0
                neighbours.removeAll { $0.rank == nil && !$0.pinned && $0.score < floor }
            }
            lastDiscovery = Date()
            lastActivity = Date()
            lastError = nil
            Log.line("discover done: \(neighbours.count) neighbours, year charts \(neighbours.filter { !$0.topYear.isEmpty }.count)")
            db.snapshot(neighbours)
            persist()
        } catch {
            lastError = error.localizedDescription
            Log.line("discover failed: \(error.localizedDescription)")
            // Retry in ~15 min rather than waiting a day.
            lastDiscovery = neighbours.isEmpty ? nil : Date().addingTimeInterval(-86_400 + 900)
        }
    }

    /// Reads your whole all-time artist list (50 per page). Pages past the
    /// first need the Last.fm login, so this only runs signed in.
    func refreshLibrary() async {
        guard !busy, !lastfmUser.isEmpty else { return }
        busy = true; defer { busy = false }
        setProgress("Reading every artist you've scrobbled…", 0.5)
        // Walk pages until we've seen your whole artist count; a slow or
        // throttled page can come back empty, so retry before calling it the end.
        let target = me?.user.artistCount ?? 0
        let lastPage = target > 0 ? (target + 49) / 50 : 200
        var all: [LFArtist] = []
        var page = 1
        while page <= lastPage {
            var rows: [LFArtist] = []
            for attempt in 0..<4 {
                rows = (try? await source.web.topArtists(lastfmUser, preset: nil, page: page)) ?? []
                if !rows.isEmpty { break }
                try? await Task.sleep(for: .seconds(Double(attempt + 1) * 10))
            }
            if rows.isEmpty { break }
            all += rows
            setProgress("Reading every artist you've scrobbled… \(all.count)/\(target)", Double(page) / Double(lastPage))
            page += 1
        }
        guard all.count > 50 || library.isEmpty else { return }
        if all.count < target * 9 / 10 { Log.line("library incomplete: \(all.count)/\(target), retrying in an hour")
            library.formUnion(all.map { TrackKey.norm($0.name) })
            libraryUpdated = Date().addingTimeInterval(-7 * 86_400 + 3600)
            try? JSONEncoder().encode(library).write(to: libraryURL, options: .atomic)
            return
        }
        library = Set(all.map { TrackKey.norm($0.name) })
        libraryUpdated = Date()
        try? JSONEncoder().encode(library).write(to: libraryURL, options: .atomic)
        Log.line("library: \(library.count) artists")
    }

    func refreshActivity() async {
        guard !busy, !neighbours.isEmpty else { return }
        busy = true; defer { busy = false }
        Log.line("refresh activity (gaps: \(hasGaps))")
        if let m = try? await Discovery.me(source, lastfmUser) { me = m }
        await hydrateAll(withArtists: false, base: 0)
        lastActivity = Date()
        Log.line("refresh done: 30d \(neighbours.filter { !$0.topTracks.isEmpty }.count), year \(neighbours.filter { !$0.topYear.isEmpty }.count), all-time \(neighbours.filter { !$0.topAllTime.isEmpty }.count) of \(neighbours.count)")
        db.snapshot(neighbours)
        persist()
    }

    /// Hydrates every neighbour in parallel (the web pool caps concurrency),
    /// publishing each card the moment its data lands.
    private func hydrateAll(withArtists: Bool, base: Double) async {
        let mine = Discovery.weights(Discovery.vector(top: me?.topArtists ?? [], recent: me?.recent ?? []))
        let snapshot = neighbours
        var done = 0
        setProgress("Catching up with the block…", base)
        await withTaskGroup(of: Neighbour.self) { g in
            // A few neighbours at a time: each card finishes (and saves) quickly
            // instead of all 80 trickling through the web pool together.
            var queue = snapshot[...]
            func next() {
                guard let n = queue.popFirst() else { return }
                g.addTask { @MainActor in
                    await Discovery.hydrate(self.source, n, mine: mine, full: withArtists || n.topArtists.isEmpty || n.topAllTime.isEmpty || (self.source.loggedIn && n.topYear.isEmpty))
                }
            }
            for _ in 0..<3 { next() }
            for await n in g {
                next()
                done += 1
                if let i = neighbours.firstIndex(where: { $0.id == n.id }) { neighbours[i] = n }
                setProgress("Caught up with \(n.user.name) (\(done)/\(snapshot.count))", base + (1 - base) * Double(done) / Double(max(snapshot.count, 1)))
                if done % 3 == 0 { persist() }
            }
        }
    }

    // MARK: Last.fm session

    /// Verify the WebKit session; if it's gone, sign back in with the stored
    /// credentials (Vault on the Mac, Keychain on iPhone). Only falls back to the sheet when that fails.
    func ensureLastfmSession() async {
        guard !Demo.on, !lastfmUser.isEmpty else { return }
        await source.checkLogin(lastfmUser)
        if !source.loggedIn, let pw = Secrets.lastfmPassword {
            let user = Secrets.lastfmUsername ?? lastfmUser
            if await source.web.autoLogin(username: user, password: pw) {
                await source.checkLogin(lastfmUser)
                if source.loggedIn { banner = "Signed back in to Last.fm automatically." }
            }
        }
        lastfmLoggedIn = source.loggedIn
        if !lastfmLoggedIn { showLogin = true }
    }

    func loginCompleted() async {
        showLogin = false
        await source.checkLogin(lastfmUser)
        lastfmLoggedIn = source.loggedIn
        guard lastfmLoggedIn else { banner = "Last.fm sign-in didn't stick — try again from Settings."; return }
        banner = "Signed in to Last.fm. Pulling everyone's top played tracks…"
        lastDiscovery = nil          // full re-map with charts unlocked
        Task { await tick() }
    }

    func logoutLastfm() async {
        guard !Demo.on else { return }
        let store = WKWebsiteDataStore.default()
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: records.filter { $0.displayName.contains("last.fm") })
        source.loggedIn = false
        lastfmLoggedIn = false
    }

    func togglePin(_ n: Neighbour) {
        guard let i = neighbours.firstIndex(where: { $0.id == n.id }) else { return }
        neighbours[i].pinned.toggle()
        persist()
    }

    func remove(_ n: Neighbour) {
        hidden.append(n.user.name)
        neighbours.removeAll { $0.id == n.id }
        persist()
    }

    // MARK: Spotify

    func connectSpotify() async {
        guard !Demo.on else { return }
        guard let cid = spotifyClientID else {
            banner = "No Spotify Client ID yet — add it in Settings\(Secrets.approvalHint)."
            return
        }
        do {
            try await spotify.connect(clientID: cid)
            spotifyConnected = true
            await loadSpotifyMe()
            banner = "Spotify connected\(spotifyMe.map { " as \($0.displayName)" } ?? ""). Building your playlists…"
            Task { await tick() }
        } catch {
            banner = error.localizedDescription
        }
    }

    func disconnectSpotify() async {
        await spotify.disconnect()
        spotifyConnected = false
        spotifyMe = nil
    }

    func loadSpotifyMe() async {
        guard let cid = spotifyClientID else { return }
        do { spotifyMe = try await spotify.me(clientID: cid) } catch { banner = error.localizedDescription }
    }

    // MARK: Building

    func addSpotlight(for n: Neighbour) {
        guard !recipes.contains(where: { $0.kind == .spotlight && $0.neighbour == n.user.name }) else { return }
        recipes.append(Recipe(kind: .spotlight, neighbour: n.user.name, size: 40, auto: true))
        persist()
        Task { await tick() }
    }

    func preview(_ r: Recipe) -> [Candidate] {
        Array(RecipeEngine.diversify(RecipeEngine.candidates(for: r, neighbours: neighbours, me: me, library: library), perArtist: perArtistCap).prefix(r.size))
    }

    /// Builds a recipe into every enabled destination.
    func build(_ recipeID: String) async {
        guard !Demo.on, let idx = recipes.firstIndex(where: { $0.id == recipeID }), !building.contains(recipeID) else { return }
        guard hasDestination else { banner = "Connect Spotify\(appleMusicSupported ? " or Apple Music" : "") first (Settings)."; return }
        building.insert(recipeID); defer { building.remove(recipeID) }
        var r = recipes[idx]
        let cands = RecipeEngine.diversify(RecipeEngine.candidates(for: r, neighbours: neighbours, me: me, library: library), perArtist: perArtistCap)
        guard !cands.isEmpty else { return }

        var summaries: [String] = []
        if spotifyActive, let cid = spotifyClientID {
            summaries.append(await buildSpotify(&r, cands, clientID: cid))
        }
        #if os(iOS)
        if appleMusicActive {
            summaries.append(await buildAppleMusic(&r, cands))
        }
        #endif
        guard !summaries.isEmpty else { return }
        r.lastRun = Date()   // failures back off until the next cycle instead of retrying every minute
        r.lastSummary = summaries.joined(separator: "  ·  ")
        if let i = recipes.firstIndex(where: { $0.id == recipeID }) { recipes[i] = r }
        persist()
        historyVersion += 1
    }

    var appleMusicSupported: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    private func buildSpotify(_ r: inout Recipe, _ cands: [Candidate], clientID cid: String) async -> String {
        var picked: [(Candidate, SpotifyTrack)] = []
        var unresolved = 0
        var seenURIs = Set<String>()
        let history = r.playlistID.map { db.urisInPlaylist($0) } ?? []
        for c in cands.prefix(r.size * 3) where picked.count < r.size {
            let t: SpotifyTrack?
            if let hit = db.cached(c.key) { t = hit } else {
                t = try? await spotify.search(artist: c.artist, title: c.title, clientID: cid)
                db.cache(c.key, t)
            }
            guard let t else { unresolved += 1; continue }
            guard seenURIs.insert(t.uri).inserted else { continue }
            if r.mode == .append, history.contains(t.uri) { continue }
            picked.append((c, t))
        }

        var playlistID = r.playlistID ?? ""
        do {
            let exists = playlistID.isEmpty ? false : await spotify.playlistExists(playlistID, clientID: cid)
            if !exists {
                playlistID = try await spotify.createPlaylist(name: r.name, description: description(for: r), isPublic: r.isPublic, clientID: cid)
                r.playlistID = playlistID
            }
            if r.kind == .freshToYou, !library.isEmpty { await purgeKnownArtists(playlistID, clientID: cid) }
            let previous = db.lastSnapshot(playlistID)
            let uris = picked.map(\.1.uri)
            switch r.mode {
            case .replace: try await spotify.replaceItems(playlistID, uris: uris, clientID: cid)
            case .append: if !uris.isEmpty { try await spotify.addItems(playlistID, uris: uris, clientID: cid) }
            }
            await spotify.updateDetails(playlistID, description: description(for: r), clientID: cid)
            return record(r, playlistID: playlistID, picked: picked, previous: previous, unresolved: unresolved, service: "Spotify")
        } catch {
            _ = db.insertRun(recipeID: r.id, recipeName: r.name, playlistID: playlistID, added: 0, removed: 0,
                             unresolved: unresolved, error: error.localizedDescription)
            banner = "\(r.name): \(error.localizedDescription)"
            return "Spotify failed: \(error.localizedDescription)"
        }
    }

    #if os(iOS)
    private func buildAppleMusic(_ r: inout Recipe, _ cands: [Candidate]) async -> String {
        var picked: [(Candidate, SpotifyTrack)] = []
        var unresolved = 0
        var seen = Set<String>()
        let history = r.appleMusicID.map { db.urisInPlaylist(AppleMusic.historyID($0)) } ?? []
        for c in cands.prefix(r.size * 3) where picked.count < r.size {
            let key = "am|" + c.key
            let t: SpotifyTrack?
            if let hit = db.cached(key) { t = hit } else {
                t = try? await AppleMusic.search(artist: c.artist, title: c.title)
                db.cache(key, t)
            }
            guard let t else { unresolved += 1; continue }
            guard seen.insert(t.uri).inserted else { continue }
            if r.mode == .append, history.contains(t.uri) { continue }
            picked.append((c, t))
        }
        var hid = r.appleMusicID.map(AppleMusic.historyID) ?? ""
        do {
            let id = try await AppleMusic.sync(playlistID: r.appleMusicID, name: r.name, description: description(for: r),
                                               songIDs: picked.map(\.1.id), replace: r.mode == .replace)
            r.appleMusicID = id
            hid = AppleMusic.historyID(id)
            let previous = db.lastSnapshot(hid)
            return record(r, playlistID: hid, picked: picked, previous: previous, unresolved: unresolved, service: "Apple Music")
        } catch {
            _ = db.insertRun(recipeID: r.id, recipeName: r.name, playlistID: hid, added: 0, removed: 0,
                             unresolved: unresolved, error: error.localizedDescription)
            banner = "\(r.name): \(error.localizedDescription)"
            return "Apple Music failed: \(error.localizedDescription)"
        }
    }
    #endif

    /// One-time cleanup: Fresh to You grows by appending, so tracks added
    /// before the full artist library existed (artists you already knew) stay
    /// forever unless removed.
    private func purgeKnownArtists(_ playlistID: String, clientID cid: String) async {
        let key = "freshPurged-\(playlistID)-\(library.count / 250)"
        guard !Demo.defaults.bool(forKey: key) else { return }
        let stale = db.additions().filter { $0.playlistID == playlistID && library.contains(TrackKey.norm($0.artist)) }
        let uris = Array(Set(stale.map(\.uri)))
        do {
            if !uris.isEmpty { try await spotify.removeItems(playlistID, uris: uris, clientID: cid) }
            Demo.defaults.set(true, forKey: key)
            Log.line("fresh to you: removed \(uris.count) tracks by artists already scrobbled")
            if !uris.isEmpty { banner = "Fresh to You: removed \(uris.count) tracks by artists you already know." }
        } catch {
            Log.line("fresh to you purge failed: \(error.localizedDescription)")
        }
    }

    /// Writes the run + every placed track to history; returns the summary line.
    private func record(_ r: Recipe, playlistID: String, picked: [(Candidate, SpotifyTrack)], previous: Set<String>,
                        unresolved: Int, service: String) -> String {
        let uris = picked.map(\.1.uri)
        let newOnes = r.mode == .append ? picked.count : picked.filter { !previous.contains($0.1.uri) }.count
        let removed = r.mode == .replace ? previous.subtracting(uris).count : 0
        let runID = db.insertRun(recipeID: r.id, recipeName: r.name, playlistID: playlistID,
                                 added: newOnes, removed: removed, unresolved: unresolved, error: "")
        for (c, t) in picked {
            db.insertAddition(runID: runID, recipeID: r.id, playlistID: playlistID, playlistName: r.name, track: t,
                              lfArtist: c.artist, lfTitle: c.title, neighbours: c.neighbours, reason: c.reason,
                              isNew: r.mode == .append || !previous.contains(t.uri))
        }
        let prefix = hasBothDestinations ? "\(service): " : ""
        return "\(prefix)\(picked.count) tracks · \(newOnes) new · \(removed) dropped · \(unresolved) not on \(service)"
    }

    private var hasBothDestinations: Bool { spotifyActive && appleMusicActive }

    private func description(for r: Recipe) -> String {
        let who = neighbours.prefix(5).map(\.user.name).joined(separator: ", ")
        let stamp = Date().formatted(date: .abbreviated, time: .shortened)
        return "\(r.kind.blurb) Built by BlockParty from Last.fm neighbours (\(who)…). Updated \(stamp)."
    }

    func buildAll() async {
        for r in recipes { await build(r.id) }
    }
}
