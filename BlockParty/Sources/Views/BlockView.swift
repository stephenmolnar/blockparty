import SwiftUI
import Charts

struct BlockView: View {
    @Environment(AppStore.self) private var store
    @State private var selected: Neighbour?
    @State private var sort: Sort = .lastfm

    enum Sort: String, CaseIterable { case lastfm = "Last.fm rank", match = "Match", active = "Active", scrobbles = "Scrobbles" }

    var sorted: [Neighbour] {
        switch sort {
        case .lastfm: return store.neighbours.sorted { ($0.rank ?? 1000, -$0.score) < ($1.rank ?? 1000, -$1.score) }
        case .match: return store.neighbours.sorted { $0.score > $1.score }
        case .active: return store.neighbours.sorted { ($0.nowPlaying != nil ? Date() : $0.lastScrobble ?? .distantPast) > ($1.nowPlaying != nil ? Date() : $1.lastScrobble ?? .distantPast) }
        case .scrobbles: return store.neighbours.sorted { $0.user.playcount > $1.user.playcount }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if let me = store.me { youCard(me) }
                if !store.neighbours.isEmpty {
                    nowPlayingStrip
                    HStack {
                        Text("Your neighbours").font(.title2.bold())
                        Spacer()
                        Picker("", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.rawValue) } }
                            .pickerStyle(.segmented).frame(width: 380)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 16)], spacing: 16) {
                        ForEach(sorted) { n in
                            NeighbourCard(n: n).onTapGesture { selected = n }
                                .contextMenu {
                                    Button(n.pinned ? "Unpin" : "Pin (always keep)") { store.togglePin(n) }
                                    Button("Make Spotlight playlist") { store.addSpotlight(for: n) }
                                    Button("Open on Last.fm") { if let u = URL(string: n.user.url.isEmpty ? "https://www.last.fm/user/\(n.user.name)" : n.user.url) { NSWorkspace.shared.open(u) } }
                                    Divider()
                                    Button("Remove", role: .destructive) { store.remove(n) }
                                }
                        }
                    }
                } else {
                    emptyState
                }
            }
            .padding(28)
        }
        .onAppear { if Demo.on, Demo.page == "neighbour" { selected = store.neighbours.first } }
        .sheet(item: $selected) { n in
            NeighbourDetail(n: store.neighbours.first(where: { $0.id == n.id }) ?? n)
                .environment(store)
                .frame(minWidth: 860, minHeight: 680)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("The Block").font(.system(size: 34, weight: .black, design: .rounded))
                    Text("Your Last.fm neighbours: listeners with taste like yours.").foregroundStyle(Theme.dimText)
                }
                Spacer()
                LiveStatus()
            }
            if store.busy {
                ProgressView(value: store.progress).tint(Theme.accent).animation(.easeInOut, value: store.progress)
            }
        }
    }

    private func youCard(_ me: Me) -> some View {
        Card(padding: 18) {
            HStack(alignment: .top, spacing: 18) {
                Avatar(url: me.user.image, name: me.user.name, size: 78, ring: Theme.lastfm)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(me.user.name).font(.title2.bold())
                        LastfmBadge(compact: true)
                    }
                    HStack(spacing: 18) {
                        stat("\(me.user.playcount.compact)", "scrobbles")
                        stat("\(me.user.artistCount.compact)", "artists")
                        if let r = me.user.registered { stat(r.formatted(.dateTime.year()), "since") }
                        stat("\(store.neighbours.count)", "neighbours")
                        if let best = store.neighbours.max(by: { $0.score < $1.score }) { stat(best.user.name, "closest neighbour") }
                    }
                    if let np = me.recent.first {
                        HStack(spacing: 6) {
                            if np.nowPlaying { Equalizer(color: Theme.lastfm) } else { Image(systemName: "clock").font(.caption).foregroundStyle(Theme.dimText) }
                            Text("\(np.name) — \(np.artist)").font(.callout).lineLimit(1)
                        }
                    }
                }
                Spacer()
                Chart(me.topArtists.prefix(8), id: \.name) { a in
                    BarMark(x: .value("Plays", a.playcount), y: .value("Artist", a.name))
                        .foregroundStyle(Theme.brandH)
                        .cornerRadius(4)
                }
                .chartXAxis(.hidden)
                .frame(width: 340, height: 150)
            }
        }
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(.system(.title3, design: .rounded).bold()).monospacedDigit()
            Text(l).font(.caption).foregroundStyle(Theme.dimText)
        }
    }

    private var nowPlayingStrip: some View {
        let live = store.neighbours.filter { $0.nowPlaying != nil }
        return Group {
            if !live.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) { Equalizer(); Text("On air right now").font(.headline) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(live) { n in
                                HStack(spacing: 10) {
                                    Avatar(url: n.user.image, name: n.user.name, size: 36, ring: Theme.spotify)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(n.nowPlaying!.name).font(.callout.bold()).lineLimit(1)
                                        Text("\(n.nowPlaying!.artist) · \(n.user.name)").font(.caption).foregroundStyle(Theme.dimText).lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .frame(maxWidth: 300, alignment: .leading)
                                .background(Theme.spotify.opacity(0.12), in: Capsule())
                                .onTapGesture { selected = n }
                            }
                        }
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        Card(padding: 40) {
            VStack(spacing: 14) {
                Image(systemName: "house.and.flag.fill").font(.system(size: 52)).foregroundStyle(Theme.brand)
                    .symbolEffect(.pulse, isActive: store.busy)
                if store.lastfmUser.isEmpty {
                    Text("Who's on the block?").font(.title2.bold())
                    Text("Add your Last.fm username in Settings — BlockParty takes it from there.").foregroundStyle(Theme.dimText)
                } else if let e = store.lastError, !store.busy {
                    Text("Couldn't reach the block yet").font(.title2.bold())
                    Text(e).foregroundStyle(Theme.dimText).multilineTextAlignment(.center)
                    Text("Retrying automatically.").font(.caption).foregroundStyle(Theme.dimText)
                } else {
                    Text("Knocking on doors…").font(.title2.bold())
                    Text(store.progressText.isEmpty ? "Pulling your neighbours from Last.fm." : store.progressText)
                        .foregroundStyle(Theme.dimText)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// "Live · updated 3m ago · next in 27m" pill. Everything runs on its own.
struct LiveStatus: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            HStack(spacing: 8) {
                if store.busy {
                    ProgressView().controlSize(.small)
                    Text(store.progressText).lineLimit(1).frame(maxWidth: 320, alignment: .leading)
                } else {
                    Circle().fill(store.lastError == nil ? Theme.spotify : Theme.warning).frame(width: 8, height: 8)
                    Text(statusText).lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.dimText)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Theme.cardBg, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.border))
        }
    }

    private var statusText: String {
        if let e = store.lastError { return e }
        guard let a = store.lastActivity else { return "Waiting to start" }
        let next = a.addingTimeInterval(Double(store.activityMinutes) * 60)
        let mins = max(0, Int(next.timeIntervalSinceNow / 60))
        return "Live · updated \(a.ago) · next in \(mins)m"
    }
}

struct NeighbourCard: View {
    @Environment(AppStore.self) private var store
    let n: Neighbour
    @State private var hover = false

    var body: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().trim(from: 0, to: max(store.closeness(n), 0.04)).stroke(Theme.match(store.closeness(n)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90)).frame(width: 64, height: 64)
                        Avatar(url: n.user.image, name: n.user.name, size: 52)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(n.user.name).font(.headline).lineLimit(1)
                            if n.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(Theme.warning) }
                        }
                        if !n.user.realname.isEmpty { Text(n.user.realname).font(.caption).foregroundStyle(Theme.dimText).lineLimit(1) }
                        HStack(spacing: 6) {
                            if let r = n.rank { Text("#\(r)").font(.caption.bold()).foregroundStyle(Theme.lastfm) }
                            Text("\(n.shared.count) shared artists").font(.caption.bold()).foregroundStyle(Theme.match(store.closeness(n)))
                            Text("· \(n.user.playcount.compact) plays").font(.caption).foregroundStyle(Theme.dimText)
                        }
                    }
                    Spacer(minLength: 0)
                }

                Group {
                    if let np = n.nowPlaying {
                        HStack(spacing: 6) { Equalizer(); Text("\(np.name) — \(np.artist)").lineLimit(1) }
                    } else if let r = n.recent.first {
                        HStack(spacing: 6) {
                            Image(systemName: "clock").foregroundStyle(Theme.dimText)
                            Text("\(r.name) — \(r.artist)").lineLimit(1)
                            Spacer(minLength: 4)
                            if let d = r.date { Text(d.ago).foregroundStyle(Theme.dimText) }
                        }
                    } else {
                        Text("No recent scrobbles").foregroundStyle(Theme.dimText)
                    }
                }
                .font(.caption)

                FlowChips(items: Array(n.shared.prefix(5)))
                Text(n.via).font(.caption2).foregroundStyle(Theme.dimText.opacity(0.7))
            }
        }
        .scaleEffect(hover ? 1.02 : 1)
        .shadow(color: Theme.match(store.closeness(n)).opacity(hover ? 0.35 : 0), radius: 18)
        .animation(.spring(duration: 0.25), value: hover)
        .onHover { hover = $0 }
    }
}

struct FlowChips: View {
    let items: [String]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { ForEach(items, id: \.self) { Chip(text: $0, color: Theme.accent) } }
            HStack(spacing: 6) { ForEach(items.prefix(3), id: \.self) { Chip(text: $0, color: Theme.accent) } }
            HStack(spacing: 6) { ForEach(items.prefix(2), id: \.self) { Chip(text: $0, color: Theme.accent) } }
            HStack(spacing: 6) { ForEach(items.prefix(1), id: \.self) { Chip(text: $0, color: Theme.accent) } }
        }
    }
}
