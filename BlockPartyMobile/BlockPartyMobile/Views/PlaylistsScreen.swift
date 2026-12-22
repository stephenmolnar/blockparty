import SwiftUI

struct PlaylistsScreen: View {
    @Environment(AppStore.self) private var store
    @State private var preview: Recipe?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text("Building into").font(.caption).foregroundStyle(Theme.dimText)
                    if store.spotifyActive { SpotifyMark(size: 16); Text("Spotify").font(.caption.bold()) }
                    if store.appleMusicActive { AppleMusicMark(size: 16); Text("Apple Music").font(.caption.bold()) }
                    if !store.hasDestination { Text("nothing yet — connect a service in Settings").font(.caption).foregroundStyle(Theme.warning) }
                    Spacer()
                }
                ForEach(store.recipes) { r in RecipeCard(recipe: r) { preview = r } }
            }
            .padding(16)
        }
        .background(Theme.bg)
        .navigationTitle("Playlists")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await store.buildAll() } } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                    .disabled(!store.hasDestination)
            }
        }
        .sheet(item: $preview) { r in PreviewSheet(recipe: r).environment(store).presentationDetents([.medium, .large]) }
    }
}

struct RecipeCard: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openURL) private var openURL
    let recipe: Recipe
    let onPreview: () -> Void

    var body: some View {
        let building = store.building.contains(recipe.id)
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: recipe.kind.symbol).font(.title3).foregroundStyle(.white)
                        .frame(width: 40, height: 40).background(Theme.brand, in: RoundedRectangle(cornerRadius: 11))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recipe.name).font(.headline)
                        Text("\(recipe.size) tracks · \(recipe.mode == .replace ? "refreshes" : "grows")\(recipe.lastRun.map { " · built \($0.ago)" } ?? "")")
                            .font(.caption).foregroundStyle(Theme.dimText)
                    }
                    Spacer()
                    Toggle("Auto", isOn: Binding(get: { recipe.auto }, set: { v in
                        if let i = store.recipes.firstIndex(where: { $0.id == recipe.id }) { store.recipes[i].auto = v; store.saveRecipes() }
                    })).labelsHidden().tint(Theme.spotify)
                }
                Text(recipe.kind.blurb).font(.callout).foregroundStyle(Theme.dimText).fixedSize(horizontal: false, vertical: true)
                if !recipe.lastSummary.isEmpty {
                    Text(recipe.lastSummary).font(.caption).foregroundStyle(recipe.lastSummary.contains("failed") ? Theme.warning : Theme.spotify)
                }
                HStack(spacing: 10) {
                    Button { Task { await store.build(recipe.id) } } label: {
                        HStack { if building { ProgressView().controlSize(.small) }; Text(building ? "Building…" : "Rebuild now").bold() }
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                    .disabled(building || !store.hasDestination)
                    Button("Preview", action: onPreview).buttonStyle(.bordered)
                    Spacer()
                    if let u = recipe.playlistURL {
                        Button { openURL(u) } label: { SpotifyMark(size: 26) }
                    }
                    if recipe.appleMusicID != nil {
                        Button { openURL(URL(string: "music://")!) } label: { AppleMusicMark(size: 26) }
                    }
                }
            }
        }
    }
}

struct PreviewSheet: View {
    @Environment(AppStore.self) private var store
    let recipe: Recipe
    var body: some View {
        let cands = store.preview(recipe)
        NavigationStack {
            List(Array(cands.enumerated()), id: \.offset) { i, c in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(i + 1). \(c.title)").font(.callout.weight(.semibold))
                    Text(c.artist).font(.caption).foregroundStyle(Theme.dimText)
                    Text("\(c.reason) · \(c.neighbours.prefix(3).joined(separator: ", "))").font(.caption2).foregroundStyle(Theme.accent)
                }
                .listRowBackground(Theme.cardBg)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle(recipe.name)
            .navigationBarTitleDisplayMode(.inline)
            .overlay { if cands.isEmpty { ContentUnavailableView("No tracks yet", systemImage: "music.note", description: Text("The block is still loading.")) } }
        }
    }
}
