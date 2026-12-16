import SwiftUI

private enum QRStatus {
    case loading
    case waiting
    case scanned
    case expired
    case success
    case error(String)
}

struct LoginView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var qrImageData: Data? = nil
    @State private var status: QRStatus = .loading
    @State private var refreshID = UUID()

    var body: some View {
        ZStack {
            Color(red: 0.08, green: 0.06, blue: 0.1).ignoresSafeArea()

            VStack(spacing: 28) {
                HStack {
                    Spacer()
                    Button("取消") { dismiss() }
                        .foregroundColor(.white.opacity(0.6))
                }
                .padding(.horizontal, 24)
                .padding(.top, 16)

                ZStack {
                    Circle()
                        .fill(LinearGradient(
                            colors: [Color(red: 0.85, green: 0.12, blue: 0.12),
                                     Color(red: 0.6, green: 0.05, blue: 0.05)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .frame(width: 72, height: 72)
                    Image(systemName: "music.note")
                        .font(.system(size: 32, weight: .medium))
                        .foregroundColor(.white)
                }

                Text("登录网易云音乐")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)

                // QR 码区域
                ZStack {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(.white)
                        .frame(width: 200, height: 200)

                    if let data = qrImageData, let img = UIImage(data: data) {
                        Image(uiImage: img)
                            .resizable()
                            .interpolation(.none)
                            .frame(width: 180, height: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    if case .loading = status {
                        ProgressView()
                            .tint(.gray)
                            .scaleEffect(1.5)
                    }

                    if case .scanned = status {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16)
                                .fill(.black.opacity(0.55))
                                .frame(width: 200, height: 200)
                            VStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 40))
                                    .foregroundColor(.green)
                                Text("已扫码\n请在 App 内确认")
                                    .font(.system(size: 13))
                                    .foregroundColor(.white)
                                    .multilineTextAlignment(.center)
                            }
                        }
                    }

                    if case .expired = status {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16)
                                .fill(.black.opacity(0.65))
                                .frame(width: 200, height: 200)
                            Button {
                                refreshID = UUID()
                            } label: {
                                VStack(spacing: 10) {
                                    Image(systemName: "arrow.clockwise.circle.fill")
                                        .font(.system(size: 40))
                                    Text("二维码已过期\n点击刷新")
                                        .font(.system(size: 13))
                                        .multilineTextAlignment(.center)
                                }
                                .foregroundColor(.white)
                            }
                        }
                    }
                }

                Text(statusText)
                    .font(.system(size: 14))
                    .foregroundColor(statusColor)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)

                Spacer()
            }
        }
        .task(id: refreshID) {
            await loadAndPoll()
        }
    }

    private var statusText: String {
        switch status {
        case .loading:        return "正在生成二维码…"
        case .waiting:        return "打开网易云 App，扫一扫登录"
        case .scanned:        return "已扫码，请在手机上确认"
        case .expired:        return ""
        case .success:        return "登录成功"
        case .error(let msg): return msg
        }
    }

    private var statusColor: Color {
        switch status {
        case .scanned, .success: return Color.green.opacity(0.8)
        case .error:             return Color.red.opacity(0.8)
        default:                 return Color.white.opacity(0.6)
        }
    }

    @MainActor
    private func loadAndPoll() async {
        status = .loading
        qrImageData = nil
        do {
            let key = try await NeteaseAPI.shared.fetchQRKey()
            // 本地生成二维码，不依赖网络，不会返回空数据
            let imgData = try NeteaseAPI.shared.fetchQRImage(key: key)
            qrImageData = imgData
            status = .waiting

            while true {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                let code = try await NeteaseAPI.shared.checkQRStatus(key: key)
                switch code {
                case 800:
                    status = .expired
                    return
                case 802:
                    status = .scanned
                case 803:
                    status = .success
                    let (uid, name) = try await NeteaseAPI.shared.fetchCurrentUser()
                    store.uid = uid
                    store.username = name
                    store.isLoggedIn = true
                    dismiss()
                    return
                default:
                    break  // 801: still waiting
                }
            }
        } catch is CancellationError {
            // 视图关闭，正常退出
        } catch {
            status = .error(error.localizedDescription)
        }
    }
}
