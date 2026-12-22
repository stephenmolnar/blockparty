import SwiftUI
import Charts

struct HistoryScreen: View {
    @Environment(AppStore.self) private var store
    @State private var days = 30
    @State private var runs: [RunRecord] = []
    @State private var adds: [AdditionRecord] = []
    @State private var query = ""

    struct DayBucket: Identifiable { let id = UUID(); let day: Date; let playlist: String; let count: Int }

    private var cutoff: Date { Date().addingTimeInterval(-Double(days) * 86_400) }

    private var buckets: [DayBucket] {
        let cal = Calendar.current
        let g = Dictionary(grouping: adds.filter(\.isNew)) { "\(cal.startOfDay(for: $0.ts).timeIntervalSince1970)|\($0.playlistName)" }
        return g.map { k, v in
            let p = k.split(separator: "|", maxSplits: 1)
            return DayBucket(day: Date(timeIntervalSince1970: Double(p[0])!), playlist: String(p[1]), count: v.count)
        }.sorted { $0.day < $1.day }
    }

    private var contributors: [(String, Int)] {
        var c: [String: Int] = [:]
        for a in adds where a.isNew { for n in a.neighbours.components(separatedBy: ", ") where !n.isEmpty { c[n, default: 0] += 1 } }
        return c.sorted { $0.value > $1.value }.prefix(8).map { ($0.key, $0.value) }
    }

    private var shownRuns: [RunRecord] {
        let inRange = runs.filter { $0.ts > cutoff }
        guard !query.isEmpty else { return inRange }
        let q = query.lowercased()
        let hits = Set(adds.filter { "\($0.artist) \($0.title) \($0.neighbours)".lowercased().contains(q) }.map(\.runID))
        return inRange.filter { hits.contains($0.id) || $0.recipeName.lowercased().contains(q) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("", selection: $days) {
                    Text("7d").tag(7); Text("30d").tag(30); Text("90d").tag(90); Text("All").tag(3650)
                }
                .pickerStyle(.segmented)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    StatTile(label: "new tracks", value: "\(adds.filter(\.isNew).count)", symbol: "plus.circle.fill", tint: Theme.spotify)
                    StatTile(label: "builds", value: "\(runs.filter { $0.ts > cutoff }.count)", symbol: "hammer.fill", tint: Theme.accent)
                    StatTile(label: "playlists", value: "\(Set(adds.map(\.playlistID)).count)", symbol: "music.note.list", tint: Theme.lastfm)
                    StatTile(label: "neighbours credited", value: "\(contributors.count)", symbol: "person.3.fill", tint: Theme.warning)
                }

                Card {
                    VStack(alignment: .leading) {
                        Text("New tracks per day").font(.headline)
                        if buckets.isEmpty {
                            Text("Nothing yet — build a playlist and it shows up here.").font(.callout).foregroundStyle(Theme.dimText).frame(height: 120)
                        } else {
                            Chart(buckets) { b in
                                BarMark(x: .value("Day", b.day, unit: .day), y: .value("Tracks", b.count))
                                    .foregroundStyle(by: .value("Playlist", b.playlist)).cornerRadius(3)
                            }
                            .chartForegroundStyleScale(range: [Theme.lastfm, Theme.spotify, Theme.accent, Theme.warning, Color(hex: "7C5CFF"), Color(hex: "00C2D1"), Color(hex: "A1A1AA")])
                            .chartLegend(position: .bottom)
                            .frame(height: 200)
                        }
                    }
                }

                if !contributors.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Who fills your playlists").font(.headline)
                            ForEach(contributors, id: \.0) { name, count in
                                HStack {
                                    Text(name).font(.callout)
                                    Spacer()
                                    Text("\(count)").font(.callout.monospacedDigit().bold()).foregroundStyle(Theme.accent)
                                }
                            }
                        }
                    }
                }

                Text("Builds").font(.headline).padding(.top, 4)
                ForEach(shownRuns) { r in RunCard(run: r, adds: adds.filter { $0.runID == r.id }) }
            }
            .padding(16)
        }
        .background(Theme.bg)
        .navigationTitle("History")
        .searchable(text: $query, prompt: "Tracks, artists, neighbours")
        .task(id: "\(days)-\(store.historyVersion)") {
            runs = store.db.runs()
            adds = store.db.additions(since: cutoff)
        }
    }
}

struct RunCard: View {
    let run: RunRecord
    let adds: [AdditionRecord]
    @State private var open = false

    var body: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Button { withAnimation { open.toggle() } } label: {
                    HStack(spacing: 10) {
                        if run.playlistID.hasPrefix("am:") { AppleMusicMark(size: 22) } else { SpotifyMark(size: 22) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(run.recipeName).font(.subheadline.bold())
                            Text(run.error.isEmpty ? "+\(run.added) new · −\(run.removed) · \(run.unresolved) unmatched" : run.error)
                                .font(.caption).foregroundStyle(run.error.isEmpty ? Theme.dimText : Theme.warning).lineLimit(2)
                        }
                        Spacer()
                        Text(run.ts.ago).font(.caption2).foregroundStyle(Theme.dimText)
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption2.bold()).foregroundStyle(Theme.dimText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if open {
                    ForEach(adds) { a in
                        HStack(spacing: 10) {
                            AsyncImage(url: URL(string: a.image)) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceBg }
                                .frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(a.title).font(.caption.weight(.semibold)).lineLimit(1)
                                Text("\(a.artist) · via \(a.neighbours)").font(.caption2).foregroundStyle(Theme.dimText).lineLimit(1)
                            }
                            Spacer()
                            if a.isNew { Chip(text: "new", color: Theme.spotify) }
                        }
                    }
                }
            }
        }
    }
}
