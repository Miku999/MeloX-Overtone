import Foundation

/// 酷狗音乐登录态存储。
///
/// Cookie 来自 `www.kugou.com` 官方网页登录，关键字段：
/// - `KuGoo`：一段 URL 编码的查询串，自带 `KugooID` / `NickName` / `Pic`，
///   昵称和头像直接从这里解，不用再打接口；
/// - `KugooID` / `t`：账号 id 与 token，单独也有同名 cookie。
///
/// 与 QQ 一样只落本机 `UserDefaults`，不经过任何自有服务器。
/// key 前缀 `kugou.melox.auth.*`，与 `qq.melox.auth.*` 完全隔离，
/// 退出酷狗不会动 QQ 的登录态，反之亦然。
nonisolated enum KugouAuthStore {
    private static let cookieKey = "kugou.melox.auth.cookie.v1"
    static let uidKey = "kugou.melox.auth.uid.v1"
    static let nicknameKey = "kugou.melox.auth.nickname.v1"
    static let avatarKey = "kugou.melox.auth.avatar.v1"
    static let appTokenKey = "kugou.melox.auth.app_token.v1"
    private static let profileFetchedAtKey =
        "kugou.melox.auth.profile.fetched_at.v1"

    /// 完整 Cookie 头，形如 `KuGoo=…; KugooID=…; t=…`。
    static var cookieHeader: String {
        UserDefaults.standard.string(forKey: cookieKey) ?? ""
    }

    /// 酷狗账号 id（`KugooID`）。未登录时为 0。
    static var uid: Int {
        UserDefaults.standard.integer(forKey: uidKey)
    }

    /// 登录 token。优先用手机号登录换来的 app token，
    /// 其次才是网页 cookie 里的 `t`（`KuGoo` 里也有一份）。
    static var token: String {
        let app = UserDefaults.standard.string(forKey: appTokenKey) ?? ""
        if !app.isEmpty { return app }
        if let value = cookieValue("t"), !value.isEmpty {
            return value
        }
        return kuGooFields["t"] ?? ""
    }

    /// 手机号登录换来的 app token，与网页 `t` cookie 分开存。
    /// 签名接口只认这个；没有时用网页 token 兜底。
    static var appToken: String {
        UserDefaults.standard.string(forKey: appTokenKey) ?? ""
    }

    /// 保存手机号登录结果。设备指纹无关，只写账号凭证。
    static func saveAppToken(_ token: String, userid: Int, nickname: String?, avatar: String?) {
        let defaults = UserDefaults.standard
        defaults.set(token, forKey: appTokenKey)
        if userid > 0 { defaults.set(userid, forKey: uidKey) }
        if let nickname, !nickname.isEmpty { defaults.set(nickname, forKey: nicknameKey) }
        if let avatar, !avatar.isEmpty { defaults.set(avatar, forKey: avatarKey) }
    }

    /// 登录判据：有 id 且有 token。
    ///
    /// 只拿到 `KuGoo` 但没有 `t` 说明 cookie 被截断或已过期，
    /// 这种情况按未登录处理，让 UI 引导重新授权。
    static var isLoggedIn: Bool {
        uid > 0 && !token.isEmpty
    }

    /// 昵称缓存。`KuGoo` 里的 `NickName` 是 `%uXXXX` 转义，已解码。
    static var nickname: String {
        UserDefaults.standard.string(forKey: nicknameKey) ?? ""
    }

    /// 头像 URL。酷狗给的是 `http://imge.kugou.com/...`，统一升到 https。
    static var avatarURLString: String {
        UserDefaults.standard.string(forKey: avatarKey) ?? ""
    }

    /// 资料写入时间。用于账号页判断要不要重解析。
    static var profileFetchedAt: Date? {
        let stamp = UserDefaults.standard.double(
            forKey: profileFetchedAtKey
        )
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    /// 诊断用：cookie 名列表（不含值）。
    static var cookieNames: [String] {
        let header = cookieHeader
        guard !header.isEmpty else { return [] }
        return header.split(separator: ";").compactMap { pair in
            let trimmed = pair.trimmingCharacters(in: .whitespaces)
            guard let separator = trimmed.firstIndex(of: "=") else {
                return nil
            }
            let name = String(trimmed[..<separator])
            return name.isEmpty ? nil : name
        }
    }

    /// 取单个 cookie 值（键名大小写不敏感），找不到返回 nil。
    static func cookieValue(_ name: String) -> String? {
        let header = cookieHeader
        guard !header.isEmpty else { return nil }
        let target = name.lowercased()
        for pair in header.split(separator: ";") {
            let trimmed = pair.trimmingCharacters(in: .whitespaces)
            guard let separator = trimmed.firstIndex(of: "=") else {
                continue
            }
            let key = String(trimmed[..<separator]).lowercased()
            guard key == target else { continue }
            let value = String(trimmed[trimmed.index(after: separator)...])
            if !value.isEmpty { return value }
        }
        return nil
    }

    // MARK: - 保存

    /// 登录成功后写入整串 cookie，并立即解析出 id / 昵称 / 头像。
    ///
    /// 返回是否拿到了可用的登录态；拿不到时只存 cookie，不写 id，
    /// 避免 UI 显示成「已登录但没有资料」。
    @discardableResult
    static func save(cookieHeader: String) -> Bool {
        let trimmed = cookieHeader.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !trimmed.isEmpty else { return false }
        let defaults = UserDefaults.standard
        defaults.set(trimmed, forKey: cookieKey)
        refreshProfileFromCookie()
        return isLoggedIn
    }

    /// 从 cookie 重新解析账号资料。登录后、下拉刷新时调用。
    static func refreshProfileFromCookie() {
        let defaults = UserDefaults.standard
        let fields = kuGooFields

        let rawID = fields["KugooID"]
            ?? cookieValue("KugooID")
            ?? cookieValue("userid")
            ?? ""
        let parsedID = Int(rawID.filter(\.isNumber)) ?? 0
        if parsedID > 0 {
            defaults.set(parsedID, forKey: uidKey)
        } else {
            // 换号时新 cookie 若解析不出 id，不能留着上一个账号的 id，
            // 否则「有 id + 新 token」会被误判成登录成功。
            defaults.removeObject(forKey: uidKey)
        }

        if let name = fields["NickName"], !name.isEmpty {
            defaults.set(name, forKey: nicknameKey)
        }
        if let picture = fields["Pic"], !picture.isEmpty,
           let upgraded = secureImageURL(picture) {
            defaults.set(upgraded.absoluteString, forKey: avatarKey)
        }
        defaults.set(
            Date().timeIntervalSince1970,
            forKey: profileFetchedAtKey
        )
    }

    /// 让下次账号页重新解析 cookie。与 QQ 的同名方法语义一致。
    static func invalidateProfileCache() {
        UserDefaults.standard.removeObject(forKey: profileFetchedAtKey)
    }

    /// 退出登录：只清酷狗自己的 key。
    static func clear() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: cookieKey)
        defaults.removeObject(forKey: uidKey)
        defaults.removeObject(forKey: nicknameKey)
        defaults.removeObject(forKey: avatarKey)
        defaults.removeObject(forKey: profileFetchedAtKey)
        defaults.removeObject(forKey: appTokenKey)
    }

    // MARK: - KuGoo 字段解析

    /// 把 `KuGoo` cookie 解成键值表。
    ///
    /// 形如 `KugooID=379802846&KugooPwd=…&NickName=%u987a&Pic=http://…`。
    private static var kuGooFields: [String: String] {
        guard let raw = cookieValue("KuGoo"), !raw.isEmpty else { return [:] }
        return parseQuery(raw)
    }

    private static func parseQuery(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in raw.split(separator: "&") {
            let parts = pair.split(
                separator: "=",
                maxSplits: 1,
                omittingEmptySubsequences: false
            )
            guard parts.count == 2 else { continue }
            let key = String(parts[0])
            guard !key.isEmpty else { continue }
            result[key] = decodeEscapes(String(parts[1]))
        }
        return result
    }

    /// 解码酷狗的转义：既支持标准的 `%XX`，也支持非标准的 `%uXXXX`。
    ///
    /// `NickName=%u987a` 就是「顺」。整段按 UTF-8 还原，
    /// 避免中文被按单字节截断成乱码。
    private static func decodeEscapes(_ value: String) -> String {
        guard value.contains("%") else { return value }
        var bytes: [UInt8] = []
        var result = ""
        var index = value.startIndex

        func flush() {
            guard !bytes.isEmpty else { return }
            result += String(decoding: bytes, as: UTF8.self)
            bytes.removeAll(keepingCapacity: true)
        }

        while index < value.endIndex {
            let character = value[index]
            guard character == "%" else {
                flush()
                result.append(character)
                index = value.index(after: index)
                continue
            }

            let marker = value.index(after: index)
            guard marker < value.endIndex else {
                flush()
                result.append(character)
                break
            }

            if value[marker] == "u" || value[marker] == "U" {
                let start = value.index(after: marker)
                let end = value.index(
                    start,
                    offsetBy: 4,
                    limitedBy: value.endIndex
                ) ?? value.endIndex
                if let code = UInt32(value[start..<end], radix: 16),
                   let scalar = Unicode.Scalar(code) {
                    flush()
                    result.append(Character(scalar))
                    index = end
                    continue
                }
            } else {
                let end = value.index(
                    marker,
                    offsetBy: 2,
                    limitedBy: value.endIndex
                ) ?? value.endIndex
                if let byte = UInt8(value[marker..<end], radix: 16) {
                    bytes.append(byte)
                    index = end
                    continue
                }
            }

            flush()
            result.append(character)
            index = value.index(after: index)
        }

        flush()
        return result
    }

    private static func secureImageURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//") {
            return URL(string: "https:" + trimmed)
        }
        if trimmed.lowercased().hasPrefix("http://") {
            let remainder = String(trimmed.dropFirst("http://".count))
            return URL(string: "https://" + remainder)
        }
        if trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed)
        }
        return URL(string: "https://" + trimmed)
    }
}
