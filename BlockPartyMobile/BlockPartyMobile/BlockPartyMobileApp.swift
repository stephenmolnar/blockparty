import SwiftUI

@main
struct BlockPartyMobileApp: App {
    @State private var store = AppStore()
    @State private var social = SocialStore()
    @Environment(\.scenePhase) private var phase

    init() {
        Secrets.bootstrap()
        let a = UINavigationBarAppearance()
        a.configureWithTransparentBackground()
        a.largeTitleTextAttributes = [.font: UIFont.systemFont(ofSize: 34, weight: .black).rounded, .foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = a
        UINavigationBar.appearance().scrollEdgeAppearance = a
    }

    var body: some Scene {
        WindowGroup {
            RootTabs()
                .environment(store)
                .environment(social)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .task { await social.load(); await store.start() }
                .onChange(of: phase) { _, p in
                    if p == .active { Task { await store.tick() } }
                }
        }
    }
}

extension UIFont {
    var rounded: UIFont {
        fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: pointSize) } ?? self
    }
}

struct RootTabs: View {
    @Environment(AppStore.self) private var store
    @Environment(SocialStore.self) private var social
    @AppStorage("onboarded") private var onboarded = false
    @State private var tab = Demo.on ? Demo.page : "block"

    var body: some View {
        Group {
            if !Demo.on && !onboarded || store.lastfmUser.isEmpty {
                NavigationStack { SettingsScreen(onboarding: true) { onboarded = true } }
            } else {
                TabView(selection: $tab) {
                    Tab("The Block", systemImage: "house.fill", value: "block") { NavigationStack { BlockScreen() } }
                    Tab("Playlists", systemImage: "music.note.list", value: "playlists") { NavigationStack { PlaylistsScreen() } }
                    Tab("History", systemImage: "chart.bar.xaxis", value: "history") { NavigationStack { HistoryScreen() } }
                    if SocialAPI.base != nil {
                        Tab("You", systemImage: "person.crop.circle.fill", value: "you") { NavigationStack { ProfileScreen() } }
                    }
                    Tab("Settings", systemImage: "gearshape.fill", value: "settings") { NavigationStack { SettingsScreen(onboarding: false) {} } }
                }
            }
        }
        .background(Theme.bg)
        .sheet(isPresented: Bindable(store).showLogin) { LoginSheet().environment(store) }
        .overlay(alignment: .top) {
            if let b = store.banner {
                Text(b).font(.footnote.weight(.semibold)).multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.brandH, lineWidth: 1))
                    .padding(.horizontal, 16).padding(.top, 4)
                    .onTapGesture { store.banner = nil }
                    .task(id: b) { try? await Task.sleep(for: .seconds(7)); if store.banner == b { store.banner = nil } }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: store.banner)
        .task(id: store.neighbours.map(\.id)) { await social.lookup(store.neighbours.map(\.user.name)) }
    }
}
