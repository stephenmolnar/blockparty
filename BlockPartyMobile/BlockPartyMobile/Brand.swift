import SwiftUI

/// Spotify attribution mark (brand green disc + sound waves).
struct SpotifyMark: View {
    var size: CGFloat = 16
    var body: some View {
        Circle().fill(Theme.spotify).frame(width: size, height: size)
            .overlay(Image(systemName: "dot.radiowaves.right").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.black))
    }
}

struct AppleMusicMark: View {
    var size: CGFloat = 16
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(LinearGradient(colors: [Color(hex: "FA5C70"), Color(hex: "FB233B")], startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(Image(systemName: "music.note").font(.system(size: size * 0.55, weight: .bold)).foregroundStyle(.white))
    }
}

extension Neighbour {
    var profileURL: URL { URL(string: user.url.isEmpty ? "https://www.last.fm/user/\(user.name)" : user.url)! }
}
