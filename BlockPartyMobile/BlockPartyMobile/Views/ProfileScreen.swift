import SwiftUI
import AuthenticationServices

/// Your BlockParty profile: Sign in with Apple, then link verified Last.fm and
/// Spotify accounts and an Instagram handle.
struct ProfileScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(SocialStore.self) private var social
    @Environment(\.openURL) private var openURL
    @State private var name = ""
    @State private var bio = ""
    @State private var instagram = ""
    @State private var confirmDelete = false

    var body: some View {
        Form {
            if let me = social.me {
                Section {
                    HStack(spacing: 14) {
                        Avatar(url: me.lastfmAvatar.isEmpty ? (store.me?.user.image ?? "") : me.lastfmAvatar,
                               name: me.displayName.isEmpty ? (me.lastfm ?? "?") : me.displayName, size: 64, ring: Theme.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(me.displayName.isEmpty ? "Your profile" : me.displayName).font(.title2.bold())
                            Text("\(social.onBlockParty.count) of your neighbours are on BlockParty")
                                .font(.caption).foregroundStyle(Theme.dimText)
                        }
                    }
                    .listRowBackground(Color.clear)
                }

                Section("About you") {
                    TextField("Display name", text: $name).onSubmit { Task { await social.update(displayName: name) } }
                    TextField("Bio", text: $bio, axis: .vertical).lineLimit(2...4)
                    if name != me.displayName || bio != me.bio {
                        Button("Save") { Task { await social.update(displayName: name, bio: bio) } }
                    }
                }

                Section {
                    linkRow(mark: AnyView(LastfmBadge()), title: me.lastfm ?? "Not linked", verified: me.lastfm != nil) {
                        if me.lastfm != nil {
                            Button("Unlink", role: .destructive) { Task { await social.unlink("lastfm") } }
                        } else {
                            Button(store.lastfmLoggedIn ? "Link" : "Sign in") { Task { await social.linkLastfm(store) } }.disabled(social.working)
                        }
                    }
                    linkRow(mark: AnyView(SpotifyMark(size: 22)), title: me.spotify?.name.nonEmpty ?? me.spotify?.id ?? "Not linked", verified: me.spotify != nil) {
                        if me.spotify != nil {
                            Button("Unlink", role: .destructive) { Task { await social.unlink("spotify") } }
                        } else {
                            Button("Link") { Task { await social.linkSpotify(store) } }.disabled(social.working || !store.spotifyConnected)
                        }
                    }
                    HStack(spacing: 10) {
                        InstagramMark(size: 22)
                        TextField("Instagram username", text: $instagram)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .onSubmit { Task { await social.update(instagram: instagram) } }
                        if instagram != (me.instagram ?? "") {
                            Button("Save") { Task { await social.update(instagram: instagram) } }.bold()
                        } else if let u = me.instagramURL {
                            Button { openURL(u) } label: { Image(systemName: "arrow.up.right.square") }.buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Linked accounts")
                } footer: {
                    Text("Last.fm links the account BlockParty is signed into. Spotify is checked directly with Spotify. Instagram is shown as you enter it — Instagram doesn't offer a way to verify personal accounts.\(store.spotifyConnected ? "" : " Connect Spotify in Settings to link it here.")")
                }

                Section {
                    Button("Sign out") { social.signOut() }
                    Button("Delete account", role: .destructive) { confirmDelete = true }
                } footer: {
                    Text("Deleting removes your profile and linked accounts from BlockParty's server. Your playlists and Last.fm data stay where they are.")
                }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Meet your block").font(.system(size: 30, weight: .black, design: .rounded)).foregroundStyle(Theme.brandH)
                        Text("Create a BlockParty profile to see which neighbours are here, link your Last.fm, Spotify and Instagram, and (soon) swap songs and build playlists together.")
                            .font(.callout).foregroundStyle(Theme.dimText)
                    }
                    .padding(.vertical, 6)
                    .listRowBackground(Color.clear)
                }
                Section {
                    SignInWithAppleButton(.continue) { $0.requestedScopes = [.fullName] } onCompletion: { r in
                        Task { await social.signIn(r); await refreshNeighbours() }
                    }
                    .signInWithAppleButtonStyle(.white)
                    .frame(height: 50)
                    .listRowBackground(Color.clear)
                }
            }

            if let e = social.error {
                Section { Label(e, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Theme.warning) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("You")
        .onAppear(perform: syncFields)
        .onChange(of: social.me) { _, _ in syncFields() }
        .confirmationDialog("Delete your BlockParty account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) { Task { await social.deleteAccount() } }
        }
        .task { await refreshNeighbours() }
    }

    private func syncFields() {
        name = social.me?.displayName ?? ""
        bio = social.me?.bio ?? ""
        instagram = social.me?.instagram ?? ""
    }

    private func refreshNeighbours() async {
        await social.lookup(store.neighbours.map(\.user.name))
        // Keep the profile photo in step with Last.fm.
        if let me = social.me, me.lastfm != nil, let img = store.me?.user.image, !img.isEmpty, img != me.lastfmAvatar {
            await social.update(lastfmAvatar: img)
        }
    }

    private func linkRow<B: View>(mark: AnyView, title: String, verified: Bool, @ViewBuilder button: () -> B) -> some View {
        HStack(spacing: 10) {
            mark
            Text(title).lineLimit(1)
            if verified { Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.spotify).font(.caption) }
            Spacer()
            button()
        }
    }
}

struct InstagramMark: View {
    var size: CGFloat = 16
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: [Color(hex: "FEDA75"), Color(hex: "FA7E1E"), Color(hex: "D62976"), Color(hex: "962FBF"), Color(hex: "4F5BD5")],
                                 startPoint: .bottomLeading, endPoint: .topTrailing))
            .frame(width: size, height: size)
            .overlay(Image(systemName: "camera").font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white))
    }
}

/// Small "on BlockParty" pill for neighbour rows.
struct OnBlockPartyBadge: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "music.note.house.fill")
            Text("on BlockParty")
        }
        .font(.system(size: 10, weight: .bold))
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Theme.brandH, in: Capsule())
        .foregroundStyle(.white)
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
