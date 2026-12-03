import Foundation

/// 酷狗线上模型 → MeloX 领域模型的适配器。
///
/// 与 `QQModelAdapter` 同模式：静态工具，UI / Store 层零改动。
/// 酷狗没有 mid 体系，播放与歌词都靠 32 位 `hash`，
/// 所以这里每造一首歌都往 `KugouHashRegistry` 登记 `id ↔ hash`。
nonisolated enum KugouAdapter {
    /// 封面尺寸占位符。酷狗给的是 `http://imge.kugou.com/stdmusic/{size}/…`，
    /// 按 App 里封面缓存的实际尺寸取 480 就够，再大会白白多下几百 KB。
    private static let coverSize = "480"

    // MARK: - 搜索

    static func song(from item: KugouSearchItem) -> Song? {
        guard !item.fileHash.isEmpty else { return nil }
        let title = cleanEm(item.songName)
        guard !title.isEmpty else { return nil }

        var artists: [Artist] = (item.singers ?? []).compactMap { singer in
            guard let name = singer.name, !name.isEmpty else { return nil }
            return Artist(id: singer.id ?? 0, name: cleanEm(name))
        }
        if artists.isEmpty {
            let fallback = cleanEm(item.singerName)
            if !fallback.isEmpty {
                artists = [Artist(id: 0, name: fallback)]
            }
        }

        let albumID = Int(item.albumID ?? "") ?? 0
        let albumName = cleanEm(item.albumName ?? "")
        let album = albumName.isEmpty
            ? nil
            : Album(
                id: albumID,
                name: albumName,
                picURL: coverURL(item.image)?.absoluteString
            )

        let identifier = KugouHashRegistry.shared.songID(for: item.fileHash)
        return Song(
            id: identifier,
            name: title,
            artists: artists,
            album: album,
            durationMS: max(item.duration ?? 0, 0) * 1_000,
            kugouHash: item.fileHash
        )
    }

    // MARK: - 榜单

    static func song(from item: KugouRankSong) -> Song? {
        guard !item.hash.isEmpty else { return nil }
        let title = cleanEm(item.songName)
        guard !title.isEmpty else { return nil }

        var artists: [Artist] = (item.authors ?? []).compactMap { author in
            guard let name = author.authorName, !name.isEmpty else { return nil }
            return Artist(id: 0, name: cleanEm(name))
        }
        // 榜单偶尔不带 authors，用 `filename`（"歌手 - 歌名"）兜底。
        if artists.isEmpty, let fileName = item.fileName,
           let separator = fileName.range(of: " - ") {
            let name = String(fileName[..<separator.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            if !name.isEmpty {
                artists = [Artist(id: 0, name: name)]
            }
        }

        let identifier = KugouHashRegistry.shared.songID(for: item.hash)
        return Song(
            id: identifier,
            name: title,
            artists: artists,
            durationMS: max(item.duration ?? 0, 0) * 1_000,
            kugouHash: item.hash
        )
    }

    // MARK: - 播放信息

    /// 用 `getSongInfo` 的响应补全一首歌。`hash` 必须显式传进来——
    /// 响应里的 `hash` 字段在部分曲目上为空。
    static func song(from info: KugouSongInfo, hash: String) -> Song? {
        guard !hash.isEmpty else { return nil }
        let title = cleanEm(info.songName ?? "").nonEmpty()
            ?? cleanEm(info.fileName ?? "").nonEmpty()
        guard let title else { return nil }

        let artistName = cleanEm(info.singerName ?? "")
        let artists = artistName.isEmpty
            ? []
            : [Artist(id: 0, name: artistName)]

        let identifier = KugouHashRegistry.shared.songID(for: hash)
        return Song(
            id: identifier,
            name: title,
            artists: artists,
            album: info.albumID.map {
                Album(
                    id: $0,
                    name: "",
                    picURL: coverURL(info.albumImage)?.absoluteString
                )
            },
            durationMS: max(info.timeLength ?? 0, 0) * 1_000,
            kugouHash: hash
        )
    }

    // MARK: - 专辑 / 歌手详情

    /// 专辑详情：`album/info` 的响应。
    static func album(from info: KugouAlbumInfo) -> Album? {
        guard let id = info.albumID, id > 0 else { return nil }
        let name = cleanEm(info.albumName ?? "")
        guard !name.isEmpty else { return nil }
        var artists: [Artist] = []
        if let singerName = info.singerName,
           !singerName.isEmpty {
            artists = [Artist(
                id: info.singerID ?? 0,
                name: cleanEm(singerName)
            )]
        }
        return Album(
            id: id,
            name: name,
            picURL: coverURL(info.image)?.absoluteString,
            artists: artists,
            publishTime: parseDate(info.publishTime),
            size: info.songCount,
            albumDescription: info.intro?.nonEmpty()
        )
    }

    /// 歌手专辑列表：`singer/album` 的单条响应。
    static func album(from item: KugouSingerAlbum) -> Album? {
        guard let id = item.albumID, id > 0 else { return nil }
        let name = cleanEm(item.albumName ?? "")
        guard !name.isEmpty else { return nil }
        var artists: [Artist] = []
        if let singerName = item.singerName, !singerName.isEmpty {
            artists = [Artist(
                id: item.singerID ?? 0,
                name: cleanEm(singerName)
            )]
        }
        return Album(
            id: id,
            name: name,
            picURL: coverURL(item.image)?.absoluteString,
            artists: artists,
            publishTime: parseDate(item.publishTime),
            size: item.songCount
        )
    }

    /// 歌手详情：`singer/info` 的响应。
    static func artist(from info: KugouSingerInfo, fallbackID: Int) -> Artist {
        let name = cleanEm(info.singerName ?? "").nonEmpty()
            ?? L10n.string("ui.metadata.unknown_artist")
        let imageURL = coverURL(info.image)?.absoluteString
        return Artist(
            id: info.singerID ?? fallbackID,
            name: name,
            picURL: imageURL,
            avatarURL: imageURL
        )
    }

    /// 专辑歌曲 / 歌手歌曲：`album/song`、`singer/song` 的单条响应。
    ///
    /// 这两处都没有可靠的 `songname`，歌名要从 `filename`（"歌手 - 歌名"）拆；
    /// 拆不出来时退回 `songName`，都不行就跳过这条，不造"未知歌曲"占位。
    static func song(from detail: KugouDetailSong) -> Song? {
        guard !detail.hash.isEmpty else { return nil }
        let (name, artistName) = splitFileName(detail.fileName)
        let title = cleanEm(detail.songName ?? "").nonEmpty()
            ?? name.nonEmpty()
        guard let title else { return nil }

        var artists: [Artist] = []
        let primary = cleanEm(detail.singerName ?? "").nonEmpty()
            ?? artistName.nonEmpty()
        if let primary {
            artists = [Artist(id: 0, name: primary)]
        }

        let albumID = Int(detail.albumID ?? "") ?? 0
        let albumName = cleanEm(detail.albumName ?? "")
        let album: Album? = (albumID > 0 || !albumName.isEmpty)
            ? Album(id: albumID, name: albumName)
            : nil

        let identifier = KugouHashRegistry.shared.songID(for: detail.hash)
        return Song(
            id: identifier,
            name: title,
            artists: artists,
            album: album,
            durationMS: max(detail.duration ?? 0, 0) * 1_000,
            kugouHash: detail.hash
        )
    }

    /// "歌手 - 歌名" 拆分。只切第一个分隔符，
    /// 支持 `songName` 里本身带 " - " 的情况。
    private static func splitFileName(_ value: String?) -> (name: String, artist: String) {
        guard let value, !value.isEmpty else { return ("", "") }
        guard let separator = value.range(of: " - ") else { return (value, "") }
        let artist = String(value[..<separator.lowerBound])
            .trimmingCharacters(in: .whitespaces)
        let name = String(value[separator.upperBound...])
            .trimmingCharacters(in: .whitespaces)
        return (name, artist)
    }

    /// 酷狗发布时间 `2017-02-22 00:00:00` → 毫秒时间戳。
    /// 与 `QQMusicAPI.parseDate` 保持一致，只多兼容带时分秒的形式。
    private static func parseDate(_ value: String?) -> Double? {
        guard let value, !value.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let date = formatter.date(from: value)
            ?? {
                formatter.dateFormat = "yyyy-MM-dd"
                return formatter.date(from: value)
            }()
        return date.map { $0.timeIntervalSince1970 * 1_000 }
    }

    // MARK: - 文本与图片

    /// 搜索结果会把命中的关键词包进 `<em>`，直接显示会露出标签。
    static func cleanEm(_ value: String) -> String {
        guard value.contains("<") else { return value }
        var output = value
        for tag in ["<em>", "</em>", "<EM>", "</EM>", "<b>", "</b>"] {
            output = output.replacingOccurrences(of: tag, with: "")
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 酷狗封面：替换 `{size}` 占位符，并把 http 升到 https。
    static func coverURL(_ value: String?) -> URL? {
        guard let value else { return nil }
        var trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("{size}") {
            trimmed = trimmed.replacingOccurrences(of: "{size}", with: coverSize)
        }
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

private extension String {
    /// 空串返回 nil，省掉调用处的判空。
    func nonEmpty() -> String? {
        isEmpty ? nil : self
    }
}
