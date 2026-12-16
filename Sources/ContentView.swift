import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    @State private var showLogin = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.08, green: 0.06, blue: 0.12), .black],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Text("BOBO MUSIC")
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .tracking(2)
                    Spacer()
                    Button {
                        showLogin = true
                    } label: {
                        Image(systemName: store.isLoggedIn ? "person.crop.circle.fill" : "person.crop.circle")
                            .font(.system(size: 24))
                            .foregroundColor(.white.opacity(0.9))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 8)

                if store.albums.isEmpty {
                    Spacer()
                    VStack(spacing: 14) {
                        Image(systemName: store.isLoading ? "arrow.triangle.2.circlepath" : "music.note.list")
                            .font(.system(size: 46))
                            .foregroundColor(.white.opacity(0.25))
                        Text(store.isLoading ? "正在加载…" : (store.isLoggedIn ? "喜欢的音乐里还没有专辑" : "点右上角登录网易云音乐"))
                            .font(.system(size: 15))
                            .foregroundColor(.white.opacity(0.55))
                        if !store.errorText.isEmpty {
                            Text(store.errorText)
                                .font(.system(size: 12))
                                .foregroundColor(.red.opacity(0.85))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                        }
                    }
                    Spacer()
                } else {
                    AlbumCarouselView(albums: store.albums)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if let song = store.currentSong {
                    NowPlayingBar(song: song)
                        .padding(.bottom, 6)
                }
            }
        }
        .sheet(isPresented: $showLogin) {
            LoginView().environmentObject(store)
        }
        .onAppear {
            store.isLoggedIn = NeteaseAPI.shared.isLoggedIn()
            store.uid = NeteaseAPI.shared.savedUID ?? 0
            store.username = UserDefaults.standard.string(forKey: "netease_name") ?? ""
            if store.isLoggedIn { loadLiked() }
        }
        .onChange(of: showLogin) { shown in
            if !shown && store.isLoggedIn { loadLiked() }
        }
    }

    private func loadLiked() {
        guard let uid = NeteaseAPI.shared.savedUID else { return }
        store.uid = uid
        store.isLoading = true
        store.errorText = ""
        Task {
            do {
                let songs = try await NeteaseAPI.shared.fetchLikedSongs(uid: uid)
                var seen = Set<Int>()
                var list: [NeteaseAlbum] = []
                for s in songs where s.albumId != 0 && !seen.contains(s.albumId) {
                    seen.insert(s.albumId)
                    list.append(NeteaseAlbum(id: s.albumId, name: s.albumName, coverUrl: s.albumCoverUrl, artist: s.artist))
                }
                await MainActor.run {
                    store.songs = songs
                    store.albums = list
                    store.isLoading = false
                }
            } catch {
                await MainActor.run {
                    store.isLoading = false
                    store.errorText = "加载失败：\(error.localizedDescription)"
                }
            }
        }
    }
}

struct NowPlayingBar: View {
    let song: NeteaseSong
    @ObservedObject var player = AudioPlayer.shared

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: URL(string: song.albumCoverUrl)) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.white.opacity(0.1)
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(song.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(song.artist)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer()
            Button {
                player.toggle()
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(.white)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 14)
    }
}
