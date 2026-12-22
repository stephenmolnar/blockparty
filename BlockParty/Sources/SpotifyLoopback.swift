import Foundation
import Network
import AppKit

/// Mac sign-in: open the browser, catch the redirect on a loopback port.
enum PlatformAuth {
    static let spotifyPort: UInt16 = 43117
    static let spotifyRedirectURI = "http://127.0.0.1:43117/callback"

    static func spotifyCode(authorizeURL: URL, state: String) async throws -> String {
        try await LoopbackCatcher.waitForCode(port: spotifyPort, state: state) {
            NSWorkspace.shared.open(authorizeURL)
        }
    }
}

/// One-shot HTTP listener on 127.0.0.1 that catches Spotify's redirect.
enum LoopbackCatcher {
    static func waitForCode(port: UInt16, state: String, open: @escaping () -> Void) async throws -> String {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params)
        let queue = DispatchQueue(label: "blockparty.oauth")
        let box = OnceBox()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
                box.cont = cont
                listener.stateUpdateHandler = { st in
                    switch st {
                    case .ready: DispatchQueue.main.async(execute: open)
                    case .failed(let e): box.finish(.failure(e)); listener.cancel()
                    default: break
                    }
                }
                listener.newConnectionHandler = { conn in
                    conn.start(queue: queue)
                    conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                        let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                        let line = text.components(separatedBy: "\r\n").first ?? ""
                        let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                        guard path.hasPrefix("/callback") else {
                            respond(conn, status: "404 Not Found", body: "")
                            return
                        }
                        let items = URLComponents(string: "http://x" + path)?.queryItems ?? []
                        let get = { (k: String) in items.first(where: { $0.name == k })?.value }
                        if let code = get("code"), get("state") == state {
                            respond(conn, status: "200 OK", body: page(ok: true, msg: "Spotify connected. You can close this tab and head back to BlockParty."))
                            box.finish(.success(code))
                        } else {
                            let err = get("error") ?? "state mismatch"
                            respond(conn, status: "400 Bad Request", body: page(ok: false, msg: "Spotify said: \(err)"))
                            box.finish(.failure(SpotifyError(status: 400, message: err)))
                        }
                        queue.asyncAfter(deadline: .now() + 0.5) { listener.cancel() }
                    }
                }
                listener.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 300) {
                    box.finish(.failure(SpotifyError(status: 408, message: "Timed out waiting for the browser")))
                    listener.cancel()
                }
            }
        } onCancel: {
            box.finish(.failure(CancellationError()))
            listener.cancel()
        }
    }

    private final class OnceBox: @unchecked Sendable {
        var cont: CheckedContinuation<String, Error>?
        private let lock = NSLock()
        func finish(_ r: Result<String, Error>) {
            lock.lock(); let c = cont; cont = nil; lock.unlock()
            c?.resume(with: r)
        }
    }

    private static func respond(_ conn: NWConnection, status: String, body: String) {
        let resp = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        conn.send(content: resp.data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
    }

    private static func page(ok: Bool, msg: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><title>BlockParty</title>
        <style>body{margin:0;height:100vh;display:grid;place-items:center;background:#121212;color:#fff;font:600 20px -apple-system,sans-serif}
        .c{padding:48px 56px;border-radius:24px;background:linear-gradient(135deg,#D51007 0%,#1DB954 100%);box-shadow:0 20px 60px #0008;text-align:center}
        h1{margin:0 0 12px;font-size:40px}</style></head>
        <body><div class="c"><h1>\(ok ? "🎉 You're in" : "Hmm")</h1><div>\(msg)</div></div></body></html>
        """
    }
}

