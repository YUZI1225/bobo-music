import SwiftUI

struct AlbumCarouselView: View {
    let albums: [NeteaseAlbum]
    @EnvironmentObject var store: AppStore
    @State private var index = 0
    @State private var scrollPos: CGFloat = 0
    @State private var prefetchedURLs: [Int: URL] = [:] // songId → play URL

    private let cardW: CGFloat = 280
    private let cardH: CGFloat = 370
    private let step:  CGFloat = 100

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(visibleIndices, id: \.self) { i in
                    let frac = CGFloat(i) - scrollPos
                    let isNowPlaying = store.currentSong?.albumId == albums[i].id

                    ZStack(alignment: .bottom) {
                        AlbumCardView(album: albums[i], width: cardW, height: cardH)

                        // Overlay fades in as card nears center
                        if abs(frac) < 1.0 {
                            let op = Double(max(0, 1.0 - abs(frac)))

                            LinearGradient(
                                colors: [.clear, .black.opacity(0.80)],
                                startPoint: UnitPoint(x: 0.5, y: 0.55),
                                endPoint: .bottom
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .frame(width: cardW, height: cardH)
                            .opacity(op)

                            VStack(spacing: 5) {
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
                                    .shadow(radius: 3)
                                Text(albums[i].artist)
                                    .font(.system(size: 12))
                                    .foregroundColor(.white.opacity(0.70))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 14)
                            .padding(.bottom, 18)
                            .frame(width: cardW, alignment: .bottom)
                            .opacity(op)
                        }
                    }
                    .scaleEffect(continuousScale(frac))
                    .rotation3DEffect(
                        .degrees(continuousRotation(frac)),
                        axis: (x: 0, y: 1, z: 0),
                        perspective: 0.35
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
                        let raw = CGFloat(index) - v.translation.width / step
                        scrollPos = max(-0.3, min(CGFloat(albums.count - 1) + 0.3, raw))
                    }
                    .onEnded { v in
                        var target = Int(scrollPos.rounded())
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
        .onChange(of: index) { i in
            prefetchImages(around: i)
            prefetchPlayURL(at: i)
        }
        .onChange(of: store.currentSong?.albumId) { albumId in
            guard let albumId = albumId,
                  let i = albums.firstIndex(where: { $0.id == albumId }),
                  i != index else { return }
            withAnimation(.interactiveSpring(response: 0.4, dampingFraction: 0.82)) {
                index = i
                scrollPos = CGFloat(i)
            }
        }
        .onAppear {
            prefetchImages(around: 0)
            prefetchPlayURL(at: 0)
        }
    }

    // MARK: - Indices

    private var visibleIndices: [Int] {
        guard !albums.isEmpty else { return [] }
        let lo = max(0, Int(floor(scrollPos)) - 4)
        let hi = min(albums.count - 1, Int(ceil(scrollPos)) + 4)
        return Array(lo...hi)
    }

    // MARK: - Transforms

    private func continuousScale(_ frac: CGFloat) -> CGFloat {
        max(0.92, 1.0 - abs(frac) * 0.025)
    }

    /// Cards lean INWARD toward center (like books toppled toward the shelf spine).
    /// Left cards (frac < 0) get positive rotation → right edge forward → lean right.
    /// Right cards (frac > 0) get negative rotation → left edge forward → lean left.
    private func continuousRotation(_ frac: CGFloat) -> Double {
        -atan(Double(frac) * 1.8) * (180.0 / .pi)
    }

    // MARK: - Pre-fetch

    private func prefetchImages(around i: Int) {
        let lo = max(0, i - 4)
        let hi = min(albums.count - 1, i + 4)
        guard lo <= hi else { return }
        for idx in lo...hi {
            guard let url = URL(string: albums[idx].coverUrl) else { continue }
            URLSession.shared.dataTask(with: url).resume()
        }
    }

    private func prefetchPlayURL(at i: Int) {
        guard i < albums.count else { return }
        let album = albums[i]
        guard let song = store.songsForAlbum(id: album.id).first,
              prefetchedURLs[song.id] == nil else { return }
        let songId = song.id
        Task {
            if let url = try? await NeteaseAPI.shared.fetchSongURL(id: songId) {
                await MainActor.run {
                    prefetchedURLs[songId] = url
                    // Start silent pre-buffer so playback is instant
                    AudioPlayer.shared.preload(url: url)
                }
            }
        }
    }

    // MARK: - Playback

    private func playCurrent() {
        guard index < albums.count else { return }
        let album = albums[index]
        guard let song = store.songsForAlbum(id: album.id).first else { return }
        store.currentSong = song
        Task {
            do {
                if let cached = prefetchedURLs[song.id] {
                    // AudioPlayer already has this buffered — instant start
                    await MainActor.run { AudioPlayer.shared.play(url: cached) }
                    return
                }
                if let url = try await NeteaseAPI.shared.fetchSongURL(id: song.id) {
                    await MainActor.run {
                        prefetchedURLs[song.id] = url
                        AudioPlayer.shared.play(url: url)
                    }
                }
            } catch {
                await MainActor.run { store.errorText = "播放失败：\(error.localizedDescription)" }
            }
        }
    }
}

// MARK: - Card View

struct AlbumCardView: View {
    let album: NeteaseAlbum
    var width: CGFloat = 280
    var height: CGFloat = 370

    var body: some View {
        ZStack {
            AsyncImage(url: URL(string: album.coverUrl)) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                        .frame(width: width, height: width)
                        .clipped()
                        .frame(width: width, height: height, alignment: .top)
                case .failure:
                    ZStack {
                        Color(white: 0.1)
                        Image(systemName: "music.note")
                            .font(.system(size: 46))
                            .foregroundColor(.white.opacity(0.18))
                    }
                    .frame(width: width, height: height)
                @unknown default:
                    ZStack {
                        Color(white: 0.08)
                        ProgressView()
                            .tint(.white.opacity(0.25))
                    }
                    .frame(width: width, height: height)
                }
            }
            // Dark fade covering the bottom text area
            LinearGradient(
                colors: [.clear, Color.black.opacity(0.88)],
                startPoint: UnitPoint(x: 0.5, y: width / height - 0.08),
                endPoint: .bottom
            )
            .frame(width: width, height: height)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.75), radius: 24, x: 0, y: 16)
    }
}
