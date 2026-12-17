import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var showLogin = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("BOBO MUSIC")
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .tracking(2)
                Spacer()
                Button { showLogin = true } label: {
                    Image(systemName: store.isLoggedIn ? "person.crop.circle.fill" : "person.crop.circle")
                        .font(.system(size: 24))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 7)

            if store.albums.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "music.note.list").font(.largeTitle)
                    Text(store.isLoading
                         ? "正在加载…"
                         : (store.isLoggedIn ? "喜欢的音乐里还没有专辑" : "点右上角登录网易云音乐"))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                AlbumCarouselView(albums: store.albums)
                    .id(store.uid)
            }

            if !store.errorText.isEmpty {
                Text(store.errorText)
                    .font(.caption)
                    .foregroundColor(.red)
                    .lineLimit(2)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 2)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let song = store.currentSong {
                NowPlayingBar(song: song)
                    .padding(.bottom, 6)
            }
        }
        .background {
            Color.black
                .overlay {
                    if let song = store.currentSong {
                        Cover(key: song.albumCoverUrl)
                            .blur(radius: 64)
                            .opacity(0.16)
                    }
                }
                .clipped()
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .foregroundColor(.white)
        .sheet(isPresented: $showLogin) { LoginView().environmentObject(store) }
        .onAppear(perform: bootstrap)
        .onChange(of: showLogin) { shown in
            if !shown && store.isLoggedIn && store.albums.isEmpty {
                loadLiked()
            }
        }
        .onChange(of: store.currentSong?.id) { _ in
            preloadNext()
        }
        .onChange(of: scenePhase) { phase in
            // 退到后台时停止播放，释放音频 session
            if phase == .background {
                AudioPlayer.shared.stop()
            }
        }
    }

    private func bootstrap() {
        store.isLoggedIn = NeteaseAPI.shared.isLoggedIn()
        store.uid = NeteaseAPI.shared.savedUID ?? 0
        store.username = UserDefaults.standard.string(forKey: "netease_name") ?? ""
        AudioPlayer.shared.onTrackEnded = { store.playNext() }
        if store.isLoggedIn && store.albums.isEmpty {
            loadLiked()
        }
    }

    private func loadLiked() {
        guard let uid = NeteaseAPI.shared.savedUID else { return }
        store.uid = uid
        store.isLoading = true
        store.errorText = ""
        Task { @MainActor in
            defer { store.isLoading = false }
            do {
                let songs = try await NeteaseAPI.shared.fetchLikedSongs(uid: uid)
                guard store.uid == uid, store.isLoggedIn else { return }
                var seen = Set<Int>()
                var list: [NeteaseAlbum] = []
                for s in songs where s.albumId != 0 && seen.insert(s.albumId).inserted {
                    list.append(NeteaseAlbum(id: s.albumId, name: s.albumName,
                                            coverUrl: s.albumCoverUrl, artist: s.artist))
                }
                store.songs = songs
                store.albums = list
            } catch {
                store.errorText = "加载失败：\(error.localizedDescription)"
            }
        }
    }

    private func preloadNext() {
        guard let cur = store.currentSong, let next = store.nextSongAfter(cur) else { return }
        Task { await AudioPlayer.shared.warmAddress([next.id]) }
    }
}

struct NowPlayingBar: View {
    let song: NeteaseSong
    @ObservedObject var player = AudioPlayer.shared

    var body: some View {
        HStack(spacing: 12) {
            Cover(key: song.albumCoverUrl)
                .frame(width: 44, height: 44)
                .cornerRadius(8)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.name).font(.headline)
                Text(song.artist).font(.caption).opacity(0.7)
            }
            .lineLimit(1)
            Spacer()
            Button {
                player.toggle()
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 30))
                    .frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 14)
    }
}
