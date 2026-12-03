import Foundation

/// 酷狗接口的线上模型。
///
/// 字段名按**实测响应**写，不是猜的：
/// - 搜索 `songsearch.kugou.com/song_search_v2` 用 PascalCase（`FileHash` / `SongName`）；
/// - 榜单 `mobiles.kugou.com/api/v3/rank/song` 用小写（`hash` / `songname`）；
/// - 播放 `m.kugou.com/app/i/getSongInfo.php` 又是另一套（`bitRate` / `timeLength`）。
///
/// 三套各自独立解码，适配成 MeloX 模型的事交给 `KugouAdapter`。

// MARK: - 搜索

nonisolated struct KugouSearchEnvelope: Decodable, Sendable {
    let status: Int?
    let data: KugouSearchData?

    nonisolated struct KugouSearchData: Decodable, Sendable {
        let total: Int?
        let lists: [KugouSearchItem]?
    }
}

nonisolated struct KugouSinger: Decodable, Sendable {
    let id: Int?
    let name: String?

    enum CodingKeys: String, CodingKey {
        case id, name
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // `id` 可能是数字也可能是字符串，两种都收。
        if let value = try? container.decode(Int.self, forKey: .id) {
            id = value
        } else if let value = try? container.decode(String.self, forKey: .id) {
            id = Int(value)
        } else {
            id = nil
        }
        name = try? container.decode(String.self, forKey: .name)
    }
}

nonisolated struct KugouSearchItem: Decodable, Sendable {
    let songName: String
    let singerName: String
    let fileHash: String
    let albumID: String?
    let albumName: String?
    let duration: Int?
    let image: String?
    let privilege: Int?
    let payType: Int?
    let singers: [KugouSinger]?

    enum CodingKeys: String, CodingKey {
        case songName = "SongName"
        case singerName = "SingerName"
        case fileHash = "FileHash"
        case albumID = "AlbumID"
        case albumName = "AlbumName"
        case duration = "Duration"
        case image = "Image"
        case privilege = "Privilege"
        case payType = "PayType"
        case singers = "Singers"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        songName = (try? container.decode(String.self, forKey: .songName)) ?? ""
        singerName = (try? container.decode(String.self, forKey: .singerName)) ?? ""
        fileHash = (try? container.decode(String.self, forKey: .fileHash)) ?? ""
        // `AlbumID` 实测是字符串，但别处见过数字，两种都收。
        if let value = try? container.decode(String.self, forKey: .albumID) {
            albumID = value
        } else if let value = try? container.decode(Int.self, forKey: .albumID) {
            albumID = String(value)
        } else {
            albumID = nil
        }
        albumName = try? container.decode(String.self, forKey: .albumName)
        duration = try? container.decode(Int.self, forKey: .duration)
        image = try? container.decode(String.self, forKey: .image)
        privilege = try? container.decode(Int.self, forKey: .privilege)
        payType = try? container.decode(Int.self, forKey: .payType)
        singers = try? container.decode([KugouSinger].self, forKey: .singers)
    }
}

// MARK: - 播放信息

nonisolated struct KugouSongInfo: Decodable, Sendable {
    let url: String?
    let bitRate: Int?
    let extName: String?
    let timeLength: Int?
    let fileSize: Int?
    let fileName: String?
    let songName: String?
    let singerName: String?
    let albumID: Int?
    let albumImage: String?
    let singerImage: String?
    let payType: Int?
    let privilege: Int?
    let error: String?
    let status: Int?

    enum CodingKeys: String, CodingKey {
        case url, bitRate, extName, timeLength, fileSize, fileName
        case songName, singerName, privilege, error, status
        case albumID = "albumid"
        case albumImage = "album_img"
        case singerImage = "imgUrl"
        case payType = "pay_type"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try? container.decode(String.self, forKey: .url)
        bitRate = try? container.decode(Int.self, forKey: .bitRate)
        extName = try? container.decode(String.self, forKey: .extName)
        timeLength = try? container.decode(Int.self, forKey: .timeLength)
        fileSize = try? container.decode(Int.self, forKey: .fileSize)
        fileName = try? container.decode(String.self, forKey: .fileName)
        songName = try? container.decode(String.self, forKey: .songName)
        singerName = try? container.decode(String.self, forKey: .singerName)
        albumID = try? container.decode(Int.self, forKey: .albumID)
        albumImage = try? container.decode(String.self, forKey: .albumImage)
        singerImage = try? container.decode(String.self, forKey: .singerImage)
        payType = try? container.decode(Int.self, forKey: .payType)
        privilege = try? container.decode(Int.self, forKey: .privilege)
        error = try? container.decode(String.self, forKey: .error)
        status = try? container.decode(Int.self, forKey: .status)
    }
}

// MARK: - 榜单

nonisolated struct KugouRankEnvelope: Decodable, Sendable {
    let status: Int?
    let data: KugouRankData?

    nonisolated struct KugouRankData: Decodable, Sendable {
        let total: Int?
        let info: [KugouRankSong]?
    }
}

nonisolated struct KugouRankSong: Decodable, Sendable {
    let hash: String
    let songName: String
    let fileName: String?
    let albumID: String?
    let duration: Int?
    let privilege: Int?
    let payType: Int?
    let authors: [KugouRankAuthor]?

    enum CodingKeys: String, CodingKey {
        case hash, duration, privilege, authors
        case songName = "songname"
        case fileName = "filename"
        case albumID = "album_id"
        case payType = "pay_type"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hash = (try? container.decode(String.self, forKey: .hash)) ?? ""
        songName = (try? container.decode(String.self, forKey: .songName)) ?? ""
        fileName = try? container.decode(String.self, forKey: .fileName)
        if let value = try? container.decode(String.self, forKey: .albumID) {
            albumID = value
        } else if let value = try? container.decode(Int.self, forKey: .albumID) {
            albumID = String(value)
        } else {
            albumID = nil
        }
        duration = try? container.decode(Int.self, forKey: .duration)
        privilege = try? container.decode(Int.self, forKey: .privilege)
        payType = try? container.decode(Int.self, forKey: .payType)
        authors = try? container.decode([KugouRankAuthor].self, forKey: .authors)
    }
}

nonisolated struct KugouRankAuthor: Decodable, Sendable {
    let authorName: String?

    enum CodingKeys: String, CodingKey {
        case authorName = "author_name"
    }
}

nonisolated struct KugouRankInfoEnvelope: Decodable, Sendable {
    let status: Int?
    let data: KugouRankInfo?

    nonisolated struct KugouRankInfo: Decodable, Sendable {
        let rankID: Int?
        let rankName: String?
        let image: String?
        let intro: String?

        enum CodingKeys: String, CodingKey {
            case rankID = "rankid"
            case rankName = "rankname"
            case image = "imgurl"
            case intro
        }
    }
}

// MARK: - 歌词

nonisolated struct KugouLyricSearch: Decodable, Sendable {
    let status: Int?
    let candidates: [KugouLyricCandidate]?
}

nonisolated struct KugouLyricCandidate: Decodable, Sendable {
    let id: String?
    let accesskey: String?
    let song: String?
    let singer: String?
}

nonisolated struct KugouLyricDownload: Decodable, Sendable {
    let status: Int?
    let fmt: String?
    let charset: String?
    let content: String?
}

// MARK: - 专辑详情

/// `mobiles.kugou.com/api/v3/album/info`
///
/// 实测响应（albumid=53303903）：
/// `{"data":{"albumname":"起风了 (旧版)","singername":"买辣椒也用券",
/// "singerid":720936,"albumid":53303903,"imgurl":"http://imge.kugou.com/stdmusic/{size}/…",
/// "publishtime":"2017-02-22 00:00:00","songcount":0,"intro":"…"},"status":1}`
nonisolated struct KugouAlbumInfoEnvelope: Decodable, Sendable {
    let status: Int?
    let data: KugouAlbumInfo?
}

nonisolated struct KugouAlbumInfo: Decodable, Sendable {
    let albumID: Int?
    let albumName: String?
    let singerID: Int?
    let singerName: String?
    let image: String?
    let publishTime: String?
    let songCount: Int?
    let intro: String?

    enum CodingKeys: String, CodingKey {
        case albumID = "albumid"
        case albumName = "albumname"
        case singerID = "singerid"
        case singerName = "singername"
        case image = "imgurl"
        case publishTime = "publishtime"
        case songCount = "songcount"
        case intro
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        albumID = kugouFlexibleInt(container, .albumID)
        albumName = try? container.decode(String.self, forKey: .albumName)
        singerID = kugouFlexibleInt(container, .singerID)
        singerName = try? container.decode(String.self, forKey: .singerName)
        image = try? container.decode(String.self, forKey: .image)
        publishTime = try? container.decode(String.self, forKey: .publishTime)
        songCount = try? container.decode(Int.self, forKey: .songCount)
        intro = try? container.decode(String.self, forKey: .intro)
    }
}

// MARK: - 歌手详情

/// `mobiles.kugou.com/api/v3/singer/info`
///
/// 注意：复数 `singer/songs` 与 `singer/hotsong` 都是 `Access Deny ! No Actions !`，
/// 只有单数 `singer/song` + `singer/album` 可用。
nonisolated struct KugouSingerInfoEnvelope: Decodable, Sendable {
    let status: Int?
    let data: KugouSingerInfo?
}

nonisolated struct KugouSingerInfo: Decodable, Sendable {
    let singerID: Int?
    let singerName: String?
    let image: String?
    let songCount: Int?
    let albumCount: Int?
    let intro: String?
    let profile: String?

    enum CodingKeys: String, CodingKey {
        case singerID = "singerid"
        case singerName = "singername"
        case image = "imgurl"
        case songCount = "songcount"
        case albumCount = "albumcount"
        case intro, profile
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        singerID = kugouFlexibleInt(container, .singerID)
        singerName = try? container.decode(String.self, forKey: .singerName)
        image = try? container.decode(String.self, forKey: .image)
        songCount = try? container.decode(Int.self, forKey: .songCount)
        albumCount = try? container.decode(Int.self, forKey: .albumCount)
        intro = try? container.decode(String.self, forKey: .intro)
        profile = try? container.decode(String.self, forKey: .profile)
    }
}

// MARK: - 专辑歌曲 / 歌手歌曲

/// `album/song` 与 `singer/song` 共用的曲目结构（实测字段高度重合）。
/// 两者都没有可靠的 `songname`：`album/song` 明确返回 `null`，
/// 所以歌名要从 `filename`（"歌手 - 歌名"）拆出来。
nonisolated struct KugouDetailSongEnvelope: Decodable, Sendable {
    let status: Int?
    let data: KugouDetailSongData?

    nonisolated struct KugouDetailSongData: Decodable, Sendable {
        let total: Int?
        let info: [KugouDetailSong]?
    }
}

nonisolated struct KugouDetailSong: Decodable, Sendable {
    let hash: String
    let songName: String?
    let fileName: String?
    let albumID: String?
    let albumName: String?
    let singerName: String?
    let duration: Int?
    let payType: Int?

    enum CodingKeys: String, CodingKey {
        case hash, duration
        case songName = "songname"
        case fileName = "filename"
        case albumID = "album_id"
        case albumName = "album_name"
        case singerName = "singername"
        case payType = "pay_type"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hash = (try? container.decode(String.self, forKey: .hash)) ?? ""
        songName = try? container.decode(String.self, forKey: .songName)
        fileName = try? container.decode(String.self, forKey: .fileName)
        if let value = try? container.decode(String.self, forKey: .albumID) {
            albumID = value
        } else if let value = try? container.decode(Int.self, forKey: .albumID) {
            albumID = String(value)
        } else {
            albumID = nil
        }
        albumName = try? container.decode(String.self, forKey: .albumName)
        singerName = try? container.decode(String.self, forKey: .singerName)
        duration = try? container.decode(Int.self, forKey: .duration)
        payType = try? container.decode(Int.self, forKey: .payType)
    }
}

// MARK: - 歌手专辑列表

/// `mobiles.kugou.com/api/v3/singer/album`
nonisolated struct KugouSingerAlbumEnvelope: Decodable, Sendable {
    let status: Int?
    let data: KugouSingerAlbumData?

    nonisolated struct KugouSingerAlbumData: Decodable, Sendable {
        let total: Int?
        let info: [KugouSingerAlbum]?
    }
}

nonisolated struct KugouSingerAlbum: Decodable, Sendable {
    let albumID: Int?
    let albumName: String?
    let singerID: Int?
    let singerName: String?
    let image: String?
    let songCount: Int?
    let publishTime: String?

    enum CodingKeys: String, CodingKey {
        case albumID = "albumid"
        case albumName = "albumname"
        case singerID = "singerid"
        case singerName = "singername"
        case image = "imgurl"
        case songCount = "songcount"
        case publishTime = "publishtime"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        albumID = kugouFlexibleInt(container, .albumID)
        albumName = try? container.decode(String.self, forKey: .albumName)
        singerID = kugouFlexibleInt(container, .singerID)
        singerName = try? container.decode(String.self, forKey: .singerName)
        image = try? container.decode(String.self, forKey: .image)
        songCount = try? container.decode(Int.self, forKey: .songCount)
        publishTime = try? container.decode(String.self, forKey: .publishTime)
    }
}

/// id 字段在不同接口里可能是数字也可能是字符串，统一在这里兼容。
private nonisolated func kugouFlexibleInt<K: CodingKey>(
    _ container: KeyedDecodingContainer<K>,
    _ key: K
) -> Int? {
    if let value = try? container.decode(Int.self, forKey: key) {
        return value
    }
    if let value = try? container.decode(String.self, forKey: key) {
        return Int(value)
    }
    return nil
}
