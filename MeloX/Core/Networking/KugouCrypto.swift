import Foundation
import CryptoKit
import Security
import CommonCrypto

/// 酷狗 app 端签名与登录所需的加密原语。
///
/// 与 `NeteaseDirectClient` 里的 weapi 加密同构（MD5 / AES-CBC / RSA raw），
/// 但盐值、公钥、补位方向都不同，所以独立实现，不混用。
///
/// 参考的是酷狗客户端协议的可复现实现（KuGouMusicApi 的 helper.js / crypto.js），
/// 只用于让官方服务器接受「来自本账号本人」的请求，不涉及会员/DRM 绕过。
nonisolated enum KugouCrypto {
    // MARK: - MD5

    static func md5Hex(_ value: String) -> String {
        Insecure.MD5.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    static func md5Hex(_ data: Data) -> String {
        Insecure.MD5.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    // MARK: - 签名

    /// Android 签名：`MD5(盐 + 排序后 key=value + body + 盐)`。
    /// 参数值里的对象先转 JSON（compact，无空格）。
    static func androidSignature(
        params: [String: Any],
        body: String = "",
        salt: String = kugouSalt
    ) -> String {
        let joined = params.keys.sorted().map { key in
            let value = params[key] ?? ""
            if let object = value as? [Any] {
                return "\(key)=\(jsonCompact(object))"
            }
            if let object = value as? [String: Any] {
                return "\(key)=\(jsonCompact(object))"
            }
            return "\(key)=\(value)"
        }.joined()
        return md5Hex(salt + joined + body + salt)
    }

    /// `signParamsKey(data)` = `MD5(appid + 盐 + clientver + data)`。
    static func signParamsKey(_ data: String) -> String {
        md5Hex("\(kugouAppID)\(kugouSalt)\(kugouClientVersion)\(data)")
    }

    // MARK: - AES-CBC

    /// 酷狗 cryptoAesEncrypt：key/iv 都是 ASCII 字符串，PKCS7 填充，输出 hex。
    /// 登录模块用固定 key/iv；生成 encryptParams 时用随机 key（由调用方传入）。
    static func aesCBCEncrypt(
        _ plain: String,
        key: String,
        iv: String
    ) throws -> String {
        guard let keyData = key.data(using: .utf8),
              let ivData = iv.data(using: .utf8) else {
            throw KugouCryptoError.encoding
        }
        let data = Data(plain.utf8)
        var output = Data(count: data.count + kCCBlockSizeAES128)
        let outputCapacity = output.count
        var outputLength = 0
        let status = output.withUnsafeMutableBytes { outBytes in
            data.withUnsafeBytes { inBytes in
                keyData.withUnsafeBytes { keyBytes in
                    ivData.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(kCCEncrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress,
                            keyData.count,
                            ivBytes.baseAddress,
                            inBytes.baseAddress,
                            data.count,
                            outBytes.baseAddress,
                            outputCapacity,
                            &outputLength
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw KugouCryptoError.crypt(status) }
        output.removeSubrange(outputLength..<output.count)
        return output.map { String(format: "%02x", $0) }.joined()
    }

    /// 解密 `secu_params`：AES-CBC，输入 hex 字符串。
    static func aesCBCDecrypt(
        hex: String,
        key: String,
        iv: String
    ) throws -> String {
        guard let cipher = hex.hexData,
              let keyData = key.data(using: .utf8),
              let ivData = iv.data(using: .utf8) else {
            throw KugouCryptoError.encoding
        }
        var output = Data(count: cipher.count + kCCBlockSizeAES128)
        let outputCapacity = output.count
        var outputLength = 0
        let status = output.withUnsafeMutableBytes { outBytes in
            cipher.withUnsafeBytes { inBytes in
                keyData.withUnsafeBytes { keyBytes in
                    ivData.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress,
                            keyData.count,
                            ivBytes.baseAddress,
                            inBytes.baseAddress,
                            cipher.count,
                            outBytes.baseAddress,
                            outputCapacity,
                            &outputLength
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw KugouCryptoError.crypt(status) }
        output.removeSubrange(outputLength..<output.count)
        return String(data: output, encoding: .utf8) ?? ""
    }

    // MARK: - RSA (PKCS#1 v1.5 raw)

    /// 酷狗 `cryptoRSAEncrypt`：明文 UTF-8 字节在 **128 字节块的高位侧前补零**，
    /// 然后做 raw RSA（m^e mod n），输出大端 hex **大写**。
    ///
    /// 与 weapi 的 reversed + 尾部补零不同，务必不要复用那套。
    static func rsaEncrypt(_ plain: String) throws -> String {
        guard let der = Data(base64Encoded: Self.rsaPublicKeyDer),
              der.count > 22 else {
            throw KugouCryptoError.encoding
        }
        // SecKeyCreateWithData 需要 PKCS#1 裸 DER（去掉 22 字节的 SubjectPublicKeyInfo 头）
        let pkcs1 = der.dropFirst(22)
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits: 1_024,
        ]
        var keyError: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(
            pkcs1 as CFData,
            attributes as CFDictionary,
            &keyError
        ) else {
            if let error = keyError?.takeRetainedValue() {
                throw error
            }
            throw KugouCryptoError.encoding
        }

        let blockSize = SecKeyGetBlockSize(key)  // 128
        let message = Data(plain.utf8)
        guard message.count <= blockSize else { throw KugouCryptoError.encoding }
        // 酷狗 cryptoRSAEncrypt：padded.set(buffer)，明文放块开头，右侧补零。
        var padded = Data(repeating: 0, count: blockSize)
        padded.replaceSubrange(0..<message.count, with: message)

        var encryptError: Unmanaged<CFError>?
        guard let encrypted = SecKeyCreateEncryptedData(
            key,
            .rsaEncryptionRaw,
            padded as CFData,
            &encryptError
        ) as Data? else {
            if let error = encryptError?.takeRetainedValue() {
                throw error
            }
            throw KugouCryptoError.encoding
        }
        return encrypted.map { String(format: "%02X", $0) }.joined()
    }

    // MARK: - JSON

    /// compact JSON（无空格），数组/字典顺序按业务传入，不排序。
    static func jsonCompact(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: []),
              let string = String(data: data, encoding: .utf8) else {
            return ""
        }
        return string
    }

    /// 登录 dataMap 序列化：酷狗 JS 用 JSON.stringify，键顺序按对象字面量。
    /// Swift 字典无序，这里用 `.sortedKeys` 保证签名与请求体完全一致（同一份字符串）。
    static func requestBody(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: - 常量

    static let kugouSalt = "OIlwieks28dk2k092lksi2UIkp"
    static let kugouAppID = 1005
    static let kugouClientVersion = 20489

    /// 标准版 app RSA 公钥（SPKI base64）。
    private static let rsaPublicKeyDer =
        "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDIAG7QOELSYoIJvTFJhMpe1s/gbjDJX51HBNnEl5HXqTW6lQ7LC8jr9fWZTwusknp+sVGzwd40MwP6U5yDE27M/X1+UR4tvOGOqp94TJtQ1EPnWGWXngpeIW5GxoQGao1rmYWAu6oi1z9XkChrsUdC6DJE5E221wf/4WLFxwAtRQIDAQAB"

    /// 标准版登录接口的固定 AES key/iv（login_token.js）。
    static let loginKey = "90b8382a1bb4ccdcf063102053fd75b8"
    static let loginIV = "f063102053fd75b8"
}

nonisolated enum KugouCryptoError: Error {
    case encoding
    case crypt(CCStatus)
}

private extension String {
    var hexData: Data? {
        var data = Data()
        var index = startIndex
        while index < endIndex {
            let next = self.index(index, offsetBy: 2, limitedBy: endIndex) ?? endIndex
            guard let byte = UInt8(String(self[index..<next]), radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }
}
