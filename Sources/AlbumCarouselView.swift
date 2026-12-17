import SwiftUI
import UIKit

// MARK: - 封面缓存（解码后的 UIImage，命中即无加载等待）

final class CoverCache {
    static let shared = CoverCache()

    private let store = NSCache<NSString, UIImage>()

    private init() {
        store.totalCostLimit = 160 * 1024 * 1024
        URLCache.shared.memoryCapacity = 64 * 1024 * 1024
        URLCache.shared.diskCapacity = 300 * 1024 * 1024
    }

    func cached(_ key: String) -> UIImage? {
        store.object(forKey: key as NSString)
    }

    func load(_ key: String) async -> UIImage? {
        if let img = cached(key) { return img }
        guard let url = URL(string: key) else { return nil }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let img = UIImage(data: data) else { return nil }
        store.setObject(img, forKey: key as NSString, cost: data.count)
        return img
    }

    func warm(_ keys: [String]) {
        for k in keys where cached(k) == nil {
            Task { _ = await load(k) }
        }
    }
}

// MARK: - 封面视图

struct Cover: View {
    let key: String
    var placeholderTint: Color = .white.opacity(0.5)

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Color(white: 0.13))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 40, weight: .light))
                    .foregroundColor(placeholderTint)
            }
        }
        .task(id: key) {
            image = await CoverCache.shared.load(key)
        }
    }
}

// MARK: - 3D 书架封面墙

struct AlbumCarouselView: View {
    let albums: [NeteaseAlbum]

    @EnvironmentObject private var store: AppStore
    @State private var center = 0
    @State private var dragPos: CGFloat = 0
    @State private var isDragging = false

    private let ptPerCard: CGFloat = 84
    private let stepX: CGFloat = 78
    private let cardW: CGFloat = 248
    private let cardH: CGFloat = 338
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    private let selection = UISelectionFeedbackGenerator()

    private var pos: CGFloat { isDragging ? dragPos : CGFloat(center) }

    private var visible: ClosedRange<Int> {
        guard !albums.isEmpty else { return 0...0 }
        let lo = max(0, Int(floor(pos)) - 3)
        let hi = min(albums.count - 1, Int(ceil(pos)) + 3)
        return lo...max(lo, hi)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if !albums.isEmpty {
                    ForEach(visible, id: \.self) { i in
                        card(at: i, in: geo)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(drag)
        }
        .clipped()
        .onAppear {
            if let cur = store.currentSong,
               let idx = albums.firstIndex(where: { $0.id == cur.albumId }) {
                center = idx
            }
            prefetch(around: center)
        }
        .onChange(of: center) { _ in prefetch(around: center) }
        .onChange(of: store.currentSong?.albumId) { newId in
            guard let newId,
                  let idx = albums.firstIndex(where: { $0.id == newId }),
                  idx != center else { return }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
                center = idx
            }
            selection.selectionChanged()
        }
    }

    // MARK: 卡片

    @ViewBuilder
    private func card(at i: Int, in geo: GeometryProxy) -> some View {
        let frac      = CGFloat(i) - pos
        let angle     = -atan(frac * 1.9) * 180 / .pi
        let scale     = max(0.5, 1 - abs(frac) * 0.16)
        let alpha     = max(0.2, 1 - max(0, abs(frac) - 1) * 0.32)
        let centered  = max(0, 1 - abs(frac))
        let album     = albums[i]
        let isNowPlaying = store.currentSong?.albumId == album.id

        Cover(key: album.coverUrl)
            .frame(width: cardW, height: cardH)
            .cornerRadius(10)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.72)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 132)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 3) {
                    Text(album.name)
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(album.artist)
                        .font(.caption)
                        .opacity(0.85)
                        .lineLimit(1)
                    if isNowPlaying {
                        Label("正在播放", systemImage: "waveform")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.22)))
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 18)
                .opacity(Double(centered))
                .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(Double(centered) * 0.5), radius: 14, y: 10)
            .scaleEffect(scale)
            .rotation3DEffect(.degrees(Double(angle)), axis: (x: 0, y: 1, z: 0),
                              anchor: .bottom, perspective: 0.5)
            .opacity(Double(alpha))
            .contentShape(Rectangle())
            .onTapGesture {
                if i == center {
                    if let song = store.songsForAlbum(id: album.id).first {
                        store.play(song)
                    }
                } else {
                    selection.selectionChanged()
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                        center = i
                    }
                }
            }
            .position(x: geo.size.width / 2 + frac * stepX,
                      y: geo.size.height / 2)
            .zIndex(Double(1000 - abs(frac)))
    }

    // MARK: 拖动

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in
                if !isDragging {
                    isDragging = true
                    dragPos = CGFloat(center)
                }
                let raw = CGFloat(center) - v.translation.width / ptPerCard
                if Int((raw + 0.5).rounded()) != Int((dragPos + 0.5).rounded()) {
                    feedback.impactOccurred()
                }
                dragPos = raw
            }
            .onEnded { v in
                let raw     = CGFloat(center) - v.translation.width / ptPerCard
                let fling   = CGFloat(v.velocity.width / ptPerCard) * 0.12
                let target  = Int((raw - fling).rounded())
                let clamped = min(max(target, 0), albums.count - 1)
                selection.selectionChanged()
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    center = clamped
                }
                isDragging = false
                dragPos = CGFloat(clamped)
            }
    }

    // MARK: 预取

    private func prefetch(around i: Int) {
        guard albums.indices.contains(i) else { return }
        let lo = max(0, i - 8)
        let hi = min(albums.count - 1, i + 8)
        CoverCache.shared.warm((lo...hi).map { albums[$0].coverUrl })

        var ids: [Int] = []
        for idx in [i - 1, i, i + 1] where albums.indices.contains(idx) {
            ids.append(contentsOf: store.songsForAlbum(id: albums[idx].id)
                .prefix(3).map(\.id))
        }
        Task { await AudioPlayer.shared.warmAddress(ids) }
    }
}
