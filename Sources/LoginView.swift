import SwiftUI

struct LoginView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var loginMode = 1  // 0 = 手机, 1 = 邮箱
    // 手机登录状态
    @State private var phone = ""
    @State private var captcha = ""
    @State private var smsStep = 0
    // 邮箱登录状态
    @State private var email = ""
    @State private var password = ""

    @State private var isLoading = false
    @State private var errorMessage = ""

    var body: some View {
        ZStack {
            Color(red: 0.08, green: 0.06, blue: 0.1).ignoresSafeArea()

            VStack(spacing: 24) {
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

                Picker("", selection: $loginMode) {
                    Text("手机验证码").tag(0)
                    Text("邮箱密码").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 32)
                .onChange(of: loginMode) { _ in
                    errorMessage = ""
                    smsStep = 0
                }

                VStack(spacing: 16) {
                    if loginMode == 0 {
                        // 手机验证码
                        if smsStep == 0 {
                            HStack {
                                Text("+86")
                                    .foregroundColor(.white.opacity(0.7))
                                    .font(.system(size: 16))
                                Rectangle().fill(.white.opacity(0.2)).frame(width: 1, height: 20)
                                TextField("手机号", text: $phone)
                                    .keyboardType(.phonePad)
                                    .foregroundColor(.white)
                                    .font(.system(size: 16))
                                    .tint(.white)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(Color.white.opacity(0.1))
                            .cornerRadius(12)
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("验证码已发送至 +86 \(phone)")
                                    .font(.system(size: 13))
                                    .foregroundColor(.white.opacity(0.6))
                                TextField("请输入验证码", text: $captcha)
                                    .keyboardType(.numberPad)
                                    .foregroundColor(.white)
                                    .font(.system(size: 16))
                                    .tint(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 14)
                                    .background(Color.white.opacity(0.1))
                                    .cornerRadius(12)
                            }
                        }
                    } else {
                        // 邮箱密码
                        TextField("网易云注册邮箱", text: $email)
                            .keyboardType(.emailAddress)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .foregroundColor(.white)
                            .font(.system(size: 16))
                            .tint(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(Color.white.opacity(0.1))
                            .cornerRadius(12)

                        SecureField("密码", text: $password)
                            .foregroundColor(.white)
                            .font(.system(size: 16))
                            .tint(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(Color.white.opacity(0.1))
                            .cornerRadius(12)
                    }

                    if !errorMessage.isEmpty {
                        Text(errorMessage)
                            .font(.system(size: 13))
                            .foregroundColor(.red.opacity(0.9))
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        Task { await handleAction() }
                    } label: {
                        ZStack {
                            if isLoading {
                                ProgressView().tint(.white)
                            } else {
                                Text(buttonTitle)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(.white)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(
                            LinearGradient(
                                colors: [Color(red: 0.85, green: 0.12, blue: 0.12),
                                         Color(red: 0.6, green: 0.05, blue: 0.05)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .cornerRadius(12)
                    }
                    .disabled(isLoading || !canProceed)
                }
                .padding(.horizontal, 32)

                Spacer()
            }
        }
    }

    private var buttonTitle: String {
        if loginMode == 0 {
            return smsStep == 0 ? "获取验证码" : "登录"
        } else {
            return "登录"
        }
    }

    private var canProceed: Bool {
        if loginMode == 0 {
            return smsStep == 0 ? phone.count >= 11 : captcha.count >= 4
        } else {
            return email.contains("@") && password.count >= 1
        }
    }

    @MainActor
    private func handleAction() async {
        isLoading = true
        errorMessage = ""
        do {
            if loginMode == 0 {
                // 手机验证码
                if smsStep == 0 {
                    try await NeteaseAPI.shared.sendSMSCode(phone: phone)
                    smsStep = 1
                } else {
                    let result = try await NeteaseAPI.shared.loginWithSMS(phone: phone, captcha: captcha)
                    store.uid = result.uid
                    store.username = result.name
                    store.isLoggedIn = true
                    dismiss()
                }
            } else {
                // 邮箱密码
                let result = try await NeteaseAPI.shared.loginWithEmail(email: email, password: password)
                store.uid = result.uid
                store.username = result.name
                store.isLoggedIn = true
                dismiss()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
