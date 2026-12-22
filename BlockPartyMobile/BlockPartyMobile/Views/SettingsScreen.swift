import SwiftUI

/// Settings, doubling as first-run onboarding. What a user brings —
/// Spotify Client ID, Last.fm login — goes to the Keychain.
struct SettingsScreen: View {
    @Environment(AppStore.self) private var store
    let onboarding: Bool
    let onDone: () -> Void

    @State private var username = ""
    @State private var lfLogin = ""
    @State private var lfPassword = ""
    @State private var clientID = ""
    @State private var saved = 0          // bumps to re-read the Keychain
    @State private var connecting = false
    @State private var showSpotifyHelp = false

    var body: some View {
        @Bindable var store = store
        let _ = saved
        Form {
            if onboarding {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("BlockParty").font(.system(size: 40, weight: .black, design: .rounded)).foregroundStyle(Theme.brandH)
                        Text("Finds your Last.fm neighbours and turns what they're playing into playlists — automatically.")
                            .font(.callout).foregroundStyle(Theme.dimText)
                    }
                    .padding(.vertical, 6)
                    .listRowBackground(Color.clear)
                }
            }

            // MARK: Last.fm
            Section {
                HStack {
                    TextField("Last.fm username", text: $username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit(saveUser)
                    if !username.isEmpty, username != store.lastfmUser { Button("Save", action: saveUser).bold() }
                    else if !store.lastfmUser.isEmpty { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.spotify) }
                }
                HStack(spacing: 8) {
                    Image(systemName: store.lastfmLoggedIn ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.exclamationmark")
                        .foregroundStyle(store.lastfmLoggedIn ? Theme.spotify : Theme.warning)
                    Text(store.lastfmLoggedIn ? "Signed in — top-played charts unlocked" : "Not signed in")
                        .font(.callout)
                    Spacer()
                    if store.lastfmLoggedIn {
                        Button("Sign out") { Task { await store.logoutLastfm() } }
                    } else {
                        Button("Sign in") { store.showLogin = true }.disabled(store.lastfmUser.isEmpty)
                    }
                }
            } header: {
                HStack(spacing: 6) { LastfmBadge(); Text("Your Last.fm") }
            } footer: {
                Text("Signing in lets BlockParty read your neighbours' 30-day and 12-month charts. Without it you still get recent plays and all-time favourites.")
            }

            Section {
                credentialRow("Login", present: Secrets.lastfmUsername != nil) {
                    TextField("Username or email", text: $lfLogin).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                credentialRow("Password", present: Secrets.lastfmPassword != nil) {
                    SecureField("Password", text: $lfPassword)
                }
                if !lfLogin.isEmpty || !lfPassword.isEmpty {
                    Button("Save login to Keychain") {
                        if !lfLogin.isEmpty { Secrets.write("lastfmUsername", lfLogin) }
                        if !lfPassword.isEmpty { Secrets.write("lastfmPassword", lfPassword) }
                        lfLogin = ""; lfPassword = ""; saved += 1
                        Task { await store.ensureLastfmSession() }
                    }
                }
                if Secrets.lastfmPassword != nil {
                    Button("Remove saved login", role: .destructive) {
                        Secrets.write("lastfmUsername", ""); Secrets.write("lastfmPassword", ""); saved += 1
                    }
                }
            } header: {
                Text("Automatic sign-in (optional)")
            } footer: {
                Text("Stored only in this iPhone's Keychain. If Last.fm ever signs BlockParty out, it signs itself back in.")
            }

            // MARK: Destinations
            Section {
                Toggle(isOn: $store.useSpotify) { HStack(spacing: 10) { SpotifyMark(size: 22); Text("Spotify") } }
                    .tint(Theme.spotify)
                Toggle(isOn: Binding(get: { store.useAppleMusic }, set: { v in
                    store.useAppleMusic = v
                    if v { Task { store.appleMusicReady = await AppleMusic.requestAccess(); await store.tick() } }
                })) { HStack(spacing: 10) { AppleMusicMark(size: 22); Text("Apple Music") } }
                    .tint(Color(hex: "FB233B"))
                if store.useAppleMusic {
                    Label(store.appleMusicReady ? "Apple Music access granted" : "Allow access to Apple Music in the prompt (or Settings → Privacy → Media & Apple Music)",
                          systemImage: store.appleMusicReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(store.appleMusicReady ? Theme.spotify : Theme.warning)
                }
            } header: {
                Text("Build playlists in")
            } footer: {
                Text("Pick one or both. Apple Music playlists land in your library; adding songs needs an Apple Music subscription.")
            }

            if store.useSpotify {
                Section {
                    credentialRow("Client ID", present: store.spotifyClientID != nil) {
                        TextField("From your Spotify app", text: $clientID).textInputAutocapitalization(.never).autocorrectionDisabled().font(.callout.monospaced())
                    }
                    if !clientID.isEmpty {
                        Button("Save Client ID") {
                            Secrets.write("spotifyClientId", clientID); clientID = ""; saved += 1
                        }
                    }
                    if let me = store.spotifyMe {
                        HStack(spacing: 10) {
                            Avatar(url: me.image, name: me.displayName, size: 34, ring: Theme.spotify)
                            VStack(alignment: .leading) {
                                Text(me.displayName).font(.headline)
                                Text(me.product == "premium" ? "Premium" : me.product.capitalized).font(.caption).foregroundStyle(Theme.dimText)
                            }
                        }
                    }
                    if store.spotifyConnected {
                        Button("Disconnect Spotify", role: .destructive) { Task { await store.disconnectSpotify() } }
                    } else {
                        Button {
                            connecting = true
                            Task { await store.connectSpotify(); connecting = false }
                        } label: {
                            HStack { SpotifyMark(size: 18); Text(connecting ? "Waiting for Spotify…" : "Connect Spotify").bold() }
                        }
                        .disabled(store.spotifyClientID == nil || connecting)
                    }
                    Button { showSpotifyHelp.toggle() } label: {
                        Label("How to get a Client ID", systemImage: showSpotifyHelp ? "chevron.up" : "questionmark.circle")
                    }
                    if showSpotifyHelp { SpotifyHelp() }
                } header: {
                    Text("Spotify")
                }
            }

            // MARK: Block + automation
            Section {
                Toggle(isOn: $store.extendedBlock) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Extended block")
                        Text("Also pull in the neighbours of your 5 closest neighbours.").font(.caption).foregroundStyle(Theme.dimText)
                    }
                }
                .tint(Theme.accent)
                Stepper("Refresh activity every \(store.activityMinutes) min", value: $store.activityMinutes, in: 10...240, step: 10)
                Stepper("Rebuild auto playlists every \(store.autoHours)h", value: $store.autoHours, in: 1...168)
                Stepper("Max \(store.perArtistCap) tracks per artist", value: $store.perArtistCap, in: 1...10)
            } header: {
                Text("The block")
            } footer: {
                Text("BlockParty refreshes while it's open: the block is re-mapped daily, activity on the interval above, and auto playlists rebuild when due.")
            }

            if onboarding {
                Section {
                    Button {
                        saveUser()
                        onDone()
                        Task { await store.ensureLastfmSession() }
                    } label: {
                        Text("Map my block").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                    .disabled(username.trimmingCharacters(in: .whitespaces).isEmpty)
                    .listRowBackground(Color.clear)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle(onboarding ? "Welcome" : "Settings")
        .onAppear { username = store.lastfmUser }
    }

    private func saveUser() {
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty, u != store.lastfmUser else { return }
        store.lastfmUser = u
        if !onboarding { store.banner = "Saved — mapping your block now." }
    }

    private func credentialRow<F: View>(_ label: String, present: Bool, @ViewBuilder field: () -> F) -> some View {
        HStack {
            Text(label).frame(width: 86, alignment: .leading)
            if present {
                Text("Saved in Keychain").foregroundStyle(Theme.dimText)
                Spacer()
                Image(systemName: "lock.fill").foregroundStyle(Theme.spotify)
            } else {
                field()
            }
        }
    }
}

struct SpotifyHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            step(1, "Open developer.spotify.com/dashboard and create an app.")
            step(2, "Tick \"Web API\". App name and description can be anything.")
            HStack(alignment: .firstTextBaseline) {
                step(3, "Add this Redirect URI:")
                Spacer()
            }
            HStack {
                Text(Spotify.redirectURI).font(.callout.monospaced()).textSelection(.enabled)
                Spacer()
                Button { UIPasteboard.general.string = Spotify.redirectURI } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless)
            }
            .padding(8).background(Theme.surfaceBg, in: RoundedRectangle(cornerRadius: 8))
            step(4, "Save, then copy the Client ID here. No client secret needed.")
            Text("Spotify development-mode apps require the app owner to have Premium.")
                .font(.caption).foregroundStyle(Theme.dimText)
            Link("Open the Spotify dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
        }
        .padding(.vertical, 4)
    }

    private func step(_ n: Int, _ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(.caption.bold()).frame(width: 20, height: 20).background(Theme.accent, in: Circle())
            Text(t).font(.callout)
        }
    }
}
