import SwiftUI

struct TrackRow: View {
    let index: Int
    let t: LFTrack
    var showPlays = false
    var body: some View {
        HStack(spacing: 12) {
            Text("\(index)").font(.caption.monospacedDigit()).foregroundStyle(Theme.dimText).frame(width: 24, alignment: .trailing)
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Theme.surfaceBg)
                if let u = URL(string: t.image), !t.image.isEmpty {
                    AsyncImage(url: u) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    Image(systemName: "music.note").foregroundStyle(Theme.dimText)
                }
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.name).font(.callout.weight(.semibold)).lineLimit(1)
                Text(t.artist).font(.caption).foregroundStyle(Theme.dimText).lineLimit(1)
            }
            Spacer()
            if t.nowPlaying { Equalizer() }
            if showPlays { Text("\(t.playcount) plays").font(.caption.monospacedDigit()).foregroundStyle(Theme.dimText) }
            if let d = t.date { Text(d.ago).font(.caption).foregroundStyle(Theme.dimText) }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x + z.width > w, x > 0 { x = 0; y += row + spacing; row = 0 }
            x += z.width + spacing; row = max(row, z.height)
        }
        return CGSize(width: w, height: y + row)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, row: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x + z.width > b.maxX, x > b.minX { x = b.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += z.width + spacing; row = max(row, z.height)
        }
    }
}
