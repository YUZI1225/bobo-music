import AVFoundation
import Combine

final class AudioPlayer: ObservableObject {
    static let shared = AudioPlayer()

    private var player: AVPlayer?

    // Silent pre-buffer player — started when a card is focused so playback is instant
    private var preloadPlayer: AVPlayer?
    private var preloadedURL: URL?

    @Published var isPlaying = false

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// Silently buffers `url` so that `play(url:)` on the same URL starts immediately.
    func preload(url: URL) {
        guard url != preloadedURL else { return }
        preloadedURL = url
        preloadPlayer?.pause()
        preloadPlayer?.replaceCurrentItem(with: nil)
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        p.isMuted = true
        p.play()          // silent — just fills the buffer
        preloadPlayer = p
        // Stop after a few seconds to conserve battery
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak p] in
            if self?.preloadedURL == url { p?.pause() }
        }
    }

    func play(url: URL) {
        if url == preloadedURL, let buffered = preloadPlayer {
            // Hand the already-buffered player to the main slot
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            buffered.isMuted = false
            buffered.play()
            player = buffered
            preloadPlayer = nil
            preloadedURL = nil
        } else {
            let item = AVPlayerItem(url: url)
            if let p = player {
                p.replaceCurrentItem(with: item)
                p.play()
            } else {
                let p = AVPlayer(playerItem: item)
                player = p
                p.play()
            }
        }
        isPlaying = true
    }

    func toggle() {
        guard let p = player else { return }
        if isPlaying { p.pause() } else { p.play() }
        isPlaying.toggle()
    }

    func stop() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        isPlaying = false
    }
}
