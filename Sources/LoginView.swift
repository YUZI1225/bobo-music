import SwiftUI
import WebKit

struct LoginView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var statusText = "在下方完成登录，支持扫码、短信或密码"
    @State private var failed = false

    var body: some View {
        ZStack {
            Color(red: 0.08, green: 0.06, blue: 0.1).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text("登录网易云音乐")
                        .font(.headline)
                        .foregroundColor(.white)
                    Spacer()
                    Button("取消") { dismiss() }
                        .foregroundColor(.white.opacity(0.6))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)

                Text(statusText)
                    .font(.caption)
                    .foregroundColor(failed ? .red : .white.opacity(0.5))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)

                WebLoginView { uid, name in
                    store.isLoggedIn = true
                    store.uid        = uid
                    store.username   = name
                    dismiss()
                } onError: { msg in
                    failed    = true
                    statusText = msg
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
        }
    }
}

// MARK: - WKWebView 包装

struct WebLoginView: UIViewRepresentable {
    var onLoggedIn: (Int, String) -> Void
    var onError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onLoggedIn: onLoggedIn, onError: onError)
    }

    func makeUIView(context: Context) -> WKWebView {
        // 桌面 UA：让网易云走完整 web 端登录，避免跳 App
        let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        let config = WKWebViewConfiguration()
        config.applicationNameForUserAgent = ""
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent       = desktopUA
        webView.navigationDelegate    = context.coordinator
        webView.backgroundColor       = .clear
        webView.isOpaque              = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        context.coordinator.webView  = webView

        if let url = URL(string: "https://music.163.com/#/login") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    // MARK: Coordinator
    class Coordinator: NSObject, WKNavigationDelegate {
        var onLoggedIn: (Int, String) -> Void
        var onError:    (String) -> Void
        weak var webView: WKWebView?
        private var timer: Timer?
        private var didLogin = false

        init(onLoggedIn: @escaping (Int, String) -> Void,
             onError:    @escaping (String) -> Void) {
            self.onLoggedIn = onLoggedIn
            self.onError    = onError
        }

        // 每次导航结束都（重）启计时器，hash 路由跳转也能覆盖到
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            startPolling(webView)
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(.allow)
            // hash 路由切换不会触发 didFinish，在这里补启计时器
            if action.navigationType == .linkActivated || action.navigationType == .other {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak webView] in
                    guard let self, let wv = webView else { return }
                    self.startPolling(wv)
                }
            }
        }

        private func startPolling(_ webView: WKWebView) {
            guard !didLogin else { return }
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self, weak webView] _ in
                guard let self, let wv = webView else { return }
                self.checkLogin(wv)
            }
        }

        private func checkLogin(_ webView: WKWebView) {
            guard !didLogin else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.didLogin else { return }
                guard cookies.first(where: { $0.name == "MUSIC_U" }) != nil else { return }
                self.didLogin = true
                self.timer?.invalidate()

                // 同步所有 163.com cookie 到 URLSession
                for c in cookies where c.domain.contains("163.com") {
                    HTTPCookieStorage.shared.setCookie(c)
                }

                Task {
                    do {
                        let (uid, name) = try await NeteaseAPI.shared.fetchCurrentUser()
                        await MainActor.run { self.onLoggedIn(uid, name) }
                    } catch {
                        await MainActor.run { self.onLoggedIn(0, "用户") }
                    }
                }
            }
        }

        func webView(_ webView: WKWebView,
                     didFail navigation: WKNavigation!,
                     withError error: Error) {
            DispatchQueue.main.async {
                self.onError("页面加载失败：\(error.localizedDescription)")
            }
        }
    }
}
