import SwiftUI

struct AlbumCarouselView: View {
    let albums: [NeteaseAlbum]
    @EnvironmentObject var store: AppStore
    @State private var index = 0

    private let card: CGFloat = 290

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(visibleIndices, id: \.self) { i in
                    let offset = i - index
                    AlbumCardView(album: albums[i], size: card)
                        .scaleEffect(scale(offset))
                        .rotation3DEffect(
                            .degrees(rotation(offset)),
                            axis: (x: 0, y: 1, z: 0),
                            perspective: 0.4
                        )
                        .offset(x: xOffset(offset, width: geo.size.width))
                        .zIndex(Double(20 - abs(offset)))
                        .onTapGesture {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
                                if offset == 0 { playCurrent() }
                                else { index = i }
                            }
                        }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 20)
                    .onEnded { v in
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
                            if v.translation.width < -50 { index = min(index + 1, albums.count - 1) }
                            else if v.translation.width > 50 { index = max(index - 1, 0) }
                        }
                    }
            )
        }
        .onChange(of: albums.count) { n in if index >= n { index = 0 } }
    }

    private var visibleIndices: [Int] {
        guard !albums.isEmpty else { return [] }
        return Array(max(0, index - 3) ... min(albums.count - 1, index + 3))
    }

    // scale: center full size, sides shrink gently
    private func scale(_ offset: Int) -> CGFloat {
        let s: [CGFloat] = [1.0, 0.95, 0.90, 0.86]
        return s[min(abs(offset), 3)]
    }

    // rotation: 55° for ±1, 68° for ±2, 76° for ±3
    private func rotation(_ offset: Int) -> Double {
        let a: [Double] = [0, 55, 68, 76]
        let i = min(abs(offset), 3)
        return Double(offset >= 0 ? 1 : -1) * a[i]
    }

    // step ~140 pt: ±1 cards peek out clearly, ±2 cards barely visible at edges
    private func xOffset(_ offset: Int, width: CGFloat) -> CGFloat {
        CGFloat(offset) * min(width * 0.33, 142)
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
