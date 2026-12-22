import SwiftUI
import Charts

struct HistoryView: View {
    @Environment(AppStore.self) private var store
    @State private var days = 30
    @State private var runs: [RunRecord] = []
    @State private var adds: [AdditionRecord] = []
    @State private var expanded: Set<Int64> = []
    @State private var query = ""

    struct DayBucket: Identifiable { let id = UUID(); let day: Date; let playlist: String; let count: Int }

    var buckets: [DayBucket] {
        let cal = Calendar.current
        let g = Dictionary(grouping: adds.filter(\.isNew)) { "\(cal.startOfDay(for: $0.ts).timeIntervalSince1970)|\($0.playlistName)" }
        return g.map { k, v in
            let p = k.split(separator: "|", maxSplits: 1)
            return DayBucket(day: Date(timeIntervalSince1970: Double(p[0])!), playlist: String(p[1]), count: v.count)
        }.sorted { $0.day < $1.day }
    }

    var contributors: [(String, Int)] {
        var c: [String: Int] = [:]
        for a in adds where a.isNew { for n in a.neighbours.components(separatedBy: ", ") where !n.isEmpty { c[n, default: 0] += 1 } }
        return c.sorted { $0.value > $1.value }.prefix(10).map { ($0.key, $0.value) }
    }

    var topArtists: [(String, Int)] {
        Dictionary(grouping: adds.filter(\.isNew), by: \.artist).map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }.prefix(10).map { $0 }
    }

    var filteredRuns: [RunRecord] {
        guard !query.isEmpty else { return runs }
        let q = query.lowercased()
        let hits = Set(adds.filter { "\($0.artist) \($0.title) \($0.neighbours)".lowercased().contains(q) }.map(\.runID))
        return runs.filter { hits.contains($0.id) || $0.recipeName.lowercased().contains(q) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("History").font(.system(size: 34, weight: .black, design: .rounded))
                        Text("Every track BlockParty has added to every playlist, and whose scrobbles put it there.").foregroundStyle(Theme.dimText)
                    }
                    Spacer()
                    Picker("", selection: $days) {
                        Text("7d").tag(7); Text("30d").tag(30); Text("90d").tag(90); Text("All").tag(3650)
                    }
                    .pickerStyle(.segmented).frame(width: 220)
                }

                HStack(spacing: 12) {
                    StatTile(label: "new tracks added", value: "\(adds.filter(\.isNew).count)", symbol: "plus.circle.fill", tint: Theme.spotify)
                    StatTile(label: "builds", value: "\(runs.filter { $0.ts > cutoff }.count)", symbol: "hammer.fill", tint: Theme.accent)
                    StatTile(label: "playlists", value: "\(Set(adds.map(\.playlistID)).count)", symbol: "music.note.list", tint: Theme.lastfm)
                    StatTile(label: "neighbours credited", value: "\(contributors.count)", symbol: "person.3.fill", tint: Theme.warning)
                }

                Card {
                    VStack(alignment: .leading) {
                        Text("New tracks per day").font(.headline)
                        if buckets.isEmpty {
                            Text("Nothing yet — build a playlist and it shows up here.").foregroundStyle(Theme.dimText).frame(height: 180)
                        } else {
                            Chart(buckets) { b in
                                BarMark(x: .value("Day", b.day, unit: .day), y: .value("Tracks", b.count))
                                    .foregroundStyle(by: .value("Playlist", b.playlist))
                                    .cornerRadius(3)
                            }
                            .chartForegroundStyleScale(range: [Theme.lastfm, Theme.spotify, Theme.accent, Theme.warning, Color(hex: "7C5CFF"), Color(hex: "00C2D1"), Color(hex: "A1A1AA")])
                            .frame(height: 220)
                        }
                    }
                }

                HStack(alignment: .top, spacing: 16) {
                    Card {
                        VStack(alignment: .leading) {
                            Text("Top tastemakers").font(.headline)
                            Chart(contributors, id: \.0) { c in
                                BarMark(x: .value("Tracks", c.1), y: .value("Neighbour", c.0)).foregroundStyle(Theme.brandH).cornerRadius(3)
                            }
                            .frame(height: 220)
                        }
                    }
                    Card {
                        VStack(alignment: .leading) {
                            Text("Most-added artists").font(.headline)
                            Chart(topArtists, id: \.0) { c in
                                BarMark(x: .value("Tracks", c.1), y: .value("Artist", c.0)).foregroundStyle(Theme.spotify.gradient).cornerRadius(3)
                            }
                            .frame(height: 220)
                        }
                    }
                }

                HStack {
                    Text("Builds").font(.title2.bold())
                    Spacer()
                    InputBox(placeholder: "Search tracks, artists, neighbours…", text: $query).frame(width: 300)
                }

                LazyVStack(spacing: 10) {
                    ForEach(filteredRuns) { r in runCard(r) }
                }
            }
            .padding(28)
        }
        .task(id: "\(days)-\(store.historyVersion)") { load() }
    }

    private var cutoff: Date { Date().addingTimeInterval(-Double(days) * 86_400) }

    private func load() {
        runs = store.db.runs()
        adds = store.db.additions(since: cutoff)
    }

    private func runCard(_ r: RunRecord) -> some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    if expanded.contains(r.id) { expanded.remove(r.id) } else { expanded.insert(r.id) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: r.error.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(r.error.isEmpty ? Theme.spotify : Theme.lastfm)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.recipeName).font(.headline)
                            Text(r.ts.formatted(date: .abbreviated, time: .shortened) + " · " + r.ts.ago).font(.caption).foregroundStyle(Theme.dimText)
                        }
                        Spacer()
                        if r.error.isEmpty {
                            Chip(text: "+\(r.added) new", color: Theme.spotify)
                            if r.removed > 0 { Chip(text: "−\(r.removed)", color: Theme.lastfm) }
                            if r.unresolved > 0 { Chip(text: "\(r.unresolved) not on Spotify", color: Theme.dimText) }
                        } else {
                            Text(r.error).font(.caption).foregroundStyle(Theme.lastfm).lineLimit(1).frame(maxWidth: 380, alignment: .trailing)
                        }
                        Image(systemName: expanded.contains(r.id) ? "chevron.up" : "chevron.down").foregroundStyle(Theme.dimText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if expanded.contains(r.id) {
                    let items = store.db.additions(runID: r.id).reversed()
                    ForEach(Array(items)) { a in
                        HStack(spacing: 10) {
                            AsyncImage(url: URL(string: a.image)) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceBg }
                                .frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 5))
                            VStack(alignment: .leading, spacing: 0) {
                                Text(a.title).font(.callout.weight(.semibold)).lineLimit(1)
                                Text(a.artist).font(.caption).foregroundStyle(Theme.dimText).lineLimit(1)
                            }
                            Spacer()
                            if a.isNew { Chip(text: "NEW", color: Theme.spotify) }
                            Text(a.neighbours).font(.caption).foregroundStyle(Theme.dimText).lineLimit(1).frame(width: 180, alignment: .trailing)
                            if let u = URL(string: "https://open.spotify.com/track/\(a.uri.components(separatedBy: ":").last ?? "")") {
                                Link(destination: u) { SpotifyMark(size: 14) }
                            }
                        }
                    }
                }
            }
        }
    }
}
