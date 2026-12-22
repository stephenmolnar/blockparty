import SwiftUI
import WebKit

/// Last.fm sign-in in the shared WebKit cookie store, pre-filled from the
/// Keychain. Signing in unlocks date-filtered charts for every neighbour.
struct LoginSheet: View {
    @Environment(AppStore.self) private var store
    @State private var checking = false

    var body: some View {
        NavigationStack {
            LoginWeb { checking = true; Task { await store.loginCompleted(); checking = false } }
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Sign in to Last.fm")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Later") { store.showLogin = false } }
                    ToolbarItem(placement: .topBarTrailing) { if checking { ProgressView() } }
                }
        }
    }
}

private struct LoginWeb: UIViewRepresentable {
    let onLeftLogin: () -> Void

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.navigationDelegate = context.coordinator
        w.load(URLRequest(url: URL(string: "https://www.last.fm/login?next=/settings")!))
        return w
    }

    func updateUIView(_ v: WKWebView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onLeftLogin) }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let done: () -> Void
        private var fired = false
        init(_ d: @escaping () -> Void) { done = d }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
            if w.url?.path.hasPrefix("/login") == true, let pw = Secrets.lastfmPassword {
                let user = Secrets.lastfmUsername ?? Demo.defaults.string(forKey: "lastfmUser") ?? ""
                w.evaluateJavaScript(LastFMWeb.fillLoginJS(username: user, password: pw, submit: false))
                return
            }
            guard !fired, w.url?.path.hasPrefix("/login") == false else { return }
            Task { @MainActor in
                if await LastFMWeb.hasSessionCookie(), !self.fired { self.fired = true; self.done() }
            }
        }
    }
}
