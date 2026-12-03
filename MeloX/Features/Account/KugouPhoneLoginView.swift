import SwiftUI

/// 酷狗手机号验证码登录页。
///
/// 网页登录只能拿匿名 cookie，个人歌单接口不认；这里走 app 端验证码登录，
/// 拿到与设备绑定的 app token 后才能访问 cloudlist 个人数据接口。
struct KugouPhoneLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryStore.self) private var library
    @Environment(AppSettings.self) private var settings

    @State private var mobile = ""
    @State private var code = ""
    @State private var codeSent = false
    @State private var isBusy = false
    @State private var errorMessage = ""
    @FocusState private var focus: Field?

    private enum Field: Hashable { case mobile, code }

    private var canSendCode: Bool {
        mobile.count == 11 && mobile.allSatisfy(\.isNumber) && !isBusy
    }

    private var canLogin: Bool {
        canSendCode && code.count >= 4 && !isBusy
    }

    var body: some View {
        Form {
            Section {
                TextField("手机号", text: $mobile)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .mobile)

                HStack {
                    TextField("验证码", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .code)
                    Button {
                        Task { await sendCode() }
                    } label: {
                        if isBusy && !codeSent {
                            ProgressView()
                        } else {
                            Text(codeSent ? "重新发送" : "获取验证码")
                        }
                    }
                    .disabled(!canSendCode)
                }
            } header: {
                Text("用手机号登录酷狗账号")
            } footer: {
                Text("验证码由酷狗官方发送。登录后可在「设置 - 账号」里管理酷狗账号，与 QQ 音乐账号互不干扰。")
            }

            if !errorMessage.isEmpty {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .font(.footnote)
                }
            }

            Section {
                Button {
                    Task { await login() }
                } label: {
                    HStack {
                        Spacer()
                        if isBusy && codeSent {
                            ProgressView()
                        } else {
                            Text("登录")
                        }
                        Spacer()
                    }
                }
                .disabled(!canLogin)
            }
        }
        .navigationTitle("手机号登录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("ui.common.cancel", role: .cancel) { dismiss() }
            }
        }
        .onAppear { focus = .mobile }
    }

    private func sendCode() async {
        isBusy = true
        errorMessage = ""
        defer { isBusy = false }
        do {
            try await KugouPhoneLogin.sendCode(mobile: mobile)
            codeSent = true
            focus = .code
        } catch {
            errorMessage = friendlyError(error)
        }
    }

    private func login() async {
        isBusy = true
        errorMessage = ""
        defer { isBusy = false }
        do {
            _ = try await KugouPhoneLogin.login(mobile: mobile, code: code)
            if settings.musicSource == .kugou {
                await library.refresh(force: true)
            }
            dismiss()
        } catch {
            errorMessage = friendlyError(error)
        }
    }

    private func friendlyError(_ error: Error) -> String {
        if let response = error as? KugouSignedClient.ResponseError {
            switch response.errorCode {
            case 20006: return "签名校验失败，请重试"
            case 20028: return "号码异常或发送过于频繁，请稍后再试"
            case 20010: return "参数错误，请检查手机号"
            default: break
            }
        }
        return error.localizedDescription
    }
}
