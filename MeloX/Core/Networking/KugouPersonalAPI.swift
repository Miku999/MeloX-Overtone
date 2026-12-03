import Foundation

/// 酷狗 app 端个人数据接口（需要手机号登录的 app token）。
///
/// 用宽松的 `[String: Any]` 解析而不是严格 Codable：
/// 酷狗不同版本客户端返回的字段名有出入（如 `list_name` / `listname`、
/// `songcount` / `total`），宽松解析能兼容，且解析不出就跳过，不造假数据。
nonisolated enum KugouPersonalAPI {
    // MARK: - 用户歌单

    /// `gateway.kugou.com/v7/get_all_list`
    /// 返回 (创建的歌单, 收藏的歌单)。type: 2 = 创建, 3 = 收藏。
    static func userPlaylists() async throws -> (created: [Playlist], collected: [Playlist]) {
        let created = try await fetchPlaylists(type: 2)
        let collected = try await fetchPlaylists(type: 3)
        return (created, collected)
    }

    private static func fetchPlaylists(type: Int) async throws -> [Playlist] {
        let body: [String: Any] = [
            "userid": KugouAuthStore.uid,
            "token": KugouAuthStore.appToken,
            "total_ver": 979,
            "type": type,
            "page": 1,
            "pagesize": 200,
        ]
        let object = try await KugouSignedClient.shared.postJSON(
            baseURL: "https://gateway.kugou.com",
            path: "/v7/get_all_list",
            body: body,
            router: "cloudlist.service.kugou.com",
            extraParams: ["plat": 1],
            useAppToken: true
        )
        guard let data = object["data"] as? [String: Any] else { return [] }
        let list = data["list"] as? [[String: Any]]
            ?? data["lists"] as? [[String: Any]]
            ?? data["info"] as? [[String: Any]]
            ?? []
        return list.compactMap { playlist(from: $0) }
    }

    /// 把一条歌单字典转成 MeloX 的 Playlist。
    static func playlist(from dict: [String: Any]) -> Playlist? {
        let id = intValue(dict, "listid", "list_id", "id", "global_collection_id")
        guard id != 0 else { return nil }
        let name = stringValue(dict, "list_name", "listname", "name", "title")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        let cover = stringValue(dict, "pic", "imgurl", "cover", "list_pic", "picurl")
        let count = intValue(dict, "songcount", "song_count", "total", "count")
        let playCount = intValue(dict, "playcount", "play_count")

        return Playlist(
            id: id,
            name: name,
            coverURLString: KugouAdapter.coverURL(cover.nonEmpty)?.absoluteString,
            playlistDescription: stringValue(dict, "intro", "description").nonEmpty,
            trackCount: max(count, 0),
            playCount: max(playCount, 0)
        )
    }

    // MARK: - 歌单歌曲

    /// `gateway.kugou.com/v3/get_list_info`
    static func playlistTracks(listID: Int) async throws -> [Song] {
        let body: [String: Any] = [
            "data": [["global_collection_id": String(listID)]],
            "userid": KugouAuthStore.uid,
            "token": KugouAuthStore.appToken,
        ]
        let object = try await KugouSignedClient.shared.postJSON(
            baseURL: "https://gateway.kugou.com",
            path: "/v3/get_list_info",
            body: body,
            router: "pubsongs.kugou.com",
            useAppToken: true
        )
        guard let data = object["data"] as? [String: Any],
              let list = data["list"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { song(from: $0) }
    }

    /// 把一条歌单歌曲字典转成 Song（复用 KugouHashRegistry 的 id/hash 映射）。
    static func song(from dict: [String: Any]) -> Song? {
        let hash = stringValue(dict, "hash", "file_hash", "FileHash")
        guard !hash.isEmpty else { return nil }
        let name = stringValue(dict, "songname", "song_name", "filename", "name")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        var artists: [Artist] = []
        if let singer = stringValue(dict, "singername", "singer_name").nonEmpty {
            artists = [Artist(id: 0, name: singer)]
        } else if let separator = name.range(of: " - ") {
            let artistName = String(name[..<separator.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            if !artistName.isEmpty {
                artists = [Artist(id: 0, name: artistName)]
            }
        }

        let albumID = intValue(dict, "album_id", "albumid")
        let albumName = stringValue(dict, "album_name", "albumname")
        let album: Album? = (albumID != 0 || !albumName.isEmpty)
            ? Album(id: albumID, name: albumName)
            : nil

        return Song(
            id: KugouHashRegistry.shared.songID(for: hash),
            name: name,
            artists: artists,
            album: album,
            durationMS: max(intValue(dict, "duration", "time_length"), 0) * 1_000,
            kugouHash: hash
        )
    }

    // MARK: - 用户资料

    /// `gateway.kugou.com/v3/get_my_info`（需要 RSA 加密的 p，暂时保留 cookie 解析兜底）。
    /// 这里只做占位：真正的资料已由网页 cookie 提供，无需额外请求。
    static func userDetail() async throws -> [String: Any]? {
        nil
    }

    // MARK: - 宽松取值

    /// 依次尝试多个 key，返回第一个非空字符串。
    private static func stringValue(_ dict: [String: Any], _ keys: String...) -> String {
        for key in keys {
            if let value = dict[key] as? String, !value.isEmpty {
                return value
            }
            if let value = dict[key] as? Int {
                return String(value)
            }
        }
        return ""
    }

    /// 依次尝试多个 key，返回第一个非零整数（兼容字符串）。
    private static func intValue(_ dict: [String: Any], _ keys: String...) -> Int {
        for key in keys {
            if let value = dict[key] as? Int, value != 0 {
                return value
            }
            if let value = dict[key] as? String, let int = Int(value), int != 0 {
                return int
            }
        }
        return 0
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
