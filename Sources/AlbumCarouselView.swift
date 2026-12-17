import SwiftUI
import UIKit
import ImageIO

private actor Artwork {
    static let shared = Artwork()
    nonisolated static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 160 * 1024 * 1024
        return cache
    }()
    private var jobs: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 48 << 20, diskCapacity: 600 << 20, diskPath: "covers")
        config.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: config)
    }()
    func load(_ key: String) async -> UIImage? {
        if let image = Self.images.object(forKey: key as NSString) { return image }
        if let job = jobs[key] { return await job.value }
        guard let url = URL(string: key) else { return nil }
        let job = Task.detached(priority: .utility) { [session] () -> UIImage? in
            let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
            guard let (data, response) = try? await session.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 640,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }
        jobs[key] = job
        let image = await job.value
        jobs[key] = nil
        if let image {
            Self.images.setObject(image, forKey: key as NSString,
                                  cost: Int(image.size.width * image.size.height) * 4)
        }
        return image
    }
}

struct Cover: View {
    let key: String
    @State private var loaded: (String, UIImage)?
    var body: some View {
        Color(white: 0.09).overlay {
            let img: UIImage? = loaded?.0 == key ? loaded?.1 : Artwork.images.object(forKey: key as NSString)
            if let image = img {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }.clipped().task(id: key) {
            let image = await Artwork.shared.load(key)
            if !Task.isCancelled, let image { loaded = (key, image) }
        }
    }
}

struct AlbumCarouselView: View {
    let albums: [NeteaseAlbum]
    @EnvironmentObject var store: AppStore
    @State private var position: CGFloat = 0
    @State private var origin: CGFloat?
    @State private var feedback = UISelectionFeedbackGenerator()
    @State private var lastTick = 0.0
    @State private var request = UUID()
    private let strideWidth: CGFloat = 38
    private var center: Int { max(0, min(albums.count - 1, Int(position.rounded()))) }
    private func clamp(_ p: CGFloat) -> CGFloat { max(0, min(CGFloat(albums.count - 1), p)) }
    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastTick > 0.045 else { return }
        lastTick = now; feedback.selectionChanged(); feedback.prepare()
    }
    private func settle(_ i: Int) {
        if i != center { tick() }
        withAnimation(.interactiveSpring(response: 0.34, dampingFraction: 0.9)) {
            position = clamp(CGFloat(i))
        }
    }
    private var drag: some Gesture {
        DragGesture(minimumDistance: 4).onChanged { value in
            if origin == nil { origin = position; feedback.prepare() }
            let next = clamp((origin ?? position) - value.translation.width / strideWidth)
            if Int(next.rounded()) != center { tick() }
            position = next
        }.onEnded { value in
            let extra = (value.predictedEndTranslation.width - value.translation.width) * 0.8 / strideWidth
            origin = nil
            settle(Int(clamp(position - min(18, max(-18, extra))).rounded()))
        }
    }
    var body: some View {
        GeometryReader { geo in
            let size = min(300, geo.size.width * 0.68, geo.size.height * 0.92)
            let first = max(0, center - 10), end = min(albums.count, center + 11)
            ZStack { ForEach(first..<end, id: \.self) { i in card(i, size: size) } }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(drag)
        }
        .onAppear {
            alignPlayback()
            AudioPlayer.shared.onTrackEnded = { playNextAfterEnd() }
        }
        .onDisappear {
            request = UUID()
            AudioPlayer.shared.clearPreload()
            AudioPlayer.shared.onTrackEnded = nil
        }
        .onChange(of: store.currentSong?.albumId) { _ in alignPlayback() }
        .onChange(of: albums.count) { _ in position = clamp(position); origin = nil }
        .task(id: center) { await warmImages(center) }
        .task(id: origin == nil ? center : -1) {
            guard origin == nil else { return }
            let i = center
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            for delta in [0, 1, -1, 2, -2, 3, -3, 4, -4, 5, -5] {
                let j = i + delta
                guard !Task.isCancelled else { return }
                guard albums.indices.contains(j),
                      let song = store.songsForAlbum(id: albums[j].id).first else { continue }
                let url = try? await AudioPlayer.shared.address(song.id)
                if delta == 0, !Task.isCancelled, let url, song.id != store.currentSong?.id {
                    AudioPlayer.shared.preload(url: url)
                }
            }
        }
    }
    private func card(_ i: Int, size: CGFloat) -> some View {
        let album = albums[i], d = CGFloat(i) - position, distance = abs(d)
        let offset = min(distance, 1) * size * 0.61 + max(0, distance - 1) * size * 0.23
        return Cover(key: album.coverUrl).frame(width: size, height: size)
            .overlay(alignment: .bottom) {
                VStack {
                    Text(store.currentSong?.albumId == album.id
                         ? (store.currentSong?.name ?? album.name)
                         : album.name).bold()
                    Text(album.artist).font(.caption)
                }
                .lineLimit(1).padding(8).frame(maxWidth: .infinity)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.8)],
                                           startPoint: .top, endPoint: .bottom))
                .opacity(Double(max(0, 1 - distance * 2)))
            }
            .scaleEffect(1 - 0.08 * min(1, distance))
            .rotation3DEffect(
                .degrees(-Double(min(1, distance)) * (d < 0 ? -70 : 70)),
                axis: (x: 0, y: 1, z: 0), perspective: 0.22)
            .offset(x: d < 0 ? -offset : offset)
            .zIndex(-Double(distance))
            .onTapGesture { if i == center { play(i) } else { settle(i) } }
    }
    private func alignPlayback() {
        guard let id = store.currentSong?.albumId,
              let i = albums.firstIndex(where: { $0.id == id }) else { return }
        if center != i { position = CGFloat(i) }
    }
    private func warmImages(_ i: Int) async {
        for radius in 0...32 {
            guard !Task.isCancelled else { return }
            let keys = Set([i + radius, i - radius]
                .filter { albums.indices.contains($0) }
                .map { albums[$0].coverUrl })
            await withTaskGroup(of: Void.self) { group in
                for key in keys { group.addTask { _ = await Artwork.shared.load(key) } }
            }
        }
    }
    private func play(_ i: Int) {
        guard let song = store.songsForAlbum(id: albums[i].id).first else { return }
        start(song)
    }
    private func playNextAfterEnd() {
        guard let current = store.currentSong,
              let index = store.songs.firstIndex(where: { $0.id == current.id }),
              !store.songs.isEmpty else { return }
        start(store.songs[(index + 1) % store.songs.count])
    }
    private func start(_ song: NeteaseSong) {
        let token = UUID(); request = token
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        store.errorText = ""
        store.currentSong = song
        Task { @MainActor in
            let url = try? await AudioPlayer.shared.address(song.id)
            guard token == request else { return }
            guard let url else { store.errorText = "暂时无法播放这首歌"; return }
            AudioPlayer.shared.play(url: url)
        }
    }
}
