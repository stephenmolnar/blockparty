import SwiftUI

@main
struct BlockPartyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var store = AppStore()

    init() {
        Secrets.bootstrap()
        if let u = SelfTest.user { Task { @MainActor in await SelfTest.run(user: u) } }
    }

    var body: some Scene {
        WindowGroup("BlockParty") {
            RootView()
                .environment(store)
                .frame(minWidth: 1100, minHeight: 720)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .task { if SelfTest.user == nil { await store.start() } }
        }
        .defaultSize(width: 1320, height: 860)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh Now") { store.lastActivity = nil; Task { await store.tick() } }.keyboardShortcut("r")
                Button("Rebuild All Playlists") { Task { await store.buildAll() } }.keyboardShortcut("b")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        if SelfTest.user != nil || Demo.on { return }
        // Single instance: hand off to the copy that's already running.
        let me = ProcessInfo.processInfo.processIdentifier
        if let id = Bundle.main.bundleIdentifier, let other = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first(where: { $0.processIdentifier != me }) {
            other.activate()
            exit(0)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if SelfTest.user != nil { return }
        NSApp.setActivationPolicy(.regular)
        if !CommandLine.arguments.contains("--background") { NSApp.activate(ignoringOtherApps: true) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

enum Route: String, CaseIterable, Identifiable, Hashable {
    case block, playlists, history, settings
    var id: String { rawValue }
    var label: String {
        switch self {
        case .block: return "The Block"
        case .playlists: return "Playlists"
        case .history: return "History"
        case .settings: return "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .block: return "house.fill"
        case .playlists: return "music.note.list"
        case .history: return "chart.bar.xaxis"
        case .settings: return "gearshape.fill"
        }
    }
}

struct RootView: View {
    @Environment(AppStore.self) private var store
    @State private var route: Route = Demo.on ? Route(rawValue: Demo.page) ?? .block : .block

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(route: $route)
            Divider().overlay(Theme.border)
            ZStack(alignment: .top) {
                Theme.bg.ignoresSafeArea()
                Group {
                    switch route {
                    case .block: BlockView()
                    case .playlists: PlaylistsView()
                    case .history: HistoryView()
                    case .settings: SettingsView()
                    }
                }
                if let b = store.banner {
                    BannerView(text: b) { store.banner = nil }
                        .padding(.top, 14)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.35), value: store.banner)
        }
        .background(Theme.bg)
        .sheet(isPresented: Bindable(store).showLogin) { LastfmLoginView().environment(store) }
        .onAppear {
            if store.lastfmUser.isEmpty { route = .settings }
        }
    }
}

struct BannerView: View {
    let text: String
    let close: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "music.quarternote.3").foregroundStyle(Theme.brandH)
            Text(text).font(.callout).textSelection(.enabled)
            Button { close() } label: { Image(systemName: "xmark").font(.caption.bold()) }.buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.brandH, lineWidth: 1))
        .shadow(radius: 16)
        .frame(maxWidth: 760)
        .task { try? await Task.sleep(for: .seconds(9)); close() }
    }
}

struct Sidebar: View {
    @Environment(AppStore.self) private var store
    @Binding var route: Route

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                Text("BlockParty")
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .foregroundStyle(Theme.brandH)
                HStack(spacing: 6) {
                    LastfmBadge(compact: true)
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.dimText)
                    SpotifyMark(size: 14)
                    Text("Spotify").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.spotify)
                }
            }
            .padding(.top, 34).padding(.bottom, 18).padding(.horizontal, 6)

            ForEach(Route.allCases) { r in
                Button { route = r } label: {
                    HStack(spacing: 10) {
                        Image(systemName: r.symbol).frame(width: 20)
                        Text(r.label).fontWeight(.semibold)
                        Spacer()
                        if r == .block, !store.neighbours.isEmpty {
                            Text("\(store.neighbours.count)").font(.caption.bold()).foregroundStyle(Theme.dimText)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(route == r ? AnyShapeStyle(Theme.brandH.opacity(0.28)) : AnyShapeStyle(Color.clear),
                                in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(route == r ? Theme.text : Theme.dimText)
            }

            Spacer()

            if store.busy {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: store.progress).tint(Theme.accent)
                    Text(store.progressText).font(.caption2).foregroundStyle(Theme.dimText).lineLimit(2)
                }
                .padding(10)
                .background(Theme.cardBg, in: RoundedRectangle(cornerRadius: 10))
            }

            VStack(alignment: .leading, spacing: 8) {
                statusRow(ok: !store.lastfmUser.isEmpty,
                          label: store.lastfmUser.isEmpty ? "Last.fm: not set" : "Last.fm: \(store.lastfmUser)")
                statusRow(ok: store.spotifyConnected,
                          label: store.spotifyMe.map { "Spotify: \($0.displayName)" } ?? (store.spotifyConnected ? "Spotify: connected" : "Spotify: not connected"))
            }
            .padding(10)
        }
        .padding(12)
        .frame(width: 230)
        .background(Theme.panelBg)
    }

    private func statusRow(ok: Bool, label: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(ok ? Theme.spotify : Theme.warning).frame(width: 7, height: 7)
            Text(label).font(.caption).foregroundStyle(Theme.dimText).lineLimit(1)
        }
    }
}
