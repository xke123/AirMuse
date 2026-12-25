import Foundation
import Domain

// MARK: - NetEaseMusicParser

/// Pure, `Sendable` JSON parser for NetEase Cloud Music (`music.163.com`) `weapi` / `eapi` responses.
public enum NetEaseMusicParser: Sendable {

    public static let hotRecommendGroupID = "netease_home_hot"
    public static let hotRecommendGroupTitle = "热门推荐"
    public static let personalRecommendGroupID = "netease_home_personal"
    public static let personalRecommendGroupTitle = "个性化推荐"

    static let shanghaiCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal
    }()

    // MARK: - Common Helpers

    static func normalizeHTTPSURL(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized: String
        if trimmed.hasPrefix("http://") {
            normalized = "https://" + trimmed.dropFirst("http://".count)
        } else if trimmed.hasPrefix("//") {
            normalized = "https:" + trimmed
        } else {
            normalized = trimmed
        }
        return URL(string: normalized)
    }

    static func stringValue(_ raw: Any?) -> String {
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = raw as? Int64 { return String(n) }
        if let n = raw as? Int { return String(n) }
        if let n = raw as? NSNumber { return n.stringValue }
        return ""
    }

    static func intValue(_ raw: Any?) -> Int {
        if let n = raw as? Int { return n }
        if let n = raw as? Int64 { return Int(n) }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String, let n = Int(s) { return n }
        return 0
    }

    static func int64Value(_ raw: Any?) -> Int64 {
        if let n = raw as? Int64 { return n }
        if let n = raw as? Int { return Int64(n) }
        if let n = raw as? NSNumber { return n.int64Value }
        if let s = raw as? String, let n = Int64(s) { return n }
        return 0
    }

    static func formatPlayCount(_ count: Int64) -> String {
        if count >= 100_000_000 {
            return String(format: "%.1f亿次播放", Double(count) / 100_000_000.0)
        }
        if count >= 10_000 {
            return String(format: "%.1f万次播放", Double(count) / 10_000.0)
        }
        if count > 0 {
            return "\(count)次播放"
        }
        return "推荐歌单"
    }

    static func formatDateString(timestampMs: Int64) -> String {
        guard timestampMs > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(timestampMs) / 1000.0)
        let comps = shanghaiCalendar.dateComponents([.year, .month, .day], from: date)
        guard let y = comps.year, let m = comps.month, let d = comps.day else { return "" }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    // MARK: - Track & Card Parsers

    /// Parses a NetEase track dictionary. Supports both `ar`/`al`/`dt` (v3 song detail, v6 playlist, cloudsearch)
    /// and `artists`/`album`/`duration` (new songs, personal FM).
    public static func parseTrack(
        from dict: [String: Any],
        fallbackAlbumTitle: String? = nil,
        fallbackAlbumID: String? = nil,
        fallbackArtworkURL: URL? = nil
    ) -> MusicTrack? {
        let id = stringValue(dict["id"])
        guard !id.isEmpty, id != "0" else { return nil }

        let title = stringValue(dict["name"])
        guard !title.isEmpty else { return nil }

        let rawArtists = (dict["ar"] as? [[String: Any]])
            ?? (dict["artists"] as? [[String: Any]])
            ?? []
        let artistNames = rawArtists.compactMap { item -> String? in
            let name = stringValue(item["name"])
            return name.isEmpty ? nil : name
        }
        let artistName = artistNames.isEmpty ? "网易云音乐" : artistNames.joined(separator: " / ")

        let albumDict = (dict["al"] as? [String: Any]) ?? (dict["album"] as? [String: Any])
        let albumTitle = {
            let parsed = stringValue(albumDict?["name"])
            return parsed.isEmpty ? (fallbackAlbumTitle ?? "") : parsed
        }()
        let albumID: String? = {
            let parsed = stringValue(albumDict?["id"])
            if !parsed.isEmpty && parsed != "0" { return parsed }
            return fallbackAlbumID
        }()

        let picURL = normalizeHTTPSURL(
            (albumDict?["picUrl"] as? String)
                ?? (albumDict?["blurPicUrl"] as? String)
                ?? (dict["picUrl"] as? String)
        ) ?? fallbackArtworkURL

        let durationMs = max(
            0,
            int64Value(dict["dt"]) > 0 ? int64Value(dict["dt"]) : int64Value(dict["duration"])
        )

        // NetEase `fee`: 0 = free, 1 = VIP only, 4 = paid album, 8 = free low-bitrate / VIP high-bitrate
        let fee = intValue(dict["fee"])
        let isVIP = (fee == 1 || fee == 4)

        return MusicTrack(
            id: id,
            title: title,
            artistName: artistName,
            albumTitle: albumTitle,
            durationMs: durationMs,
            artworkURL: picURL,
            isVIP: isVIP,
            providerID: ProviderID.neteaseMusic.rawValue,
            providerTrackID: id,
            albumID: albumID,
            catalogID: id
        )
    }

    public static func parseSongCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        guard let track = parseTrack(from: dict) else { return nil }
        let identity = ResourceIdentity(
            providerID: .neteaseMusic,
            kind: .song,
            opaqueID: track.id,
            scope: scope
        )
        return MediaCardModel(
            identity: identity,
            title: track.title,
            subtitle: track.artistName,
            artworkURL: track.artworkURL,
            track: track
        )
    }

    public static func parsePlaylistCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        let id = stringValue(dict["id"])
        let title = stringValue(dict["name"])
        guard !id.isEmpty, id != "0", !title.isEmpty else { return nil }

        let artworkURL = normalizeHTTPSURL(
            (dict["coverImgUrl"] as? String)
                ?? (dict["picUrl"] as? String)
        )

        let playCount = int64Value(dict["playCount"]) > 0
            ? int64Value(dict["playCount"])
            : int64Value(dict["playcount"])
        let creatorName = stringValue((dict["creator"] as? [String: Any])?["nickname"])

        var subParts: [String] = []
        if !creatorName.isEmpty { subParts.append(creatorName) }
        if playCount > 0 { subParts.append(formatPlayCount(playCount)) }
        let subtitle = subParts.isEmpty ? "推荐歌单" : subParts.joined(separator: " · ")

        let identity = ResourceIdentity(
            providerID: .neteaseMusic,
            kind: .playlist,
            opaqueID: id,
            scope: scope
        )
        return MediaCardModel(
            identity: identity,
            title: title,
            subtitle: subtitle,
            artworkURL: artworkURL,
            track: nil
        )
    }

    public static func parseAlbumCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        let id = stringValue(dict["id"])
        let title = stringValue(dict["name"])
        guard !id.isEmpty, id != "0", !title.isEmpty else { return nil }

        let rawArtists = (dict["artists"] as? [[String: Any]]) ?? []
        var artistNames = rawArtists.compactMap { item -> String? in
            let name = stringValue(item["name"])
            return name.isEmpty ? nil : name
        }
        if artistNames.isEmpty, let artistObj = dict["artist"] as? [String: Any] {
            let name = stringValue(artistObj["name"])
            if !name.isEmpty { artistNames.append(name) }
        }
        let artistStr = artistNames.isEmpty ? "网易云音乐" : artistNames.joined(separator: " / ")

        let publishTime = int64Value(dict["publishTime"])
        let releaseDateStr = formatDateString(timestampMs: publishTime)
        let size = intValue(dict["size"])

        var subParts: [String] = [artistStr]
        if !releaseDateStr.isEmpty {
            subParts.append(releaseDateStr)
        } else if size > 0 {
            subParts.append("\(size) 首")
        }

        let artworkURL = normalizeHTTPSURL(
            (dict["picUrl"] as? String) ?? (dict["blurPicUrl"] as? String)
        )
        let identity = ResourceIdentity(
            providerID: .neteaseMusic,
            kind: .album,
            opaqueID: id,
            scope: scope
        )
        return MediaCardModel(
            identity: identity,
            title: title,
            subtitle: subParts.joined(separator: " · "),
            artworkURL: artworkURL,
            track: nil
        )
    }

    public static func parseArtistCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        let id = stringValue(dict["id"])
        let name = stringValue(dict["name"])
        guard !id.isEmpty, id != "0", !name.isEmpty else { return nil }

        let artworkURL = normalizeHTTPSURL(
            (dict["img1v1Url"] as? String) ?? (dict["picUrl"] as? String)
        )
        let musicSize = intValue(dict["musicSize"])
        let albumSize = intValue(dict["albumSize"])
        var parts: [String] = []
        if musicSize > 0 { parts.append("单曲 \(musicSize)") }
        if albumSize > 0 { parts.append("专辑 \(albumSize)") }
        let subtitle = parts.isEmpty ? "歌手" : parts.joined(separator: " · ")

        let identity = ResourceIdentity(
            providerID: .neteaseMusic,
            kind: .artist,
            opaqueID: id,
            scope: scope
        )
        return MediaCardModel(
            identity: identity,
            title: name,
            subtitle: subtitle,
            artworkURL: artworkURL,
            track: nil
        )
    }

    // MARK: - Home Page (首页: 热门推荐 & 个性化推荐)

    public static func parseHomePage(
        hotPlaylistsData: Data,
        personalizedPlaylistsData: Data?,
        dailyRecommendData: Data?,
        dailySongsData: Data?,
        personalizedNewSongsData: Data?,
        route: BrowseRoute,
        scope: ResourceScope
    ) -> BrowsePageModel {
        // Group 1 default ("全部"): real hot playlists from `/weapi/playlist/list?cat=全部&order=hot`
        let (hotCards, hotNextCursor) = parseTopPlaylistsPage(
            hotPlaylistsData,
            category: "全部",
            offset: 0,
            limit: 30,
            cursorPrefix: "netease_home_pl",
            scope: scope
        )

        // Group 2 ("个性化推荐"): daily recommended playlists + personalized playlists
        var personalPlaylistCards: [MediaCardModel] = []
        var seenPersonalIDs: Set<String> = []
        if let dailyData = dailyRecommendData,
           let root = try? JSONSerialization.jsonObject(with: dailyData) as? [String: Any],
           let list = root["recommend"] as? [[String: Any]] {
            for item in list {
                if let card = parsePlaylistCard(from: item, scope: scope),
                   seenPersonalIDs.insert(card.identity.opaqueID).inserted {
                    personalPlaylistCards.append(card)
                }
            }
        }
        if let persData = personalizedPlaylistsData,
           let root = try? JSONSerialization.jsonObject(with: persData) as? [String: Any],
           let list = root["result"] as? [[String: Any]] {
            for item in list {
                if let card = parsePlaylistCard(from: item, scope: scope),
                   seenPersonalIDs.insert(card.identity.opaqueID).inserted {
                    personalPlaylistCards.append(card)
                }
            }
        }

        let dailySongCards = dailySongsData.map { parseDailyRecommendSongsData($0, scope: scope) } ?? []
        let fallbackNewSongCards = personalizedNewSongsData.map { parsePersonalizedNewSongsData($0, scope: scope) } ?? []

        var sections: [BrowseSectionModel] = []

        // Group 1: 热门推荐 (matches music.163.com/#/discover: 全部 | 华语 | 流行 | 摇滚 | 民谣 | 电子)
        let hotTabs: [(id: String, title: String, category: String?)] = [
            ("netease_home_hot_all", "全部", nil),
            ("netease_home_hot_zh", "华语", "华语"),
            ("netease_home_hot_pop", "流行", "流行"),
            ("netease_home_hot_rock", "摇滚", "摇滚"),
            ("netease_home_hot_folk", "民谣", "民谣"),
            ("netease_home_hot_elec", "电子", "电子")
        ]

        for tab in hotTabs {
            if let cat = tab.category {
                let lazy = BrowseRoute(
                    providerID: .neteaseMusic,
                    scope: scope,
                    kind: .section(id: "netease_home_pl:\(cat)", title: tab.title)
                )
                sections.append(BrowseSectionModel(
                    id: tab.id,
                    title: tab.title,
                    items: [],
                    groupID: hotRecommendGroupID,
                    groupTitle: hotRecommendGroupTitle,
                    lazyRoute: lazy
                ))
            } else {
                sections.append(BrowseSectionModel(
                    id: tab.id,
                    title: tab.title,
                    items: hotCards,
                    nextCursor: hotNextCursor,
                    groupID: hotRecommendGroupID,
                    groupTitle: hotRecommendGroupTitle,
                    lazyRoute: hotCards.isEmpty
                        ? BrowseRoute(providerID: .neteaseMusic, scope: scope, kind: .section(id: "netease_home_pl:全部", title: "全部"))
                        : nil
                ))
            }
        }

        // Group 2: 个性化推荐 (每日歌曲推荐 + 推荐歌单 + 私人 FM)
        let resolvedDailySongs = dailySongCards.isEmpty ? fallbackNewSongCards : dailySongCards

        sections.append(BrowseSectionModel(
            id: "netease_home_daily_songs",
            title: "每日歌曲推荐",
            items: resolvedDailySongs,
            groupID: personalRecommendGroupID,
            groupTitle: personalRecommendGroupTitle,
            lazyRoute: resolvedDailySongs.isEmpty
                ? BrowseRoute(providerID: .neteaseMusic, scope: scope, kind: .section(id: "netease_home_personal:daily_songs", title: "每日歌曲推荐"))
                : nil
        ))

        sections.append(BrowseSectionModel(
            id: "netease_home_daily_pl",
            title: "推荐歌单",
            items: personalPlaylistCards,
            groupID: personalRecommendGroupID,
            groupTitle: personalRecommendGroupTitle,
            lazyRoute: personalPlaylistCards.isEmpty
                ? BrowseRoute(providerID: .neteaseMusic, scope: scope, kind: .section(id: "netease_home_personal:daily_pl", title: "推荐歌单"))
                : nil
        ))

        sections.append(BrowseSectionModel(
            id: "netease_home_fm",
            title: "私人 FM",
            items: [],
            groupID: personalRecommendGroupID,
            groupTitle: personalRecommendGroupTitle,
            lazyRoute: BrowseRoute(
                providerID: .neteaseMusic,
                scope: scope,
                kind: .section(id: "netease_home_personal:fm", title: "私人 FM")
            )
        ))

        return BrowsePageModel(
            route: route,
            title: "首页",
            sections: sections
        )
    }

    public static func parseDailyRecommendSongsData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        let list: [[String: Any]]
        if let dataObj = root["data"] as? [String: Any],
           let dailySongs = dataObj["dailySongs"] as? [[String: Any]] {
            list = dailySongs
        } else if let recommend = root["recommend"] as? [[String: Any]] {
            list = recommend
        } else {
            return []
        }
        return list.compactMap { parseSongCard(from: $0, scope: scope) }
    }

    public static func parsePersonalizedNewSongsData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["result"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { item in
            if let songDict = item["song"] as? [String: Any] {
                return parseSongCard(from: songDict, scope: scope)
            }
            return parseSongCard(from: item, scope: scope)
        }
    }

    public static func parseNewSongsData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { parseSongCard(from: $0, scope: scope) }
    }

    // MARK: - Playlist, Song Batch, Album & Personal FM Detail Parsers

    public struct PlaylistDetailMeta: Sendable {
        public let allTrackIDs: [String]
        public let embeddedTracks: [MusicTrack]
        public let totalCount: Int
    }

    /// Parses `/weapi/v6/playlist/detail` to extract both embedded `tracks` and the full `trackIds` list
    /// for paginated loading via `/weapi/v3/song/detail`.
    public static func parsePlaylistDetailMeta(_ data: Data) -> PlaylistDetailMeta {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let playlist = root["playlist"] as? [String: Any] else {
            return PlaylistDetailMeta(allTrackIDs: [], embeddedTracks: [], totalCount: 0)
        }

        let embedded = ((playlist["tracks"] as? [[String: Any]]) ?? [])
            .compactMap { parseTrack(from: $0) }

        let trackIDs: [String] = ((playlist["trackIds"] as? [[String: Any]]) ?? []).compactMap { entry in
            let id = stringValue(entry["id"])
            return (id.isEmpty || id == "0") ? nil : id
        }

        let trackCount = intValue(playlist["trackCount"])
        let total = max(trackCount, max(trackIDs.count, embedded.count))
        return PlaylistDetailMeta(
            allTrackIDs: trackIDs,
            embeddedTracks: embedded,
            totalCount: total
        )
    }

    /// Parses `/weapi/v3/song/detail` batch song response.
    public static func parseSongDetails(_ data: Data) -> [MusicTrack] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let songs = root["songs"] as? [[String: Any]] else {
            return []
        }
        return songs.compactMap { parseTrack(from: $0) }
    }

    /// Parses `/weapi/v1/album/{id}` into a paginated `CollectionTrackPage`.
    public static func parseAlbumDetailData(
        _ data: Data,
        begin: Int,
        pageSize: Int = 60,
        identity: ResourceIdentity
    ) -> CollectionTrackPage {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawSongs = root["songs"] as? [[String: Any]] else {
            return CollectionTrackPage(tracks: [])
        }

        let albumDict = root["album"] as? [String: Any]
        let albumTitle = stringValue(albumDict?["name"])
        let albumID = stringValue(albumDict?["id"])
        let albumArt = normalizeHTTPSURL(
            (albumDict?["picUrl"] as? String) ?? (albumDict?["blurPicUrl"] as? String)
        )

        let allTracks = rawSongs.compactMap {
            parseTrack(
                from: $0,
                fallbackAlbumTitle: albumTitle.isEmpty ? nil : albumTitle,
                fallbackAlbumID: albumID.isEmpty ? identity.opaqueID : albumID,
                fallbackArtworkURL: albumArt
            )
        }

        let total = allTracks.count
        guard begin < total else {
            return CollectionTrackPage(tracks: [], nextCursor: nil, totalCount: total)
        }
        let end = min(total, begin + pageSize)
        let slice = Array(allTracks[begin..<end])
        let nextCursor: PageCursor? = end < total
            ? PageCursor(
                opaqueToken: String(end),
                providerID: .neteaseMusic,
                scope: identity.scope,
                routeFingerprint: "collection:\(identity.kind.rawValue):\(identity.opaqueID)"
            )
            : nil

        return CollectionTrackPage(tracks: slice, nextCursor: nextCursor, totalCount: total)
    }

    /// Parses `/weapi/v1/radio/get` (Personal FM) into a `CollectionTrackPage`.
    public static func parsePersonalFMTracks(
        _ data: Data,
        identity: ResourceIdentity
    ) -> CollectionTrackPage {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else {
            return CollectionTrackPage(tracks: [])
        }
        let tracks = list.compactMap { parseTrack(from: $0) }
        return CollectionTrackPage(tracks: tracks, nextCursor: nil, totalCount: tracks.count)
    }
}
