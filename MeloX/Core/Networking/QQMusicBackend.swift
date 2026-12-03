import Foundation

/// 数据源开关。
///
/// v10 里这是一个独立的 UserDefaults 布尔值，默认 true（装完就是 QQ 源）。
/// 接入酷狗后音源变成三选一，真值统一收敛到 `MusicSourcePreference.current`；
/// 这里保留同名开关，让 `NeteaseAPI` 等 41 处 `if QQMusicBackend.enabled`
/// 一行都不用改，行为与 v10 完全一致。
nonisolated enum QQMusicBackend {
    /// 编译期总开关：设为 false 可彻底移除 QQ 链路并保留原网易云行为。
    static let compilationEnabled = true

    static var enabled: Bool {
        get {
            guard compilationEnabled else { return false }
            return MusicSourcePreference.current == .qq
        }
        set {
            MusicSourcePreference.current = newValue ? .qq : .netease
        }
    }
}
