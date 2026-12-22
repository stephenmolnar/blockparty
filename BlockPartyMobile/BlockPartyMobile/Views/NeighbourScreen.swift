import SwiftUI
import Charts

struct NeighbourScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(SocialStore.self) private var social
    @Environment(\.openURL) private var openURL
    let name: String
    @State private var tab = 0

    var body: some View {
        if let n = store.neighbours.first(where: { $0.id == name }) {
            content(n)
        } else {
            ContentUnavailableView("Not on the block anymore", systemImage: "person.slash")
        }
    }

    private func content(_ n: Neighbour) -> some View {
        let c = store.closeness(n)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 10) {
                    Avatar(url: n.user.image, name: n.user.name, size: 104, ring: Theme.match(c))
                    HStack(spacing: 6) {
                        Text(n.user.name).font(.system(size: 28, weight: .black, design: .rounded))
                        LastfmBadge()
                    }
                    let sub = [n.user.realname, n.user.country, n.user.registered.map { "since \($0.formatted(.dateTime.year()))" } ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                    if !sub.isEmpty { Text(sub).font(.subheadline).foregroundStyle(Theme.dimText) }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(Theme.brand.opacity(0.35), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                if let p = social.profile(for: n.user.name) {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) { OnBlockPartyBadge(); if !p.displayName.isEmpty { Text(p.displayName).font(.headline) } }
                            if !p.bio.isEmpty { Text(p.bio).font(.callout).foregroundStyle(Theme.dimText) }
                            HStack(spacing: 14) {
                                if let u = p.spotifyURL { Button { openURL(u) } label: { HStack(spacing: 5) { SpotifyMark(size: 18); Text("Spotify").font(.caption.bold()) } } }
                                if let u = p.instagramURL { Button { openURL(u) } label: { HStack(spacing: 5) { InstagramMark(size: 18); Text("@\(p.instagram ?? "")").font(.caption.bold()) } } }
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    StatTile(label: n.rank.map { "neighbour #\($0)" } ?? "extended block", value: "\(n.shared.count) shared", symbol: "heart.circle.fill", tint: Theme.match(c))
                    StatTile(label: "scrobbles", value: n.user.playcount.compact, symbol: "music.note", tint: Theme.lastfm)
                    StatTile(label: "artists", value: n.user.artistCount.compact, symbol: "music.mic", tint: Theme.accent)
                    StatTile(label: "loved", value: "\(n.user.lovedCount ?? n.loved.count)", symbol: "heart.fill", tint: Theme.spotify)
                }

                if !n.shared.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("You both love").font(.headline)
                            FlowLayout(spacing: 6) { ForEach(n.shared, id: \.self) { Chip(text: $0, color: Theme.accent) } }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                if !n.topArtists.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Their top artists").font(.headline)
                            Chart(n.topArtists.prefix(8), id: \.name) { a in
                                BarMark(x: .value("Plays", a.playcount), y: .value("Artist", a.name))
                                    .foregroundStyle(n.shared.contains(a.name) ? Theme.spotify : Theme.lastfm)
                                    .cornerRadius(3)
                            }
                            .chartXAxis(.hidden)
                            .frame(height: 200)
                            HStack(spacing: 12) {
                                Label("shared with you", systemImage: "circle.fill").foregroundStyle(Theme.spotify)
                                Label("theirs", systemImage: "circle.fill").foregroundStyle(Theme.lastfm)
                            }.font(.caption2)
                        }
                    }
                }

                Picker("", selection: $tab) {
                    Text("Recent").tag(0); Text("30 days").tag(1); Text("Year").tag(2); Text("All time").tag(3); Text("Loved").tag(4)
                }
                .pickerStyle(.segmented)

                let list = [n.recent, n.topTracks, n.topYear, n.topAllTime, n.loved][tab]
                Card(padding: 4) {
                    if list.isEmpty {
                        Text(tab == 2 && !store.lastfmLoggedIn ? "Sign in to Last.fm (Settings) to see 12-month charts." : "Nothing here yet.")
                            .font(.callout).foregroundStyle(Theme.dimText).frame(maxWidth: .infinity).padding(24)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(list.enumerated()), id: \.offset) { i, t in
                                TrackRow(index: i + 1, t: t, showPlays: (1...3).contains(tab))
                                if i < list.count - 1 { Divider().overlay(Theme.border) }
                            }
                        }
                    }
                }

                Text("Found as \(n.via) · updated \(n.hydrated ? n.updated.ago : "—")").font(.caption).foregroundStyle(Theme.dimText)
            }
            .padding(16)
        }
        .background(Theme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { store.addSpotlight(for: n) } label: { Label("Make a Spotlight playlist", systemImage: "flashlight.on.fill") }
                    Button { store.togglePin(n) } label: { Label(n.pinned ? "Unpin" : "Pin to the block", systemImage: "pin") }
                    Button { openURL(n.profileURL) } label: { Label("Profile on Last.fm", systemImage: "arrow.up.right.square") }
                    Button(role: .destructive) { store.remove(n) } label: { Label("Hide from the block", systemImage: "eye.slash") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }
}
