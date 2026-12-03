import Foundation

/// 酷狗 app 端设备指纹。
///
/// 关键约束：**guid / mid / dfid 一旦生成必须持久化**——它们和 token 绑定，
/// 每次登录换一套会让服务端认为是新设备，已登录的 token 失效。
///
/// 算法复现自客户端协议：
/// - `guid = UUIDv4`，`mid = 十进制(MD5(guid) 当作 16 进制大整数)`
/// - `dfid = 24 位大写字母/数字`
///
/// 与 `KugouAuthStore` 一样只落本机 UserDefaults，key 前缀独立。
nonisolated enum KugouDeviceFingerprint {
    private static let guidKey = "kugou.melox.device.guid.v1"
    private static let midKey = "kugou.melox.device.mid.v1"
    private static let dfidKey = "kugou.melox.device.dfid.v1"

    private static let lock = NSLock()

    /// 设备 GUID（UUID v4 字符串）。首次访问生成并持久化。
    static var guid: String {
        lock.lock()
        defer { lock.unlock() }
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: guidKey), !stored.isEmpty {
            return stored
        }
        let fresh = uuidV4()
        defaults.set(fresh, forKey: guidKey)
        return fresh
    }

    /// MID：MD5(guid) 视作 16 进制大整数，转十进制字符串（约 39 位）。
    static var mid: String {
        lock.lock()
        defer { lock.unlock() }
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: midKey), !stored.isEmpty {
            return stored
        }
        let value = hexToDecimal(KugouCrypto.md5Hex(guid))
        defaults.set(value, forKey: midKey)
        return value
    }

    /// 设备指纹 ID（24 位大写字母 + 数字）。
    static var dfid: String {
        lock.lock()
        defer { lock.unlock() }
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: dfidKey), !stored.isEmpty {
            return stored
        }
        let pool = Array("1234567890ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var generator = SystemRandomNumberGenerator()
        let fresh = String((0..<24).compactMap { _ in
            pool.randomElement(using: &generator)
        })
        defaults.set(fresh, forKey: dfidKey)
        return fresh
    }

    /// 签名用的默认参数（与 request.js 的 defaultParams 对齐）。
    /// token / userid 由调用方按登录态决定要不要加。
    static func defaultParams(token: String?, userid: Int?) -> [String: Any] {
        var params: [String: Any] = [
            "dfid": dfid,
            "mid": mid,
            "uuid": "-",
            "appid": KugouCrypto.kugouAppID,
            "clientver": KugouCrypto.kugouClientVersion,
            "clienttime": Int(Date().timeIntervalSince1970),
        ]
        if let token, !token.isEmpty {
            params["token"] = token
        }
        if let userid, userid > 0 {
            params["userid"] = userid
        }
        return params
    }

    /// 公共请求头（kg-* 固定标识）。
    static func headers(clienttime: Int) -> [String: String] {
        [
            "dfid": dfid,
            "clienttime": String(clienttime),
            "mid": mid,
            "kg-rc": "1",
            "kg-thash": "5d816a0",
            "kg-rec": "1",
            "kg-rf": "B9EDA08A64250DEFFBCADDEE00F8F25F",
            "User-Agent": "Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi",
        ]
    }

    /// 退出登录时是否要清设备指纹：**不清**。
    /// 设备身份与账号无关，保留才能支撑下次登录换 token 仍被识别为同一设备。
    static func resetForTesting() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: guidKey)
        defaults.removeObject(forKey: midKey)
        defaults.removeObject(forKey: dfidKey)
    }

    // MARK: - 内部

    private static func uuidV4() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<16).map { _ in UInt8.random(in: 0...255, using: &generator) }
        var b = bytes
        b[6] = (b[6] & 0x0f) | 0x40
        b[8] = (b[8] & 0x3f) | 0x80
        let hex = b.map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(8)) + "-" + String(hex.dropFirst(8).prefix(4)) + "-" +
               String(hex.dropFirst(12).prefix(4)) + "-" +
               String(hex.dropFirst(16).prefix(4)) + "-" +
               String(hex.dropFirst(20))
    }

    /// 16 进制字符串 → 十进制字符串，纯字符串大整数运算。
    /// 128 bit 最多 39 位十进制，手工逐位乘 16 加低位即可。
    private static func hexToDecimal(_ hex: String) -> String {
        var decimal = "0"
        for character in hex.lowercased() {
            guard let digit = character.hexDigitValue else { continue }
            var carry = digit
            var reversed = [Character]()
            for char in decimal.reversed() {
                guard let value = char.wholeNumberValue else { continue }
                let product = value * 16 + carry
                reversed.append(Character(UnicodeScalar(48 + product % 10)!))
                carry = product / 10
            }
            while carry > 0 {
                reversed.append(Character(UnicodeScalar(48 + carry % 10)!))
                carry /= 10
            }
            decimal = String(reversed.reversed())
        }
        return decimal
    }
}
