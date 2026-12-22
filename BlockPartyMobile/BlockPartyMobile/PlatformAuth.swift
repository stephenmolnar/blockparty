import Foundation
import AuthenticationServices
import UIKit

/// iPhone sign-in for Spotify: ASWebAuthenticationSession with a custom-scheme
/// redirect. Each user registers `blockparty://callback` on their own
/// Spotify developer app.
enum PlatformAuth {
    static let spotifyRedirectURI = "blockparty://callback"

    @MainActor
    static func spotifyCode(authorizeURL: URL, state: String) async throws -> String {
        let cb: URL = try await withCheckedThrowingContinuation { c in
            let s = ASWebAuthenticationSession(url: authorizeURL, callbackURLScheme: "blockparty") { url, err in
                if let url { c.resume(returning: url) }
                else { c.resume(throwing: err ?? SpotifyError(status: 0, message: "Sign-in cancelled")) }
            }
            s.presentationContextProvider = AuthAnchor.shared
            s.prefersEphemeralWebBrowserSession = false
            AuthAnchor.shared.session = s
            s.start()
        }
        AuthAnchor.shared.session = nil
        let items = URLComponents(url: cb, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let get = { (k: String) in items.first(where: { $0.name == k })?.value }
        guard let code = get("code"), get("state") == state else {
            throw SpotifyError(status: 400, message: get("error") ?? "state mismatch")
        }
        return code
    }
}

final class AuthAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = AuthAnchor()
    var session: ASWebAuthenticationSession?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor(windowScene: scenes.first!)
    }
}
