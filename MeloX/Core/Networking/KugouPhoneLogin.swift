import Foundation

/// 酷狗 app 端手机号验证码登录。
///
/// 网页登录（`KugouLoginView`）只能拿匿名 cookie，个人歌单接口不认；
/// 这里走 app 端 `login_by_verifycode`，服务端直接返回 app token + userid，
/// 才能访问 cloudlist 的个人数据接口。
///
/// 流程严格对齐客户端协议：
/// 1. `send_mobile_code`（businessid=5, plat=3）发验证码；
/// 2. `login_by_verifycode`：mobile/code 做 AES 加密，
///    pk 用 RSA 加密时间戳+key，params 用随机 key 加密空对象。
nonisolated enum KugouPhoneLogin {
    /// 发送验证码。
    /// - Returns: 是否受理。假号码/风控会抛 `KugouSignedClient.ResponseError`。
    static func sendCode(mobile: String) async throws {
        let body: [String: Any] = [
            "businessid": 5,
            "mobile": mobile,
            "plat": 3,
        ]
        _ = try await KugouSignedClient.shared.postJSON(
            baseURL: "http://login.user.kugou.com",
            path: "/v7/send_mobile_code",
            body: body,
            // send_mobile_code 的 cookie 只带 mid；我们的签名头已经含 mid
            useAppToken: false
        )
    }

    /// 用验证码登录，成功时把 app token / userid 写入 `KugouAuthStore`。
    ///
    /// - Parameters:
    ///   - mobile: 手机号（11 位）
    ///   - code: 短信验证码
    /// - Returns: 登录得到的用户 id
    @discardableResult
    static func login(mobile: String, code: String) async throws -> Int {
        let dateMS = Int64(Date().timeIntervalSince1970 * 1_000)

        // 1. 生成一个随机 key（16 位小写字母数字），它同时用于：
        //    - AES 加密 mobile/code（结果作为 params）
        //    - RSA 加密时的 key 字段（服务端据此解出同一个 key 来解 params / secu_params）
        //    注意：login_by_verifycode 用的是随机 key，不是 login_token 的固定 key。
        let randomKey = randomLowerAlnum(16)
        let md5Key = KugouCrypto.md5Hex(randomKey)
        let aesKey = String(md5Key.prefix(32))
        let aesIV = String(md5Key.suffix(16))
        let encryptedCredentials = try KugouCrypto.aesCBCEncrypt(
            KugouCrypto.jsonCompact([
                "mobile": mobile,
                "code": code,
            ]),
            key: aesKey,
            iv: aesIV
        )

        // 2. pk：RSA 加密 clienttime_ms + 随机 key
        let pk = try KugouCrypto.rsaEncrypt(
            KugouCrypto.jsonCompact([
                "clienttime_ms": dateMS,
                "key": randomKey,
            ])
        )

        // 3. 掩码手机号：前 2 位 + ***** + 第 11 位
        let masked = maskMobile(mobile)

        let body: [String: Any] = [
            "plat": 1,
            "support_multi": 1,
            "t1": 0,
            "t2": 0,
            "clienttime_ms": dateMS,
            "mobile": masked,
            "key": KugouCrypto.signParamsKey(String(dateMS)),
            "pk": pk,
            "params": encryptedCredentials,
            "t3": "MCwwLDAsMCwwLDAsMCwwLDA=",
        ]

        let object = try await KugouSignedClient.shared.postJSON(
            baseURL: "https://loginserviceretry.kugou.com",
            path: "/v7/login_by_verifycode",
            body: body,
            extraHeaders: [
                "support-calm": "1",
                "User-Agent": "Android16-1070-11440-130-0-LOGIN-wifi",
            ],
            useAppToken: false
        )

        guard let data = object["data"] as? [String: Any] else {
            throw KugouSignedClient.ResponseError(
                errorCode: nil, status: object["status"] as? Int,
                message: "登录响应缺少 data"
            )
        }

        // secu_params 是 AES 加密的 token，用第一步随机 key 解密
        var token = data["token"] as? String ?? ""
        if let encryptedToken = data["secu_params"] as? String,
           !encryptedToken.isEmpty,
           let decrypted = try? KugouCrypto.aesCBCDecrypt(
               hex: encryptedToken, key: aesKey, iv: aesIV
           ) {
            if let json = try? JSONSerialization.jsonObject(with: Data(decrypted.utf8)) as? [String: Any],
               let fromJSON = json["token"] as? String, !fromJSON.isEmpty {
                token = fromJSON
            } else if !decrypted.isEmpty {
                token = decrypted
            }
        }

        let userid = (data["userid"] as? Int)
            ?? Int(data["userid"] as? String ?? "") ?? 0
        guard !token.isEmpty, userid > 0 else {
            throw KugouSignedClient.ResponseError(
                errorCode: nil, status: object["status"] as? Int,
                message: "登录响应缺少 token / userid"
            )
        }

        KugouAuthStore.saveAppToken(
            token,
            userid: userid,
            nickname: data["nickname"] as? String,
            avatar: data["avatar"] as? String
        )
        return userid
    }

    // MARK: - 内部

    private static func maskMobile(_ mobile: String) -> String {
        let chars = Array(mobile)
        guard chars.count >= 11 else { return mobile }
        return String(chars[0..<2]) + "*****" + String(chars[10])
    }

    private static func randomLowerAlnum(_ length: Int) -> String {
        let pool = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).compactMap { _ in
            pool.randomElement(using: &generator)
        })
    }
}
