import SwiftUI

struct PlaylistsView: View {
    @Environment(AppStore.self) private var store
    @State private var previewing: Recipe?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Playlists").font(.system(size: 34, weight: .black, design: .rounded))
                        HStack(spacing: 6) {
                            Text("Recipes that turn the block's scrobbles into").foregroundStyle(Theme.dimText)
                            SpotifyMark(size: 14)
                            Text("Spotify playlists").foregroundStyle(Theme.spotify).bold()
                        }
                    }
                    Spacer()
                    Text("Auto playlists rebuild every \(store.autoHours)h").font(.caption).foregroundStyle(Theme.dimText)
                }

                if !store.spotifyConnected {
                    Card {
                        HStack(spacing: 12) {
                            SpotifyMark(size: 28)
                            Text("Waiting for Spotify — once it's connected in Settings, every Auto playlist builds itself. Preview works now.")
                                .foregroundStyle(Theme.dimText)
                        }
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 360), spacing: 16)], spacing: 16) {
                    ForEach(store.recipes) { r in
                        RecipeCard(recipeID: r.id) { previewing = r }
                    }
                }
            }
            .padding(28)
        }
        .sheet(item: $previewing) { r in
            PreviewSheet(recipe: r).environment(store).frame(minWidth: 640, minHeight: 620)
        }
    }
}

struct RecipeCard: View {
    @Environment(AppStore.self) private var store
    let recipeID: String
    let preview: () -> Void

    var body: some View {
        @Bindable var store = store
        if let i = store.recipes.firstIndex(where: { $0.id == recipeID }) {
            let r = store.recipes[i]
            let isBuilding = store.building.contains(r.id)
            Card(padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Image(systemName: r.kind.symbol).font(.title2).foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(Theme.brand, in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.name).font(.title3.bold())
                            Text(r.lastRun.map { "Built \($0.ago)" } ?? (r.auto ? "Builds automatically" : "Manual")).font(.caption).foregroundStyle(Theme.dimText)
                        }
                        Spacer()
                        if let u = r.playlistURL {
                            Link(destination: u) { HStack(spacing: 4) { SpotifyMark(size: 16); Text("Open").font(.caption.bold()) } }
                                .foregroundStyle(Theme.spotify)
                        }
                    }
                    Text(r.kind.blurb).font(.callout).foregroundStyle(Theme.dimText).fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 14) {
                        Stepper("\(r.size) tracks", value: $store.recipes[i].size, in: 10...200, step: 10)
                            .onChange(of: r.size) { store.saveRecipes() }
                        Picker("", selection: $store.recipes[i].mode) { ForEach(SyncMode.allCases) { Text($0.label).tag($0) } }
                            .labelsHidden().frame(width: 170)
                            .onChange(of: r.mode) { store.saveRecipes() }
                    }
                    .font(.callout)
                    HStack(spacing: 14) {
                        Toggle("Auto-build", isOn: $store.recipes[i].auto).onChange(of: r.auto) { store.saveRecipes() }
                        Toggle("Public", isOn: $store.recipes[i].isPublic).onChange(of: r.isPublic) { store.saveRecipes() }
                            .help("Applies when the playlist is first created")
                    }
                    .toggleStyle(.switch).controlSize(.small)

                    if !r.lastSummary.isEmpty {
                        Text(r.lastSummary).font(.caption)
                            .foregroundStyle(r.lastSummary.hasPrefix("Failed") ? Theme.lastfm : Theme.spotify)
                    }

                    HStack {
                        Button("Preview", action: preview)
                        if r.kind == .spotlight {
                            Button(role: .destructive) {
                                store.recipes.removeAll { $0.id == r.id }; store.saveRecipes()
                            } label: { Image(systemName: "trash") }
                        }
                        Spacer()
                        Button { Task { await store.build(r.id) } } label: {
                            if isBuilding { ProgressView().controlSize(.small).padding(.horizontal, 18) }
                            else { Label("Rebuild now", systemImage: "wand.and.stars") }
                        }
                        .buttonStyle(.borderedProminent).tint(Theme.spotify)
                        .disabled(isBuilding || !store.spotifyConnected)
                    }
                }
            }
        }
    }
}

struct PreviewSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe

    var body: some View {
        let cs = store.preview(recipe)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading) {
                    Text(recipe.name).font(.title2.bold())
                    Text("\(cs.count) picks from Last.fm · matched to Spotify when built").font(.caption).foregroundStyle(Theme.dimText)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(20)
            .background(Theme.brand.opacity(0.35))
            List(Array(cs.enumerated()), id: \.offset) { i, c in
                HStack(spacing: 12) {
                    Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(Theme.dimText).frame(width: 26, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.title).font(.callout.bold()).lineLimit(1)
                        Text(c.artist).font(.caption).foregroundStyle(Theme.dimText)
                    }
                    Spacer()
                    Chip(text: c.reason, color: Theme.accent)
                    Text(c.neighbours.prefix(3).joined(separator: ", ") + (c.neighbours.count > 3 ? " +\(c.neighbours.count - 3)" : ""))
                        .font(.caption).foregroundStyle(Theme.dimText).frame(width: 170, alignment: .trailing).lineLimit(1)
                }
            }
            .scrollContentBackground(.hidden)
        }
        .background(Theme.bg)
    }
}
