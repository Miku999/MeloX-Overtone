import SwiftUI
import WebKit

/// 酷狗音乐登录页。
///
/// 直接加载 `www.kugou.com` 的官方网页登录，登录完成后从 WKWebView 的
/// Cookie 存储里读 `KuGoo` / `KugooID` / `t`，写入 `KugouAuthStore`。
/// 走官方网页流程，不自己拼签名，避开风控与接口变动。
struct KugouLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library

    @State private var page: WebPage
    @State private var showPhoneLogin = false

    init() {
        _page = State(initialValue: KugouWebCookieStore.makePage())
    }

    var body: some View {
        WebView(page)
            .webViewBackForwardNavigationGestures(.enabled)
            .overlay(alignment: .top) {
                if page.isLoading {
                    ProgressView(value: page.estimatedProgress)
                        .progressViewStyle(.linear)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    Button {
                        showPhoneLogin = true
                    } label: {
                        Text("用手机号验证码登录（可使用个人歌单）")
                            .font(.footnote.weight(.medium))
                    }
                    .buttonStyle(.borderedProminent)

                    Text("或：在页面里点「登录」，用酷狗 App 扫码、输入账号密码。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
            }
            .navigationTitle("ui.kugou.login.title")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showPhoneLogin) {
                NavigationStack {
                    KugouPhoneLoginView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("ui.common.cancel", role: .cancel) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新登录页")
                }
            }
            .task {
                reload()
                await waitForKugouCookie()
            }
    }

    private func reload() {
        guard let url = URL(string: "https://www.kugou.com/") else { return }
        _ = page.load(url)
    }

    private func waitForKugouCookie() async {
        while !Task.isCancelled {
            if let header = await KugouWebCookieStore.authenticatedCookie() {
                // 解析不出 id 或 token 时不算登录成功，继续等下一轮。
                if KugouAuthStore.save(cookieHeader: header) {
                    if settings.musicSource == .kugou {
                        await library.refresh(force: true)
                    }
                    dismiss()
                    return
                }
            }

            do {
                try await Task.sleep(for: .milliseconds(600))
            } catch {
                return
            }
        }
    }
}

@MainActor
enum KugouWebCookieStore {
    private static let dataStore = WKWebsiteDataStore.default()

    static func makePage() -> WebPage {
        var configuration = WebPage.Configuration()
        configuration.websiteDataStore = dataStore
        configuration.defaultNavigationPreferences.preferredContentMode =
            .desktop
        return WebPage(configuration: configuration)
    }

    /// 登录完成的判据：`KuGoo` 里有 `KugooID`，或同时有 `KugooID` + `t`。
    ///
    /// 只认 id 不够——`KuGoo` 可能在未登录时也存在（游客态），
    /// 所以要求 token 非空，否则会把游客当成登录成功。
    static func authenticatedCookie() async -> String? {
        let cookies = await allCookies()
            .filter(isKugouCookie)
            .filter { $0.expiresDate.map { $0 > Date() } ?? true }
        var values: [String: String] = [:]
        for cookie in cookies where !cookie.value.isEmpty {
            // 同名 cookie 有多个域时，后写入的覆盖前面的即可。
            values[cookie.name] = cookie.value
        }
        guard hasCredentials(values) else { return nil }
        return values.keys.sorted()
            .map { "\($0)=\(values[$0] ?? "")" }
            .joined(separator: "; ")
    }

    static func clear() async {
        for cookie in await allCookies() where isKugouCookie(cookie) {
            await dataStore.httpCookieStore.deleteCookie(cookie)
        }
    }

    private static func hasCredentials(_ values: [String: String]) -> Bool {
        let hasToken = !(values["t"] ?? "").isEmpty
        guard hasToken else { return false }
        if let kuGoo = values["KuGoo"], !kuGoo.isEmpty {
            return kuGoo.contains("KugooID=")
        }
        return !(values["KugooID"] ?? "").isEmpty
    }

    private static func allCookies() async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            dataStore.httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }

    private static func isKugouCookie(_ cookie: HTTPCookie) -> Bool {
        let domain = cookie.domain
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        return domain == "kugou.com" || domain.hasSuffix(".kugou.com")
    }
}
