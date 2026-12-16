import Foundation

struct NeteaseAlbum: Identifiable, Hashable {
    let id: Int
    let name: String
    let coverUrl: String
    let artist: String
}

struct NeteaseSong: Identifiable, Hashable {
    let id: Int
    let name: String
    let artist: String
    let albumId: Int
    let albumName: String
    let albumCoverUrl: String
}

final class AppStore: ObservableObject {
    @Published var isLoggedIn = false
    @Published var username = ""
    @Published var uid = 0
    @Published var albums: [NeteaseAlbum] = []
    @Published var songs: [NeteaseSong] = []
    @Published var currentSong: NeteaseSong? = nil
    @Published var isLoading = false
    @Published var errorText = ""

    func songsForAlbum(id: Int) -> [NeteaseSong] {
        songs.filter { $0.albumId == id }
    }
}
