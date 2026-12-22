import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var username = ""
    @State private var clientID = ""
    @State private var stageMsg = ""
    @State private var recheck = 0
    @State private var connecting = false
    @State private var lfLogin = ""
    @State private var lfPassword = ""
    @State private var credMsg = ""

    var body: some View {
        @Bindable var store = store
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Settings").font(.system(size: 34, weight: .black, design: .rounded))

                // Last.fm
                Card(padding: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) { LastfmBadge(); Text("Your Last.fm").font(.title3.bold()) }
                        HStack(spacing: 6) {
                            Image(systemName: store.lastfmLoggedIn ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.exclamationmark")
                                .foregroundStyle(store.lastfmLoggedIn ? Theme.spotify : Theme.warning)
                            Text(store.lastfmLoggedIn ? "Signed in to last.fm — top-played charts unlocked" : "Not signed in — only all-time charts and the latest 50 scrobbles are visible")
                                .font(.caption)
                            Spacer()
                            if store.lastfmLoggedIn {
                                Button("Sign out") { Task { await store.logoutLastfm() } }.controlSize(.small)
                            } else {
                                Button("Sign in") { store.showLogin = true }.controlSize(.small)
                            }
                        }
                        vaultRow("lastfmPassword", ok: Secrets.lastfmPassword != nil)
                        if Secrets.lastfmPassword == nil {
                            Text("Store your Last.fm login in Vault and BlockParty signs itself back in whenever Last.fm logs it out.")
                                .font(.caption).foregroundStyle(Theme.dimText)
                            HStack {
                                InputBox(placeholder: "Last.fm username or email", text: $lfLogin).frame(width: 220)
                                SecureInputBox(placeholder: "Password", text: $lfPassword)
                                    .frame(width: 180, height: 20)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Theme.surfaceBg, in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
                                Button("Send to Vault") {
                                    let u = lfLogin.trimmingCharacters(in: .whitespacesAndNewlines), pw = lfPassword
                                    Task {
                                        let a = await Secrets.stage("lastfmUsername", value: u, issuer: "lastfm", note: "Last.fm login for BlockParty auto sign-in")
                                        let b = await Secrets.stage("lastfmPassword", value: pw, issuer: "lastfm", note: "Last.fm password for BlockParty auto sign-in")
                                        lfPassword = ""
                                        credMsg = a == b ? a : "\(a) / \(b)"
                                    }
                                }
                                .disabled(lfLogin.isEmpty || lfPassword.isEmpty)
                                Button("Recheck") { Secrets.forget("lastfmPassword"); Secrets.forget("lastfmUsername"); recheck += 1 }
                            }
                            if !credMsg.isEmpty { Text(credMsg).font(.caption).foregroundStyle(Theme.warning) }
                        }
                        HStack {
                            InputBox(placeholder: "Last.fm username", text: $username) { save() }.frame(width: 280)
                            Button("Save") { save() }.disabled(username.isEmpty || username == store.lastfmUser)
                            if !store.lastfmUser.isEmpty {
                                Text("Saved as \(store.lastfmUser)").font(.caption).foregroundStyle(Theme.spotify)
                            }
                        }
                        Divider().overlay(Theme.border)
                        Toggle(isOn: $store.extendedBlock) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Extended block").font(.headline)
                                Text("Also pull the neighbours of your 5 closest neighbours, keeping anyone who matches you at least as well as your weakest direct neighbour.")
                                    .font(.callout).foregroundStyle(Theme.dimText).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.switch)
                    }
                }

                // Spotify
                Card(padding: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) { SpotifyMark(size: 22); Text("Spotify").font(.title3.bold()) }
                        vaultRow("spotifyClientId", ok: store.spotifyClientID != nil)

                        if store.spotifyClientID == nil {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Paste the Client ID from your Spotify developer dashboard. It's sent to Vault's approval queue; approve it in Vault.app → Pending.")
                                    .font(.callout).foregroundStyle(Theme.dimText)
                                HStack {
                                    InputBox(placeholder: "Client ID (32 hex chars)", text: $clientID).frame(width: 340)
                                    Button("Send to Vault") {
                                        Task {
                                            stageMsg = await Secrets.stage("spotifyClientId", value: clientID.trimmingCharacters(in: .whitespacesAndNewlines),
                                                                           issuer: "spotify", note: "BlockParty Spotify app Client ID (PKCE, no secret)")
                                        }
                                    }
                                    .disabled(clientID.count < 20)
                                    Button("Recheck") { Secrets.forget("spotifyClientId"); recheck += 1 }
                                }
                                if !stageMsg.isEmpty { Text(stageMsg).font(.caption).foregroundStyle(Theme.warning) }
                            }
                        }

                        HStack(spacing: 12) {
                            if let me = store.spotifyMe {
                                Avatar(url: me.image, name: me.displayName, size: 40, ring: Theme.spotify)
                                VStack(alignment: .leading) {
                                    Text(me.displayName).font(.headline)
                                    Text(me.product == "premium" ? "Premium" : "\(me.product.capitalized) — dev-mode apps need the owner on Premium")
                                        .font(.caption).foregroundStyle(me.product == "premium" ? Theme.spotify : Theme.warning)
                                }
                            }
                            Spacer()
                            if store.spotifyConnected {
                                Button("Disconnect") { Task { await store.disconnectSpotify() } }
                            } else {
                                Button {
                                    connecting = true
                                    Task { await store.connectSpotify(); connecting = false }
                                } label: {
                                    HStack { SpotifyMark(size: 16); Text(connecting ? "Waiting for browser…" : "Connect Spotify").bold() }
                                        .padding(.horizontal, 8).padding(.vertical, 2)
                                }
                                .buttonStyle(.borderedProminent).tint(Theme.spotify)
                                .disabled(store.spotifyClientID == nil || connecting)
                            }
                        }
                    }
                }
                .id(recheck)

                // Setup cheat-sheet
                Card(padding: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Spotify app setup").font(.title3.bold())
                        setupRow("App name", "BlockParty")
                        setupRow("App description", "Builds private playlists from what my Last.fm neighbours are listening to.")
                        setupRow("Website", "(leave blank)")
                        setupRow("Redirect URI", Spotify.redirectURI)
                        setupRow("APIs", "Web API only")
                        setupRow("Scopes requested", Spotify.scopes.joined(separator: " "))
                        Text("Spotify rejects \"localhost\" redirects — it must be the 127.0.0.1 loopback literal exactly as shown.")
                            .font(.caption).foregroundStyle(Theme.dimText)
                    }
                }

                // Automation
                Card(padding: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Automation").font(.title3.bold())
                        Stepper("Refresh neighbour activity every \(store.activityMinutes) min", value: $store.activityMinutes, in: 10...240, step: 10)
                        Stepper("Rebuild Auto playlists every \(store.autoHours)h", value: $store.autoHours, in: 1...168)
                        Stepper("Max \(store.perArtistCap) tracks per artist per playlist", value: $store.perArtistCap, in: 1...10)
                        Text("All of this runs on its own while BlockParty is open: the block is re-mapped from Last.fm daily, activity refreshes on the interval above, and playlists rebuild when due. A daily job at 6 AM opens BlockParty if it's closed and runs a full update.")
                            .font(.caption).foregroundStyle(Theme.dimText)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 900, alignment: .leading)
        }
        .onAppear { username = store.lastfmUser }
    }

    private func save() {
        store.lastfmUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        store.banner = "Saved — mapping your block now."
    }


    private func vaultRow(_ key: String, ok: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: ok ? "lock.shield.fill" : "exclamationmark.shield.fill").foregroundStyle(ok ? Theme.spotify : Theme.warning)
            Text("Vault · \(key)").font(.caption.monospaced())
            Text(ok ? "available" : Secrets.lastError(for: key)).font(.caption).foregroundStyle(ok ? Theme.spotify : Theme.warning).lineLimit(2)
        }
    }

    private func setupRow(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).font(.callout).foregroundStyle(Theme.dimText).frame(width: 140, alignment: .leading)
            Text(v).font(.callout.monospaced()).textSelection(.enabled)
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(v, forType: .string)
            } label: { Image(systemName: "doc.on.doc") }
            .buttonStyle(.borderless)
        }
    }
}
