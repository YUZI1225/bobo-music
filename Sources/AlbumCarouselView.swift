import SwiftUI

struct AlbumCarouselView: View {
    let albums: [NeteaseAlbum]
    @EnvironmentObject var store: AppStore
    @State private var index = 0
    @State private var scrollPos: CGFloat = 0   // fractional card index

    private let card: CGFloat = 290
    private let step: CGFloat = 142

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(visibleIndices, id: \.self) { i in
                    let frac = CGFloat(i) - scrollPos
                    AlbumCardView(album: albums[i], size: card)
                        .scaleEffect(continuousScale(frac))
                        .rotation3DEffect(
                            .degrees(continuousRotation(frac)),
                            axis: (x: 0, y: 1, z: 0),
                            perspective: 0.4
                        )
                        .offset(x: frac * step)
                        .zIndex(i == index ? 20 : Double(10 - abs(i - index)))
                        .onTapGesture {
                            if abs(frac) < 0.35 {
                                playCurrent()
                            } else {
                                withAnimation(.interactiveSpring(response: 0.3, dampingFraction: 0.8)) {
                                    index = i
                                    scrollPos = CGFloat(i)
                                }
                            }
                        }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { v in
                        // Live-track finger — no withAnimation, runs at full display refresh rate
                        let raw = CGFloat(index) - v.translation.width / step
                        // Allow tiny overscroll at edges for a natural feel
                        scrollPos = max(-0.3, min(CGFloat(albums.count - 1) + 0.3, raw))
                    }
                    .onEnded { v in
                        let velocity = v.predictedEndTranslation.width - v.translation.width
                        var target = index
                        if v.translation.width < -20 || velocity < -80 {
                            target = min(index + 1, albums.count - 1)
                        } else if v.translation.width > 20 || velocity > 80 {
                            target = max(index - 1, 0)
                        }
                        index = target
                        withAnimation(.interactiveSpring(response: 0.3, dampingFraction: 0.82, blendDuration: 0.1)) {
                            scrollPos = CGFloat(target)
                        }
                    }
            )
        }
        .onChange(of: albums.count) { n in
            if index >= n { index = 0; scrollPos = 0 }
        }
    }

    private var visibleIndices: [Int] {
        guard !albums.isEmpty else { return [] }
        let lo = max(0, Int(floor(scrollPos)) - 3)
        let hi = min(albums.count - 1, Int(ceil(scrollPos)) + 3)
        return Array(lo...hi)
    }

    // Continuous scale: 1.0 at center, gently shrinks toward edges
    private func continuousScale(_ frac: CGFloat) -> CGFloat {
        max(0.86, 1.0 - abs(frac) * 0.05)
    }

    // Continuous rotation: proportional to fractional offset, clamped
    private func continuousRotation(_ frac: CGFloat) -> Double {
        max(-76, min(76, Double(frac) * 55.0))
    }

    private func playCurrent() {
        guard index < albums.count else { return }
        let album = albums[index]
        guard let song = store.songsForAlbum(id: album.id).first else { return }
        store.currentSong = song
        Task {
            do {
                if let url = try await NeteaseAPI.shared.fetchSongURL(id: song.id) {
                    await MainActor.run { AudioPlayer.shared.play(url: url) }
                }
            } catch {
                await MainActor.run { store.errorText = "播放失败：\(error.localizedDescription)" }
            }
        }
    }
}

struct AlbumCardView: View {
    let album: NeteaseAlbum
    var size: CGFloat = 290

    var body: some View {
        AsyncImage(url: URL(string: album.coverUrl)) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                ZStack {
                    Color.white.opacity(0.07)
                    Image(systemName: "music.note")
                        .font(.system(size: 52))
                        .foregroundColor(.white.opacity(0.2))
                }
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.75), radius: 28, x: 0, y: 18)
    }
}
