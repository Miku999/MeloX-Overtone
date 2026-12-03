import Foundation

/// 酷狗 HTTP 传输层。
///
/// 与 `QQMusicClient` 同模式：`nonisolated` + `@unchecked Sendable`，
/// 请求与解码在后台跑，主 actor 只接最终模型。
///
/// 酷狗这几条路由都是明文 JSON，不需要签名：
/// - `songsearch.kugou.com/song_search_v2`（搜索，匿名）
/// - `m.kugou.com/app/i/getSongInfo.php`（播放直链，匿名）
/// - `krcs.kugou.com/search` + `lyrics.kugou.com/download`（歌词，匿名）
/// - `mobiles.kugou.com/api/v3/rank/*`（榜单，匿名）
///
/// 登录态通过 Cookie 头注入。需要签名的 `user/*` 接口一律不碰。
nonisolated final class KugouClient: @unchecked Sendable {
    static let shared = KugouClient()

    private let session: URLSession
    private let userAgent: String

    init(
        session: URLSession = KugouClient.makeSession(),
        userAgent: String = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
            + "AppleWebKit/537.36 (KHTML, like Gecko) "
            + "Chrome/124.0.0.0 Safari/537.36"
    ) {
        self.session = session
        self.userAgent = userAgent
    }

    private static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }

    // MARK: - 请求

    func getJSON<Response: Decodable>(
        _ url: URL,
        referer: String = "https://www.kugou.com/",
        timeout: TimeInterval = 12
    ) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        Self.applyAuth(&request)
        return try await perform(request)
    }

    private func perform<Response: Decodable>(
        _ request: URLRequest
    ) async throws -> Response {
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw APIError.invalidResponse
        }
        // 酷狗的拒绝响应是纯文本 `Access Deny !!!`，不是 JSON，
        // 这里会自然落到 `invalidResponse`，不会崩。
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw APIError.invalidResponse
        }
    }

    /// 登录态注入。未登录时按匿名请求，免费曲目照样能播。
    private static func applyAuth(_ request: inout URLRequest) {
        let header = KugouAuthStore.cookieHeader
        guard !header.isEmpty else { return }
        request.setValue(header, forHTTPHeaderField: "Cookie")
    }
}
