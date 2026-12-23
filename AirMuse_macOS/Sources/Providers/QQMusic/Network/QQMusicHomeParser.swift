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

    private static let gregorianCalendar = Calendar(identifier: .gregorian)
    private static let shanghaiCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal
    }()
    private static let wikiDescRegex = try? NSRegularExpression(pattern: #"<desc>(.*?)</desc>"#, options: [.dotMatchesLineSeparators])
    private static let wikiBasicRegex = try? NSRegularExpression(pattern: #"<basic>(.*?)</basic>"#, options: [.dotMatchesLineSeparators])
    private static let wikiItemRegex = try? NSRegularExpression(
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

    // MARK: - Toplist (排行榜)

    public struct ToplistEntry: Sendable {
        public let topID: Int
        public let title: String
        public let period: String
        public let groupID: String
        public let groupTitle: String
    }

    public static func parseToplistCatalog(_ data: Data) -> [ToplistEntry] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let groups = body["group"] as? [[String: Any]] else {
            return []
        }

        var results: [ToplistEntry] = []
        for (gIdx, group) in groups.enumerated() {
            let groupTitle = ((group["groupName"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !groupTitle.isEmpty,
                  let toplists = group["toplist"] as? [[String: Any]],
                  !toplists.isEmpty else {
                continue
            }
            let groupID = "qq_toplist_grp_\(gIdx)"
            for item in toplists {
                let topID = (item["topId"] as? Int) ?? (item["topId"] as? NSNumber)?.intValue ?? 0
                let title = ((item["title"] as? String) ?? (item["musichallTitle"] as? String) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard topID > 0, !title.isEmpty else { continue }
                let period = ((item["period"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                results.append(ToplistEntry(
                    topID: topID,
                    title: title,
                    period: period,
                    groupID: groupID,
                    groupTitle: groupTitle
                ))
            }
        }
        return results
    }

    public static func parseToplistDetailData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let songs = body["songInfoList"] as? [[String: Any]] else {
            return []
        }
        return songs.enumerated().compactMap { idx, dict in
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
                subtitle: "#\(idx + 1) · \(track.artistName)",
                artworkURL: track.artworkURL,
                track: track
            )
        }
    }

    public static func buildToplistSections(
        entries: [ToplistEntry],
        firstItems: [MediaCardModel],
        scope: ResourceScope
    ) -> [BrowseSectionModel] {
        entries.enumerated().map { idx, entry in
            let lazy = BrowseRoute(
                providerID: .qqMusic,
                scope: scope,
                kind: .section(id: "qq_toplist:\(entry.topID):\(entry.period)", title: entry.title)
            )
            let isFirst = (idx == 0)
            let items = isFirst ? firstItems : []
            return BrowseSectionModel(
                id: "qq_toplist_\(entry.topID)",
                title: entry.title,
                items: items,
                groupID: entry.groupID,
                groupTitle: entry.groupTitle,
                lazyRoute: items.isEmpty ? lazy : nil
            )
        }
    }

    // MARK: - New Albums (新碟)

    public struct NewAlbumArea: Sendable {
        public let id: Int
        public let name: String
    }

    public static func parseNewAlbumAreas(_ data: Data) -> [NewAlbumArea] {
        if !data.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let req = root["req"] as? [String: Any],
           let body = req["data"] as? [String: Any],
           let areas = body["area"] as? [[String: Any]] {
            let parsed = areas.compactMap { item -> NewAlbumArea? in
                let id = (item["id"] as? Int) ?? (item["id"] as? NSNumber)?.intValue ?? 0
                let name = ((item["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard id > 0, !name.isEmpty else { return nil }
                return NewAlbumArea(id: id, name: name)
            }
            if !parsed.isEmpty {
                return parsed
            }
        }
        return [
            NewAlbumArea(id: 1, name: "内地"),
            NewAlbumArea(id: 2, name: "港台"),
            NewAlbumArea(id: 3, name: "欧美"),
            NewAlbumArea(id: 4, name: "韩国"),
            NewAlbumArea(id: 5, name: "日本")
        ]
    }

    public static func parseNewAlbumsData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let albums = body["albums"] as? [[String: Any]] else {
            return []
        }
        return albums.compactMap { parseAlbumCard(from: $0, scope: scope) }
    }

    public static func parseAlbumDetailData(
        _ data: Data,
        begin: Int,
        identity: ResourceIdentity
    ) -> CollectionTrackPage {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let rawList = body["songList"] as? [[String: Any]] else {
            return CollectionTrackPage(tracks: [])
        }
        let tracks = rawList.compactMap { entry -> MusicTrack? in
            if let songInfo = entry["songInfo"] as? [String: Any] {
                return parseTrack(from: songInfo)
            }
            return parseTrack(from: entry)
        }
        let totalCount = (body["totalNum"] as? Int)
            ?? (body["totalNum"] as? NSNumber)?.intValue
            ?? tracks.count
        let nextCursor: PageCursor?
        if !tracks.isEmpty && (begin + tracks.count) < totalCount {
            nextCursor = PageCursor(
                opaqueToken: String(begin + tracks.count),
                providerID: .qqMusic,
                scope: identity.scope,
                routeFingerprint: "collection:\(identity.kind.rawValue):\(identity.opaqueID)"
            )
        } else {
            nextCursor = nil
        }
        return CollectionTrackPage(tracks: tracks, nextCursor: nextCursor, totalCount: totalCount)
    }

    // MARK: - Playlist Plaza Tags (分类歌单)

    public struct PlaylistTagEntry: Sendable {
        public let id: Int
        public let name: String
        public let groupID: String
        public let groupTitle: String
    }

    public static func parsePlaylistAllTags(_ data: Data) -> [PlaylistTagEntry] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let groups = body["v_group"] as? [[String: Any]] else {
            return []
        }

        var results: [PlaylistTagEntry] = []
        var seenTagIDs: Set<Int> = []
        for (gIdx, group) in groups.enumerated() {
            let groupTitle = ((group["group_name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !groupTitle.isEmpty,
                  let items = group["v_item"] as? [[String: Any]],
                  !items.isEmpty else {
                continue
            }
            let groupID = "qq_pl_grp_\(gIdx)"
            for item in items {
                let source = (item["source"] as? Int) ?? (item["source"] as? NSNumber)?.intValue ?? 0
                guard source == 0 else { continue }
                let tagID = (item["id"] as? Int) ?? (item["id"] as? NSNumber)?.intValue ?? 0
                let name = ((item["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard tagID > 0, !name.isEmpty, seenTagIDs.insert(tagID).inserted else { continue }
                results.append(PlaylistTagEntry(
                    id: tagID,
                    name: name,
                    groupID: groupID,
                    groupTitle: groupTitle
                ))
            }
        }
        return results
    }

    public static func buildPlaylistCategorySections(
        tags: [PlaylistTagEntry],
        firstItems: [MediaCardModel],
        scope: ResourceScope
    ) -> [BrowseSectionModel] {
        tags.enumerated().map { idx, tag in
            let lazy = BrowseRoute(
                providerID: .qqMusic,
                scope: scope,
                kind: .section(id: "qq_pl_cat:\(tag.id)", title: tag.name)
            )
            let isFirst = (idx == 0)
            let items = isFirst ? firstItems : []
            return BrowseSectionModel(
                id: "qq_pl_tag_\(tag.id)",
                title: tag.name,
                items: items,
                groupID: tag.groupID,
                groupTitle: tag.groupTitle,
                lazyRoute: items.isEmpty ? lazy : nil
            )
        }
    }

    // MARK: - Radar / Radio (雷达)

    public static func parseRadioListPage(
        _ data: Data,
        route: BrowseRoute,
        scope: ResourceScope
    ) -> BrowsePageModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let groups = body["radio_list"] as? [[String: Any]] else {
            return BrowsePageModel(route: route, title: "雷达", sections: [])
        }

        var sections: [BrowseSectionModel] = []
        for (idx, group) in groups.enumerated() {
            let groupTitle = ((group["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !groupTitle.isEmpty,
                  let list = group["list"] as? [[String: Any]],
                  !list.isEmpty else {
                continue
            }
            let cards = list.compactMap { parseRadioCard(from: $0, scope: scope) }
            guard !cards.isEmpty else { continue }
            sections.append(BrowseSectionModel(
                id: "qq_radar_grp_\(idx)",
                title: groupTitle,
                items: cards
            ))
        }

        return BrowsePageModel(route: route, title: "雷达", sections: sections)
    }

    public static func parseRadioSongsData(
        _ data: Data,
        identity: ResourceIdentity
    ) -> CollectionTrackPage {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let rawSongs = body["track_list"] as? [[String: Any]] else {
            return CollectionTrackPage(tracks: [])
        }
        let tracks = rawSongs.compactMap { parseTrack(from: $0) }
        return CollectionTrackPage(tracks: tracks, nextCursor: nil, totalCount: tracks.count)
    }

    // MARK: - Singers & Artist Detail (歌手与歌手详情)

    public struct SingerFilterParams: Sendable, Hashable {
        public let area: Int
        public let sex: Int
        public let genre: Int
        public let index: Int

        public static let defaultAll = SingerFilterParams(area: -100, sex: -100, genre: -100, index: -100)

        public init(area: Int = -100, sex: Int = -100, genre: Int = -100, index: Int = -100) {
            self.area = area
            self.sex = sex
            self.genre = genre
            self.index = index
        }

        public var isAllDefault: Bool {
            area == -100 && sex == -100 && genre == -100 && index == -100
        }

        public var encodedParams: String {
            "area=\(area)&sex=\(sex)&genre=\(genre)&index=\(index)"
        }

        public static func decode(from params: String?) -> SingerFilterParams {
            guard let params, !params.isEmpty else { return .defaultAll }
            var area = -100
            var sex = -100
            var genre = -100
            var index = -100
            for pair in params.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                guard kv.count == 2, let val = Int(kv[1]) else { continue }
                switch kv[0] {
                case "area": area = val
                case "sex": sex = val
                case "genre": genre = val
                case "index": index = val
                default: break
                }
            }
            return SingerFilterParams(area: area, sex: sex, genre: genre, index: index)
        }
    }

    public static func parseSingerListPage(
        _ data: Data,
        route: BrowseRoute,
        scope: ResourceScope,
        filter: SingerFilterParams,
        chips: [BrowseChipModel]
    ) -> BrowsePageModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any] else {
            return BrowsePageModel(
                route: route,
                title: "歌手",
                sections: [BrowseSectionModel(id: "qq_artists_hot", title: "热门歌手", items: [])],
                chips: chips
            )
        }

        let rawSingers = (body["singerlist"] as? [[String: Any]]) ?? []
        let cards = rawSingers.compactMap { parseSingerCard(from: $0, scope: scope) }

        let tagsDict = (body["tags"] as? [String: Any]) ?? [:]
        func parseTagArray(_ key: String, fallback: [(Int, String)]) -> [(Int, String)] {
            if let arr = tagsDict[key] as? [[String: Any]] {
                let parsed = arr.compactMap { item -> (Int, String)? in
                    let id = (item["id"] as? Int) ?? (item["id"] as? NSNumber)?.intValue
                    let rawName = ((item["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let id, !rawName.isEmpty else { return nil }
                    let displayName = (key == "index" && id == -100) ? "全部" : rawName
                    return (id, displayName)
                }
                if !parsed.isEmpty { return parsed }
            }
            return fallback
        }

        let indexTags = parseTagArray("index", fallback: [(-100, "全部")])
        let areaTags = parseTagArray("area", fallback: [
            (-100, "全部"), (200, "内地"), (2, "港台"), (5, "欧美"), (4, "日本"), (3, "韩国"), (6, "其他")
        ])
        let sexTags = parseTagArray("sex", fallback: [
            (-100, "全部"), (0, "男"), (1, "女"), (2, "组合")
        ])
        let genreTags = parseTagArray("genre", fallback: [
            (-100, "全部"), (1, "流行"), (6, "嘻哈"), (2, "摇滚"), (4, "电子"), (3, "民谣"), (8, "R&B")
        ])

        func makeRoute(_ next: SingerFilterParams) -> BrowseRoute {
            BrowseRoute(
                providerID: .qqMusic,
                scope: scope,
                kind: .chip(
                    tabID: "discover",
                    browseID: "artists",
                    params: next.isAllDefault ? nil : next.encodedParams,
                    title: "歌手"
                )
            )
        }

        let indexMenu = BrowseFilterMenuModel(
            title: "首字母",
            options: indexTags.map { id, name in
                let next = SingerFilterParams(area: filter.area, sex: filter.sex, genre: filter.genre, index: id)
                return BrowseFilterOption(
                    id: "index:\(id)",
                    title: name,
                    isSelected: id == filter.index,
                    route: makeRoute(next)
                )
            }
        )
        let areaMenu = BrowseFilterMenuModel(
            title: "地区",
            options: areaTags.map { id, name in
                let next = SingerFilterParams(area: id, sex: filter.sex, genre: filter.genre, index: filter.index)
                return BrowseFilterOption(
                    id: "area:\(id)",
                    title: name,
                    isSelected: id == filter.area,
                    route: makeRoute(next)
                )
            }
        )
        let sexMenu = BrowseFilterMenuModel(
            title: "类型",
            options: sexTags.map { id, name in
                let next = SingerFilterParams(area: filter.area, sex: id, genre: filter.genre, index: filter.index)
                return BrowseFilterOption(
                    id: "sex:\(id)",
                    title: name,
                    isSelected: id == filter.sex,
                    route: makeRoute(next)
                )
            }
        )
        let genreMenu = BrowseFilterMenuModel(
            title: "流派",
            options: genreTags.map { id, name in
                let next = SingerFilterParams(area: filter.area, sex: filter.sex, genre: id, index: filter.index)
                return BrowseFilterOption(
                    id: "genre:\(id)",
                    title: name,
                    isSelected: id == filter.genre,
                    route: makeRoute(next)
                )
            }
        )

        var activeParts: [String] = []
        if filter.area != -100, let name = areaTags.first(where: { $0.0 == filter.area })?.1 {
            activeParts.append(name)
        }
        if filter.sex != -100, let name = sexTags.first(where: { $0.0 == filter.sex })?.1 {
            activeParts.append(name)
        }
        if filter.genre != -100, let name = genreTags.first(where: { $0.0 == filter.genre })?.1 {
            activeParts.append(name)
        }
        if filter.index != -100, let name = indexTags.first(where: { $0.0 == filter.index })?.1 {
            activeParts.append(name)
        }

        let sectionTitle = activeParts.isEmpty ? "热门歌手" : activeParts.joined(separator: " · ")

        return BrowsePageModel(
            route: route,
            title: "歌手",
            sections: [
                BrowseSectionModel(id: "qq_artists_hot", title: sectionTitle, items: cards)
            ],
            chips: chips,
            sidebarFilterMenus: [indexMenu, areaMenu, sexMenu, genreMenu]
        )
    }

    public static func parseSingerDetailData(
        _ data: Data,
        singerMid: String,
        fallbackName: String? = nil,
        fallbackArtworkURL: URL? = nil
    ) -> MusicArtistDetail {
        var tracks: [MusicTrack] = []
        var albums: [MusicAlbum] = []
        var resolvedName = (fallbackName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var foreignName = ""
        var singerBio: String?
        var wikiBasicSummary: String?
        var totalSongsCount = 0
        var totalAlbumsCount = 0

        if !data.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let infoWrap = root["info"] as? [String: Any],
               let infoData = infoWrap["data"] as? [String: Any],
               let singerList = infoData["singer_list"] as? [[String: Any]],
               let firstSinger = singerList.first {
                if let basic = firstSinger["basic_info"] as? [String: Any] {
                    let n = ((basic["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !n.isEmpty {
                        resolvedName = n
                    }
                }
                if let ex = firstSinger["ex_info"] as? [String: Any] {
                    let fn = ((ex["foreign_name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !fn.isEmpty && fn.caseInsensitiveCompare(resolvedName) != .orderedSame {
                        foreignName = fn
                    }
                    let desc = ((ex["desc"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !desc.isEmpty {
                        singerBio = desc
                    }
                }
                if let wikiXML = firstSinger["wiki"] as? String, !wikiXML.isEmpty {
                    let parsedWiki = parseSingerWikiXML(wikiXML)
                    if !parsedWiki.basicItems.isEmpty {
                        wikiBasicSummary = parsedWiki.basicItems
                            .map { "\($0.0)：\($0.1)" }
                            .joined(separator: "  ·  ")
                    }
                    if let wikiDesc = parsedWiki.desc, !wikiDesc.isEmpty {
                        singerBio = wikiDesc
                    }
                }
            }

            if let songsWrap = root["songs"] as? [String: Any],
               let songsData = songsWrap["data"] as? [String: Any] {
                totalSongsCount = (songsData["totalNum"] as? Int)
                    ?? (songsData["totalNum"] as? NSNumber)?.intValue
                    ?? 0
                if let rawSongs = songsData["songList"] as? [[String: Any]] {
                    tracks = rawSongs.compactMap { entry -> MusicTrack? in
                        if let songInfo = entry["songInfo"] as? [String: Any] {
                            return parseTrack(from: songInfo)
                        }
                        return parseTrack(from: entry)
                    }
                }
            }

            if let albumsWrap = root["albums"] as? [String: Any],
               let albumsData = albumsWrap["data"] as? [String: Any] {
                totalAlbumsCount = (albumsData["total"] as? Int)
                    ?? (albumsData["total"] as? NSNumber)?.intValue
                    ?? 0
                if let rawAlbums = albumsData["albumList"] as? [[String: Any]] {
                    albums = rawAlbums.compactMap { item -> MusicAlbum? in
                        let albumMid = ((item["albumMid"] as? String) ?? (item["mid"] as? String) ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let albumName = ((item["albumName"] as? String) ?? (item["name"] as? String) ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !albumMid.isEmpty, !albumName.isEmpty else { return nil }
                        let singerName = ((item["singerName"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if resolvedName.isEmpty && !singerName.isEmpty {
                            resolvedName = singerName
                        }
                        let publishDate = ((item["publishDate"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let totalNum = (item["totalNum"] as? Int) ?? (item["totalNum"] as? NSNumber)?.intValue ?? 0
                        let pmid = ((item["pmid"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let subtitleArtist: String
                        if !publishDate.isEmpty {
                            subtitleArtist = singerName.isEmpty ? publishDate : "\(singerName) · \(publishDate)"
                        } else {
                            subtitleArtist = singerName.isEmpty ? (resolvedName.isEmpty ? "QQ 音乐" : resolvedName) : singerName
                        }
                        let parsedDate: Date? = {
                            guard !publishDate.isEmpty else { return nil }
                            let parts = publishDate.split(separator: "-").compactMap { Int($0) }
                            guard parts.count == 3 else { return nil }
                            var comps = DateComponents()
                            comps.year = parts[0]
                            comps.month = parts[1]
                            comps.day = parts[2]
                            return gregorianCalendar.date(from: comps)
                        }()
                        return MusicAlbum(
                            id: albumMid,
                            title: albumName,
                            artistName: subtitleArtist,
                            artworkURL: buildAlbumArtworkURL(albumMid: albumMid, albumPmid: pmid),
                            trackCount: totalNum,
                            releaseDate: parsedDate,
                            providerID: ProviderID.qqMusic.rawValue,
                            providerAlbumID: albumMid
                        )
                    }
                }
            }
        }

        if resolvedName.isEmpty, let firstTrack = tracks.first {
            resolvedName = firstTrack.artistName
        }
        if resolvedName.isEmpty {
            resolvedName = "歌手"
        }

        let artwork = buildSingerArtworkURL(singerMid: singerMid) ?? fallbackArtworkURL
        let artist = MusicArtist(
            id: singerMid,
            name: resolvedName,
            artworkURL: artwork,
            providerID: ProviderID.qqMusic.rawValue,
            providerArtistID: singerMid
        )

        let songsTitle = totalSongsCount > 0 ? "单曲 (\(totalSongsCount))" : "热门单曲"
        let albumsTitle = totalAlbumsCount > 0 ? "专辑 (\(totalAlbumsCount))" : "专辑"

        var views: [ArtistViewSection] = []
        views.append(ArtistViewSection(
            id: "qq_artist_top_songs",
            kind: .topSongs,
            title: songsTitle,
            items: tracks.map { .track($0) }
        ))
        views.append(ArtistViewSection(
            id: "qq_artist_albums",
            kind: .fullAlbums,
            title: albumsTitle,
            items: albums.map { .album($0) }
        ))

        var statsTags: [String] = []
        if totalSongsCount > 0 {
            statsTags.append("单曲 \(totalSongsCount)")
        }
        if totalAlbumsCount > 0 {
            statsTags.append("专辑 \(totalAlbumsCount)")
        }
        if statsTags.isEmpty && !foreignName.isEmpty {
            statsTags.append(foreignName)
        }
        if statsTags.isEmpty {
            statsTags.append("QQ 音乐歌手")
        }

        var combinedNotesParts: [String] = []
        if let basicLine = wikiBasicSummary, !basicLine.isEmpty {
            combinedNotesParts.append(basicLine)
        } else if !foreignName.isEmpty {
            combinedNotesParts.append("外文名：\(foreignName)")
        }
        if let bio = singerBio, !bio.isEmpty {
            combinedNotesParts.append(bio)
        }
        let finalNotes = combinedNotesParts.isEmpty ? nil : combinedNotesParts.joined(separator: "\n\n")

        return MusicArtistDetail(
            artist: artist,
            editorialNotes: finalNotes,
            genreNames: statsTags,
            isFavorited: false,
            isSuggestLess: false,
            isRatingKnown: false,
            views: views
        )
    }

    private static func parseSingerWikiXML(_ xml: String) -> (basicItems: [(String, String)], desc: String?) {
        func unwrapCDATA(_ raw: String) -> String {
            var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.hasPrefix("<![CDATA[") {
                s = String(s.dropFirst("<![CDATA[".count))
            }
            if s.hasSuffix("]]>") {
                s = String(s.dropLast("]]>".count))
            }
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var desc: String?
        if let descRegex = wikiDescRegex,
           let match = descRegex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
           let r = Range(match.range(at: 1), in: xml) {
            let cleaned = unwrapCDATA(String(xml[r]))
            if !cleaned.isEmpty {
                desc = cleaned
            }
        }

        var basicItems: [(String, String)] = []
        if let basicRegex = wikiBasicRegex,
           let basicMatch = basicRegex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
           let br = Range(basicMatch.range(at: 1), in: xml) {
            let basicBody = String(xml[br])
            if let itemRegex = wikiItemRegex {
                let matches = itemRegex.matches(in: basicBody, range: NSRange(basicBody.startIndex..., in: basicBody))
                for m in matches {
                    guard let kr = Range(m.range(at: 1), in: basicBody),
                          let vr = Range(m.range(at: 2), in: basicBody) else { continue }
                    let k = unwrapCDATA(String(basicBody[kr]))
                    let v = unwrapCDATA(String(basicBody[vr]))
                    if !k.isEmpty && !v.isEmpty {
                        basicItems.append((k, v))
                    }
                }
            }
        }

        return (basicItems, desc)
    }

    private static func parseSingerCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        let mid = ((dict["singer_mid"] as? String) ?? (dict["mid"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mid.isEmpty else { return nil }

        let name = ((dict["singer_name"] as? String) ?? (dict["name"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        let artworkURL = buildSingerArtworkURL(singerMid: mid)
        let identity = ResourceIdentity(
            providerID: .qqMusic,
            kind: .artist,
            opaqueID: mid,
            scope: scope
        )
        return MediaCardModel(
            identity: identity,
            title: name,
            subtitle: "歌手",
            artworkURL: artworkURL,
            track: nil
        )
    }

    public static func buildSingerArtworkURL(singerMid: String) -> URL? {
        let trimmed = singerMid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: "\(QQMusicCookieAuth.origin)/music/photo_new/T001R300x300M000\(trimmed).jpg")
    }

    // MARK: - Search & Hot Search (搜索与热门搜索)

    public static func parseHotSearchQueries(_ data: Data, limit: Int = 5) -> [String] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let list = body["vec_hotkey"] as? [[String: Any]] else {
            return []
        }
        var results: [String] = []
        var seen: Set<String> = []
        for item in list {
            let q = ((item["query"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty, seen.insert(q).inserted else { continue }
            results.append(q)
            if results.count >= max(1, limit) { break }
        }
        return results
    }

    public static func parseSearchBundleData(
        _ data: Data,
        query: String,
        route: BrowseRoute,
        scope: ResourceScope
    ) -> BrowsePageModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return BrowsePageModel(route: route, title: "搜索: \(query)", sections: [])
        }

        let songsWrap = root["songs"] as? [String: Any]
        let albumsWrap = root["albums"] as? [String: Any]
        let playlistsWrap = root["playlists"] as? [String: Any]

        let topResult = parseSearchZhidaSinger(from: songsWrap, scope: scope)

        let (songItems, songNext) = parseSearchResultSection(
            from: songsWrap,
            searchType: 0,
            query: query,
            scope: scope,
            routeFingerprint: "qq_search:0:\(query)"
        )
        let (albumItems, albumNext) = parseSearchResultSection(
            from: albumsWrap,
            searchType: 2,
            query: query,
            scope: scope,
            routeFingerprint: "qq_search:2:\(query)"
        )
        let (playlistItems, playlistNext) = parseSearchResultSection(
            from: playlistsWrap,
            searchType: 3,
            query: query,
            scope: scope,
            routeFingerprint: "qq_search:3:\(query)"
        )

        let sections: [BrowseSectionModel] = [
            BrowseSectionModel(id: "qq_search_songs", title: "单曲", items: songItems, nextCursor: songNext),
            BrowseSectionModel(id: "qq_search_albums", title: "专辑", items: albumItems, nextCursor: albumNext),
            BrowseSectionModel(id: "qq_search_playlists", title: "歌单", items: playlistItems, nextCursor: playlistNext)
        ]

        return BrowsePageModel(
            route: route,
            title: "搜索: \(query)",
            sections: sections,
            topResult: topResult
        )
    }

    public static func parseSearchPageData(
        _ data: Data,
        query: String,
        searchType: Int,
        scope: ResourceScope,
        routeFingerprint: String
    ) -> BrowseSectionModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any] else {
            return BrowseSectionModel(id: routeFingerprint, title: "", items: [])
        }
        let (items, nextCursor) = parseSearchResultSection(
            from: req,
            searchType: searchType,
            query: query,
            scope: scope,
            routeFingerprint: routeFingerprint
        )
        return BrowseSectionModel(id: routeFingerprint, title: "", items: items, nextCursor: nextCursor)
    }

    private static func parseSearchZhidaSinger(
        from songsWrap: [String: Any]?,
        scope: ResourceScope
    ) -> SearchTopResultModel? {
        guard let songsData = songsWrap?["data"] as? [String: Any],
              let body = songsData["body"] as? [String: Any],
              let zhida = body["zhida"] as? [String: Any],
              let list = zhida["list"] as? [[String: Any]] else {
            return nil
        }

        for entry in list {
            let typeVal = (entry["type"] as? Int) ?? (entry["type"] as? NSNumber)?.intValue ?? 0
            guard typeVal == 1 else { continue }
            let custom = (entry["custom_info"] as? [String: Any]) ?? [:]
            let singerMid = ((custom["mid"] as? String) ?? (entry["mid"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let singerName = ((entry["title"] as? String) ?? (custom["one_line_desc"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !singerMid.isEmpty, !singerName.isEmpty else { continue }

            let songNum = stringValue(custom["song_num"])
            let albumNum = stringValue(custom["album_num"])
            var statsParts: [String] = []
            if !songNum.isEmpty && songNum != "0" { statsParts.append("单曲 \(songNum)") }
            if !albumNum.isEmpty && albumNum != "0" { statsParts.append("专辑 \(albumNum)") }
            let subtitle = statsParts.isEmpty ? "QQ 音乐歌手" : statsParts.joined(separator: " · ")

            let rawPic = ((custom["big_pic_url"] as? String) ?? (entry["pic"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let artworkURL = normalizeHTTPSURL(rawPic) ?? buildSingerArtworkURL(singerMid: singerMid)

            let identity = ResourceIdentity(
                providerID: .qqMusic,
                kind: .artist,
                opaqueID: singerMid,
                scope: scope
            )
            let card = MediaCardModel(
                identity: identity,
                title: singerName,
                subtitle: subtitle,
                artworkURL: artworkURL,
                track: nil
            )
            let playAction = SearchTopResultAction(
                id: "qq_zhida_play_hot_\(singerMid)",
                title: "播放热门",
                symbolName: "play.fill",
                browseID: singerMid,
                isShuffle: false
            )
            return SearchTopResultModel(card: card, actions: [playAction], relatedItems: [])
        }
        return nil
    }

    private static func parseSearchResultSection(
        from wrap: [String: Any]?,
        searchType: Int,
        query: String,
        scope: ResourceScope,
        routeFingerprint: String
    ) -> (items: [MediaCardModel], nextCursor: PageCursor?) {
        guard let dataDict = wrap?["data"] as? [String: Any],
              let body = dataDict["body"] as? [String: Any] else {
            return ([], nil)
        }
        let meta = (dataDict["meta"] as? [String: Any]) ?? [:]
        let nextPage = (meta["nextpage"] as? Int) ?? (meta["nextpage"] as? NSNumber)?.intValue ?? -1

        let items: [MediaCardModel]
        switch searchType {
        case 0:
            let raw = ((body["song"] as? [String: Any])?["list"] as? [[String: Any]]) ?? []
            items = raw.compactMap { parseSongCard(from: $0, scope: scope) }
        case 2:
            let raw = ((body["album"] as? [String: Any])?["list"] as? [[String: Any]]) ?? []
            items = raw.compactMap { parseSearchAlbumCard(from: $0, scope: scope) }
        case 3:
            let raw = ((body["songlist"] as? [String: Any])?["list"] as? [[String: Any]]) ?? []
            items = raw.compactMap { parseSearchPlaylistCard(from: $0, scope: scope) }
        default:
            items = []
        }

        let nextCursor: PageCursor?
        if nextPage > 1 && !items.isEmpty {
            nextCursor = PageCursor(
                opaqueToken: "qq_search:\(searchType):\(nextPage):\(query)",
                providerID: .qqMusic,
                scope: scope,
                routeFingerprint: routeFingerprint
            )
        } else {
            nextCursor = nil
        }
        return (items, nextCursor)
    }

    private static func parseSearchAlbumCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        let mid = ((dict["albumMID"] as? String) ?? (dict["mid"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = ((dict["albumName"] as? String) ?? (dict["name"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mid.isEmpty, !title.isEmpty else { return nil }

        let singerName = ((dict["singerName"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let publicTime = ((dict["publicTime"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let songCount = (dict["song_count"] as? Int) ?? (dict["song_count"] as? NSNumber)?.intValue ?? 0
        var subParts: [String] = []
        if !singerName.isEmpty { subParts.append(singerName) }
        if !publicTime.isEmpty { subParts.append(publicTime) }
        else if songCount > 0 { subParts.append("\(songCount) 首") }
        let subtitle = subParts.isEmpty ? "专辑" : subParts.joined(separator: " · ")

        let rawPic = ((dict["albumPic"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let artworkURL = buildAlbumArtworkURL(albumMid: mid) ?? normalizeHTTPSURL(rawPic)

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
            artworkURL: artworkURL,
            track: nil
        )
    }

    private static func parseSearchPlaylistCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        let idStr = stringValue(dict["dissid"])
        let title = ((dict["dissname"] as? String) ?? (dict["title"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !idStr.isEmpty, !title.isEmpty else { return nil }

        let creatorName = (((dict["creator"] as? [String: Any])?["name"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let songCount = (dict["song_count"] as? Int) ?? (dict["song_count"] as? NSNumber)?.intValue ?? 0
        let listenStr = ((dict["listennumstr"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let listenNum = (dict["listennum"] as? Int64)
            ?? (dict["listennum"] as? Int).map(Int64.init)
            ?? (dict["listennum"] as? NSNumber)?.int64Value
            ?? 0

        var subParts: [String] = []
        if !creatorName.isEmpty { subParts.append(creatorName) }
        if !listenStr.isEmpty {
            subParts.append("\(listenStr)次播放")
        } else if listenNum > 0 {
            subParts.append(formatPlayCount(listenNum))
        } else if songCount > 0 {
            subParts.append("\(songCount) 首")
        }
        let subtitle = subParts.isEmpty ? "歌单" : subParts.joined(separator: " · ")

        let rawImg = ((dict["imgurl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let artworkURL = normalizeHTTPSURL(rawImg)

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

    private static func normalizeHTTPSURL(_ raw: String) -> URL? {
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

    private static func stringValue(_ raw: Any?) -> String {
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

    private static func parseSongCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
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

    private static func parseAlbumCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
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

    private static func parseRadioCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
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

    private static func formatPlayCount(_ count: Int64) -> String {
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

    // MARK: - Mine (我的)

    public static func parseMineLikedSongsPage(
        _ data: Data,
        offset: Int,
        scope: ResourceScope
    ) -> BrowseSectionModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let rawSongs = body["songlist"] as? [[String: Any]] else {
            return BrowseSectionModel(id: "qq_mine_songs", title: "歌曲", items: [])
        }
        let cards = rawSongs.compactMap { parseSongCard(from: $0, scope: scope) }
        let totalCount = (body["total_song_num"] as? Int)
            ?? (body["total_song_num"] as? NSNumber)?.intValue
        let hasMore: Bool
        if let hm = body["hasmore"] as? Int {
            hasMore = hm != 0
        } else if let hm = body["hasmore"] as? Bool {
            hasMore = hm
        } else if let totalCount {
            hasMore = (offset + cards.count) < totalCount
        } else {
            hasMore = false
        }
        let nextCursor: PageCursor?
        if hasMore && !cards.isEmpty {
            nextCursor = PageCursor(
                opaqueToken: "qq_mine_songs:\(offset + cards.count)",
                providerID: .qqMusic,
                scope: scope,
                routeFingerprint: "qq_mine_songs"
            )
        } else {
            nextCursor = nil
        }
        return BrowseSectionModel(
            id: "qq_mine_songs",
            title: "歌曲",
            items: cards,
            nextCursor: nextCursor
        )
    }

    public static func parseMineCollectedAlbumsPage(
        _ data: Data,
        offset: Int,
        scope: ResourceScope
    ) -> BrowseSectionModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return BrowseSectionModel(id: "qq_mine_albums", title: "专辑", items: [])
        }
        let body: [String: Any]?
        if let req = root["req"] as? [String: Any], let reqData = req["data"] as? [String: Any] {
            body = reqData
        } else {
            body = root["data"] as? [String: Any]
        }
        guard let body else {
            return BrowseSectionModel(id: "qq_mine_albums", title: "专辑", items: [])
        }
        let rawList = (body["v_list"] as? [[String: Any]])
            ?? (body["albumlist"] as? [[String: Any]])
            ?? (body["album_list"] as? [[String: Any]])
            ?? (body["list"] as? [[String: Any]])
            ?? []
        let cards = rawList.compactMap { dict -> MediaCardModel? in
            let mid = ((dict["mid"] as? String)
                ?? (dict["album_mid"] as? String)
                ?? (dict["albummid"] as? String)
                ?? (dict["albumMID"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let title = ((dict["name"] as? String)
                ?? (dict["title"] as? String)
                ?? (dict["album_name"] as? String)
                ?? (dict["albumname"] as? String)
                ?? (dict["albumName"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !mid.isEmpty, !title.isEmpty else { return nil }

            let singers = (dict["v_singer"] as? [[String: Any]])
                ?? (dict["singers"] as? [[String: Any]])
                ?? (dict["singer"] as? [[String: Any]])
                ?? []
            let artistNames = singers.compactMap { s -> String? in
                let n = (s["name"] as? String) ?? (s["title"] as? String) ?? (s["singer_name"] as? String) ?? ""
                let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
            let fallbackSinger = ((dict["singer_name"] as? String)
                ?? (dict["singername"] as? String)
                ?? (dict["singerName"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let artistStr = !artistNames.isEmpty
                ? artistNames.joined(separator: " / ")
                : (fallbackSinger.isEmpty ? "QQ 音乐" : fallbackSinger)
            let pubTime: String
            if let s = (dict["pub_time"] as? String) ?? (dict["public_time"] as? String) ?? (dict["release_time"] as? String) ?? (dict["pubtime"] as? String),
               !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pubTime = s.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let ts = (dict["pubtime"] as? Int64) ?? (dict["pubtime"] as? Int).map(Int64.init) ?? (dict["pubtime"] as? NSNumber)?.int64Value, ts > 0 {
                let date = Date(timeIntervalSince1970: TimeInterval(ts))
                let c = shanghaiCalendar.dateComponents([.year, .month, .day], from: date)
                if let y = c.year, let m = c.month, let d = c.day {
                    pubTime = String(format: "%04d-%02d-%02d", y, m, d)
                } else {
                    pubTime = ""
                }
            } else {
                pubTime = ""
            }
            let subtitle = pubTime.isEmpty ? artistStr : "\(artistStr) · \(pubTime)"

            let pmid = ((dict["pmid"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawPic = ((dict["logo"] as? String) ?? (dict["pic"] as? String) ?? (dict["pic_url"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let artworkURL = buildAlbumArtworkURL(albumMid: mid, albumPmid: pmid) ?? normalizeHTTPSURL(rawPic)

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
                artworkURL: artworkURL,
                track: nil
            )
        }
        let total = (body["total"] as? Int)
            ?? (body["total"] as? NSNumber)?.intValue
            ?? (body["total_num"] as? Int)
            ?? (body["total_num"] as? NSNumber)?.intValue
            ?? (body["totalalbum"] as? Int)
            ?? (body["totalalbum"] as? NSNumber)?.intValue
        let hasMore: Bool
        if let hm = body["hasmore"] as? Int {
            hasMore = hm != 0
        } else if let hm = body["hasmore"] as? Bool {
            hasMore = hm
        } else if let total {
            hasMore = (offset + cards.count) < total
        } else {
            hasMore = false
        }
        let nextCursor: PageCursor?
        if hasMore && !cards.isEmpty {
            nextCursor = PageCursor(
                opaqueToken: "qq_mine_albums:\(offset + cards.count)",
                providerID: .qqMusic,
                scope: scope,
                routeFingerprint: "qq_mine_albums"
            )
        } else {
            nextCursor = nil
        }
        return BrowseSectionModel(
            id: "qq_mine_albums",
            title: "专辑",
            items: cards,
            nextCursor: nextCursor
        )
    }

    public static func parseMinePlaylistsSection(
        _ data: Data,
        scope: ResourceScope
    ) -> BrowseSectionModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return BrowseSectionModel(id: "qq_mine_playlists", title: "歌单", items: [])
        }

        var cards: [MediaCardModel] = []
        var seenIDs: Set<String> = []

        func parseMinePlaylistItem(_ dict: [String: Any], isCreated: Bool) -> MediaCardModel? {
            let dirID = (dict["dirId"] as? Int)
                ?? (dict["dirid"] as? Int)
                ?? (dict["dirId"] as? NSNumber)?.intValue
                ?? (dict["dirid"] as? NSNumber)?.intValue
                ?? 0
            if isCreated && dirID == 201 {
                return nil
            }
            let idStr = stringValue(dict["tid"] ?? dict["dissid"] ?? dict["id"])
            guard !idStr.isEmpty, idStr != "0", seenIDs.insert(idStr).inserted else { return nil }

            let title = ((dict["dirName"] as? String)
                ?? (dict["dirname"] as? String)
                ?? (dict["diss_name"] as? String)
                ?? (dict["dissname"] as? String)
                ?? (dict["title"] as? String)
                ?? (dict["name"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }

            let songCount = (dict["songNum"] as? Int)
                ?? (dict["songnum"] as? Int)
                ?? (dict["song_cnt"] as? Int)
                ?? (dict["song_count"] as? Int)
                ?? (dict["songNum"] as? NSNumber)?.intValue
                ?? (dict["songnum"] as? NSNumber)?.intValue
                ?? (dict["song_cnt"] as? NSNumber)?.intValue
                ?? 0
            let creator = ((dict["nickname"] as? String)
                ?? ((dict["creator"] as? [String: Any])?["name"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let prefix = isCreated ? "自建歌单" : "收藏歌单"
            var subParts: [String] = [prefix]
            if !isCreated && !creator.isEmpty {
                subParts.append(creator)
            }
            if songCount > 0 {
                subParts.append("\(songCount) 首")
            }
            let subtitle = subParts.joined(separator: " · ")

            let coverDict = dict["cover"] as? [String: Any]
            let rawPic = ((dict["picUrl"] as? String)
                ?? (dict["picurl"] as? String)
                ?? (dict["diss_cover"] as? String)
                ?? (dict["logo"] as? String)
                ?? (dict["imgurl"] as? String)
                ?? (dict["cover_url_medium"] as? String)
                ?? (dict["cover_url_big"] as? String)
                ?? (coverDict?["medium_url"] as? String)
                ?? (coverDict?["default_url"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let artworkURL = normalizeHTTPSURL(rawPic)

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

        if let createdData = (root["created"] as? [String: Any])?["data"] as? [String: Any] {
            let list = (createdData["v_playlist"] as? [[String: Any]])
                ?? (createdData["disslist"] as? [[String: Any]])
                ?? []
            for item in list {
                if let card = parseMinePlaylistItem(item, isCreated: true) {
                    cards.append(card)
                }
            }
        }

        if let collectedData = (root["collected"] as? [String: Any])?["data"] as? [String: Any] {
            let list = (collectedData["v_list"] as? [[String: Any]])
                ?? (collectedData["cdlist"] as? [[String: Any]])
                ?? []
            for item in list {
                if let card = parseMinePlaylistItem(item, isCreated: false) {
                    cards.append(card)
                }
            }
        }

        return BrowseSectionModel(
            id: "qq_mine_playlists",
            title: "歌单",
            items: cards
        )
    }

    public static func parseMineFollowedSingersPage(
        _ data: Data,
        offset: Int,
        scope: ResourceScope
    ) -> BrowseSectionModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return BrowseSectionModel(id: "qq_mine_artists", title: "歌手", items: [])
        }
        let body: [String: Any]?
        if let req = root["req"] as? [String: Any], let reqData = req["data"] as? [String: Any] {
            body = reqData
        } else {
            body = root["data"] as? [String: Any]
        }
        guard let body else {
            return BrowseSectionModel(id: "qq_mine_artists", title: "歌手", items: [])
        }
        let rawList = (body["List"] as? [[String: Any]])
            ?? (body["list"] as? [[String: Any]])
            ?? (body["SingerList"] as? [[String: Any]])
            ?? (body["singerlist"] as? [[String: Any]])
            ?? (body["vec_singer"] as? [[String: Any]])
            ?? (body["v_list"] as? [[String: Any]])
            ?? []
        let cards = rawList.compactMap { dict -> MediaCardModel? in
            let mid = ((dict["Mid"] as? String)
                ?? (dict["MID"] as? String)
                ?? (dict["mid"] as? String)
                ?? (dict["singermid"] as? String)
                ?? (dict["singer_mid"] as? String)
                ?? (dict["SingerMid"] as? String)
                ?? (dict["SingerMID"] as? String)
                ?? (dict["EncryptMid"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let name = ((dict["Name"] as? String)
                ?? (dict["name"] as? String)
                ?? (dict["singername"] as? String)
                ?? (dict["singer_name"] as? String)
                ?? (dict["SingerName"] as? String)
                ?? (dict["nick"] as? String)
                ?? (dict["Nick"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !mid.isEmpty, !name.isEmpty else { return nil }

            let rawPic = ((dict["Pic"] as? String)
                ?? (dict["pic"] as? String)
                ?? (dict["pic_url"] as? String)
                ?? (dict["PicUrl"] as? String)
                ?? (dict["avatar"] as? String)
                ?? (dict["headpic"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let artworkURL = buildSingerArtworkURL(singerMid: mid) ?? normalizeHTTPSURL(rawPic)

            let identity = ResourceIdentity(
                providerID: .qqMusic,
                kind: .artist,
                opaqueID: mid,
                scope: scope
            )
            return MediaCardModel(
                identity: identity,
                title: name,
                subtitle: "已关注歌手",
                artworkURL: artworkURL,
                track: nil
            )
        }
        let total = (body["Total"] as? Int)
            ?? (body["Total"] as? NSNumber)?.intValue
            ?? (body["total"] as? Int)
            ?? (body["total"] as? NSNumber)?.intValue
            ?? (body["totalnum"] as? Int)
            ?? (body["totalnum"] as? NSNumber)?.intValue
        let hasMore: Bool
        if let hm = body["HasMore"] as? Int {
            hasMore = hm != 0
        } else if let hm = body["HasMore"] as? Bool {
            hasMore = hm
        } else if let hm = body["hasmore"] as? Int {
            hasMore = hm != 0
        } else if let hm = body["hasmore"] as? Bool {
            hasMore = hm
        } else if let total {
            hasMore = (offset + cards.count) < total
        } else {
            hasMore = false
        }
        let nextCursor: PageCursor?
        if hasMore && !cards.isEmpty {
            nextCursor = PageCursor(
                opaqueToken: "qq_mine_artists:\(offset + cards.count)",
                providerID: .qqMusic,
                scope: scope,
                routeFingerprint: "qq_mine_artists"
            )
        } else {
            nextCursor = nil
        }
        return BrowseSectionModel(
            id: "qq_mine_artists",
            title: "歌手",
            items: cards,
            nextCursor: nextCursor
        )
    }
}
