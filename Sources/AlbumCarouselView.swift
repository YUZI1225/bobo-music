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

// MARK: - 书架封面墙（Sleeve 风格）

struct AlbumCarouselView: View {
    let albums: [NeteaseAlbum]
    @EnvironmentObject private var store: AppStore

    /// 当前分数索引（0 = 第一张专辑，1.5 = 在第 1、2 张之间）
    @State private var pos:          CGFloat = 0
    /// pos 四舍五入后的整数，用于 visibleRange 和触觉反馈
    @State private var center:       Int     = 0
    @State private var isDragging:   Bool    = false
    @State private var dragStartPos: CGFloat = 0

    @State private var feedbackGen  = UIImpactFeedbackGenerator(style: .medium)
    @State private var selectionGen = UISelectionFeedbackGenerator()

    // 布局常量
    private let selectedW: CGFloat = 220  // 选中专辑宽度（正方形）
    private let stripW:    CGFloat = 54   // 未选中条带宽度
    private let cardH:     CGFloat = 220  // 统一高度
    private let gap:       CGFloat = 8    // 卡片间距
    private let ptPerUnit: CGFloat = 65   // 拖动灵敏度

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
        let lo = max(0, center - 6)
        let hi = min(albums.count - 1, center + 6)
        return lo...max(lo, hi)
    }

    // MARK: 单张卡片

    @ViewBuilder
    private func cardView(i: Int, geo: GeometryProxy) -> some View {
        let frac  = CGFloat(i) - pos
        let af    = abs(frac)
        let w     = itemWidth(frac)
        let xPos  = geo.size.width / 2 + xOffset(frac: frac)
        let isNear = af < 0.5   // 认为是选中状态
        let alpha  = Double(max(CGFloat(0.25), 1 - max(CGFloat(0), af - 0.6) * 0.55))

        Cover(key: albums[i].coverUrl)
            .frame(width: w, height: cardH)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .bottom) {
                if isNear {
                    LinearGradient(colors: [.clear, .black.opacity(0.65)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 90)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .opacity(Double(1 - af * 2))
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                if isNear {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(albums[i].name)
                            .font(.system(size: 14, weight: .bold))
                            .lineLimit(1)
                        Text(albums[i].artist)
                            .font(.caption2)
                            .opacity(0.75)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                    .foregroundColor(.white)
                    .opacity(Double(1 - af * 2))
                }
            }
            .shadow(color: .black.opacity(isNear ? 0.4 : 0.12),
                    radius: isNear ? 14 : 4,
                    y:      isNear ?  7 : 2)
            .opacity(alpha)
            .contentShape(Rectangle())
            .onTapGesture {
                if isNear {
                    if let song = store.songsForAlbum(id: albums[i].id).first {
                        store.play(song)
                    }
                } else {
                    selectionGen.selectionChanged()
                    animateTo(i)
                }
            }
            .position(x: xPos, y: geo.size.height / 2)
            .zIndex(isNear ? 100 : Double(50 - af * 5))
    }

    // MARK: 宽度计算

    /// frac=0 → selectedW；|frac|≥1 → stripW；中间线性插值
    private func itemWidth(_ frac: CGFloat) -> CGFloat {
        let t = min(CGFloat(1), abs(frac))
        return selectedW * (1 - t) + stripW * t
    }

    // MARK: 位置计算（连续可微，无跳变）

    /// 对 frac 积分得到距屏幕中心的 X 偏移
    ///
    /// |frac| ≤ 1：宽度从 selectedW 线性过渡到 stripW
    ///   offset = selectedW·|f| + (stripW−selectedW)·|f|²/2 + gap·|f|
    ///
    /// |frac| > 1：每步固定占 (stripW + gap)
    ///   offset = base + (|f|−1)·(stripW+gap)
    private func xOffset(frac: CGFloat) -> CGFloat {
        let af   = abs(frac)
        let sign: CGFloat = frac >= 0 ? 1 : -1
        let raw: CGFloat
        if af <= 1 {
            raw = selectedW * af
                + (stripW - selectedW) * af * af / 2
                + gap * af
        } else {
            let base = (selectedW + stripW) / 2 + gap
            raw = base + (af - 1) * (stripW + gap)
        }
        return sign * raw
    }

    // MARK: 拖动手势

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                if !isDragging {
                    isDragging   = true
                    dragStartPos = pos
                }
                let raw = dragStartPos - v.translation.width / ptPerUnit
                let newPos = max(0, min(CGFloat(albums.count - 1), raw))
                let newCenter = Int(newPos.rounded())
                if newCenter != center {
                    feedbackGen.impactOccurred(intensity: 0.6)
                    center = newCenter
                    prefetch(around: center)
                }
                pos = newPos
            }
            .onEnded { v in
                isDragging = false
                let velocity   = -v.velocity.width / (ptPerUnit * 2.5)
                let rawTarget  = pos + velocity
                let snapped    = min(max(Int(rawTarget.rounded()), 0), albums.count - 1)
                selectionGen.selectionChanged()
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
        let lo = max(0, i - 6)
        let hi = min(albums.count - 1, i + 6)
        CoverCache.shared.warm((lo...hi).map { albums[$0].coverUrl })
        var ids: [Int] = []
        for idx in [i - 1, i, i + 1] where albums.indices.contains(idx) {
            ids.append(contentsOf: store.songsForAlbum(id: albums[idx].id)
                .prefix(3).map(\.id))
        }
        Task { await AudioPlayer.shared.warmAddress(ids) }
    }
}
