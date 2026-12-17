import Foundation
import CommonCrypto
import CoreImage
import UIKit

enum APIError: Error, LocalizedError {
    case failed(String)
    var errorDescription: String? {
        if case .failed(let m) = self { return m }
        return nil
    }
}

final class NeteaseAPI {
    static let shared = NeteaseAPI()

    private let session: URLSession

    private let nonce     = "0CoJUm6Qyw8W8jud"
    private let secKey    = "TA3YiYCfY2dDJQgg"
    private let aesIV     = "0102030405060708"
    private let encSecKey = "84ca47bca10bad09a6b04c5c927ef077d9b9f1e37098aa3eac6ea70eb59df0aa28b691b7e75e4f1f9831754919ea784c8f74fbfadf2898b0be17849fd656060162857830e241aba44991601f137624094c114ea8d17bce815b0cd4e5b8e2fbaba978c6d1d14dc3d1faf852bdd28818031ccdaaa13a6018e1024e2aae98844210"

    private init() {
        let config = URLSessionConfiguration.default
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies    = true
        config.httpCookieStorage       = .shared
        session = URLSession(configuration: config)
        setupDefaultCookies()
    }

    private func setupDefaultCookies() {
        let pairs: [(String, String)] = [
            ("os", "pc"), ("appver", "8.9.60"),
            ("channel", "netease"), ("__remember_me", "true")
        ]
        for (name, value) in pairs {
            if let c = HTTPCookie(properties: [
                .domain: "music.163.com",
                .path:   "/",
                .name:   name,
                .value:  value
            ]) { HTTPCookieStorage.shared.setCookie(c) }
        }
    }

    // MARK: - AES-CBC-128

    private func aesCBC(_ text: String, key: String) -> String {
        guard
            let textData = text.data(using: .utf8),
            let keyBytes  = key.data(using: .utf8),
            let ivBytes   = aesIV.data(using: .utf8)
        else { return "" }

        var out    = [UInt8](repeating: 0, count: textData.count + kCCBlockSizeAES128)
        var outLen = 0

        let status = textData.withUnsafeBytes { tPtr in
            keyBytes.withUnsafeBytes { kPtr in
                ivBytes.withUnsafeBytes { iPtr in
                    CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithmAES128),
                        CCOptions(kCCOptionPKCS7Padding),
                        kPtr.baseAddress, kCCKeySizeAES128,
                        iPtr.baseAddress,
                        tPtr.baseAddress, textData.count,
                        &out, out.count, &outLen
                    )
                }
            }
        }
        guard status == kCCSuccess else { return "" }
        return Data(out.prefix(outLen)).base64EncodedString()
    }

    private func encrypt(_ body: [String: Any]) -> [String: String] {
        guard
            let json = try? JSONSerialization.data(withJSONObject: body),
            let text = String(data: json, encoding: .utf8)
        else { return [:] }
        let params = aesCBC(aesCBC(text, key: nonce), key: secKey)
        return ["params": params, "encSecKey": encSecKey]
    }

    // MARK: - HTTP

    private func csrfToken() -> String {
        HTTPCookieStorage.shared
            .cookies(for: URL(string: "https://music.163.com")!)?
            .first(where: { $0.name == "__csrf" })?.value ?? ""
    }

    private func describe(_ res: [String: Any]) -> String {
        guard
            let data = try? JSONSerialization.data(withJSONObject: res),
            let s   = String(data: data, encoding: .utf8)
        else { return "响应无法序列化" }
        return String(s.prefix(180))
    }

    private func post(path: String, body: [String: Any]) async throws -> [String: Any] {
        let url = URL(string: "https://music.163.com/weapi\(path)?csrf_token=\(csrfToken())")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("https://music.163.com",             forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
                     forHTTPHeaderField: "User-Agent")

        let enc = encrypt(body)
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let form = enc.map {
            "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)"
        }.joined(separator: "&")
        req.httpBody = form.data(using: .utf8)

        let (data, _) = try await session.data(for: req)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let raw = String((String(data: data, encoding: .utf8) ?? "(空)").prefix(120))
            throw APIError.failed("无法解析响应: \(raw)")
        }
        return json
    }

    /// /api 直连 GET 通道（备用）
    private func getPlain(path: String, query: [String: String]) async throws -> [String: Any] {
        var comps = URLComponents(string: "https://music.163.com/api\(path)")!
        comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var req = URLRequest(url: comps.url!)
        req.setValue("https://music.163.com", forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
                     forHTTPHeaderField: "User-Agent")

        let (data, _) = try await session.data(for: req)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let raw = String((String(data: data, encoding: .utf8) ?? "(空)").prefix(120))
            throw APIError.failed("api通道无法解析响应: \(raw)")
        }
        return json
    }

    /// 把 "k1=v1; k2=v2" 写入 cookie 存储
    private func applyCookieString(_ raw: String) {
        for pair in raw.split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let name  = kv[0].trimmingCharacters(in: .whitespaces)
            let value = kv[1].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !value.isEmpty else { continue }
            if let c = HTTPCookie(properties: [
                .domain: ".music.163.com", .path: "/",
                .name: name, .value: value
            ]) { HTTPCookieStorage.shared.setCookie(c) }
        }
    }

    // MARK: - 二维码登录

    func fetchQRKey() async throws -> String {
        // weapi 正规通道：/login/qrcode/unikey
        var res = try await post(path: "/login/qrcode/unikey", body: ["type": 1])
        if let d = res["data"] as? [String: Any],
           let key = d["unikey"] as? String, !key.isEmpty {
            return key
        }
        if let key = res["unikey"] as? String, !key.isEmpty { return key }
        // /api 直连 GET 备用
        res = try await getPlain(path: "/login/qrcode/unikey", query: ["type": "1"])
        if let d = res["data"] as? [String: Any],
           let key = d["unikey"] as? String, !key.isEmpty {
            return key
        }
        if let key = res["unikey"] as? String, !key.isEmpty { return key }
        let code = res["code"] as? Int ?? -1
        throw APIError.failed("Key失败 code=\(code) \(describe(res))")
    }

    func fetchQRImage(key: String) throws -> Data {
        let qrString = "https://music.163.com/login?codekey=\(key)"
        guard
            let filter = CIFilter(name: "CIQRCodeGenerator"),
            let inputData = qrString.data(using: .utf8)
        else { throw APIError.failed("设备不支持二维码生成") }

        filter.setValue(inputData, forKey: "inputMessage")
        filter.setValue("M",       forKey: "inputCorrectionLevel")

        guard let ciImage = filter.outputImage else {
            throw APIError.failed("二维码生成失败")
        }
        let scaled  = ciImage.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else {
            throw APIError.failed("二维码渲染失败")
        }
        guard let pngData = UIImage(cgImage: cgImage).pngData() else {
            throw APIError.failed("二维码编码失败")
        }
        return pngData
    }

    /// 返回: 800=过期, 801=等待扫码, 802=已扫待确认, 803=登录成功
    func checkQRStatus(key: String) async throws -> Int {
        var res = try await post(path: "/login/qrcode/client/login",
                                 body: ["key": key, "type": 1])
        var code = res["code"] as? Int ?? 0
        if code <= 0 {
            res  = try await getPlain(path: "/login/qrcode/client/login",
                                      query: ["key": key, "type": "1"])
            code = res["code"] as? Int ?? 0
        }
        if code == 803, let cookie = res["cookie"] as? String, !cookie.isEmpty {
            applyCookieString(cookie)
        }
        return code
    }

    // MARK: - 用户信息

    func fetchCurrentUser() async throws -> (uid: Int, name: String) {
        let res = try await post(path: "/nuser/account/get", body: [:])
        let profile = res["profile"] as? [String: Any]
        let uid  = profile?["userId"]   as? Int    ?? 0
        let name = profile?["nickname"] as? String ?? "用户"
        if uid > 0 {
            UserDefaults.standard.set(uid,  forKey: "netease_uid")
            UserDefaults.standard.set(name, forKey: "netease_name")
        }
        return (uid, name)
    }

    // MARK: - 状态

    var savedUID: Int? {
        let v = UserDefaults.standard.integer(forKey: "netease_uid")
        return v > 0 ? v : nil
    }

    func isLoggedIn() -> Bool {
        HTTPCookieStorage.shared
            .cookies(for: URL(string: "https://music.163.com")!)?
            .contains(where: { $0.name == "MUSIC_U" }) ?? false
    }

    // MARK: - 喜欢的音乐

    func fetchLikedSongs(uid: Int) async throws -> [NeteaseSong] {
        let r1 = try await post(path: "/user/playlist",
                                body: ["uid": uid, "limit": 1, "offset": 0])
        guard
            let lists = r1["playlist"] as? [[String: Any]],
            let lid   = lists.first?["id"] as? Int
        else { return [] }

        let r2 = try await post(path: "/v3/playlist/detail",
                                body: ["id": lid, "n": 1000])
        var tracks: [[String: Any]] = []
        if let playlist = r2["playlist"] as? [String: Any],
           let t = playlist["tracks"] as? [[String: Any]] {
            tracks = t
        } else if let t = r2["trackIds"] as? [[String: Any]] {
            // 详情接口只给 trackIds 时，逐批取歌曲详情补齐
            let ids = t.compactMap { $0["id"] as? Int }
            tracks = try await fetchSongDetails(ids: ids)
        }

        return tracks.compactMap { t -> NeteaseSong? in
            guard let id = t["id"] as? Int, let name = t["name"] as? String else { return nil }
            let ar = (t["ar"] as? [[String: Any]])?.first
            let al = t["al"] as? [String: Any]
            return NeteaseSong(
                id:            id,
                name:          name,
                artist:        ar?["name"]   as? String ?? "",
                albumId:       al?["id"]     as? Int    ?? 0,
                albumName:     al?["name"]   as? String ?? "",
                albumCoverUrl: al?["picUrl"] as? String ?? ""
            )
        }
    }

    private func fetchSongDetails(ids: [Int]) async throws -> [[String: Any]] {
        guard !ids.isEmpty else { return [] }
        var all: [[String: Any]] = []
        for chunkStart in stride(from: 0, to: ids.count, by: 100) {
            let chunk = Array(ids[chunkStart..<min(chunkStart + 100, ids.count)])
            let res  = try await post(path: "/v3/song/detail",
                                      body: ["c": chunk.map { "[\($0)]" }.joined(separator: ",")])
            if let songs = res["songs"] as? [[String: Any]] {
                all.append(contentsOf: songs)
            }
        }
        return all
    }

    // MARK: - 播放地址（weapi + /api 备用 + http→https 修正）

    func fetchSongURL(id: Int) async throws -> URL? {
        // 1) weapi 码率降级
        for br in [320000, 192000, 128000, 0] {
            let res = try await post(path: "/song/enhance/player/url",
                                     body: ["ids": [id], "br": br])
            if let url = Self.pickURL(res) { return url }
        }
        // 2) /api 直连备用
        for br in ["999000", "320000", "128000"] {
            let res = try await getPlain(path: "/song/url",
                                        query: ["id": String(id), "br": br])
            if let url = Self.pickURL(res) { return url }
        }
        return nil
    }

    private static func pickURL(_ res: [String: Any]) -> URL? {
        guard let data = res["data"] as? [[String: Any]],
              let entry = data.first else { return nil }
        guard let urlStr = entry["url"] as? String, !urlStr.isEmpty else { return nil }
        // iOS ATS 默认拦截 http 音源，统一升 https
        let fixed = urlStr.hasPrefix("http://") ? "https" + urlStr.dropFirst(4) : urlStr
        return URL(string: fixed)
    }
}
