import Foundation

/// 酷狗 app 端「签名请求」封装。
///
/// 与 `KugouClient` 的区别：
/// - `KugouClient` 走匿名接口（搜索/播放/歌词），带网页 cookie，不签名；
/// - 本类走 app 端需要 signature 的接口（登录/个人歌单/资料），
///   带设备指纹 + android 签名。
///
/// 两边共用 `KugouAuthStore` 的登录态，但 token 来源不同：
/// 匿名接口用网页 `t` cookie，签名接口用手机号登录换来的 app token。
nonisolated final class KugouSignedClient: @unchecked Sendable {
    static let shared = KugouSignedClient()

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// 一次签名请求的原始错误，供上层区分「签名错 / 登录过期 / 业务错」。
    struct ResponseError: Error, LocalizedError {
        let errorCode: Int?
        let status: Int?
        let message: String?

        var errorDescription: String? {
            message ?? "酷狗请求失败 (\(status ?? -1), \(errorCode ?? -1))"
        }

        /// 20006 是签名校验失败；20017/20010 多为登录态或参数问题。
        var isSignatureFailure: Bool { errorCode == 20006 }
        var isAuthFailure: Bool {
            guard let code = errorCode else { return false }
            return [20017, 20010, 20028].contains(code)
        }
    }

    /// 发送一个 android 签名的 POST，返回解码后的 JSON 字典。
    ///
    /// - Parameters:
    ///   - baseURL: 服务域名，如 `https://gateway.kugou.com`
    ///   - path: 接口路径，如 `/v7/get_all_list`
    ///   - body: 业务 body（会转成 compact JSON 并参与签名）
    ///   - router: `x-router` 头，指向实际服务
    ///   - extraParams: 追加到 query 的参数（如 plat/userid/token）
    ///   - useAppToken: 是否注入 app token / userid 到签名参数
    ///   - headers: 额外请求头
    func postJSON(
        baseURL: String,
        path: String,
        body: [String: Any],
        router: String? = nil,
        extraParams: [String: Any] = [:],
        useAppToken: Bool = false,
        extraHeaders: [String: String] = [:],
        timeout: TimeInterval = 15
    ) async throws -> [String: Any] {
        let bodyString = try KugouCrypto.requestBody(body)

        var params = KugouDeviceFingerprint.defaultParams(
            token: useAppToken ? KugouAuthStore.appToken : nil,
            userid: useAppToken ? KugouAuthStore.uid : nil
        )
        for (key, value) in extraParams {
            params[key] = value
        }
        // 复现 request.js：signature 基于「未带 signature 的参数 + body」。
        let signature = KugouCrypto.androidSignature(
            params: params,
            body: bodyString
        )
        params["signature"] = signature

        guard var components = URLComponents(string: baseURL + path) else {
            throw APIError.requestEncoding
        }
        components.queryItems = params.keys.sorted().map { key in
            URLQueryItem(name: key, value: "\(params[key] ?? "")")
        }
        guard let url = components.url else { throw APIError.requestEncoding }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(bodyString.utf8)
        request.setValue("application/json;charset=utf-8", forHTTPHeaderField: "Content-Type")
        let clienttime = params["clienttime"] as? Int ?? Int(Date().timeIntervalSince1970)
        for (key, value) in KugouDeviceFingerprint.headers(clienttime: clienttime) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let router {
            request.setValue(router, forHTTPHeaderField: "x-router")
        }
        for (key, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.timeoutInterval = timeout

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw APIError.invalidResponse
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.invalidResponse
        }

        let status = object["status"] as? Int
        let errorCode = object["error_code"] as? Int
        if status == 0 || (errorCode != nil && errorCode != 0) {
            throw ResponseError(
                errorCode: errorCode,
                status: status,
                message: object["error_msg"] as? String ?? object["msg"] as? String
            )
        }
        return object
    }
}

// MARK: - App token

extension KugouAuthStore {
    /// 手机号登录换来的 app token，与网页 `t` cookie 分开存。
    /// 签名接口只认这个；没有时用网页 token 兜底（多数会返回鉴权错误）。
    static var appToken: String {
        UserDefaults.standard.string(forKey: appTokenKey) ?? ""
    }

    static func saveAppToken(_ token: String, userid: Int, nickname: String?, avatar: String?) {
        let defaults = UserDefaults.standard
        defaults.set(token, forKey: appTokenKey)
        if userid > 0 {
            defaults.set(userid, forKey: uidKey)
        }
        if let nickname, !nickname.isEmpty {
            defaults.set(nickname, forKey: nicknameKey)
        }
        if let avatar, !avatar.isEmpty {
            defaults.set(avatar, forKey: avatarKey)
        }
    }

}
