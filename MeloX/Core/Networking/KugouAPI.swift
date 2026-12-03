import Foundation

/// 酷狗侧的能力缺口。
///
/// 单独一个错误类型，不动 `APIError`——那个枚举被很多 switch 用到，
/// 加 case 会牵动无关代码。
nonisolated enum KugouServiceError: LocalizedError {
    /// 该能力酷狗没有可用的公开接口（多为需要签名的用户接口）。
    case unsupported(String)
    case notLoggedIn
    case noPlayableSource

    var errorDescription: String? {
        switch self {
        case .unsupported(let feature):
            L10n.format("ui.kugou.error.unsupported", feature)
        case .notLoggedIn:
            L10n.string("ui.kugou.error.not_logged_in")
        case .noPlayableSource:
            L10n.string("ui.kugou.error.no_playable_source")
        }
    }
}

/// 酷狗音乐业务门面。
///
/// 方法签名与 `QQMusicAPI` **逐字对齐**（同样的名字、同样的标签、同样的返回类型），
/// 这样 `NeteaseAPI` 里每个分流点只需要照 QQ 那一行原样复制一份，
/// UI / Store / 播放器一行都不用改。
///
/// 实现状态按实测接口分三档：
/// - 已验证可用：搜索、免费曲播放直链、LRC 歌词、榜单、账号资料（从 cookie 解）、
///   专辑详情（`album/info` + `album/song`）、歌手详情（`singer/info` +
///   `singer/song` + `singer/album`）；
/// - 无公开接口：我的歌单 / 我喜欢 / 最近播放 / 订阅 / 关注（需客户端签名，不绕）；
/// - 无可用接口：个性化新歌 / 私人漫游 / 心动模式（酷狗未提供匿名等价接口）。
nonisolated struct KugouAPI: Sendable {
    private let client: KugouClient

    init(client: KugouClient = .shared) {
        self.client = client
    }

    /// 榜单 id → 名称由接口自己返回，这里只列已验证存在的 id。
    /// 顺序即首页 / 排行榜里的展示顺序。
    static let rankIDs = [8888, 6666, 23784, 24971, 31308, 31310, 31311, 31313]

    // MARK: - 搜索

    func search(
        _ keywords: String,
        kind: SearchKind,
        limit: Int = 30
    ) async throws -> SearchPayload {
        let trimmed = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SearchPayload(
                songs: nil,
                albums: nil,
                artists: nil,
                playlists: nil,
                podcasts: nil
            )
        }
        switch kind {
        case .songs:
            let items = try await searchItems(trimmed, limit: limit)
            let songs = items.compactMap(KugouAdapter.song(from:))
            return SearchPayload(
                songs: songs.isEmpty ? nil : songs,
                albums: nil,
                artists: nil,
                playlists: nil,
                podcasts: nil
            )
        case .artists:
            // 酷狗没有独立的歌手搜索接口，用歌曲结果里的歌手聚合，
            // 去重后按出现顺序截取。这是真实数据，不是拼的。
            let items = try await searchItems(trimmed, limit: max(limit * 4, 40))
            var seen = Set<String>()
            var artists: [Artist] = []
            for item in items {
                for singer in item.singers ?? [] {
                    guard let name = singer.name, !name.isEmpty else { continue }
                    let cleaned = KugouAdapter.cleanEm(name)
                    guard !seen.contains(cleaned) else { continue }
                    seen.insert(cleaned)
                    artists.append(
                        Artist(id: singer.id ?? 0, name: cleaned)
                    )
                    if artists.count >= limit { break }
                }
                if artists.count >= limit { break }
            }
            return SearchPayload(
                songs: nil,
                albums: nil,
                artists: artists.isEmpty ? nil : artists,
                playlists: nil,
                podcasts: nil
            )
        case .albums:
            let items = try await searchItems(trimmed, limit: max(limit * 2, 40))
            var seen = Set<String>()
            var albums: [Album] = []
            for item in items {
                let name = KugouAdapter.cleanEm(item.albumName ?? "")
                guard !name.isEmpty, let rawID = item.albumID,
                      let albumID = Int(rawID), albumID > 0,
                      !seen.contains(rawID) else { continue }
                seen.insert(rawID)
                albums.append(
                    Album(
                        id: albumID,
                        name: name,
                        picURL: KugouAdapter.coverURL(item.image)?
                            .absoluteString
                    )
                )
                if albums.count >= limit { break }
            }
            return SearchPayload(
                songs: nil,
                albums: albums.isEmpty ? nil : albums,
                artists: nil,
                playlists: nil,
                podcasts: nil
            )
        case .playlists, .podcasts:
            // 酷狗网页版歌单搜索要签名，没有可用路由。
            return SearchPayload(
                songs: nil,
                albums: nil,
                artists: nil,
                playlists: nil,
                podcasts: nil
            )
        }
    }

    func searchSuggestions(_ keywords: String) async throws -> [String] {
        // 酷狗没有匿名搜索建议接口，返回空数组，UI 会隐藏建议列表。
        []
    }

    private func searchItems(
        _ keywords: String,
        limit: Int
    ) async throws -> [KugouSearchItem] {
        var components = URLComponents(
            string: "https://songsearch.kugou.com/song_search_v2"
        )
        components?.queryItems = [
            URLQueryItem(name: "keyword", value: keywords),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pagesize", value: String(max(limit, 1))),
            URLQueryItem(name: "platform", value: "WebFilter"),
            URLQueryItem(name: "userid", value: "0"),
            URLQueryItem(name: "clientver", value: "2000"),
        ]
        guard let url = components?.url else {
            throw APIError.requestEncoding
        }
        let envelope: KugouSearchEnvelope = try await client.getJSON(url)
        return envelope.data?.lists ?? []
    }

    // MARK: - 曲目详情

    func songDetails(ids: [Int]) async throws -> [Song] {
        // 酷狗没有按 id 批量取详情，只能靠本地 hash 表反查。
        // 这个方法是给「从缓存恢复的队列」补数据的，调用频率低，
        // 顺序请求即可，不做并发。
        var result: [Song] = []
        for id in ids.prefix(30) {
            guard let hash = KugouHashRegistry.shared.hash(for: id) else {
                continue
            }
            if let info = try? await fetchSongInfo(hash: hash),
               let song = KugouAdapter.song(from: info, hash: hash) {
                result.append(song)
            }
        }
        return result
    }

    // MARK: - 播放

    func playbackSource(id: Int) async throws -> PlaybackSource {
        guard let hash = KugouHashRegistry.shared.hash(for: id) else {
            throw KugouServiceError.noPlayableSource
        }
        return try await requestPlaySource(hash: hash)
    }

    func playbackSource(for song: Song) async throws -> PlaybackSource {
        guard let hash = try resolveHash(for: song) else {
            throw KugouServiceError.noPlayableSource
        }
        return try await requestPlaySource(hash: hash)
    }

    func downloadSource(
        for song: Song,
        quality: MusicQuality
    ) async throws -> PlaybackSource {
        // 匿名接口只给 128k；更高档位要么要签名、要么要会员。
        // 如实返回同一档，不假装有 320k。
        try await playbackSource(for: song)
    }

    func songURL(id: Int) async throws -> URL {
        try await playbackSource(id: id).url
    }

    private func resolveHash(for song: Song) throws -> String? {
        if let hash = song.kugouHash, !hash.isEmpty {
            return hash
        }
        return KugouHashRegistry.shared.hash(for: song.id)
    }

    private func requestPlaySource(hash: String) async throws -> PlaybackSource {
        let info = try await fetchSongInfo(hash: hash)
        guard let raw = info.url, !raw.isEmpty,
              let url = Self.securePlaybackURL(raw) else {
            // 付费 / VIP 曲目接口不给直链（`pay_type: 3`、`error: "需要付费"`），
            // 如实报「无音源」，不绕过。
            throw KugouServiceError.noPlayableSource
        }
        return PlaybackSource(
            url: url,
            bitrate: (info.bitRate ?? 128) * 1_000,
            format: (info.extName?.isEmpty == false ? info.extName : "mp3")
        )
    }

    private func fetchSongInfo(hash: String) async throws -> KugouSongInfo {
        var components = URLComponents(
            string: "https://m.kugou.com/app/i/getSongInfo.php"
        )
        components?.queryItems = [
            URLQueryItem(name: "cmd", value: "playInfo"),
            URLQueryItem(name: "hash", value: hash),
        ]
        guard let url = components?.url else {
            throw APIError.requestEncoding
        }
        return try await client.getJSON(
            url,
            referer: "https://m.kugou.com/"
        )
    }

    private static func securePlaybackURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var components = URLComponents(string: trimmed)
        if components?.scheme?.lowercased() == "http" {
            components?.scheme = "https"
        }
        return components?.url
    }

    // MARK: - 歌词

    func lyrics(id: Int) async throws -> [LyricLine] {
        guard let hash = KugouHashRegistry.shared.hash(for: id) else {
            throw APIError.invalidResponse
        }
        return try await fetchLyrics(hash: hash)
    }

    func neteaseLyrics(id: Int) async throws -> NeteaseLyricPayload {
        // 酷狗只给行级 LRC，没有 YRC 那种逐字歌词，
        // 所以逐字 / 翻译 / 音译字段一律留空，不伪造。
        let lrc = try await fetchLyricText(id: id)
        return NeteaseLyricPayload(
            yrc: nil,
            lrc: lrc,
            translatedYRC: nil,
            translatedLRC: nil,
            romanizedYRC: nil,
            romanizedLRC: nil,
            isPureMusic: lrc.trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty
        )
    }

    private func fetchLyrics(hash: String) async throws -> [LyricLine] {
        guard let lrc = try await fetchLyricText(hash: hash) else {
            throw APIError.invalidResponse
        }
        return LyricParser.parseLRC(lrc)
    }

    private func fetchLyricText(id: Int) async throws -> String {
        guard let hash = KugouHashRegistry.shared.hash(for: id) else {
            throw APIError.invalidResponse
        }
        return try await fetchLyricText(hash: hash) ?? ""
    }

    /// 先搜候选，再下载 LRC。两步都匿名可用。
    private func fetchLyricText(hash: String) async throws -> String? {
        var searchComponents = URLComponents(
            string: "https://krcs.kugou.com/search"
        )
        searchComponents?.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "man", value: "yes"),
            URLQueryItem(name: "client", value: "mobi"),
            URLQueryItem(name: "hash", value: hash),
            URLQueryItem(name: "duration", value: "0"),
            URLQueryItem(name: "keyword", value: ""),
        ]
        guard let searchURL = searchComponents?.url else {
            throw APIError.requestEncoding
        }
        let search: KugouLyricSearch = try await client.getJSON(searchURL)
        guard let candidate = search.candidates?.first(where: {
            ($0.accesskey ?? "").isEmpty == false && ($0.id ?? "").isEmpty == false
        }) else {
            return nil
        }
        var downloadComponents = URLComponents(
            string: "https://lyrics.kugou.com/download"
        )
        downloadComponents?.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "id", value: candidate.id),
            URLQueryItem(name: "accesskey", value: candidate.accesskey),
            URLQueryItem(name: "fmt", value: "lrc"),
            URLQueryItem(name: "charset", value: "utf8"),
        ]
        guard let downloadURL = downloadComponents?.url else {
            throw APIError.requestEncoding
        }
        let download: KugouLyricDownload = try await client.getJSON(
            downloadURL,
            referer: "https://www.kugou.com/"
        )
        guard let content = download.content, !content.isEmpty,
              let data = Data(base64Encoded: content),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text
    }

    // MARK: - 榜单

    func toplists() async throws -> [Playlist] {
        // 逐个榜单拉详情，单个失败跳过，不让一个坏榜拖垮整页。
        var result: [Playlist] = []
        for rankID in Self.rankIDs {
            if let playlist = try? await fetchRank(rankID: rankID, limit: 30) {
                result.append(playlist)
            }
        }
        return result
    }

    func recommendedPlaylists(limit: Int = 10) async throws -> [Playlist] {
        Array(try await toplists().prefix(limit))
    }

    private func fetchRank(
        rankID: Int,
        limit: Int
    ) async throws -> Playlist {
        var infoComponents = URLComponents(
            string: "https://mobiles.kugou.com/api/v3/rank/info"
        )
        infoComponents?.queryItems = [
            URLQueryItem(name: "rankid", value: String(rankID))
        ]
        guard let infoURL = infoComponents?.url else {
            throw APIError.requestEncoding
        }
        let infoEnvelope: KugouRankInfoEnvelope = try await client.getJSON(
            infoURL
        )
        let info = infoEnvelope.data

        var songComponents = URLComponents(
            string: "https://mobiles.kugou.com/api/v3/rank/song"
        )
        songComponents?.queryItems = [
            URLQueryItem(name: "rankid", value: String(rankID)),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pagesize", value: String(max(limit, 1))),
            URLQueryItem(name: "ranktype", value: "2"),
        ]
        guard let songURL = songComponents?.url else {
            throw APIError.requestEncoding
        }
        let songEnvelope: KugouRankEnvelope = try await client.getJSON(songURL)
        let songs = (songEnvelope.data?.info ?? []).compactMap(
            KugouAdapter.song(from:)
        )

        return Playlist(
            id: rankID,
            name: info?.rankName ?? L10n.string("ui.kugou.title"),
            coverURLString: KugouAdapter.coverURL(info?.image)?.absoluteString,
            playlistDescription: info?.intro,
            trackCount: songEnvelope.data?.total ?? songs.count,
            toplistType: "kugou",
            tracks: songs,
            trackIDs: songs.map { TrackReference(id: $0.id) }
        )
    }

    func topSongs(
        region: HomeMusicRegion,
        limit: Int = 12
    ) async throws -> [Song] {
        // 只取飙升榜，够首页用，也不至于一上来并发打 8 个榜。
        let playlist = try await fetchRank(rankID: 6666, limit: limit)
        return playlist.tracks
    }

    func dailySongs(afresh: Bool = false) async throws -> [Song] {
        // 酷狗没有个性化日推的公开接口，用飙升榜顶替——真实数据，不是假歌单。
        let playlist = try await fetchRank(rankID: 6666, limit: 30)
        return playlist.tracks
    }

    func homePage(
        refresh: Bool = false,
        cursor: String? = nil
    ) async throws -> HomePagePayload {
        // 与 QQ 侧同样的思路：把榜单拼成首页需要的 blocks 形状，
        // 复用现有首页 UI，不新增一套组件。
        var charts: [Playlist] = []
        for rankID in [8888, 6666, 23784] {
            if let playlist = try? await fetchRank(rankID: rankID, limit: 30) {
                charts.append(playlist)
            }
        }

        var blocks: [[String: Any]] = []
        if !charts.isEmpty {
            let resources: [[String: Any]] = charts.map { item in
                [
                    "resourceType": "playlist",
                    "resourceId": String(item.id),
                    "uiElement": [
                        "mainTitle": ["title": item.name],
                        "image": ["imageUrl": item.coverURLString ?? ""],
                    ],
                ]
            }
            blocks.append([
                "blockCode": "HOMEPAGE_BLOCK_TOPLIST",
                "creatives": [
                    [
                        "creativeId": "toplist",
                        "resources": resources,
                        "uiElement": [
                            "mainTitle": [
                                "title": L10n.string("ui.toplists.title")
                            ]
                        ],
                    ],
                ],
            ])
        }

        let payload: [String: Any] = [
            "blocks": blocks,
            "hasMore": false,
            "cursor": NSNull(),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload)
        else {
            throw APIError.invalidResponse
        }
        return try JSONDecoder().decode(HomePagePayload.self, from: data)
    }

    // MARK: - 账号

    func accountProfile() async throws -> AccountProfile {
        guard KugouAuthStore.isLoggedIn else {
            throw KugouServiceError.notLoggedIn
        }
        let nickname = KugouAuthStore.nickname.isEmpty
            ? L10n.string("ui.kugou.title")
            : KugouAuthStore.nickname
        return AccountProfile(
            id: KugouAuthStore.uid,
            nickname: nickname,
            avatarURLString: KugouAuthStore.avatarURLString,
            backgroundURLString: nil,
            signature: nil,
            follows: nil,
            followeds: nil,
            eventCount: nil,
            playlistCount: nil,
            playlistBeSubscribedCount: nil
        )
    }

    func userDetail(userID: Int) async throws -> AccountDetail {
        // 等级、听歌数只在签名接口里，拿不到就如实报不支持，
        // 不返回 0 去冒充「Lv.0 / 听了 0 首」。
        throw KugouServiceError.unsupported(
            L10n.string("ui.kugou.feature.profile_detail")
        )
    }

    // MARK: - 未接入 / 无公开接口

    func userPlaylists(userID: Int, limit: Int = 2_000) async throws -> [Playlist] {
        // 手机号登录拿到的 app token 才能访问 cloudlist 个人歌单接口。
        // 网页 cookie 没有 app token，此时如实报错引导用户用手机号登录。
        guard KugouAuthStore.isLoggedIn && !KugouAuthStore.appToken.isEmpty else {
            throw KugouServiceError.notLoggedIn
        }
        let result = try await KugouPersonalAPI.userPlaylists()
        return Array((result.created + result.collected).prefix(limit))
    }

    func likedSongReferences(
        userID: Int,
        likedPlaylistID: Int? = nil
    ) async throws -> (references: [TrackReference], cover: String?) {
        throw KugouServiceError.unsupported(
            L10n.string("ui.kugou.feature.liked_songs")
        )
    }

    func recentSongs(limit: Int = 100) async throws -> [Song] {
        // 最近播放没有公开接口；本地播放记录由 PlaybackHistoryRecorder 兜底。
        []
    }

    func subscribedAlbums(limit: Int = 2_000) async throws -> [Album] {
        throw KugouServiceError.unsupported(
            L10n.string("ui.kugou.feature.subscriptions")
        )
    }

    func subscribedArtists(limit: Int = 2_000) async throws -> [Artist] {
        throw KugouServiceError.unsupported(
            L10n.string("ui.kugou.feature.subscriptions")
        )
    }

    func setArtistFollowed(id: Int, isFollowed: Bool) async throws {
        throw KugouServiceError.unsupported(
            L10n.string("ui.kugou.feature.subscriptions")
        )
    }

    func albumSubscriptionStatus(id: Int) async throws -> Bool {
        throw KugouServiceError.unsupported(
            L10n.string("ui.kugou.feature.subscriptions")
        )
    }

    func setAlbumSubscribed(id: Int, isSubscribed: Bool) async throws {
        throw KugouServiceError.unsupported(
            L10n.string("ui.kugou.feature.subscriptions")
        )
    }

    func playlist(id: Int, trackLimit: Int? = 100) async throws -> Playlist {
        guard KugouAuthStore.isLoggedIn && !KugouAuthStore.appToken.isEmpty else {
            throw KugouServiceError.notLoggedIn
        }
        let tracks = try await KugouPersonalAPI.playlistTracks(listID: id)
        let limited = Array(tracks.prefix(trackLimit ?? 100))
        // 歌单元信息从 userPlaylists 里找；找不到时用 id + 歌曲拼一个最小 Playlist，
        // 不伪造歌曲数（用实际取到的数量）。
        let all = try? await userPlaylists(userID: KugouAuthStore.uid)
        let meta = all?.first { $0.id == id }
        return Playlist(
            id: id,
            name: meta?.name ?? L10n.string("ui.kugou.title"),
            coverURLString: meta?.coverURLString,
            playlistDescription: meta?.playlistDescription,
            trackCount: limited.count,
            tracks: limited,
            trackIDs: limited.map { TrackReference(id: $0.id) }
        )
    }

    // MARK: - 专辑详情

    func album(id: Int) async throws -> (Album, [Song]) {
        // 酷狗 Album.id 就是真实 albumid（搜索/榜单阶段直接用数字），
        // 不像 QQ 还需要 albummid 注册表。
        guard id > 0 else { throw APIError.invalidResponse }

        var infoComponents = URLComponents(
            string: "https://mobiles.kugou.com/api/v3/album/info"
        )
        infoComponents?.queryItems = [
            URLQueryItem(name: "albumid", value: String(id))
        ]
        guard let infoURL = infoComponents?.url else {
            throw APIError.requestEncoding
        }
        let infoEnvelope: KugouAlbumInfoEnvelope = try await client.getJSON(
            infoURL
        )
        guard let info = infoEnvelope.data,
              let album = KugouAdapter.album(from: info) else {
            throw APIError.invalidResponse
        }

        var songComponents = URLComponents(
            string: "https://mobiles.kugou.com/api/v3/album/song"
        )
        songComponents?.queryItems = [
            URLQueryItem(name: "albumid", value: String(id)),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pagesize", value: "100"),
        ]
        guard let songURL = songComponents?.url else {
            throw APIError.requestEncoding
        }
        let songEnvelope: KugouDetailSongEnvelope = try await client.getJSON(
            songURL
        )
        let songs = (songEnvelope.data?.info ?? []).compactMap { item in
            KugouAdapter.song(from: item)
        }
        return (album, songs)
    }

    func newAlbums(limit: Int = 10, area: String? = nil) async throws -> [Album] {
        // 酷狗没有独立的"新碟"聚合接口，沿用 QQ 的做法：
        // 用专辑搜索关键词承接，返回的是真实搜索结果。
        let payload = try await search("新专辑", kind: .albums, limit: limit)
        return payload.albums ?? []
    }

    // MARK: - 歌手详情

    func artist(id: Int) async throws -> (Artist, [Song], [Album]) {
        // 注意：复数 `singer/songs` 和 `singer/hotsong` 都返回
        // `Access Deny ! No Actions !`，只有单数 `singer/song` 可用。
        guard id > 0 else { throw APIError.invalidResponse }

        var infoComponents = URLComponents(
            string: "https://mobiles.kugou.com/api/v3/singer/info"
        )
        infoComponents?.queryItems = [
            URLQueryItem(name: "singerid", value: String(id))
        ]
        guard let infoURL = infoComponents?.url else {
            throw APIError.requestEncoding
        }
        let infoEnvelope: KugouSingerInfoEnvelope = try await client.getJSON(
            infoURL
        )
        guard let info = infoEnvelope.data else {
            throw APIError.invalidResponse
        }
        let artist = KugouAdapter.artist(from: info, fallbackID: id)

        var songComponents = URLComponents(
            string: "https://mobiles.kugou.com/api/v3/singer/song"
        )
        songComponents?.queryItems = [
            URLQueryItem(name: "singerid", value: String(id)),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pagesize", value: "50"),
        ]
        guard let songURL = songComponents?.url else {
            throw APIError.requestEncoding
        }
        let songEnvelope: KugouDetailSongEnvelope = try await client.getJSON(
            songURL
        )
        let songs = (songEnvelope.data?.info ?? []).compactMap { item in
            KugouAdapter.song(from: item)
        }

        var albumComponents = URLComponents(
            string: "https://mobiles.kugou.com/api/v3/singer/album"
        )
        albumComponents?.queryItems = [
            URLQueryItem(name: "singerid", value: String(id)),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pagesize", value: "50"),
        ]
        guard let albumURL = albumComponents?.url else {
            throw APIError.requestEncoding
        }
        let albumEnvelope: KugouSingerAlbumEnvelope = try await client.getJSON(
            albumURL
        )
        let albums = (albumEnvelope.data?.info ?? []).compactMap { item in
            KugouAdapter.album(from: item)
        }

        return (artist, songs, albums)
    }

    func topArtists() async throws -> [Artist] {
        // 同 QQ：没有匿名热门歌手榜，用歌手搜索兜底。
        let payload = try await search("热门歌手", kind: .artists, limit: 30)
        return payload.artists ?? []
    }

    func playlists(
        category: String,
        offset: Int = 0,
        limit: Int = 50
    ) async throws -> [Playlist] {
        []
    }

    func similarSongs(id: Int, limit: Int = 50) async throws -> [Song] {
        []
    }

    func personalizedNewSongs(
        region: HomeMusicRegion,
        limit: Int = 12
    ) async throws -> [Song] {
        []
    }

    func personalFM(
        mode: PersonalFMMode,
        limit: Int = 30
    ) async throws -> [Song] {
        []
    }

    func heartModeSongs(
        seedSongID: Int,
        playlistID: Int,
        limit: Int = 30
    ) async throws -> [Song] {
        throw KugouServiceError.unsupported(
            L10n.string("ui.kugou.feature.heart_mode")
        )
    }
}
