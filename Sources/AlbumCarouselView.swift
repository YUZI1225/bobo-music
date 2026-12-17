import SwiftUI

struct AlbumCarouselView: View {
    let albums: [NeteaseAlbum]
    @EnvironmentObject var store: AppStore
    @State private var index = 0
    @State private var scrollPos: CGFloat = 0

    private let card: CGFloat = 290
    private let step: CGFloat = 142

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(visibleIndices, id: \.self) { i in
                    let frac = CGFloat(i) - scrollPos
                    let isNowPlaying = store.currentSong?.albumId == albums[i].id

                    ZStack(alignment: .bottom) {
                        AlbumCardView(album: albums[i], size: card)

                        // Overlay: album name + artist, fades as card rotates away
                        if abs(frac) < 1.0 {
                            let overlayOpacity = Double(max(0, 1.0 - abs(frac)))

                            LinearGradient(
                                colors: [.clear, .black.opacity(0.7)],
                                startPoint: UnitPoint(x: 0.5, y: 0.35),
                                endPoint: .bottom
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .frame(width: card, height: card)
                            .opacity(overlayOpacity)

                            VStack(spacing: 4) {
                                if isNowPlaying {
                                    HStack(spacing: 4) {
                                        Image(systemName: "music.note")
                                            .font(.system(size: 9, weight: .bold))
                                        Text("正在播放")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .foregroundColor(.white.opacity(0.95))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.22), in: Capsule())
                                }
                                Text(albums[i].name)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                    .shadow(radius: 4)
                                Text(albums[i].artist)
                                    .font(.system(size: 12))
                                    .foregroundColor(.white.opacity(0.72))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 14)
                            .padding(.bottom, 16)
                            .frame(width: card, alignment: .bottom)
                            .opacity(overlayOpacity)
                        }
                    }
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
                        // Cards track the finger continuously — no withAnimation needed
                        let raw = CGFloat(index) - v.translation.width / step
                        scrollPos = max(-0.3, min(CGFloat(albums.count - 1) + 0.3, raw))
                    }
                    .onEnded { v in
                        // Target = where scrollPos landed (rounded), so multi-card drags work
                        var target = Int(scrollPos.rounded())
                        // Velocity nudge: a fast flick adds one more step
                        let velocity = v.predictedEndTranslation.width - v.translation.width
                        if velocity < -80 { target += 1 }
                        else if velocity > 80 { target -= 1 }
                        target = max(0, min(albums.count - 1, target))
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
        // Auto-scroll to whatever album is now playing
        .onChange(of: store.currentSong?.albumId) { albumId in
            guard let albumId = albumId,
                  let i = albums.firstIndex(where: { $0.id == albumId }),
                  i != index else { return }
            withAnimation(.interactiveSpring(response: 0.4, dampingFraction: 0.82)) {
                index = i
                scrollPos = CGFloat(i)
            }
        }
    }

    private var visibleIndices: [Int] {
        guard !albums.isEmpty else { return [] }
        let lo = max(0, Int(floor(scrollPos)) - 3)
        let hi = min(albums.count - 1, Int(ceil(scrollPos)) + 3)
        return Array(lo...hi)
    }

    private func continuousScale(_ frac: CGFloat) -> CGFloat {
        max(0.86, 1.0 - abs(frac) * 0.05)
    }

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
