import Foundation
import MusicKit

/// Apple Music destination: catalog search + library playlists via MusicKit.
/// Tracks reuse the SpotifyTrack shape in history; uri is "am:song:<id>".
enum AppleMusic {
    static var authorized: Bool { MusicAuthorization.currentStatus == .authorized }

    static func requestAccess() async -> Bool {
        await MusicAuthorization.request() == .authorized
    }

    static func historyID(_ playlistID: String) -> String { "am:" + playlistID }

    static func search(artist: String, title: String) async throws -> SpotifyTrack? {
        var req = MusicCatalogSearchRequest(term: "\(artist) \(title)", types: [Song.self])
        req.limit = 10
        let songs = Array(try await req.response().songs)
        let want = TrackKey.make(artist, title)
        let wantArtist = TrackKey.norm(artist)
        let pick = songs.first { TrackKey.make($0.artistName, $0.title) == want }
            ?? songs.first { TrackKey.norm($0.artistName).contains(wantArtist) || wantArtist.contains(TrackKey.norm($0.artistName)) }
        guard let s = pick else { return nil }
        return SpotifyTrack(uri: "am:song:\(s.id.rawValue)", id: s.id.rawValue, name: s.title, artist: s.artistName,
                            album: s.albumTitle ?? "", image: s.artwork?.url(width: 300, height: 300)?.absoluteString ?? "")
    }

    /// Creates the library playlist or updates the existing one. Returns its id.
    static func sync(playlistID: String?, name: String, description: String, songIDs: [String], replace: Bool) async throws -> String {
        let songs = try await catalogSongs(songIDs)
        let lib = MusicLibrary.shared
        if let playlistID, let existing = try await find(playlistID) {
            if replace {
                _ = try await lib.edit(existing, name: name, description: description, authorDisplayName: "BlockParty", items: songs)
            } else {
                for s in songs { _ = try await lib.add(s, to: existing) }
            }
            return existing.id.rawValue
        }
        let p = try await lib.createPlaylist(name: name, description: description, authorDisplayName: "BlockParty", items: songs)
        return p.id.rawValue
    }

    private static func catalogSongs(_ ids: [String]) async throws -> [Song] {
        var out: [Song] = []
        var rest = ids[...]
        while !rest.isEmpty {
            let chunk = rest.prefix(100).map { MusicItemID($0) }
            rest = rest.dropFirst(100)
            out += try await MusicCatalogResourceRequest<Song>(matching: \.id, memberOf: chunk).response().items
        }
        let byID = Dictionary(out.map { ($0.id.rawValue, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byID[$0] }
    }

    private static func find(_ id: String) async throws -> Playlist? {
        var req = MusicLibraryRequest<Playlist>()
        req.filter(matching: \.id, equalTo: MusicItemID(id))
        return try await req.response().items.first
    }
}
