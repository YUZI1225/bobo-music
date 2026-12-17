import AVFoundation
import Combine

@MainActor
final class AudioPlayer: ObservableObject {
    static let shared = AudioPlayer()

    @Published private(set) var isPlaying = false

    private var player: AVPlayer?
    private var ready: AVPlayer?
    private var readyURL: URL?
    private var endToken: NSObjectProtocol?
    private var urls: [Int: URL] = [:]
    private var stamps: [Int: Date] = [:]
    private var inflight: [Int: Task<URL?, Never>] = [:]
    var onTrackEnded: (() -> Void)?

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }

    // MARK: - 播放地址缓存（一小时内直接命中）

    func address(for id: Int) async -> URL? {
        if let hit = urls[id],
           Date().timeIntervalSince(stamps[id] ?? .distantPast) < 3600 {
            return hit
        }
        if let job = inflight[id] { return await job.value }
        let job = Task<URL?, Never> {
            guard let url = try? await NeteaseAPI.shared.fetchSongURL(id: id)
            else { return nil }
            self.remember(id: id, url: url)
            return url
        }
        inflight[id] = job
        let url = await job.value
        inflight[id] = nil
        return url
    }

    private func remember(id: Int, url: URL) {
        urls[id] = url
        stamps[id] = Date()
        if urls.count > 400 {
            urls.removeAll(keepingCapacity: true)
            stamps.removeAll(keepingCapacity: true)
        }
    }

    func warmAddress(_ ids: [Int]) {
        for id in ids where urls[id] == nil && inflight[id] == nil {
            Task { _ = await address(for: id) }
        }
    }

    // MARK: - 预加载

    func preload(url: URL) {
        guard url != readyURL || ready?.status == .failed else { return }
        clearPreload()
        readyURL = url
        let p = makePlayer(url)
        ready = p
        p.preroll(atRate: 1) { _ in }
    }

    func clearPreload() {
        ready?.cancelPendingPrerolls()
        ready = nil
        readyURL = nil
    }

    private func makePlayer(_ url: URL) -> AVPlayer {
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 4
        return AVPlayer(playerItem: item)
    }

    // MARK: - 播放控制

    func play(url: URL) {
        let next: AVPlayer
        if readyURL == url, let p = ready, p.status != .failed, p.currentItem?.status != .failed {
            next = p
        } else {
            next = makePlayer(url)
        }
        clearPreload()
        player?.pause()
        try? AVAudioSession.sharedInstance().setActive(true)
        player = next
        attachEndObserver(to: next.currentItem!)
        next.playImmediately(atRate: 1)
        isPlaying = true
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func resume() {
        try? AVAudioSession.sharedInstance().setActive(true)
        player?.play()
        isPlaying = true
    }

    func toggle() {
        if isPlaying { pause() } else { resume() }
    }

    func stop() {
        clearPreload()
        player?.pause()
        player = nil
        clearEndObserver()
        isPlaying = false
        try? AVAudioSession.sharedInstance().setActive(
            false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - 自动连播

    private func attachEndObserver(to item: AVPlayerItem) {
        clearEndObserver()
        endToken = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object:  item,
            queue:   .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isPlaying = false
                self?.onTrackEnded?()
            }
        }
    }

    private func clearEndObserver() {
        if let t = endToken {
            NotificationCenter.default.removeObserver(t)
            endToken = nil
        }
    }
}
