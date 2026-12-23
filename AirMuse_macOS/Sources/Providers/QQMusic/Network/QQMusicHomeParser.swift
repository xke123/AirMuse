import Foundation
import Domain

// MARK: - QQMusicHomeParser

/// Pure, `Sendable` parser for QQ Music (`y.qq.com`) SSR `window.__INITIAL_DATA__`
/// and `musicu.fcg` JSON payloads.
public enum QQMusicHomeParser: Sendable {

    public static let hotPlaylistsGroupID = "qq_home_hot_playlists"
    public static let hotPlaylistsGroupTitle = "热门歌单"
    public static let newSongsGroupID = "qq_home_new_songs"
    public static let newSongsGroupTitle = "新歌首发"

    static let gregorianCalendar = Calendar(identifier: .gregorian)
    static let shanghaiCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal
    }()
    static let wikiDescRegex = try? NSRegularExpression(pattern: #"<desc>(.*?)</desc>"#, options: [.dotMatchesLineSeparators])
    static let wikiBasicRegex = try? NSRegularExpression(pattern: #"<basic>(.*?)</basic>"#, options: [.dotMatchesLineSeparators])
    static let wikiItemRegex = try? NSRegularExpression(
        pattern: #"<item>\s*<key>(.*?)</key>\s*<value>(.*?)</value>\s*</item>"#,
        options: [.dotMatchesLineSeparators]
    )

    /// Extracts and decodes the JSON object assigned to `window.__INITIAL_DATA__` in a QQ Music SSR page.
    public static func extractInitialData(from html: String) -> [String: Any]? {
        guard let markerRange = html.range(of: "window.__INITIAL_DATA__") else {
            return nil
        }
        let afterMarker = html[markerRange.upperBound...]
        guard let braceStart = afterMarker.firstIndex(of: "{") else {
            return nil
        }
        guard let scriptEnd = afterMarker.range(of: "</script>", options: .caseInsensitive, range: braceStart..<afterMarker.endIndex) else {
            return nil
        }

        var raw = String(afterMarker[braceStart..<scriptEnd.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while raw.hasSuffix(";") {
            raw.removeLast()
            raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // QQ Music SSR occasionally emits JS `undefined` values inside `__INITIAL_DATA__`.
        let sanitized = raw.replacingOccurrences(
            of: #":\s*undefined\b"#,
            with: ":null",
            options: .regularExpression
        )

        guard let data = sanitized.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return dict
    }

    /// Parses the homepage (`https://y.qq.com/`) into two collapsible sidebar groups:
    /// - 热门歌单: 为你推荐 (SSR), 官方歌单, 情歌, 网络歌曲, 经典, KTV热歌 (lazy-loaded on click)
    /// - 新歌首发: 最新 (SSR), 内地, 港台, 欧美, 韩国, 日本 (lazy-loaded on click)
    public static func parseHomePage(
        html: String,
        route: BrowseRoute,
        scope: ResourceScope
    ) -> BrowsePageModel {
        let initialData = extractInitialData(from: html) ?? [:]

        let hotRecommendCards = ((initialData["hotRecommend"] as? [[String: Any]]) ?? [])
            .compactMap { parsePlaylistCard(from: $0, scope: scope) }
        let newSongLatestCards = ((initialData["newSonglist"] as? [[String: Any]]) ?? [])
            .compactMap { parseSongCard(from: $0, scope: scope) }

        var sections: [BrowseSectionModel] = []

        // Group 1: 热门歌单
        let hotPlaylistTabs: [(id: String, title: String, categoryID: Int?)] = [
            ("qq_home_pl_rec", "为你推荐", nil),
            ("qq_home_pl_3317", "官方歌单", 3317),
            ("qq_home_pl_71", "情歌", 71),
            ("qq_home_pl_3056", "网络歌曲", 3056),
            ("qq_home_pl_59", "经典", 59),
            ("qq_home_pl_64", "KTV热歌", 64)
        ]

        for tab in hotPlaylistTabs {
            if let catID = tab.categoryID {
                let lazy = BrowseRoute(
                    providerID: .qqMusic,
                    scope: scope,
                    kind: .section(id: "qq_home_pl:\(catID)", title: tab.title)
                )
                sections.append(BrowseSectionModel(
                    id: tab.id,
                    title: tab.title,
                    items: [],
                    groupID: hotPlaylistsGroupID,
                    groupTitle: hotPlaylistsGroupTitle,
                    lazyRoute: lazy
                ))
            } else {
                sections.append(BrowseSectionModel(
                    id: tab.id,
                    title: tab.title,
                    items: hotRecommendCards,
                    groupID: hotPlaylistsGroupID,
                    groupTitle: hotPlaylistsGroupTitle,
                    lazyRoute: nil
                ))
            }
        }

        // Group 2: 新歌首发
        let newSongTabs: [(id: String, title: String, typeID: Int, preloaded: [MediaCardModel]?)] = [
            ("qq_home_ns_5", "最新", 5, newSongLatestCards.isEmpty ? nil : newSongLatestCards),
            ("qq_home_ns_1", "内地", 1, nil),
            ("qq_home_ns_6", "港台", 6, nil),
            ("qq_home_ns_2", "欧美", 2, nil),
            ("qq_home_ns_4", "韩国", 4, nil),
            ("qq_home_ns_3", "日本", 3, nil)
        ]

        for tab in newSongTabs {
            let lazy = BrowseRoute(
                providerID: .qqMusic,
                scope: scope,
                kind: .section(id: "qq_home_ns:\(tab.typeID)", title: tab.title)
            )
            sections.append(BrowseSectionModel(
                id: tab.id,
                title: tab.title,
                items: tab.preloaded ?? [],
                groupID: newSongsGroupID,
                groupTitle: newSongsGroupTitle,
                lazyRoute: tab.preloaded == nil ? lazy : nil
            ))
        }

        return BrowsePageModel(
            route: route,
            title: "首页",
            sections: sections
        )
    }

    public static func parsePlaylistsByCategoryData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any] else {
            return []
        }
        if let content = body["content"] as? [String: Any],
           let items = content["v_item"] as? [[String: Any]] {
            return items.compactMap { entry -> MediaCardModel? in
                let dict = (entry["basic"] as? [String: Any]) ?? entry
                return parsePlaylistCard(from: dict, scope: scope)
            }
        }
        if let list = body["v_playlist"] as? [[String: Any]] {
            return list.compactMap { parsePlaylistCard(from: $0, scope: scope) }
        }
        return []
    }

    public static func parseNewSongsData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let list = body["songlist"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { parseSongCard(from: $0, scope: scope) }
    }

    /// Parses tracks from `music.srfDissInfo.aiDissInfo.uniform_get_Dissinfo` JSON `Data`.
    public static func parsePlaylistDetailData(
        _ data: Data,
        begin: Int,
        identity: ResourceIdentity
    ) -> CollectionTrackPage {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let rawSongs = body["songlist"] as? [[String: Any]] else {
            return CollectionTrackPage(tracks: [])
        }
        let tracks = rawSongs.compactMap { parseTrack(from: $0) }
        let totalCount = (body["total_song_num"] as? Int)
            ?? (body["total_song_num"] as? NSNumber)?.intValue
        let hasMoreFlag: Bool
        if let hm = body["hasmore"] as? Int {
            hasMoreFlag = hm != 0
        } else if let hm = body["hasmore"] as? Bool {
            hasMoreFlag = hm
        } else if let totalCount {
            hasMoreFlag = (begin + tracks.count) < totalCount
        } else {
            hasMoreFlag = false
        }
        let nextCursor: PageCursor?
        if hasMoreFlag && !tracks.isEmpty {
            nextCursor = PageCursor(
                opaqueToken: String(begin + tracks.count),
                providerID: .qqMusic,
                scope: identity.scope,
                routeFingerprint: "collection:\(identity.kind.rawValue):\(identity.opaqueID)"
            )
        } else {
            nextCursor = nil
        }
        return CollectionTrackPage(tracks: tracks, nextCursor: nextCursor, totalCount: totalCount ?? tracks.count)
    }

    /// Fallback parser for tracks from a QQ Music playlist SSR page (`__INITIAL_DATA__.songList` / `songlist`).
    public static func parsePlaylistTracks(
        html: String,
        identity: ResourceIdentity
    ) -> CollectionTrackPage {
        guard let initialData = extractInitialData(from: html) else {
            return CollectionTrackPage(tracks: [])
        }
        let rawList = (initialData["songList"] as? [[String: Any]])
            ?? (initialData["songlist"] as? [[String: Any]])
            ?? []
        let tracks = rawList.compactMap { parseTrack(from: $0) }
        return CollectionTrackPage(tracks: tracks, nextCursor: nil, totalCount: tracks.count)
    }


    static func normalizeHTTPSURL(_ raw: String) -> URL? {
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

    // MARK: - Item Parsers

    public static func parseTrack(from dict: [String: Any]) -> MusicTrack? {
        let mid = (dict["mid"] as? String)
            ?? (dict["songmid"] as? String)
            ?? ""
        let trimmedMid = mid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMid.isEmpty else { return nil }

        let title = ((dict["title"] as? String) ?? (dict["name"] as? String) ?? (dict["songname"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let singers = (dict["singer"] as? [[String: Any]]) ?? []
        let artistNames = singers.compactMap { s -> String? in
            let n = (s["title"] as? String) ?? (s["name"] as? String) ?? ""
            let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        let artistName = artistNames.isEmpty ? "QQ 音乐" : artistNames.joined(separator: " / ")

        let albumDict = dict["album"] as? [String: Any]
        let albumTitle = ((albumDict?["title"] as? String)
            ?? (albumDict?["name"] as? String)
            ?? (dict["albumname"] as? String)
            ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let albumMid = ((albumDict?["mid"] as? String)
            ?? (dict["albummid"] as? String)
            ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let albumPmid = (albumDict?["pmid"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let artworkURL = buildAlbumArtworkURL(albumMid: albumMid, albumPmid: albumPmid)

        let intervalSeconds: Int64
        if let n = dict["interval"] as? Int {
            intervalSeconds = Int64(n)
        } else if let n = dict["interval"] as? Double {
            intervalSeconds = Int64(n)
        } else {
            intervalSeconds = 0
        }

        let payDict = dict["pay"] as? [String: Any]
        let payPlayRaw = payDict?["pay_play"] ?? payDict?["payplay"]
        let payPlay: Int
        if let n = payPlayRaw as? Int {
            payPlay = n
        } else if let n = payPlayRaw as? NSNumber {
            payPlay = n.intValue
        } else if let s = payPlayRaw as? String, let n = Int(s) {
            payPlay = n
        } else {
            payPlay = 0
        }
        let isVIP = payPlay > 0

        return MusicTrack(
            id: trimmedMid,
            title: title,
            artistName: artistName,
            albumTitle: albumTitle,
            durationMs: max(0, intervalSeconds * 1000),
            artworkURL: artworkURL,
            isVIP: isVIP,
            providerID: ProviderID.qqMusic.rawValue,
            providerTrackID: trimmedMid,
            albumID: albumMid.isEmpty ? nil : albumMid,
            catalogID: trimmedMid
        )
    }

    static func parseSongCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        guard let track = parseTrack(from: dict) else { return nil }
        let identity = ResourceIdentity(
            providerID: .qqMusic,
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

    static func parseAlbumCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        let mid = ((dict["mid"] as? String) ?? (dict["album_mid"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mid.isEmpty else { return nil }

        let title = ((dict["name"] as? String) ?? (dict["title"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let singers = (dict["singers"] as? [[String: Any]]) ?? (dict["singer"] as? [[String: Any]]) ?? []
        let artistNames = singers.compactMap { s -> String? in
            let n = (s["name"] as? String) ?? (s["title"] as? String) ?? ""
            let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        let artistStr = artistNames.isEmpty ? "QQ 音乐" : artistNames.joined(separator: " / ")
        let releaseDate = ((dict["release_time"] as? String) ?? (dict["public_time"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = releaseDate.isEmpty ? artistStr : "\(artistStr) · \(releaseDate)"

        let identity = ResourceIdentity(
            providerID: .qqMusic,
            kind: .album,
            opaqueID: mid,
            scope: scope
        )
        return MediaCardModel(
            identity: identity,
            title: title,
            subtitle: subtitle,
            artworkURL: buildAlbumArtworkURL(albumMid: mid),
            track: nil
        )
    }

    static func parseRadioCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        let radioID = (dict["id"] as? Int) ?? (dict["id"] as? NSNumber)?.intValue ?? 0
        guard radioID > 0 else { return nil }

        let title = ((dict["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let rawImg = ((dict["pic_url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var artworkURL: URL?
        if !rawImg.isEmpty {
            let httpsURL = rawImg.hasPrefix("http://")
                ? "https://" + rawImg.dropFirst("http://".count)
                : (rawImg.hasPrefix("//") ? "https:" + rawImg : rawImg)
            artworkURL = URL(string: httpsURL)
        }

        let listenDesc = ((dict["listenDesc"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let listenNum = (dict["listenNum"] as? Int64)
            ?? (dict["listenNum"] as? Int).map(Int64.init)
            ?? (dict["listenNum"] as? NSNumber)?.int64Value
            ?? 0
        let subtitle: String
        if !listenDesc.isEmpty {
            subtitle = listenDesc
        } else if listenNum > 0 {
            subtitle = formatPlayCount(listenNum)
        } else {
            subtitle = "雷达电台"
        }

        let identity = ResourceIdentity(
            providerID: .qqMusic,
            kind: .playlist,
            opaqueID: "qq_radio:\(radioID)",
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

    private static func parsePlaylistCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        let idStr: String?
        if let num = dict["dissid"] as? Int64 {
            idStr = String(num)
        } else if let num = dict["dissid"] as? Int {
            idStr = String(num)
        } else if let str = dict["dissid"] as? String, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            idStr = str.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let num = dict["tid"] as? Int64 {
            idStr = String(num)
        } else if let num = dict["tid"] as? Int {
            idStr = String(num)
        } else if let num = dict["tid"] as? NSNumber {
            idStr = num.stringValue
        } else if let str = dict["tid"] as? String, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            idStr = str.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            idStr = nil
        }
        guard let idStr, !idStr.isEmpty else { return nil }

        let title = ((dict["dissname"] as? String) ?? (dict["title"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let coverDict = dict["cover"] as? [String: Any]
        let rawImgCandidate = (dict["imgurl"] as? String)
            ?? (dict["cover_url_big"] as? String)
            ?? (dict["cover_url_medium"] as? String)
            ?? (dict["cover_url_small"] as? String)
            ?? (coverDict?["medium_url"] as? String)
            ?? (coverDict?["big_url"] as? String)
            ?? (coverDict?["default_url"] as? String)
            ?? (coverDict?["small_url"] as? String)
            ?? ""
        let trimmedImg = rawImgCandidate.trimmingCharacters(in: .whitespacesAndNewlines)
        var artworkURL: URL?
        if !trimmedImg.isEmpty {
            let httpsURL = trimmedImg.hasPrefix("http://")
                ? "https://" + trimmedImg.dropFirst("http://".count)
                : (trimmedImg.hasPrefix("//") ? "https:" + trimmedImg : trimmedImg)
            artworkURL = URL(string: httpsURL)
        }

        let listenCount: Int64
        if let n = dict["listennum"] as? Int64 {
            listenCount = n
        } else if let n = dict["listennum"] as? Int {
            listenCount = Int64(n)
        } else if let n = dict["access_num"] as? Int64 {
            listenCount = n
        } else if let n = dict["access_num"] as? Int {
            listenCount = Int64(n)
        } else if let n = dict["access_num"] as? NSNumber {
            listenCount = n.int64Value
        } else if let n = dict["play_cnt"] as? Int64 {
            listenCount = n
        } else if let n = dict["play_cnt"] as? Int {
            listenCount = Int64(n)
        } else if let n = dict["play_cnt"] as? NSNumber {
            listenCount = n.int64Value
        } else {
            listenCount = 0
        }
        let subtitle = formatPlayCount(listenCount)

        let identity = ResourceIdentity(
            providerID: .qqMusic,
            kind: .playlist,
            opaqueID: idStr,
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

    public static func buildAlbumArtworkURL(albumMid: String, albumPmid: String = "") -> URL? {
        let key = !albumPmid.isEmpty ? albumPmid : albumMid
        guard !key.isEmpty else { return nil }
        return URL(string: "\(QQMusicCookieAuth.origin)/music/photo_new/T002R300x300M000\(key).jpg")
    }

    static func formatPlayCount(_ count: Int64) -> String {
        if count >= 100_000_000 {
            let val = Double(count) / 100_000_000.0
            return String(format: "%.1f亿次播放", val)
        }
        if count >= 10_000 {
            let val = Double(count) / 10_000.0
            return String(format: "%.1f万次播放", val)
        }
        if count > 0 {
            return "\(count)次播放"
        }
        return "推荐歌单"
    }

}
