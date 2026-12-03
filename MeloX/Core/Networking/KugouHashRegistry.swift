import Foundation

/// 酷狗曲目 id ↔ hash 注册表。
///
/// MeloX 全链路用 `Int` 作 `Song.id`，而酷狗的播放、歌词都要靠 32 位 `hash`。
/// 这里在适配阶段登记 `id -> hash`，播放 / 歌词阶段反查。
///
/// 命名空间：网易云 id 恒正，QQ 用真实 songid（正数），酷狗取
/// `-(1_000_000_000 + stableHash % 900_000_000)`，即 `-1e9 … -1.9e9`，
/// 三边永不相撞——下载缓存、播放记录、队列去重都靠 id 区分。
///
/// 与 `QQIDRegistry` 一样：可变状态全由 `NSLock` 保护，所以 `@unchecked Sendable`；
/// 类型 `nonisolated`，避免被默认 MainActor 隔离拖慢非主线程读取。
nonisolated final class KugouHashRegistry: @unchecked Sendable {
    static let shared = KugouHashRegistry()

    private let defaults: UserDefaults
    private let lock = NSLock()
    private let storageKey = "kugou.melox.hash.map.v1"

    private var idToHash: [Int: String]
    private var hashToID: [String: Int]

    /// 脏标记与合并落盘：搜索一次可能登记几十首，
    /// 每首全量序列化会明显卡顿，攒 0.6 秒写一次。
    private var dirty = false
    private var flushScheduled = false
    private static let flushQueue = DispatchQueue(
        label: "kugou.melox.hashregistry.flush",
        qos: .utility
    )

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var forward: [Int: String] = [:]
        var reverse: [String: Int] = [:]
        if let stored = defaults.dictionary(forKey: storageKey) as? [String: String] {
            for (key, value) in stored {
                guard let id = Int(key) else { continue }
                forward[id] = value
                reverse[value] = id
            }
        }
        idToHash = forward
        hashToID = reverse
    }

    // MARK: - 查询

    func hash(for songID: Int) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return idToHash[songID]
    }

    /// 已经登记过就复用原 id，保证同一首歌多次搜索结果 id 稳定。
    func songID(for hash: String) -> Int {
        guard !hash.isEmpty else { return 0 }
        lock.lock()
        if let existing = hashToID[hash] {
            lock.unlock()
            return existing
        }
        let identifier = Self.stableID(for: hash)
        idToHash[identifier] = hash
        hashToID[hash] = identifier
        dirty = true
        lock.unlock()
        scheduleFlush()
        return identifier
    }

    func register(songID: Int, hash: String) {
        guard songID != 0, !hash.isEmpty else { return }
        lock.lock()
        idToHash[songID] = hash
        hashToID[hash] = songID
        dirty = true
        lock.unlock()
        scheduleFlush()
    }

    // MARK: - id 生成

    /// 稳定的字符串哈希。Swift 的 `hashValue` 每个进程都会变，不能拿来做 id。
    static func stableID(for hash: String) -> Int {
        var value: UInt64 = 5_381
        for scalar in hash.unicodeScalars {
            value = value &* 33 &+ UInt64(scalar.value)
        }
        let offset = Int(value % 900_000_000)
        return -(1_000_000_000 + offset)
    }

    // MARK: - 落盘

    private func scheduleFlush() {
        lock.lock()
        if flushScheduled {
            lock.unlock()
            return
        }
        flushScheduled = true
        lock.unlock()

        Self.flushQueue.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.flushIfNeeded()
        }
    }

    private func flushIfNeeded() {
        lock.lock()
        guard dirty else {
            flushScheduled = false
            lock.unlock()
            return
        }
        dirty = false
        flushScheduled = false
        let snapshot = idToHash.reduce(into: [String: String]()) {
            $0[String($1.key)] = $1.value
        }
        lock.unlock()

        defaults.set(snapshot, forKey: storageKey)
    }
}
