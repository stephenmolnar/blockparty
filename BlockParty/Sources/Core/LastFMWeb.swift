import Foundation
import WebKit

struct WebError: LocalizedError {
    enum Kind { case notFound, unavailable, login, challenge }
    let kind: Kind
    let message: String
    var errorDescription: String? { message }
}

/// Reads public last.fm pages in offscreen WKWebViews. Used for everything
/// the API won't give us: the neighbours list (removed from the API) and all
/// user.* data when the key isn't on a Pro account (error 33).
/// A small pool of web views runs pages in parallel; the shared website data
/// store keeps the client-challenge cookie between loads.
@MainActor
final class LastFMWeb {
    private var free: [WebWorker]
    private let probe = WebWorker()
    private var lastStart = Date.distantPast
    private var waiters: [CheckedContinuation<WebWorker, Never>] = []

    init(workers: Int = 3) {
        free = (0..<workers).map { _ in WebWorker() }
    }

    private func acquire() async -> WebWorker {
        if let w = free.popLast() { return w }
        return await withCheckedContinuation { waiters.append($0) }
    }

    private func release(_ w: WebWorker) {
        if waiters.isEmpty { free.append(w) } else { waiters.removeFirst().resume(returning: w) }
    }

    /// Loads a page and returns PAGE_JS's JSON. Retries "Temporarily
    /// Unavailable" (Last.fm's rate-limit page) with backoff.
    func page(_ path: String) async throws -> [String: Any] {
        let w = await acquire()
        defer { release(w) }
        // Pace the pool: Last.fm throttles bursts ("Page not available").
        let gap = Date().timeIntervalSince(lastStart)
        if gap < 0.7 { try await Task.sleep(for: .milliseconds(Int((0.7 - gap) * 1000))) }
        lastStart = Date()
        var lastErr: Error = WebError(kind: .unavailable, message: "Last.fm unavailable")
        for attempt in 0..<5 {
            if attempt > 0 { try await Task.sleep(for: .seconds(Double(attempt * attempt) * 6)) }
            let t0 = Date()
            do {
                let o = try await w.fetch(URL(string: "https://www.last.fm" + path)!, js: Self.PAGE_JS)
                Log.line("page ok \(path) rows=\(J.arr(o["rows"]).count) title=\(J.str(o["title"]).prefix(50)) url=\(w.currentPath ?? "-") \(String(format: "%.1fs", Date().timeIntervalSince(t0)))")
                return o
            } catch let e as WebError where e.kind == .unavailable || e.kind == .challenge {
                Log.line("page retry \(attempt) \(path): \(e.message) after \(String(format: "%.1fs", Date().timeIntervalSince(t0)))")
                lastErr = e
            } catch {
                Log.line("page error \(path): \(error.localizedDescription)")
                throw error
            }
        }
        throw lastErr
    }

    static func userPath(_ user: String) -> String {
        "/user/" + (user.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? user)
    }

    // MARK: Typed readers

    func neighbours(of user: String) async throws -> [ScrapedNeighbour] {
        let o = try await page(Self.userPath(user) + "/neighbours")
        return J.arr(o["neighbours"]).compactMap {
            let n = J.str($0["name"])
            guard !n.isEmpty else { return nil }
            return ScrapedNeighbour(name: n, avatar: J.str($0["avatar"]).replacingOccurrences(of: "/avatar70s/", with: "/avatar300s/"),
                                    shared: ($0["shared"] as? [String]) ?? [])
        }
    }

    /// Profile header + the recent tracks shown on the profile page.
    func profile(_ user: String) async throws -> (LFUser, [LFTrack]) {
        let o = try await page(Self.userPath(user))
        let h = o["header"] as? [String: Any] ?? [:]
        var u = LFUser(name: J.str(h["name"]).isEmpty ? user : J.str(h["name"]))
        u.image = J.str(h["avatar"]).replacingOccurrences(of: "/avatar170s/", with: "/avatar300s/")
        u.url = "https://www.last.fm" + Self.userPath(u.name)
        let metrics = h["metrics"] as? [String: String] ?? [:]
        u.playcount = Self.num(metrics["SCROBBLES"])
        u.artistCount = Self.num(metrics["ARTISTS"])
        u.lovedCount = Self.num(metrics["LOVED TRACKS"])
        let since = J.str(h["since"]).replacingOccurrences(of: "• scrobbling since", with: "").trimmingCharacters(in: .whitespaces)
        u.registered = Self.sinceFmt.date(from: since)
        // The profile page also carries a top-tracks chart; keep only timestamped scrobbles.
        return (u, tracks(o).filter { $0.date != nil || $0.nowPlaying })
    }

    func recent(_ user: String, page: Int = 1) async throws -> [LFTrack] {
        tracks(try await self.page(Self.userPath(user) + "/library" + (page > 1 ? "?page=\(page)" : "")))
    }

    func loved(_ user: String) async throws -> [LFTrack] {
        tracks(try await page(Self.userPath(user) + "/loved"))
    }

    /// Top artists. `preset` (LAST_30_DAYS, LAST_365_DAYS, ALL…) and page > 1
    /// need a logged-in session; without one only the all-time first page works.
    func topArtists(_ user: String, preset: String? = nil, pages: Int = 1) async throws -> [LFArtist] {
        var out: [LFArtist] = []
        for p in 1...max(pages, 1) {
            let o = try await page(Self.userPath(user) + "/library/artists" + Self.query(preset: preset, page: p))
            let rows = J.arr(o["rows"]).map { LFArtist(name: J.str($0["name"]), playcount: Self.num(J.str($0["count"]))) }
            out += rows
            if rows.count < 50 { break }
        }
        return out
    }

    /// One page of the artist library.
    func topArtists(_ user: String, preset: String?, page p: Int) async throws -> [LFArtist] {
        let o = try await page(Self.userPath(user) + "/library/artists" + Self.query(preset: preset, page: p))
        return J.arr(o["rows"]).map { LFArtist(name: J.str($0["name"]), playcount: Self.num(J.str($0["count"]))) }
    }

    /// Top played tracks for a period (see `topArtists` for login rules).
    func topTracks(_ user: String, preset: String? = nil, pages: Int = 1) async throws -> [LFTrack] {
        var out: [LFTrack] = []
        for p in 1...max(pages, 1) {
            let rows = tracks(try await page(Self.userPath(user) + "/library/tracks" + Self.query(preset: preset, page: p)))
            out += rows
            if rows.count < 50 { break }
        }
        return out
    }

    static func query(preset: String?, page: Int) -> String {
        var q: [String] = []
        if let preset { q.append("date_preset=\(preset)") }
        if page > 1 { q.append("page=\(page)") }
        return q.isEmpty ? "" : "?" + q.joined(separator: "&")
    }

    /// Session-cookie check. WKHTTPCookieStore can stall before WebKit's
    /// network process is up, so this gives up after 3s and returns nil (unknown).
    static func sessionCookie() async -> Bool? {
        final class Once: @unchecked Sendable {
            private var done = false
            private let lock = NSLock()
            func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
        }
        let once = Once()
        return await withCheckedContinuation { (c: CheckedContinuation<Bool?, Never>) in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                guard once.claim() else { return }
                c.resume(returning: cookies.contains { $0.name == "sessionid" && $0.domain.hasSuffix("last.fm") && ($0.expiresDate ?? .distantFuture) > Date() })
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if once.claim() { c.resume(returning: nil) }
            }
        }
    }

    static func hasSessionCookie() async -> Bool { await sessionCookie() ?? false }

    /// Signs the shared WebKit session in with Vault-held credentials, in a
    /// hidden web view. False if Last.fm bounced it (bad password, captcha…).
    func autoLogin(username: String, password: String) async -> Bool {
        do {
            _ = try await probe.fetch(URL(string: "https://www.last.fm/login")!, js: "JSON.stringify({})")
            try await probe.navigate(byRunning: LastFMWeb.fillLoginJS(username: username, password: password, submit: true))
            // Let the post-login redirect settle.
            for _ in 0..<20 {
                if probe.currentPath?.hasPrefix("/login") == false, await Self.sessionCookie() != false { return true }
                try await Task.sleep(for: .milliseconds(500))
            }
        } catch {}
        return false
    }

    static func fillLoginJS(username: String, password: String, submit: Bool) -> String {
        func lit(_ v: String) -> String {
            String(data: try! JSONSerialization.data(withJSONObject: [v]), encoding: .utf8)!.dropFirst().dropLast().description
        }
        return """
        (() => {
          const u = document.getElementById('id_username_or_email'), p = document.getElementById('id_password');
          if (!u || !p) return 'no-form';
          const set = (el, v) => { el.value = v; el.dispatchEvent(new Event('input', {bubbles: true})); el.dispatchEvent(new Event('change', {bubbles: true})); };
          set(u, \(lit(username))); set(p, \(lit(password)));
          \(submit ? "const b = p.form.querySelector('button[name=submit], button[type=submit]'); if (b) b.click(); else p.form.submit();" : "")
          return 'filled';
        })()
        """
    }

    /// Username of the account the WebKit session is signed into, read from
    /// the site header. Nil when signed out.
    func signedInUser() async -> String? {
        guard let o = try? await probe.fetch(URL(string: "https://www.last.fm/settings")!, js: """
            JSON.stringify({href: (document.querySelector('a.auth-link[href^="/user/"]')?.getAttribute('href')) || ''})
            """) else { return nil }
        let href = J.str(o["href"])
        guard href.hasPrefix("/user/") else { return nil }
        return String(href.dropFirst(6)).removingPercentEncoding
    }

    /// True when the shared cookie store holds a working Last.fm session.
    /// Uses its own web view so it never queues behind the scraper pool.
    func isLoggedIn(probeUser: String) async -> Bool {
        let cookie = await Self.sessionCookie()
        Log.line("session cookie: \(String(describing: cookie))")
        if cookie == false { return false }
        do {
            _ = try await probe.fetch(URL(string: "https://www.last.fm" + Self.userPath(probeUser) + "/library/tracks?date_preset=LAST_7_DAYS")!,
                                      js: Self.PAGE_JS)
            return true
        } catch let e as WebError where e.kind == .login {
            Log.line("probe page bounced to login")
            return false
        } catch {
            Log.line("probe page failed: \(error.localizedDescription)")
            return await Self.sessionCookie() ?? false   // page hiccup: fall back to the cookie
        }
    }

    private func tracks(_ o: [String: Any]) -> [LFTrack] {
        J.arr(o["rows"]).compactMap {
            var t = LFTrack(artist: J.str($0["artist"]), name: J.str($0["name"]))
            guard !t.name.isEmpty, !t.artist.isEmpty else { return nil }
            t.album = J.str($0["album"])
            t.image = J.str($0["img"]).replacingOccurrences(of: "/64s/", with: "/300x300/")
            t.playcount = Self.num(J.str($0["count"]))
            t.nowPlaying = ($0["now"] as? Bool) ?? false
            t.date = Self.parseStamp(J.str($0["ts"]))
            return t
        }
    }

    static func num(_ s: String?) -> Int { Int((s ?? "").filter(\.isNumber)) ?? 0 }

    private static let sinceFmt: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "d MMM yyyy"; return f
    }()
    private static let stampFmt: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEEE d MMM yyyy, h:mma"; return f
    }()
    static func parseStamp(_ s: String) -> Date? {
        guard !s.isEmpty else { return nil }
        return stampFmt.date(from: s.replacingOccurrences(of: "am", with: "AM").replacingOccurrences(of: "pm", with: "PM"))
    }

    static let PAGE_JS = #"""
    (() => {
      const txt = e => (e && e.innerText || '').trim();
      const rows = Array.from(document.querySelectorAll('tr.chartlist-row:not(.chartlist__placeholder-row)')).map(r => ({
        name: txt(r.querySelector('.chartlist-name')),
        artist: txt(r.querySelector('.chartlist-artist')),
        album: txt(r.querySelector('.chartlist-album')),
        count: txt(r.querySelector('.chartlist-count-bar-value')),
        ts: (r.querySelector('.chartlist-timestamp span') || {getAttribute: () => ''}).getAttribute('title') || '',
        now: r.className.includes('now-scrobbling') || /scrobbling now/i.test(txt(r.querySelector('.chartlist-timestamp'))),
        img: (r.querySelector('.chartlist-image img') || {}).src || ''
      }));
      const neighbours = Array.from(document.querySelectorAll('li.user-list-item')).map(li => ({
        name: txt(li.querySelector('a.user-list-link')),
        avatar: (li.querySelector('.user-list-avatar img') || {}).src || '',
        shared: Array.from(li.querySelectorAll('.user-list-shared-artists a')).map(a => txt(a))
      }));
      const titles = Array.from(document.querySelectorAll('.header-metadata-title')).map(txt);
      const values = Array.from(document.querySelectorAll('.header-metadata-display')).map(txt);
      const metrics = {}; titles.forEach((t, i) => metrics[t.toUpperCase()] = values[i] || '');
      return JSON.stringify({
        title: document.title, rows, neighbours,
        body: rows.length ? '' : ((document.body && document.body.innerText) || '').replace(/\s+/g, ' ').slice(0, 300),
        header: {
          name: txt(document.querySelector('.header-title')),
          avatar: (document.querySelector('.header-avatar img') || {}).src || '',
          since: txt(document.querySelector('.header-scrobble-since')),
          metrics
        }
      });
    })()
    """#
}

struct ScrapedNeighbour: Hashable {
    var name: String
    var avatar: String
    var shared: [String]
}

@MainActor
final class WebWorker: NSObject, WKNavigationDelegate {
    private var loadSeq = 0
    private let web: WKWebView
    private var loadCont: CheckedContinuation<Void, Error>?

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        // Offscreen views are "inactive"; without this WebKit suspends their JS
        // timers and Last.fm's client challenge never completes.
        cfg.preferences.inactiveSchedulingPolicy = .none
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1200, height: 900), configuration: cfg)
        web.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        super.init()
        web.navigationDelegate = self
    }

    func fetch(_ url: URL, js: String) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            loadCont?.resume(throwing: CancellationError())
            loadCont = c
            loadSeq += 1
            let seq = loadSeq
            web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
            // didFinish doesn't always arrive (interstitials, stalled redirects); never wait forever.
            DispatchQueue.main.asyncAfter(deadline: .now() + 40) { [weak self] in
                guard let self, self.loadSeq == seq, let c = self.loadCont else { return }
                self.loadCont = nil
                self.web.stopLoading()
                c.resume(throwing: WebError(kind: .unavailable, message: "Last.fm page load timed out: \(url.path)"))
            }
        }
        // The client-challenge page swaps itself for the real one via JS; wait it out.
        for _ in 0..<60 {
            let title = (try? await web.evaluateJavaScript("document.title + '|' + document.readyState") as? String) ?? ""
            if title.contains("Client Challenge") || !title.hasSuffix("|complete") {
                try await Task.sleep(for: .milliseconds(400)); continue
            }
            if title.contains("Temporarily Unavailable") || title.hasPrefix("Page not available") || title.contains("Rate Limited") {
                throw WebError(kind: .unavailable, message: "Last.fm is rate-limiting (\(title.components(separatedBy: "|").first ?? ""))")
            }
            if title.contains("Page Not Found") { throw WebError(kind: .notFound, message: "Not found on Last.fm: \(url.path)") }
            if web.url?.path.hasPrefix("/login") == true { throw WebError(kind: .login, message: "Last.fm wants a login for \(url.path)") }
            // Signed-in charts render placeholder rows first and fill them via XHR.
            for _ in 0..<40 {
                // Some placeholder rows linger after the real ones arrive, so real rows = done.
                let pending = (try? await web.evaluateJavaScript(
                    "document.querySelectorAll('tr.chartlist-row:not(.chartlist__placeholder-row)').length > 0 ? 0 : document.querySelectorAll('.chartlist__placeholder-row').length"
                ) as? Int) ?? 0
                if pending == 0 { break }
                try await Task.sleep(for: .milliseconds(400))
            }
            guard let s = try await web.evaluateJavaScript(js) as? String,
                  let o = try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { break }
            return o
        }
        throw WebError(kind: .challenge, message: "Last.fm's page never finished loading: \(url.path)")
    }

    var currentPath: String? { web.url?.path }

    /// Runs JS that triggers a navigation (e.g. a form submit) and waits for it to land.
    func navigate(byRunning js: String) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            loadCont?.resume(throwing: CancellationError())
            loadCont = c
            web.evaluateJavaScript(js) { r, _ in
                if (r as? String) == "no-form" { self.loadCont?.resume(throwing: WebError(kind: .login, message: "login form missing")); self.loadCont = nil }
            }
        }
    }

    nonisolated func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        MainActor.assumeIsolated { loadCont?.resume(); loadCont = nil }
    }
    nonisolated func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) {
        MainActor.assumeIsolated {
            if (e as NSError).code == NSURLErrorCancelled { return }
            loadCont?.resume(throwing: e); loadCont = nil
        }
    }
    nonisolated func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        MainActor.assumeIsolated {
            if (e as NSError).code == NSURLErrorCancelled { return }
            loadCont?.resume(throwing: e); loadCont = nil
        }
    }
}
