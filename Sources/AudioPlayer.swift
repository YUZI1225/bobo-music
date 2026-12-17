import AVFoundation
import Combine

final class AudioPlayer: ObservableObject {
    static let shared = AudioPlayer()
    private var player: AVPlayer?
    private var ready: AVPlayer?
    private var readyURL: URL?
    private var endObserver: NSObjectProtocol?
    @Published var isPlaying = false
    @MainActor private var urls: [Int: (URL, Date)] = [:]
    @MainActor private var jobs: [Int: Task<URL?, Error>] = [:]
    var onTrackEnded: (() -> Void)?

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }

    @MainActor func address(_ id: Int) async throws -> URL? {
        if let (url, date) = urls[id], Date().timeIntervalSince(date) < 300 { return url }
        if let job = jobs[id] { return try await job.value }
        let job = Task { try await NeteaseAPI.shared.fetchSongURL(id: id) }
        jobs[id] = job
        defer { jobs[id] = nil }
        let url = try await job.value
        if let url = url {
            if urls.count >= 160 { urls.removeAll() }
            urls[id] = (url, Date())
        }
        return url
    }

    private func makePlayer(_ url: URL) -> AVPlayer {
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 12
        return AVPlayer(playerItem: item)
    }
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
    func play(url: URL) {
        let next: AVPlayer
        if readyURL == url, let p = ready, p.status != .failed, p.currentItem?.status != .failed { next = p }
        else { next = makePlayer(url) }
        clearPreload()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        player?.pause()
        try? AVAudioSession.sharedInstance().setActive(true)
        player = next
        if let item = next.currentItem {
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                self?.isPlaying = false
                self?.onTrackEnded?()
            }
        }
        next.playImmediately(atRate: 1)
        isPlaying = true
    }
    func toggle() {
        guard let p = player else { return }
        if isPlaying { p.pause() } else { p.play() }
        isPlaying.toggle()
    }
    func stop() {
        clearPreload()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        player?.pause()
        player = nil
        isPlaying = false
    }
}
