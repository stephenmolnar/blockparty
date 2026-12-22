import SwiftUI
import Charts

struct NeighbourDetail: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let n: Neighbour
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Theme.brand.opacity(0.55).frame(height: 150)
                HStack(alignment: .bottom, spacing: 18) {
                    Avatar(url: n.user.image, name: n.user.name, size: 104, ring: Theme.match(store.closeness(n)))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(n.user.name).font(.system(size: 30, weight: .black, design: .rounded))
                            LastfmBadge()
                        }
                        Text([n.user.realname, n.user.country, n.user.registered.map { "scrobbling since \($0.formatted(.dateTime.year()))" } ?? ""]
                            .filter { !$0.isEmpty }.joined(separator: " · "))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                .padding(22)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        StatTile(label: n.rank.map { "Last.fm neighbour #\($0)" } ?? n.via, value: "\(n.shared.count) shared", symbol: "heart.circle.fill", tint: Theme.match(store.closeness(n)))
                        StatTile(label: "scrobbles", value: n.user.playcount.compact, symbol: "music.note", tint: Theme.lastfm)
                        StatTile(label: "artists", value: n.user.artistCount.compact, symbol: "music.mic", tint: Theme.accent)
                        StatTile(label: "loved tracks", value: "\(n.user.lovedCount ?? n.loved.count)", symbol: "heart.fill", tint: Theme.spotify)
                    }

                    HStack(alignment: .top, spacing: 16) {
                        Card {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("You both love").font(.headline)
                                FlowLayout(spacing: 6) { ForEach(n.shared, id: \.self) { Chip(text: $0, color: Theme.accent) } }
                                Text("Found \(n.via) · updated \(n.updated.ago)").font(.caption).foregroundStyle(Theme.dimText)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Card {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Their top artists").font(.headline)
                                Chart(n.topArtists.prefix(10), id: \.name) { a in
                                    BarMark(x: .value("Plays", a.playcount), y: .value("Artist", a.name))
                                        .foregroundStyle(n.shared.contains(a.name) ? Theme.spotify : Theme.lastfm)
                                        .cornerRadius(3)
                                }
                                .chartXAxis(.hidden)
                                .frame(height: 220)
                                HStack(spacing: 12) {
                                    Label("shared with you", systemImage: "circle.fill").foregroundStyle(Theme.spotify)
                                    Label("theirs", systemImage: "circle.fill").foregroundStyle(Theme.lastfm)
                                }.font(.caption2)
                            }
                        }
                    }

                    let hist = store.db.scoreHistory(n.user.name)
                    if hist.count > 1 {
                        Card {
                            VStack(alignment: .leading) {
                                Text("Match over time").font(.headline)
                                Chart(hist, id: \.0) { p in
                                    LineMark(x: .value("When", p.0), y: .value("Match", p.1 * 100))
                                        .foregroundStyle(Theme.brandH).interpolationMethod(.catmullRom)
                                }
                                .frame(height: 120)
                            }
                        }
                    }

                    Picker("", selection: $tab) {
                        Text("Recent").tag(0); Text("Top 30 days").tag(1); Text("Top year").tag(2); Text("All time").tag(3); Text("Loved").tag(4)
                    }
                    .pickerStyle(.segmented).frame(width: 520)

                    let list = [n.recent, n.topTracks, n.topYear, n.topAllTime, n.loved][tab]
                    Card(padding: 6) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(list.enumerated()), id: \.offset) { i, t in
                                TrackRow(index: i + 1, t: t, showPlays: (1...3).contains(tab))
                                if i < list.count - 1 { Divider().overlay(Theme.border) }
                            }
                        }
                    }

                    HStack {
                        Button { store.addSpotlight(for: n); dismiss() } label: { Label("Make a Spotlight playlist", systemImage: "flashlight.on.fill") }
                            .buttonStyle(.borderedProminent)
                        Button(n.pinned ? "Unpin" : "Pin to the block") { store.togglePin(n) }
                        Spacer()
                        Link(destination: URL(string: n.user.url.isEmpty ? "https://www.last.fm/user/\(n.user.name)" : n.user.url)!) {
                            Label("Profile on Last.fm", systemImage: "arrow.up.right.square")
                        }
                    }
                }
                .padding(22)
            }
        }
        .background(Theme.bg)
    }
}

