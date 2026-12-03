import Foundation

/// 酷狗音乐数据源开关。
///
/// 与 `QQMusicBackend` 平行：两个都是 `MusicSourcePreference.current` 的派生值，
/// 所以天然互斥，不会出现「两个都开、谁先命中谁赢」的歧义。
nonisolated enum KugouBackend {
    /// 编译期总开关：设为 false 可彻底移除酷狗链路。
    static let compilationEnabled = true

    static var enabled: Bool {
        get {
            guard compilationEnabled else { return false }
            return MusicSourcePreference.current == .kugou
        }
        set {
            guard compilationEnabled else { return }
            if newValue {
                MusicSourcePreference.current = .kugou
            } else if MusicSourcePreference.current == .kugou {
                MusicSourcePreference.current = .netease
            }
        }
    }
}
