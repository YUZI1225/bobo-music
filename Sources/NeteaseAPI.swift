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

    // weapi 固定加密常量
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

    /// 不加密的 /api 直连备用通道（weapi 被拒时使用）
    private func postPlain(path: String, body: [String: Any]) async throws -> [String: Any] {
        let url = URL(string: "https://music.163.com/api\(path)")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("https://music.163.com",             forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
                     forHTTPHeaderField: "User-Agent")

        let form = body.map { key, value -> String in
            let v: String
            if let s = value as? String { v = s }
            else { v = "\(value)" }
            return "\(key)=\(v.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? v)"
        }.joined(separator: "&")
        req.httpBody = form.data(using: .utf8)

        let (data, _) = try await session.data(for: req)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let raw = String((String(data: data, encoding: .utf8) ?? "(空)").prefix(120))
            throw APIError.failed("api通道无法解析响应: \(raw)")
        }
        return json
    }

    // MARK: - 二维码登录

    /// Step 1: 获取二维码唯一 key（weapi 失败时走 /api 直连）
    func fetchQRKey() async throws -> String {
        var res = try await post(path: "/login/qr/key", body: ["type": 1])
        if let data = res["data"] as? [String: Any],
           let key = data["unikey"] as? String, !key.isEmpty {
            return key
        }
        // 备用：不加密的 /api 通道
        res = try await postPlain(path: "/login/qr/key", body: ["type": 1])
        if let data = res["data"] as? [String: Any],
           let key = data["unikey"] as? String, !key.isEmpty {
            return key
        }
        let code = res["code"] as? Int ?? -1
        throw APIError.failed("Key失败 code=\(code) \(describe(res))")
    }

    /// Step 2: 本地用 CIFilter 生成二维码图片（返回 PNG Data）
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

        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let context = CIContext(options: [.useSoftwareRenderer: false])

        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else {
            throw APIError.failed("二维码渲染失败")
        }
        guard let pngData = UIImage(cgImage: cgImage).pngData() else {
            throw APIError.failed("二维码编码失败")
        }
        return pngData
    }

    /// Step 3: 轮询扫码状态
    /// 返回: 800=过期, 801=等待扫码, 802=已扫待确认, 803=登录成功
    func checkQRStatus(key: String) async throws -> Int {
        var res = try await post(path: "/login/qr/check",
                                 body: ["key": key, "type": 1])
        if let code = res["code"] as? Int, code > 0 {
            return code
        }
        res = try await postPlain(path: "/login/qr/check",
                                  body: ["key": key, "type": 1])
        return res["code"] as? Int ?? 0
    }

    /// 803 成功后获取当前用户信息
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

    // MARK: - 状态查询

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
        guard
            let playlist = r2["playlist"] as? [String: Any],
            let tracks   = playlist["tracks"] as? [[String: Any]]
        else { return [] }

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

    func fetchSongURL(id: Int) async throws -> URL? {
        let res = try await post(path: "/song/enhance/player/url",
                                 body: ["ids": [id], "br": 320000])
        guard
            let data   = res["data"] as? [[String: Any]],
            let urlStr = data.first?["url"] as? String, !urlStr.isEmpty,
            let url    = URL(string: urlStr)
        else { return nil }
        return url
    }
}
