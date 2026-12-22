import SwiftUI

struct BlockScreen: View {
    @Environment(AppStore.self) private var store
    @AppStorage("blockSort") private var sort = "rank"

    private var sorted: [Neighbour] {
        switch sort {
        case "match": return store.neighbours.sorted { $0.score > $1.score }
        case "active": return store.neighbours.sorted { ($0.nowPlaying != nil ? Date() : $0.lastScrobble ?? .distantPast) > ($1.nowPlaying != nil ? Date() : $1.lastScrobble ?? .distantPast) }
        case "scrobbles": return store.neighbours.sorted { $0.user.playcount > $1.user.playcount }
        default: return store.neighbours.sorted { ($0.rank ?? 999) < ($1.rank ?? 999) }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                StatusPill()
                if let me = store.me { MeCard(me: me) }
                let playing = store.neighbours.filter { $0.nowPlaying != nil }
                if !playing.isEmpty {
                    Text("On air now").font(.headline).padding(.top, 4)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(playing) { n in
                                NavigationLink(value: n) { NowPlayingChip(n: n) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                HStack {
                    Text("Your neighbours").font(.headline)
                    Spacer()
                    Menu {
                        Picker("Sort", selection: $sort) {
                            Text("Last.fm rank").tag("rank"); Text("Taste match").tag("match")
                            Text("Recently active").tag("active"); Text("Scrobbles").tag("scrobbles")
                        }
                    } label: { Label("Sort", systemImage: "arrow.up.arrow.down").font(.subheadline) }
                }
                .padding(.top, 4)
                if store.neighbours.isEmpty {
                    Card {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("Mapping your block from Last.fm…").foregroundStyle(Theme.dimText)
                        }.frame(maxWidth: .infinity).padding(.vertical, 30)
                    }
                }
                ForEach(sorted) { n in
                    NavigationLink(value: n) { NeighbourRow(n: n) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .background(Theme.bg)
        .navigationTitle("The Block")
        .navigationDestination(for: Neighbour.self) { n in NeighbourScreen(name: n.id) }
        .refreshable {
            store.lastActivity = nil
            await store.tick()
        }
    }
}

struct StatusPill: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        if store.busy {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: store.progress).tint(Theme.accent)
                Text(store.progressText).font(.caption).foregroundStyle(Theme.dimText).lineLimit(1)
            }
            .padding(12)
            .background(Theme.cardBg, in: RoundedRectangle(cornerRadius: 14))
        } else if let e = store.lastError {
            Label(e, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.warning)
        } else if let d = store.lastActivity {
            HStack(spacing: 6) {
                Circle().fill(Theme.spotify).frame(width: 7, height: 7)
                Text("Live · updated \(d.ago)\(store.lastfmLoggedIn ? "" : " · sign in to Last.fm for top charts")")
                    .font(.caption).foregroundStyle(Theme.dimText)
            }
        }
    }
}

struct MeCard: View {
    @Environment(AppStore.self) private var store
    @Environment(SocialStore.self) private var social
    let me: Me
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Avatar(url: me.user.image, name: me.user.name, size: 54, ring: Theme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) { Text(me.user.name).font(.title3.bold()); LastfmBadge(compact: true) }
                        Text("\(me.user.playcount.compact) scrobbles · \(store.neighbours.count) neighbours\(social.signedIn ? " · \(social.onBlockParty.count) on BlockParty" : "")")
                            .font(.caption).foregroundStyle(Theme.dimText)
                    }
                    Spacer()
                }
                if let t = me.recent.first {
                    HStack(spacing: 8) {
                        if t.nowPlaying { Equalizer() } else { Image(systemName: "clock").foregroundStyle(Theme.dimText) }
                        Text("\(t.name) — \(t.artist)").font(.caption).lineLimit(1)
                    }
                }
            }
        }
    }
}

struct NowPlayingChip: View {
    let n: Neighbour
    var body: some View {
        HStack(spacing: 8) {
            Avatar(url: n.user.image, name: n.user.name, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) { Equalizer(); Text(n.user.name).font(.caption.bold()) }
                Text(n.nowPlaying.map { "\($0.name) — \($0.artist)" } ?? "").font(.caption2).foregroundStyle(Theme.dimText).lineLimit(1)
            }
            .frame(maxWidth: 170, alignment: .leading)
        }
        .padding(8)
        .background(Theme.cardBg, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.spotify.opacity(0.5)))
    }
}

struct NeighbourRow: View {
    @Environment(AppStore.self) private var store
    @Environment(SocialStore.self) private var social
    let n: Neighbour
    var body: some View {
        let c = store.closeness(n)
        Card(padding: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(Theme.border, lineWidth: 3)
                    Circle().trim(from: 0, to: max(c, 0.04)).stroke(Theme.match(c), style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                    Avatar(url: n.user.image, name: n.user.name, size: 46)
                }
                .frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if let r = n.rank { Text("#\(r)").font(.caption.bold().monospacedDigit()).foregroundStyle(Theme.dimText) }
                        Text(n.user.name).font(.headline).lineLimit(1)
                        if n.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(Theme.accent) }
                        if social.profile(for: n.user.name) != nil { OnBlockPartyBadge() }
                    }
                    if let t = n.nowPlaying ?? n.recent.first {
                        HStack(spacing: 5) {
                            if t.nowPlaying { Equalizer() }
                            Text("\(t.name) — \(t.artist)").font(.caption).foregroundStyle(Theme.dimText).lineLimit(1)
                        }
                    }
                    HStack(spacing: 6) {
                        Text("\(n.shared.count) shared").font(.caption2.bold()).foregroundStyle(Theme.match(c))
                        if let a = n.shared.first { Chip(text: a, color: Theme.accent) }
                        if !n.hydrated { ProgressView().controlSize(.mini) }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Theme.dimText)
            }
        }
    }
}
