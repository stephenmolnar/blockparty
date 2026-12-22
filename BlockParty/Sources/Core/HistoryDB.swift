import Foundation
import SQLite3

enum AppPaths {
    static let dir: URL = {
        let d = Demo.on ? Demo.dir : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BlockParty", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
}

struct RunRecord: Identifiable, Hashable {
    var id: Int64
    var ts: Date
    var recipeID: String
    var recipeName: String
    var playlistID: String
    var added: Int
    var removed: Int
    var unresolved: Int
    var error: String
}

struct AdditionRecord: Identifiable, Hashable {
    var id: Int64
    var runID: Int64
    var ts: Date
    var playlistName: String
    var playlistID: String
    var artist: String
    var title: String
    var uri: String
    var image: String
    var neighbours: String
    var reason: String
    var isNew: Bool
}

/// Local telemetry: every playlist build, every track it placed, and the
/// Last.fm→Spotify match cache.
final class HistoryDB: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()
    private let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init() {
        let path = AppPaths.dir.appendingPathComponent("history.sqlite").path
        sqlite3_open(path, &db)
        exec("PRAGMA journal_mode=WAL")
        exec("""
        CREATE TABLE IF NOT EXISTS runs(id INTEGER PRIMARY KEY, ts REAL, recipe_id TEXT, recipe_name TEXT, playlist_id TEXT,
            added INTEGER, removed INTEGER, unresolved INTEGER, error TEXT);
        CREATE TABLE IF NOT EXISTS additions(id INTEGER PRIMARY KEY, run_id INTEGER, ts REAL, recipe_id TEXT, playlist_id TEXT,
            playlist_name TEXT, artist TEXT, title TEXT, uri TEXT, image TEXT, neighbours TEXT, reason TEXT, is_new INTEGER);
        CREATE INDEX IF NOT EXISTS additions_run ON additions(run_id);
        CREATE INDEX IF NOT EXISTS additions_ts ON additions(ts);
        CREATE TABLE IF NOT EXISTS resolve(key TEXT PRIMARY KEY, uri TEXT, name TEXT, artist TEXT, album TEXT, image TEXT, ts REAL);
        CREATE TABLE IF NOT EXISTS neighbour_snap(ts REAL, user TEXT, score REAL, playcount INTEGER);
        """)
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    private func run(_ sql: String, _ args: [Any?], row: ((OpaquePointer) -> Void)? = nil) {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(st) }
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            switch a {
            case let v as String: sqlite3_bind_text(st, idx, v, -1, TRANSIENT)
            case let v as Int: sqlite3_bind_int64(st, idx, Int64(v))
            case let v as Int64: sqlite3_bind_int64(st, idx, v)
            case let v as Double: sqlite3_bind_double(st, idx, v)
            case let v as Bool: sqlite3_bind_int(st, idx, v ? 1 : 0)
            default: sqlite3_bind_null(st, idx)
            }
        }
        while sqlite3_step(st) == SQLITE_ROW { row?(st!) }
    }

    private func s(_ st: OpaquePointer, _ i: Int32) -> String {
        sqlite3_column_text(st, i).map { String(cString: $0) } ?? ""
    }

    func transaction(_ body: () -> Void) {
        exec("BEGIN"); body(); exec("COMMIT")
    }

    // MARK: Resolve cache

    func cached(_ key: String) -> SpotifyTrack?? {
        var out: SpotifyTrack?? = .none
        run("SELECT uri,name,artist,album,image FROM resolve WHERE key=?", [key]) { st in
            let uri = self.s(st, 0)
            out = .some(uri.isEmpty ? nil : SpotifyTrack(uri: uri, id: uri.components(separatedBy: ":").last ?? "",
                                                          name: self.s(st, 1), artist: self.s(st, 2), album: self.s(st, 3), image: self.s(st, 4)))
        }
        return out
    }

    func cache(_ key: String, _ t: SpotifyTrack?) {
        run("INSERT OR REPLACE INTO resolve(key,uri,name,artist,album,image,ts) VALUES(?,?,?,?,?,?,?)",
            [key, t?.uri ?? "", t?.name ?? "", t?.artist ?? "", t?.album ?? "", t?.image ?? "", Date().timeIntervalSince1970])
    }

    // MARK: Runs

    func insertRun(recipeID: String, recipeName: String, playlistID: String, added: Int, removed: Int, unresolved: Int, error: String, at ts: Date = Date()) -> Int64 {
        var id: Int64 = 0
        run("INSERT INTO runs(ts,recipe_id,recipe_name,playlist_id,added,removed,unresolved,error) VALUES(?,?,?,?,?,?,?,?)",
            [ts.timeIntervalSince1970, recipeID, recipeName, playlistID, added, removed, unresolved, error])
        lock.lock(); id = sqlite3_last_insert_rowid(db); lock.unlock()
        return id
    }

    func insertAddition(runID: Int64, recipeID: String, playlistID: String, playlistName: String, track: SpotifyTrack,
                        lfArtist: String, lfTitle: String, neighbours: [String], reason: String, isNew: Bool, at ts: Date = Date()) {
        run("""
            INSERT INTO additions(run_id,ts,recipe_id,playlist_id,playlist_name,artist,title,uri,image,neighbours,reason,is_new)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
            """,
            [runID, ts.timeIntervalSince1970, recipeID, playlistID, playlistName, lfArtist, lfTitle, track.uri, track.image,
             neighbours.joined(separator: ", "), reason, isNew])
    }

    func urisInPlaylist(_ playlistID: String) -> Set<String> {
        // Tracks in the most recent run's snapshot for replace-mode, or every
        // track ever added for append-mode — the caller decides.
        var out = Set<String>()
        run("SELECT DISTINCT uri FROM additions WHERE playlist_id=?", [playlistID]) { out.insert(self.s($0, 0)) }
        return out
    }

    func lastSnapshot(_ playlistID: String) -> Set<String> {
        var out = Set<String>()
        run("SELECT uri FROM additions WHERE run_id=(SELECT MAX(id) FROM runs WHERE playlist_id=? AND error='')", [playlistID]) {
            out.insert(self.s($0, 0))
        }
        return out
    }

    func runs(limit: Int = 300) -> [RunRecord] {
        var out: [RunRecord] = []
        run("SELECT id,ts,recipe_id,recipe_name,playlist_id,added,removed,unresolved,error FROM runs ORDER BY id DESC LIMIT ?", [limit]) { st in
            out.append(RunRecord(id: sqlite3_column_int64(st, 0), ts: Date(timeIntervalSince1970: sqlite3_column_double(st, 1)),
                                 recipeID: self.s(st, 2), recipeName: self.s(st, 3), playlistID: self.s(st, 4),
                                 added: Int(sqlite3_column_int(st, 5)), removed: Int(sqlite3_column_int(st, 6)),
                                 unresolved: Int(sqlite3_column_int(st, 7)), error: self.s(st, 8)))
        }
        return out
    }

    func additions(runID: Int64? = nil, since: Date? = nil, onlyNew: Bool = false) -> [AdditionRecord] {
        var out: [AdditionRecord] = []
        var sql = "SELECT id,run_id,ts,playlist_name,playlist_id,artist,title,uri,image,neighbours,reason,is_new FROM additions WHERE 1=1"
        var args: [Any?] = []
        if let runID { sql += " AND run_id=?"; args.append(runID) }
        if let since { sql += " AND ts>=?"; args.append(since.timeIntervalSince1970) }
        if onlyNew { sql += " AND is_new=1" }
        sql += " ORDER BY id DESC LIMIT 5000"
        run(sql, args) { st in
            out.append(AdditionRecord(id: sqlite3_column_int64(st, 0), runID: sqlite3_column_int64(st, 1),
                                      ts: Date(timeIntervalSince1970: sqlite3_column_double(st, 2)),
                                      playlistName: self.s(st, 3), playlistID: self.s(st, 4), artist: self.s(st, 5),
                                      title: self.s(st, 6), uri: self.s(st, 7), image: self.s(st, 8),
                                      neighbours: self.s(st, 9), reason: self.s(st, 10), isNew: sqlite3_column_int(st, 11) == 1))
        }
        return out
    }

    func snapshot(_ ns: [Neighbour], at ts: Date = Date()) {
        let now = ts.timeIntervalSince1970
        for n in ns { run("INSERT INTO neighbour_snap(ts,user,score,playcount) VALUES(?,?,?,?)", [now, n.user.name, n.score, n.user.playcount]) }
    }

    func scoreHistory(_ user: String) -> [(Date, Double, Int)] {
        var out: [(Date, Double, Int)] = []
        run("SELECT ts,score,playcount FROM neighbour_snap WHERE user=? ORDER BY ts", [user]) { st in
            out.append((Date(timeIntervalSince1970: sqlite3_column_double(st, 0)), sqlite3_column_double(st, 1), Int(sqlite3_column_int(st, 2))))
        }
        return out
    }
}

/// Plain-text pipeline log at ~/Library/Application Support/BlockParty/blockparty.log.
enum Log {
    private static let url = AppPaths.dir.appendingPathComponent("blockparty.log")
    private static let q = DispatchQueue(label: "blockparty.log")
    static func line(_ s: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        q.async {
            let data = Data("\(stamp) \(s)\n".utf8)
            if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
            else { try? data.write(to: url) }
        }
    }
}
