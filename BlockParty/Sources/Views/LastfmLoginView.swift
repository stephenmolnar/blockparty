import SwiftUI
import WebKit

/// Last.fm sign-in inside the app. Uses the same persistent WebKit cookie
/// store as the scraper, so one login unlocks date-filtered charts and
/// library pagination for every future launch.
struct LastfmLoginView: View {
    @Environment(AppStore.self) private var store
    @State private var checking = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                LastfmBadge()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign in to Last.fm").font(.headline)
                    Text("Unlocks your neighbours' top played tracks (30 days, year, all time). Stays signed in.")
                        .font(.caption).foregroundStyle(Theme.dimText)
                }
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                Button("Later") { store.showLogin = false }
            }
            .padding(14)
            .background(Theme.panelBg)
            LoginWeb { checking = true; Task { await store.loginCompleted(); checking = false } }
        }
        .frame(width: 560, height: 720)
    }
}

private struct LoginWeb: NSViewRepresentable {
    let onLeftLogin: () -> Void

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        w.navigationDelegate = context.coordinator
        w.load(URLRequest(url: URL(string: "https://www.last.fm/login?next=/settings")!))
        return w
    }

    func updateNSView(_ v: WKWebView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onLeftLogin) }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let done: () -> Void
        private var fired = false
        init(_ d: @escaping () -> Void) { done = d }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
            if w.url?.path.hasPrefix("/login") == true, let pw = Secrets.lastfmPassword {
                // Pre-fill from Vault; the user only needs to solve a captcha if one appears.
                let user = Secrets.lastfmUsername ?? Demo.defaults.string(forKey: "lastfmUser") ?? ""
                w.evaluateJavaScript(LastFMWeb.fillLoginJS(username: user, password: pw, submit: false))
                return
            }
            guard !fired, w.url?.path.hasPrefix("/login") == false else { return }
            Task { @MainActor in
                // Off the login page with a session cookie = signed in.
                if await LastFMWeb.hasSessionCookie(), !self.fired { self.fired = true; self.done() }
            }
        }
    }
}
