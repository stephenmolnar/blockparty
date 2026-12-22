import Foundation
import AuthenticationServices
import Observation

/// Client for the optional BlockParty profile server (SOCIAL_API in local.conf;
/// the You tab is hidden without one). The session token
/// lives in the Keychain next to the user's other credentials.
enum SocialAPI {
    static let base: URL? = {
        guard let s = Bundle.main.object(forInfoDictionaryKey: "BPSocialAPI") as? String, !s.isEmpty else { return nil }
        return URL(string: s)
    }()

    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }

    static func call<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil, auth: Bool = true) async throws -> T {
        guard let base else { throw Failure(message: "No profile server is set up.") }
        var req = URLRequest(url: base.appendingPathComponent(path))
        req.httpMethod = method
        if auth, let t = Secrets.read("blockpartySession") { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["error"] ?? "Server error \(status)"
            throw Failure(message: msg)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

struct SocialProfile: Codable, Identifiable, Hashable {
    struct SpotifyLink: Codable, Hashable { var id: String; var name: String }
    var id: String
    var displayName: String
    var bio: String
    var lastfm: String?
    var lastfmAvatar: String
    var spotify: SpotifyLink?
    var instagram: String?

    var instagramURL: URL? { instagram.flatMap { URL(string: "https://instagram.com/\($0)") } }
    var spotifyURL: URL? { spotify.flatMap { URL(string: "https://open.spotify.com/user/\($0.id)") } }
}

@MainActor
@Observable
final class SocialStore {
    var me: SocialProfile?
    var onBlockParty: [String: SocialProfile] = [:]   // lowercased Last.fm name → profile
    var error: String?
    var working = false

    var signedIn: Bool { me != nil }

    func load() async {
        guard Secrets.read("blockpartySession") != nil else { return }
        do { me = try await SocialAPI.call("GET", "/v1/me") }
        catch let e as SocialAPI.Failure where e.message == "sign in required" { Secrets.write("blockpartySession", "") }
        catch { self.error = error.localizedDescription }
    }

    func signIn(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .failure(let e):
            if (e as? ASAuthorizationError)?.code != .canceled { error = e.localizedDescription }
        case .success(let auth):
            guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                  let data = cred.identityToken, let token = String(data: data, encoding: .utf8) else { error = "Apple didn't return a token."; return }
            let name = [cred.fullName?.givenName, cred.fullName?.familyName].compactMap { $0 }.joined(separator: " ")
            struct R: Decodable { var token: String; var user: SocialProfile }
            do {
                let r: R = try await SocialAPI.call("POST", "/v1/auth/apple", body: ["identityToken": token, "displayName": name], auth: false)
                Secrets.write("blockpartySession", r.token)
                me = r.user
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }

    func signOut() {
        Secrets.write("blockpartySession", "")
        me = nil
        onBlockParty = [:]
    }

    func deleteAccount() async {
        struct R: Decodable { var deleted: Bool }
        do { let _: R = try await SocialAPI.call("DELETE", "/v1/me"); signOut() }
        catch { self.error = error.localizedDescription }
    }

    func update(displayName: String? = nil, bio: String? = nil, instagram: String? = nil, lastfmAvatar: String? = nil) async {
        var b: [String: Any] = [:]
        if let displayName { b["displayName"] = displayName }
        if let bio { b["bio"] = bio }
        if let instagram { b["instagram"] = instagram }
        if let lastfmAvatar { b["lastfmAvatar"] = lastfmAvatar }
        do { me = try await SocialAPI.call("PATCH", "/v1/me", body: b); error = nil }
        catch { self.error = error.localizedDescription }
    }

    /// Server verifies the account itself by calling Spotify with this token.
    func linkSpotify(_ app: AppStore) async {
        guard let cid = app.spotifyClientID, app.spotifyConnected else { error = "Connect Spotify in Settings first."; return }
        working = true; defer { working = false }
        do {
            let token = try await app.spotify.validAccessToken(clientID: cid)
            me = try await SocialAPI.call("POST", "/v1/me/spotify", body: ["accessToken": token])
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func unlink(_ service: String) async {
        do { me = try await SocialAPI.call("DELETE", "/v1/me/\(service)") } catch { self.error = error.localizedDescription }
    }

    /// Links the Last.fm account the app is signed into.
    func linkLastfm(_ app: AppStore) async {
        guard app.lastfmLoggedIn else { app.showLogin = true; return }
        working = true; defer { working = false }
        guard let name = await app.source.web.signedInUser() else {
            error = "Couldn't read your Last.fm username — sign in to Last.fm again in Settings."; return
        }
        do { me = try await SocialAPI.call("POST", "/v1/me/lastfm", body: ["username": name]); error = nil }
        catch { self.error = error.localizedDescription }
    }

    /// Which of these Last.fm users have BlockParty profiles.
    func lookup(_ names: [String]) async {
        guard signedIn, !names.isEmpty else { return }
        struct R: Decodable { var users: [SocialProfile] }
        guard let r: R = try? await SocialAPI.call("POST", "/v1/lookup", body: ["lastfm": names]) else { return }
        onBlockParty = Dictionary(r.users.compactMap { u in u.lastfm.map { ($0.lowercased(), u) } }, uniquingKeysWith: { a, _ in a })
    }

    func profile(for lastfm: String) -> SocialProfile? { onBlockParty[lastfm.lowercased()] }
}

/// Generic ASWebAuthenticationSession wrapper (Spotify uses PlatformAuth).
enum WebAuth {
    @MainActor
    static func run(_ url: URL, scheme: String) async throws -> URL {
        let cb: URL = try await withCheckedThrowingContinuation { c in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { url, err in
                if let url { c.resume(returning: url) } else { c.resume(throwing: err ?? SocialAPI.Failure(message: "Cancelled")) }
            }
            s.presentationContextProvider = AuthAnchor.shared
            AuthAnchor.shared.session = s
            s.start()
        }
        AuthAnchor.shared.session = nil
        return cb
    }
}
