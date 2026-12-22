import Foundation
import CryptoKit

struct SpotifyTrack: Codable, Hashable {
    var uri: String
    var id: String
    var name: String
    var artist: String
    var album: String
    var image: String
}

struct SpotifyMe: Codable {
    var id: String
    var displayName: String
    var image: String
    var product: String
}

struct SpotifyError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? {
        if status == 403 {
            return "Spotify 403: \(message). Dev-mode apps need the owner on Premium and the account added under User Management in the dashboard."
        }
        return "Spotify \(status): \(message)"
    }
}

/// Spotify Web API over Authorization Code + PKCE. No client secret: the
/// Client ID comes from Secrets (Vault on the Mac, Keychain on iPhone), the rotating refresh token lives in a 0600
/// file under Application Support.
actor Spotify {
    static let redirectURI = PlatformAuth.spotifyRedirectURI
    static let scopes = ["playlist-modify-private", "playlist-modify-public", "playlist-read-private", "user-read-private", "ugc-image-upload"]

    private struct Session: Codable {
        var accessToken: String
        var refreshToken: String
        var expires: Date
    }

    private var session: Session?
    private let sessionURL = AppPaths.dir.appendingPathComponent("spotify-session.json")

    init() {
        if let d = try? Data(contentsOf: sessionURL) {
            session = try? JSONDecoder().decode(Session.self, from: d)
        }
    }

    var isConnected: Bool { session != nil }

    func disconnect() {
        session = nil
        try? FileManager.default.removeItem(at: sessionURL)
    }

    private func save() {
        guard let s = session, let d = try? JSONEncoder().encode(s) else { return }
        try? d.write(to: sessionURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sessionURL.path)
    }

    // MARK: Auth

    func connect(clientID: String) async throws {
        let verifier = Self.randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let state = Self.randomString(16)

        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.redirectURI),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "state", value: state),
            .init(name: "scope", value: Self.scopes.joined(separator: " ")),
        ]
        let url = c.url!
        let code = try await PlatformAuth.spotifyCode(authorizeURL: url, state: state)
        let tok = try await tokenRequest([
            "grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirectURI,
            "client_id": clientID, "code_verifier": verifier,
        ])
        session = Session(accessToken: tok.access, refreshToken: tok.refresh ?? "", expires: Date().addingTimeInterval(tok.expiresIn - 60))
        save()
    }

    private func tokenRequest(_ form: [String: String]) async throws -> (access: String, refresh: String?, expiresIn: Double) {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form.map { "\($0.key)=\($0.value.formEscaped)" }.joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let access = o["access_token"] as? String else {
            throw SpotifyError(status: (resp as? HTTPURLResponse)?.statusCode ?? 0,
                               message: (o["error_description"] as? String) ?? (o["error"] as? String) ?? "token exchange failed")
        }
        return (access, o["refresh_token"] as? String, (o["expires_in"] as? Double) ?? 3600)
    }

    private func accessToken(clientID: String) async throws -> String {
        guard var s = session else { throw SpotifyError(status: 401, message: "Not connected") }
        if s.expires > Date() { return s.accessToken }
        let tok = try await tokenRequest(["grant_type": "refresh_token", "refresh_token": s.refreshToken, "client_id": clientID])
        s.accessToken = tok.access
        if let r = tok.refresh { s.refreshToken = r }
        s.expires = Date().addingTimeInterval(tok.expiresIn - 60)
        session = s
        save()
        return s.accessToken
    }

    /// A live access token, for handing to the BlockParty server so it can
    /// verify which Spotify account this is.
    func validAccessToken(clientID: String) async throws -> String {
        try await accessToken(clientID: clientID)
    }

    // MARK: Requests

    private func request(_ method: String, _ path: String, query: [String: String] = [:], body: [String: Any]? = nil,
                         clientID: String) async throws -> Any? {
        var c = URLComponents(string: "https://api.spotify.com/v1" + path)!
        if !query.isEmpty { c.queryItems = query.map { .init(name: $0.key, value: $0.value) } }
        var forcedRefresh = false
        for attempt in 1...5 {
            var req = URLRequest(url: c.url!)
            req.httpMethod = method
            req.setValue("Bearer \(try await accessToken(clientID: clientID))", forHTTPHeaderField: "Authorization")
            if let body {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            let (data, resp) = try await URLSession.shared.data(for: req)
            let http = resp as! HTTPURLResponse
            switch http.statusCode {
            case 200..<300:
                return data.isEmpty ? nil : try? JSONSerialization.jsonObject(with: data)
            case 401 where !forcedRefresh:
                forcedRefresh = true
                session?.expires = .distantPast
            case 429, 500..<600 where attempt < 5:
                let wait = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? Double(attempt * 2)
                try await Task.sleep(for: .seconds(min(wait, 30)))
            default:
                let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let msg = ((o?["error"] as? [String: Any])?["message"] as? String) ?? String(data: data, encoding: .utf8) ?? ""
                throw SpotifyError(status: http.statusCode, message: msg)
            }
        }
        throw SpotifyError(status: 0, message: "gave up after retries")
    }

    func me(clientID: String) async throws -> SpotifyMe {
        let o = try await request("GET", "/me", clientID: clientID) as? [String: Any] ?? [:]
        return SpotifyMe(id: o["id"] as? String ?? "",
                         displayName: o["display_name"] as? String ?? "",
                         image: ((o["images"] as? [[String: Any]])?.first?["url"] as? String) ?? "",
                         product: o["product"] as? String ?? "")
    }

    func search(artist: String, title: String, clientID: String) async throws -> SpotifyTrack? {
        let q = "track:\(title.replacingOccurrences(of: "\"", with: "")) artist:\(artist.replacingOccurrences(of: "\"", with: ""))"
        let o = try await request("GET", "/search", query: ["q": q, "type": "track", "limit": "5"], clientID: clientID) as? [String: Any]
        var items = ((o?["tracks"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []
        if items.isEmpty {
            let o2 = try await request("GET", "/search", query: ["q": "\(artist) \(title)", "type": "track", "limit": "5"], clientID: clientID) as? [String: Any]
            items = ((o2?["tracks"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []
        }
        let want = TrackKey.make(artist, title)
        let wantArtist = TrackKey.norm(artist)
        let parsed: [SpotifyTrack] = items.compactMap { it in
            guard let uri = it["uri"] as? String, let id = it["id"] as? String else { return nil }
            let artists = (it["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            let album = it["album"] as? [String: Any]
            let img = ((album?["images"] as? [[String: Any]])?.first?["url"] as? String) ?? ""
            return SpotifyTrack(uri: uri, id: id, name: it["name"] as? String ?? "", artist: artists.joined(separator: ", "),
                                album: album?["name"] as? String ?? "", image: img)
        }
        if let exact = parsed.first(where: { TrackKey.make($0.artist.components(separatedBy: ", ").first ?? "", $0.name) == want }) { return exact }
        return parsed.first(where: { TrackKey.norm($0.artist).contains(wantArtist) || wantArtist.contains(TrackKey.norm($0.artist.components(separatedBy: ", ").first ?? "")) })
    }

    func createPlaylist(name: String, description: String, isPublic: Bool, clientID: String) async throws -> String {
        let o = try await request("POST", "/me/playlists",
                                  body: ["name": name, "description": description, "public": isPublic],
                                  clientID: clientID) as? [String: Any]
        guard let id = o?["id"] as? String else { throw SpotifyError(status: 0, message: "no playlist id returned") }
        return id
    }

    func playlistExists(_ id: String, clientID: String) async -> Bool {
        (try? await request("GET", "/playlists/\(id)", query: ["fields": "id"], clientID: clientID)) != nil
    }

    func replaceItems(_ id: String, uris: [String], clientID: String) async throws {
        let first = Array(uris.prefix(100))
        _ = try await request("PUT", "/playlists/\(id)/items", body: ["uris": first], clientID: clientID)
        if uris.count > 100 { try await addItems(id, uris: Array(uris.dropFirst(100)), clientID: clientID) }
    }

    func addItems(_ id: String, uris: [String], clientID: String) async throws {
        var rest = uris[...]
        while !rest.isEmpty {
            let chunk = Array(rest.prefix(100))
            rest = rest.dropFirst(100)
            _ = try await request("POST", "/playlists/\(id)/items", body: ["uris": chunk], clientID: clientID)
        }
    }

    func removeItems(_ id: String, uris: [String], clientID: String) async throws {
        var rest = uris[...]
        while !rest.isEmpty {
            let chunk = rest.prefix(100).map { ["uri": $0] }
            rest = rest.dropFirst(100)
            do { _ = try await request("DELETE", "/playlists/\(id)/items", body: ["items": chunk], clientID: clientID) }
            catch let e as SpotifyError where e.status == 400 {
                _ = try await request("DELETE", "/playlists/\(id)/items", body: ["tracks": chunk], clientID: clientID)
            }
        }
    }

    func updateDetails(_ id: String, description: String, clientID: String) async {
        _ = try? await request("PUT", "/playlists/\(id)", body: ["description": description], clientID: clientID)
    }

    static func randomString(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<n).map { _ in chars.randomElement()! })
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

extension String {
    var formEscaped: String {
        var cs = CharacterSet.alphanumerics
        cs.insert(charactersIn: "-._~")
        return addingPercentEncoding(withAllowedCharacters: cs) ?? self
    }
}
