import SwiftUI
import UIKit

// MARK: - 封面缓存

final class CoverCache {
    static let shared = CoverCache()
    private let store = NSCache<NSString, UIImage>()
    private init() {
        store.totalCostLimit = 160 * 1024 * 1024
        URLCache.shared.memoryCapacity = 64 * 1024 * 1024
        URLCache.shared.diskCapacity = 300 * 1024 * 1024
    }
    func cached(_ key: String) -> UIImage? { store.object(forKey: key as NSString) }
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

// MARK: - 封面组件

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
        .task(id: key) { image = await CoverCache.shared.load(key) }
    }
}

// MARK: - Coverflow 封面墙

struct AlbumCarouselView: View {
    let albums: [NeteaseAlbum]
    @EnvironmentObject private var store: AppStore

    @State private var pos:          CGFloat = 0   // 分数索引
    @State private var center:       Int     = 0   // pos 四舍五入
    @State private var isDragging:   Bool    = false
    @State private var dragStartPos: CGFloat = 0

    // 布局常量
    private let cardSize:     CGFloat = 240   // 正方形封面边长
    private let reflectH:     CGFloat = 108   // 倒影高度
    private let reflectGap:   CGFloat = 6     // 封面与倒影间距
    private let spacing:      CGFloat = 88    // 相邻卡片 X 间距
    private let anglePerUnit: Double  = 54    // 每单位 Y 旋转角度（度）
    private let maxAngle:     Double  = 66    // 最大旋转角度
    private let ptPerUnit:    CGFloat = 68    // 拖动像素 / 一个专辑步

    // 轴心归一化 Y（以主封面中心为旋转轴）
    private var pivotY: CGFloat {
        (cardSize / 2) / (cardSize + reflectGap + reflectH)
    }

    var body: some View {
        if albums.isEmpty {
            Color.clear
        } else {
            GeometryReader { geo in
                ZStack {
                    ForEach(visibleRange, id: \.self) { i in
                        cardView(i: i, geo: geo)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(dragGesture)
            }
            .clipped()
            .onAppear { syncPos() }
            .onChange(of: store.currentSong?.albumId) { newId in
                guard let newId,
                      let idx = albums.firstIndex(where: { $0.id == newId }),
                      idx != center else { return }
                animateTo(idx)
            }
        }
    }

    private var visibleRange: ClosedRange<Int> {
        let lo = max(0, center - 5)
        let hi = min(albums.count - 1, center + 5)
        return lo...max(lo, hi)
    }

    // MARK: 单张卡片（主封面 + 倒影）

    @ViewBuilder
    private func cardView(i: Int, geo: GeometryProxy) -> some View {
        let frac     = CGFloat(i) - pos
        let af       = abs(Double(frac))
        // 右边卡片向左倾（负角），左边向右倾（正角）
        let angle    = Angle(degrees: min(af * anglePerUnit, maxAngle) * (frac > 0 ? -1 : 1))
        let xPos     = geo.size.width  / 2 + frac * spacing
        let totalH   = cardSize + reflectGap + reflectH
        let yPos     = geo.size.height / 2 - totalH * 0.08  // 略高留倒影空间
        let scale    = CGFloat(max(0.76, 1.0 - af * 0.1))
        let dim      = CGFloat(min(0.6, af * 0.3))
        let isNear   = af < 0.5

        ZStack(alignment: .top) {
            // ── 主封面 ──
            Cover(key: albums[i].coverUrl)
                .frame(width: cardSize, height: cardSize)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.black.opacity(dim))
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(isNear ? 0.55 : 0.2),
                        radius: isNear ? 20 : 8,
                        y:      isNear ?  8 : 3)

            // ── 倒影 ──
            Cover(key: albums[i].coverUrl)
                .frame(width: cardSize, height: cardSize)
                .scaleEffect(y: -1)                 // 垂直镜像
                .frame(height: reflectH, alignment: .top)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .opacity(0.38)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0.0),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint:   .bottom
                    )
                }
                .padding(.top, cardSize + reflectGap)
                .allowsHitTesting(false)
        }
        .frame(width: cardSize, height: totalH)
        // 以主封面中心为旋转轴
        .rotation3DEffect(angle,
                          axis: (x: 0, y: 1, z: 0),
                          anchor: UnitPoint(x: 0.5, y: pivotY),
                          perspective: 0.001)
        .scaleEffect(scale)
        .position(x: xPos, y: yPos)
        .zIndex(Double(100) - af * 10)
        .contentShape(Rectangle().size(CGSize(width: cardSize, height: cardSize)))
        .onTapGesture {
            if isNear {
                if let song = store.songsForAlbum(id: albums[i].id).first {
                    store.play(song)
                }
            } else {
                animateTo(i)
            }
        }
    }

    // MARK: 拖动手势（无音效无触感）

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                if !isDragging {
                    isDragging   = true
                    dragStartPos = pos
                }
                let raw    = dragStartPos - v.translation.width / ptPerUnit
                let newPos = max(0, min(CGFloat(albums.count - 1), raw))
                let newCenter = Int(newPos.rounded())
                if newCenter != center {
                    center = newCenter
                    prefetch(around: center)
                }
                pos = newPos
            }
            .onEnded { v in
                isDragging = false
                let velocity = -v.velocity.width / (ptPerUnit * 2.5)
                let raw      = pos + velocity
                let snapped  = min(max(Int(raw.rounded()), 0), albums.count - 1)
                withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
                    pos    = CGFloat(snapped)
                    center = snapped
                }
                prefetch(around: snapped)
            }
    }

    // MARK: 辅助

    private func animateTo(_ idx: Int) {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
            pos    = CGFloat(idx)
            center = idx
        }
        prefetch(around: idx)
    }

    private func syncPos() {
        let idx: Int
        if let cur = store.currentSong,
           let i = albums.firstIndex(where: { $0.id == cur.albumId }) {
            idx = i
        } else {
            idx = 0
        }
        pos    = CGFloat(idx)
        center = idx
        prefetch(around: idx)
    }

    private func prefetch(around i: Int) {
        guard albums.indices.contains(i) else { return }
        let lo = max(0, i - 5)
        let hi = min(albums.count - 1, i + 5)
        CoverCache.shared.warm((lo...hi).map { albums[$0].coverUrl })
        var ids: [Int] = []
        for idx in [i - 1, i, i + 1] where albums.indices.contains(idx) {
            ids.append(contentsOf: store.songsForAlbum(id: albums[idx].id)
                .prefix(3).map(\.id))
        }
        Task { await AudioPlayer.shared.warmAddress(ids) }
    }
}
