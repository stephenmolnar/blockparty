import SwiftUI

enum Theme {
    static let lastfm    = Color(hex: "D51007")
    static let spotify   = Color(hex: "1DB954")
    static let accent    = Color(hex: "FF4D6D")
    static let bg        = Color(hex: "0E0E10")
    static let panelBg   = Color(hex: "161618")
    static let cardBg    = Color(hex: "1E1E21")
    static let surfaceBg = Color(hex: "0A0A0B")
    static let text      = Color(hex: "F4F4F5")
    static let dimText   = Color(hex: "9A9AA3")
    static let border    = Color.white.opacity(0.08)
    static let warning   = Color(hex: "FFB020")

    static let brand = LinearGradient(colors: [lastfm, Color(hex: "B0127A"), spotify], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let brandH = LinearGradient(colors: [lastfm, Color(hex: "B0127A"), spotify], startPoint: .leading, endPoint: .trailing)

    /// Hue that slides from Last.fm red (weak match) to Spotify green (strong).
    /// Takes a 0…1 closeness relative to the best match on the block.
    static func match(_ s: Double) -> Color {
        let t = min(max(s, 0), 1)
        return Color(hue: 0.0 + 0.40 * t, saturation: 0.85, brightness: 0.92)
    }
}

extension Color {
    init(hex: String) {
        var int: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)).scanHexInt64(&int)
        self.init(red: Double((int >> 16) & 0xFF) / 255, green: Double((int >> 8) & 0xFF) / 255, blue: Double(int & 0xFF) / 255)
    }
}

struct LastfmBadge: View {
    var compact = false
    var body: some View {
        Text("last.fm")
            .font(.system(size: compact ? 10 : 12, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 5 : 7).padding(.vertical, compact ? 1 : 2)
            .background(Theme.lastfm, in: RoundedRectangle(cornerRadius: 4))
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .background(Theme.cardBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.border))
    }
}

struct Avatar: View {
    let url: String
    let name: String
    var size: CGFloat = 56
    var ring: Color? = nil
    var body: some View {
        ZStack {
            Circle().fill(Theme.brand)
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: size * 0.42, weight: .black, design: .rounded)).foregroundStyle(.white)
            if let u = URL(string: url), !url.isEmpty {
                AsyncImage(url: u) { img in img.resizable().scaledToFill() } placeholder: { Color.clear }
                    .clipShape(Circle())
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(ring ?? .clear, lineWidth: 3))
    }
}

struct Equalizer: View {
    var color: Color = Theme.spotify
    @State private var on = false
    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(color)
                    .frame(width: 3, height: on ? [11, 6, 9][i] : [4, 10, 5][i])
                    .animation(.easeInOut(duration: [0.45, 0.35, 0.55][i]).repeatForever(autoreverses: true), value: on)
            }
        }
        .frame(height: 12)
        .onAppear { on = true }
    }
}

struct Chip: View {
    let text: String
    var color: Color = Theme.dimText
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

struct StatTile: View {
    let label: String
    let value: String
    var symbol: String
    var tint: Color = Theme.accent
    var body: some View {
        Card(padding: 14) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title3).foregroundStyle(tint)
                    .frame(width: 36, height: 36).background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(value).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(label).font(.caption).foregroundStyle(Theme.dimText)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

extension Date {
    var ago: String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: self, relativeTo: Date())
    }
}

extension Int {
    var compact: String { formatted(.number.notation(.compactName)) }
}

