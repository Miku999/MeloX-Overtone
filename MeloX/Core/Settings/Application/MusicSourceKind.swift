import Foundation

/// 音乐源。同一时刻只有一个生效。
///
/// v10 里 QQ 音乐靠一个独立的布尔开关（`qq.melox.backend.enabled.v1`）接管数据源。
/// 再接一个酷狗就会变成两个开关互相遮挡：都开着时谁先命中谁赢，用户无法预期。
/// 这里把真值收敛成单一枚举，QQ 的旧开关退化成它的派生值，
/// `NeteaseAPI` 等 41 处 `if QQMusicBackend.enabled` 一行都不用改。
nonisolated enum MusicSourceKind:
    String,
    CaseIterable,
    Identifiable,
    Codable,
    Sendable
{
    /// 原生网易云链路。
    case netease
    /// QQ 音乐。
    case qq
    /// 酷狗音乐。
    case kugou

    var id: String { rawValue }

    var title: String {
        switch self {
        case .netease: L10n.string("ui.music_source.netease")
        case .qq: L10n.string("ui.music_source.qq")
        case .kugou: L10n.string("ui.music_source.kugou")
        }
    }

    /// 是否已经接入完成。
    ///
    /// 未接入的音源不出现在设置页，也不会被 `MusicSourcePreference.current`
    /// 返回——否则历史残留值会把 App 锁在一个取不到数据的分支上。
    var isAvailable: Bool {
        switch self {
        case .netease, .qq, .kugou:
            return true
        }
    }

    /// 设置页里可选的音源，顺序即展示顺序。
    static var available: [MusicSourceKind] {
        allCases.filter(\.isAvailable)
    }
}

/// 当前音源的持久化读写。
///
/// `nonisolated`：`QQMusicClient.comm()` 在后台构造请求体时要读它，
/// 项目默认 `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`，不标注会被拖回主线程。
nonisolated enum MusicSourcePreference {
    static let key = "music.source.kind.v1"

    /// v10 用过的布尔开关，只读，用于把老用户的选择迁移过来。
    private static let legacyQQEnabledKey = "qq.melox.backend.enabled.v1"

    static var current: MusicSourceKind {
        get {
            let defaults = UserDefaults.standard
            if let raw = defaults.string(forKey: key),
               let kind = MusicSourceKind(rawValue: raw),
               kind.isAvailable {
                return kind
            }
            // 迁移：v10 只写过一个布尔值，没写过就当 QQ（与 v10 默认一致）。
            if defaults.object(forKey: legacyQQEnabledKey) != nil {
                return defaults.bool(forKey: legacyQQEnabledKey) ? .qq : .netease
            }
            return .qq
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
        }
    }

    static var isQQMusic: Bool {
        current == .qq
    }
}
