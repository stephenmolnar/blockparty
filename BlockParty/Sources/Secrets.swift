import Foundation
import Security
import Socket

// Per-app secrets shim. Every value comes from Vault over its peer-verified
// Unix socket. Vault admits us by signature (bundle ID plus
// the team that also signed Vault) and only returns keys in our inventory scope:
// spotifyClientId, lastfmUsername, lastfmPassword.
//
// The Spotify *user* refresh token is not a Vault key: Spotify rotates it on
// every refresh and Vault has no client write path, so it lives in
// ~/Library/Application Support/BlockParty/spotify-session.json (0600).

enum Secrets {
    static var spotifyClientId: String? { read("spotifyClientId") }
    static var lastfmUsername: String? { read("lastfmUsername") }
    static var lastfmPassword: String? { read("lastfmPassword") }
    static let approvalHint = " and approve it in Vault.app → Pending"

    static func bootstrap() {
        _ = lastfmPassword
        _ = spotifyClientId
    }

    static func lastError(for id: String) -> String {
        lock.lock(); defer { lock.unlock() }
        return errors[id] ?? "unknown error"
    }

    static func read(_ id: String) -> String? {
        if Demo.on { return "demo" }
        lock.lock(); defer { lock.unlock() }
        if let v = cache[id] { return v }
        if errors[id] != nil { return nil }   // miss is sticky until forget()
        do {
            let v = try fetch(id)
            cache[id] = v
            errors[id] = nil
            return v
        } catch {
            errors[id] = lastErr
            return nil
        }
    }

    static func forget(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        cache[id] = nil
        errors[id] = nil
    }

    /// Hands a value to Vault's approval queue (op `stage`). It is served only
    /// after the operator approves it in Vault.app → Pending.
    static func stage(_ id: String, value: String, issuer: String, note: String) async -> String {
        if Demo.on { return "Demo mode: nothing was sent." }
        return await Task.detached {
            struct Req: Encodable { let suggested_key, value, kind, issuer, note, source: String }
            struct R: Decodable { let stage_id: String? }
            do {
                let body = try JSONEncoder().encode(Req(suggested_key: id, value: value, kind: "apiKey",
                                                        issuer: issuer, note: note, source: "BlockParty settings"))
                let sess = try lock.withLock { try enroll() }
                let req = Socket.Wire.Request(op: "stage", request_id: UUID().uuidString, session: sess, payload: body)
                let resp = try Socket.SocketClient.send(req, config: config())
                return resp.ok ? "Staged — approve it in Vault.app → Pending, then press Recheck."
                               : "Vault refused: \(resp.error ?? "unknown") [\(resp.error_code ?? "")]"
            } catch {
                return "Vault unreachable: \(error.localizedDescription)"
            }
        }.value
    }

    // MARK: Vault socket

    private static func config() throws -> SocketClientConfig {
        guard let team = ownTeamID else {
            lastErr = "Vault needs a build signed with your Apple team (SIGN_IDENTITY in local.conf)"
            throw NSError(domain: "Vault", code: 3, userInfo: [NSLocalizedDescriptionKey: lastErr])
        }
        return SocketClientConfig(socketPath: "\(NSHomeDirectory())/Library/Application Support/Vault/secrets.sock",
                                  expectedServerBundleID: Bundle.main.object(forInfoDictionaryKey: "BPVaultBundleID") as? String ?? "",
                                  teamID: team)
    }

    /// Vault must be signed by the same team as this app.
    private static let ownTeamID: String? = {
        var code: SecCode?, stat: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &stat) == errSecSuccess, let stat,
              SecCodeCopySigningInformation(stat, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }()

    private static let lock = NSRecursiveLock()
    nonisolated(unsafe) private static var cache: [String: String] = [:]
    nonisolated(unsafe) private static var errors: [String: String] = [:]
    nonisolated(unsafe) private static var session: String?
    nonisolated(unsafe) private static var lastErr = "unknown error"

    private static func fetch(_ key: String) throws -> String {
        struct R: Decodable { let value: String }
        func once() throws -> Socket.Wire.Response {
            let req = Socket.Wire.Request(op: "get", request_id: UUID().uuidString, session: try enroll(),
                                          payload: try JSONEncoder().encode(["key": key]))
            return try Socket.SocketClient.send(req, config: config())
        }
        lastErr = "unknown error"
        do {
            var resp = try once()
            if !resp.ok, resp.error_code == Socket.Wire.ErrorCode.sessionInvalid {
                session = nil
                resp = try once()
            }
            guard resp.ok, let d = resp.payload else {
                lastErr = "\(resp.error ?? "Vault get failed") [\(resp.error_code ?? "error")]"
                throw NSError(domain: "Vault", code: 1)
            }
            return try JSONDecoder().decode(R.self, from: d).value
        } catch {
            if lastErr == "unknown error" { lastErr = "\(error)" }
            throw error
        }
    }

    private static func enroll() throws -> String {
        if let s = session { return s }
        let req = Socket.Wire.Request(op: "enroll", request_id: UUID().uuidString,
                                      payload: try JSONEncoder().encode([String: String]()))
        let resp = try Socket.SocketClient.send(req, config: config())
        guard resp.ok, let h = resp.session else {
            lastErr = "\(resp.error ?? "Vault enroll failed") [\(resp.error_code ?? "enroll")]"
            throw NSError(domain: "Vault", code: 2)
        }
        session = h
        return h
    }
}
