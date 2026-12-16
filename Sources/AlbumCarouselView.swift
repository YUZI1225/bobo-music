import SwiftUI

struct AlbumCarouselView: View {
    let albums: [NeteaseAlbum]
    @EnvironmentObject var store: AppStore
    @State private var index = 0

    private let card: CGFloat = 230

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(visibleIndices, id: \.self) { i in
                    let offset = i - index
                    AlbumCardView(album: albums[i])
                        .frame(width: card, height: card)
                        .scaleEffect(scale(offset))
                        .rotation3DEffect(
                            .degrees(rotation(offset)),
                            axis: (x: 0, y: 1, z: 0),
                            perspective: 0.45
                        )
                        .offset(x: xOffset(offset, width: geo.size.width))
                        .zIndex(Double(20 - abs(offset)))
                        .onTapGesture {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
                                if offset == 0 {
                                    playCurrent()
                                } else {
                                    index = i
                                }
                            }
                        }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 20)
                    .onEnded { value in
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
                            if value.translation.width < -50 {
                                index = min(index + 1, albums.count - 1)
                            } else if value.translation.width > 50 {
                                index = max(index - 1, 0)
                            }
                        }
                    }
            )
        }
        .onChange(of: albums.count) { count in
            if index >= count { index = 0 }
        }
    }

    private var visibleIndices: [Int] {
        guard !albums.isEmpty else { return [] }
        let lo = max(0, index - 2)
        let hi = min(albums.count - 1, index + 2)
        return Array(lo...hi)
    }

    private func scale(_ offset: Int) -> CGFloat {
        max(0.7, 1.0 - CGFloat(abs(offset)) * 0.12)
    }

    private func rotation(_ offset: Int) -> Double {
        Double(max(-2, min(2, offset))) * 38.0
    }

    private func xOffset(_ offset: Int, width: CGFloat) -> CGFloat {
        let step = min(width * 0.34, 150)
        return CGFloat(offset) * step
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

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: URL(string: album.coverUrl)) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    ZStack {
                        Color.white.opacity(0.08)
                        Image(systemName: "music.note")
                            .font(.system(size: 54))
                            .foregroundColor(.white.opacity(0.25))
                    }
                }
            }
            .frame(width: 230, height: 230)
            .clipped()

            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                .frame(width: 230, height: 230)

            VStack(alignment: .leading, spacing: 2) {
                Text(album.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(album.artist)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.75))
                    .lineLimit(1)
            }
            .padding(10)
        }
        .frame(width: 230, height: 230)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.55), radius: 18, x: 0, y: 10)
    }
}
