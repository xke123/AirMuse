import Foundation
import Domain

// MARK: - NetEaseMusicParser + Catalog, Artists & Search

extension NetEaseMusicParser {

    // MARK: - Toplist (排行榜)

    public struct ToplistEntry: Sendable, Equatable {
        public let id: String
        public let name: String
        public let updateFrequency: String
        public let groupID: String
        public let groupTitle: String
    }

    public static func parseToplistCatalog(_ data: Data) -> [ToplistEntry] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["list"] as? [[String: Any]] else {
            return []
        }

        var entries: [ToplistEntry] = []
        for item in list {
            let id = stringValue(item["id"])
            let name = stringValue(item["name"])
            guard !id.isEmpty, !name.isEmpty else { continue }
            let freq = stringValue(item["updateFrequency"])
            let toplistType = stringValue(item["ToplistType"])
            let isOfficial = !toplistType.isEmpty
            entries.append(ToplistEntry(
                id: id,
                name: name,
                updateFrequency: freq,
                groupID: isOfficial ? "netease_toplist_official" : "netease_toplist_featured",
                groupTitle: isOfficial ? "官方榜" : "全球与精选榜"
            ))
        }
        return entries
    }

    public static func buildToplistSections(
        entries: [ToplistEntry],
        firstItems: [MediaCardModel],
        scope: ResourceScope
    ) -> [BrowseSectionModel] {
        entries.enumerated().map { idx, entry in
            let lazy = BrowseRoute(
                providerID: .neteaseMusic,
                scope: scope,
                kind: .section(id: "netease_toplist:\(entry.id)", title: entry.name)
            )
            let items = (idx == 0) ? firstItems : []
            return BrowseSectionModel(
                id: "netease_toplist_\(entry.id)",
                title: entry.name,
                items: items,
                groupID: entry.groupID,
                groupTitle: entry.groupTitle,
                lazyRoute: items.isEmpty ? lazy : nil
            )
        }
    }

    // MARK: - New Albums (新碟)

    public static let newAlbumAreas: [(code: String, name: String)] = [
        ("HOT", "热门新碟"),
        ("ALL", "全部"),
        ("ZH", "华语"),
        ("EA", "欧美"),
        ("KR", "韩国"),
        ("JP", "日本")
    ]

    public static func parseNewAlbumsData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = (root["albums"] as? [[String: Any]]) ?? (root["monthData"] as? [[String: Any]]) else {
            return []
        }
        return list.compactMap { parseAlbumCard(from: $0, scope: scope) }
    }

    public static func parseNewAlbumsPage(
        _ data: Data,
        area: String,
        offset: Int,
        limit: Int = 30,
        scope: ResourceScope
    ) -> (items: [MediaCardModel], nextCursor: PageCursor?) {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = (root["albums"] as? [[String: Any]]) ?? (root["monthData"] as? [[String: Any]]) else {
            return ([], nil)
        }
        let items = list.compactMap { parseAlbumCard(from: $0, scope: scope) }
        let total = intValue(root["total"])
        let nextOffset = offset + items.count
        let hasMore = !items.isEmpty && ((total > 0 && nextOffset < total) || (total == 0 && items.count >= limit))
        let nextCursor: PageCursor? = hasMore
            ? PageCursor(
                opaqueToken: "netease_new_album:\(area):\(nextOffset)",
                providerID: .neteaseMusic,
                scope: scope,
                routeFingerprint: "netease_new_album:\(area)"
            )
            : nil
        return (items, nextCursor)
    }

    // MARK: - Playlist Plaza (歌单广场)

    public struct PlaylistCategory: Sendable, Equatable {
        public let name: String
        public let displayTitle: String
        public let groupID: String?
        public let groupTitle: String?

        public init(name: String, displayTitle: String? = nil, groupID: String?, groupTitle: String?) {
            self.name = name
            self.displayTitle = displayTitle ?? name
            self.groupID = groupID
            self.groupTitle = groupTitle
        }
    }

    public static func parsePlaylistCatalogue(_ data: Data) -> [PlaylistCategory] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return fallbackPlaylistCategories()
        }

        let categoriesMap = (root["categories"] as? [String: Any]) ?? [:]
        let subs = (root["sub"] as? [[String: Any]]) ?? []

        var result: [PlaylistCategory] = [
            PlaylistCategory(name: "全部", displayTitle: "全部歌单", groupID: nil, groupTitle: nil)
        ]
        var seen: Set<String> = ["全部"]

        let sortedSubs = subs.sorted { lhs, rhs in
            let lCat = intValue(lhs["category"])
            let rCat = intValue(rhs["category"])
            if lCat != rCat { return lCat < rCat }
            let lHot = (lhs["hot"] as? Bool) ?? false
            let rHot = (rhs["hot"] as? Bool) ?? false
            if lHot != rHot { return lHot && !rHot }
            return false
        }

        for sub in sortedSubs {
            let name = stringValue(sub["name"])
            guard !name.isEmpty, seen.insert(name).inserted else { continue }
            let catKey = stringValue(sub["category"])
            let groupTitle = stringValue(categoriesMap[catKey])
            result.append(PlaylistCategory(
                name: name,
                groupID: "netease_pl_group_\(catKey.isEmpty ? "other" : catKey)",
                groupTitle: groupTitle.isEmpty ? "分类" : groupTitle
            ))
        }

        return result.count > 1 ? result : fallbackPlaylistCategories()
    }

    private static func fallbackPlaylistCategories() -> [PlaylistCategory] {
        [
            PlaylistCategory(name: "全部", displayTitle: "全部歌单", groupID: nil, groupTitle: nil),
            PlaylistCategory(name: "华语", groupID: "netease_pl_group_0", groupTitle: "语种"),
            PlaylistCategory(name: "欧美", groupID: "netease_pl_group_0", groupTitle: "语种"),
            PlaylistCategory(name: "日语", groupID: "netease_pl_group_0", groupTitle: "语种"),
            PlaylistCategory(name: "韩语", groupID: "netease_pl_group_0", groupTitle: "语种"),
            PlaylistCategory(name: "流行", groupID: "netease_pl_group_1", groupTitle: "风格"),
            PlaylistCategory(name: "摇滚", groupID: "netease_pl_group_1", groupTitle: "风格"),
            PlaylistCategory(name: "民谣", groupID: "netease_pl_group_1", groupTitle: "风格"),
            PlaylistCategory(name: "电子", groupID: "netease_pl_group_1", groupTitle: "风格"),
            PlaylistCategory(name: "轻音乐", groupID: "netease_pl_group_1", groupTitle: "风格")
        ]
    }

    public static func buildPlaylistCategorySections(
        categories: [PlaylistCategory],
        firstItems: [MediaCardModel],
        firstNextCursor: PageCursor? = nil,
        scope: ResourceScope
    ) -> [BrowseSectionModel] {
        categories.enumerated().map { idx, cat in
            let lazy = BrowseRoute(
                providerID: .neteaseMusic,
                scope: scope,
                kind: .section(id: "netease_pl_cat:\(cat.name)", title: cat.displayTitle)
            )
            let items = (idx == 0) ? firstItems : []
            return BrowseSectionModel(
                id: "netease_pl_cat_\(cat.name)",
                title: cat.displayTitle,
                items: items,
                nextCursor: (idx == 0) ? firstNextCursor : nil,
                groupID: cat.groupID,
                groupTitle: cat.groupTitle,
                lazyRoute: items.isEmpty ? lazy : nil
            )
        }
    }

    public static func parseTopPlaylistsData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["playlists"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { parsePlaylistCard(from: $0, scope: scope) }
    }

    public static func parseTopPlaylistsPage(
        _ data: Data,
        category: String,
        offset: Int,
        limit: Int = 30,
        cursorPrefix: String = "netease_pl_cat",
        scope: ResourceScope
    ) -> (items: [MediaCardModel], nextCursor: PageCursor?) {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["playlists"] as? [[String: Any]] else {
            return ([], nil)
        }
        let items = list.compactMap { parsePlaylistCard(from: $0, scope: scope) }
        let total = intValue(root["total"])
        let moreFlag = root["more"] as? Bool
        let nextOffset = offset + items.count
        let hasMore = !items.isEmpty && ((moreFlag == true) || (total > 0 && nextOffset < total) || (moreFlag == nil && total == 0 && items.count >= limit))
        let nextCursor: PageCursor? = hasMore
            ? PageCursor(
                opaqueToken: "\(cursorPrefix):\(nextOffset):\(category)",
                providerID: .neteaseMusic,
                scope: scope,
                routeFingerprint: "\(cursorPrefix):\(category)"
            )
            : nil
        return (items, nextCursor)
    }

    // MARK: - Podcasts / DJ Programs (播客与推荐节目)

    public struct DJRadioCategory: Sendable, Equatable {
        public let id: Int
        public let name: String
    }

    public static func parseDJRadioCategories(_ data: Data?) -> [DJRadioCategory] {
        if let data, !data.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = root["categories"] as? [[String: Any]] {
            var parsed: [DJRadioCategory] = []
            var seen: Set<Int> = []
            for item in list {
                let cid = intValue(item["id"])
                let name = stringValue(item["name"])
                guard cid > 0, !name.isEmpty, seen.insert(cid).inserted else { continue }
                parsed.append(DJRadioCategory(id: cid, name: name))
            }
            if !parsed.isEmpty { return parsed }
        }
        return [
            DJRadioCategory(id: 2, name: "音乐播客"),
            DJRadioCategory(id: 6, name: "生活"),
            DJRadioCategory(id: 3, name: "情感"),
            DJRadioCategory(id: 2001, name: "创作翻唱"),
            DJRadioCategory(id: 11, name: "知识"),
            DJRadioCategory(id: 10001, name: "有声书"),
            DJRadioCategory(id: 8, name: "脱口秀"),
            DJRadioCategory(id: 10002, name: "电音"),
            DJRadioCategory(id: 3001, name: "二次元"),
            DJRadioCategory(id: 14, name: "明星专区"),
            DJRadioCategory(id: 13, name: "亲子"),
            DJRadioCategory(id: 3087096, name: "资讯"),
            DJRadioCategory(id: 3088097, name: "广播剧"),
            DJRadioCategory(id: 3080097, name: "故事"),
            DJRadioCategory(id: 3080098, name: "人文历史"),
            DJRadioCategory(id: 3083097, name: "娱乐"),
            DJRadioCategory(id: 3088098, name: "相声曲艺"),
            DJRadioCategory(id: 3148096, name: "文学出版"),
            DJRadioCategory(id: 3081098, name: "其他")
        ]
    }

    public static func buildPodcastPage(
        recommendedProgramsData: Data?,
        categoriesData: Data? = nil,
        route: BrowseRoute,
        scope: ResourceScope
    ) -> BrowsePageModel {
        let recPage = recommendedProgramsData.map {
            parsePodcastProgramsPage($0, subKey: "rec_programs", offset: 0, limit: 30, scope: scope)
        }
        let recCards = recPage?.items ?? []
        let recNextCursor = recPage?.nextCursor
        let categories = parseDJRadioCategories(categoriesData)

        var sections: [BrowseSectionModel] = [
            BrowseSectionModel(
                id: "netease_podcast_rec_programs",
                title: "推荐节目",
                items: recCards,
                nextCursor: recNextCursor,
                lazyRoute: recCards.isEmpty
                    ? BrowseRoute(providerID: .neteaseMusic, scope: scope, kind: .section(id: "netease_podcast:rec_programs", title: "推荐节目"))
                    : nil
            ),
            BrowseSectionModel(
                id: "netease_podcast_toplist",
                title: "节目排行榜",
                items: [],
                lazyRoute: BrowseRoute(providerID: .neteaseMusic, scope: scope, kind: .section(id: "netease_podcast:toplist", title: "节目排行榜"))
            )
        ]

        for cat in categories {
            sections.append(BrowseSectionModel(
                id: "netease_podcast_cat_\(cat.id)",
                title: cat.name,
                items: [],
                groupID: "netease_podcast_categories",
                groupTitle: "播客分类",
                lazyRoute: BrowseRoute(
                    providerID: .neteaseMusic,
                    scope: scope,
                    kind: .section(id: "netease_podcast_cat:\(cat.id)", title: cat.name)
                )
            ))
        }

        return BrowsePageModel(
            route: route,
            title: "播客",
            sections: sections
        )
    }

    public static func parseRecommendedProgramsData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["programs"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { parsePodcastProgramCard(from: $0, scope: scope) }
    }

    public static func parseProgramToplistData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["toplist"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { entry in
            let program = (entry["program"] as? [String: Any]) ?? entry
            return parsePodcastProgramCard(from: program, scope: scope)
        }
    }

    public static func parsePodcastProgramsPage(
        _ data: Data,
        subKey: String,
        offset: Int,
        limit: Int = 30,
        scope: ResourceScope
    ) -> (items: [MediaCardModel], nextCursor: PageCursor?) {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([], nil)
        }
        let items: [MediaCardModel]
        let explicitMore: Bool?
        switch subKey {
        case "toplist":
            let list = (root["toplist"] as? [[String: Any]]) ?? []
            items = list.compactMap { entry in
                let program = (entry["program"] as? [String: Any]) ?? entry
                return parsePodcastProgramCard(from: program, scope: scope)
            }
            let total = intValue(root["total"])
            explicitMore = total > 0 ? (offset + items.count < total) : (items.count >= limit)
        default:
            let list = (root["programs"] as? [[String: Any]]) ?? []
            items = list.compactMap { parsePodcastProgramCard(from: $0, scope: scope) }
            explicitMore = (root["more"] as? Bool) ?? (items.count >= limit)
        }
        let nextOffset = offset + items.count
        let hasMore = !items.isEmpty && (explicitMore == true)
        let nextCursor: PageCursor? = hasMore
            ? PageCursor(
                opaqueToken: "netease_podcast:\(subKey):\(nextOffset)",
                providerID: .neteaseMusic,
                scope: scope,
                routeFingerprint: "netease_podcast:\(subKey)"
            )
            : nil
        return (items, nextCursor)
    }

    public static func parseDJRadiosData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["djRadios"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { parseDJRadioCard(from: $0, scope: scope) }
    }

    public static func parseDJRadiosCategoryPage(
        _ data: Data,
        cateID: Int,
        offset: Int,
        limit: Int = 30,
        scope: ResourceScope
    ) -> (items: [MediaCardModel], nextCursor: PageCursor?) {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["djRadios"] as? [[String: Any]] else {
            return ([], nil)
        }
        let items = list.compactMap { parseDJRadioCard(from: $0, scope: scope) }
        let hasMore = (root["hasMore"] as? Bool) ?? (items.count >= limit)
        let nextOffset = offset + items.count
        let nextCursor: PageCursor? = (hasMore && !items.isEmpty)
            ? PageCursor(
                opaqueToken: "netease_podcast_cat:\(cateID):\(nextOffset)",
                providerID: .neteaseMusic,
                scope: scope,
                routeFingerprint: "netease_podcast_cat:\(cateID)"
            )
            : nil
        return (items, nextCursor)
    }

    public static func parseDJRadioProgramsPage(
        _ data: Data,
        begin: Int,
        pageSize: Int,
        identity: ResourceIdentity
    ) -> CollectionTrackPage {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["programs"] as? [[String: Any]] else {
            return CollectionTrackPage(tracks: [])
        }
        let tracks = list.compactMap { parsePodcastProgramTrack(from: $0) }
        let totalCount = intValue(root["count"])
        let more = (root["more"] as? Bool) ?? (begin + tracks.count < totalCount)
        let nextBegin = begin + tracks.count
        let routeFP = "collection:\(identity.kind.rawValue):\(identity.opaqueID)"
        let nextCursor: PageCursor? = (more && !tracks.isEmpty)
            ? PageCursor(opaqueToken: String(nextBegin), providerID: .neteaseMusic, scope: identity.scope, routeFingerprint: routeFP)
            : nil
        return CollectionTrackPage(
            tracks: tracks,
            nextCursor: nextCursor,
            totalCount: totalCount > 0 ? totalCount : tracks.count
        )
    }

    public static func parsePodcastProgramTrack(from dict: [String: Any]) -> MusicTrack? {
        let mainSong = (dict["mainSong"] as? [String: Any]) ?? [:]
        let mainSongID = stringValue(mainSong["id"])
        let programID = stringValue(dict["id"])
        let trackID = mainSongID.isEmpty ? programID : mainSongID
        guard !trackID.isEmpty else { return nil }

        let title = stringValue(dict["name"]).isEmpty ? stringValue(mainSong["name"]) : stringValue(dict["name"])
        guard !title.isEmpty else { return nil }

        let djDict = dict["dj"] as? [String: Any]
        let radioDict = dict["radio"] as? [String: Any]
        let djName = stringValue(djDict?["nickname"])
        let radioName = stringValue(radioDict?["name"])
        let artistName = !djName.isEmpty ? djName : (!radioName.isEmpty ? radioName : "网易云播客")
        let albumTitle = !radioName.isEmpty ? radioName : "推荐节目"

        let durationMs = max(0, int64Value(dict["duration"]) > 0 ? int64Value(dict["duration"]) : int64Value(mainSong["duration"]))
        let coverRaw = stringValue(dict["coverUrl"]).isEmpty
            ? stringValue(radioDict?["picUrl"])
            : stringValue(dict["coverUrl"])
        let artworkURL = normalizeHTTPSURL(coverRaw)

        return MusicTrack(
            id: trackID,
            title: title,
            artistName: artistName,
            albumTitle: albumTitle,
            durationMs: durationMs,
            artworkURL: artworkURL,
            isVIP: false,
            providerID: ProviderID.neteaseMusic.rawValue,
            providerTrackID: trackID,
            catalogID: trackID
        )
    }

    public static func parsePodcastProgramCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        guard let track = parsePodcastProgramTrack(from: dict) else { return nil }
        let radioDict = dict["radio"] as? [String: Any]
        let radioName = stringValue(radioDict?["name"])
        let listenerCount = int64Value(dict["listenerCount"])
        let subtitle: String
        if !radioName.isEmpty && listenerCount > 0 {
            subtitle = "\(radioName) · \(formatPlayCount(listenerCount))"
        } else if !radioName.isEmpty {
            subtitle = radioName
        } else {
            subtitle = track.artistName
        }
        return MediaCardModel(
            identity: ResourceIdentity(
                providerID: .neteaseMusic,
                kind: .song,
                opaqueID: track.id,
                scope: scope
            ),
            title: track.title,
            subtitle: subtitle,
            artworkURL: track.artworkURL,
            track: track
        )
    }

    public static func parseDJRadioCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        let rid = stringValue(dict["id"])
        let name = stringValue(dict["name"])
        guard !rid.isEmpty, !name.isEmpty else { return nil }
        let djName = stringValue((dict["dj"] as? [String: Any])?["nickname"])
        let rcmdText = stringValue(dict["rcmdtext"])
        let category = stringValue(dict["category"])
        let subtitle = !rcmdText.isEmpty ? rcmdText : (!djName.isEmpty ? djName : category)
        let artworkURL = normalizeHTTPSURL(stringValue(dict["picUrl"]))
        return MediaCardModel(
            identity: ResourceIdentity(
                providerID: .neteaseMusic,
                kind: .playlist,
                opaqueID: "netease_djradio:\(rid)",
                scope: scope
            ),
            title: name,
            subtitle: subtitle,
            artworkURL: artworkURL,
            track: nil
        )
    }

    // MARK: - Artists List & Collapsible Categories (歌手分类与折叠菜单)

    public struct ArtistCategoryEntry: Sendable, Equatable {
        public let key: String
        public let title: String
        public let groupID: String
        public let groupTitle: String
        public let area: Int?
        public let type: Int?

        public init(
            key: String,
            title: String,
            groupID: String,
            groupTitle: String,
            area: Int? = nil,
            type: Int? = nil
        ) {
            self.key = key
            self.title = title
            self.groupID = groupID
            self.groupTitle = groupTitle
            self.area = area
            self.type = type
        }
    }

    /// Exact left-sidebar artist category hierarchy from `music.163.com/#/discover/artist`.
    public static let artistCategories: [ArtistCategoryEntry] = [
        // 推荐
        ArtistCategoryEntry(key: "top", title: "推荐歌手", groupID: "netease_artist_group_rec", groupTitle: "推荐"),
        ArtistCategoryEntry(key: "signed", title: "入驻歌手", groupID: "netease_artist_group_rec", groupTitle: "推荐"),
        // 华语
        ArtistCategoryEntry(key: "7:1", title: "华语男歌手", groupID: "netease_artist_group_zh", groupTitle: "华语", area: 7, type: 1),
        ArtistCategoryEntry(key: "7:2", title: "华语女歌手", groupID: "netease_artist_group_zh", groupTitle: "华语", area: 7, type: 2),
        ArtistCategoryEntry(key: "7:3", title: "华语组合/乐队", groupID: "netease_artist_group_zh", groupTitle: "华语", area: 7, type: 3),
        // 欧美
        ArtistCategoryEntry(key: "96:1", title: "欧美男歌手", groupID: "netease_artist_group_ea", groupTitle: "欧美", area: 96, type: 1),
        ArtistCategoryEntry(key: "96:2", title: "欧美女歌手", groupID: "netease_artist_group_ea", groupTitle: "欧美", area: 96, type: 2),
        ArtistCategoryEntry(key: "96:3", title: "欧美组合/乐队", groupID: "netease_artist_group_ea", groupTitle: "欧美", area: 96, type: 3),
        // 日本
        ArtistCategoryEntry(key: "8:1", title: "日本男歌手", groupID: "netease_artist_group_jp", groupTitle: "日本", area: 8, type: 1),
        ArtistCategoryEntry(key: "8:2", title: "日本女歌手", groupID: "netease_artist_group_jp", groupTitle: "日本", area: 8, type: 2),
        ArtistCategoryEntry(key: "8:3", title: "日本组合/乐队", groupID: "netease_artist_group_jp", groupTitle: "日本", area: 8, type: 3),
        // 韩国
        ArtistCategoryEntry(key: "16:1", title: "韩国男歌手", groupID: "netease_artist_group_kr", groupTitle: "韩国", area: 16, type: 1),
        ArtistCategoryEntry(key: "16:2", title: "韩国女歌手", groupID: "netease_artist_group_kr", groupTitle: "韩国", area: 16, type: 2),
        ArtistCategoryEntry(key: "16:3", title: "韩国组合/乐队", groupID: "netease_artist_group_kr", groupTitle: "韩国", area: 16, type: 3),
        // 其他
        ArtistCategoryEntry(key: "0:1", title: "其他男歌手", groupID: "netease_artist_group_other", groupTitle: "其他", area: 0, type: 1),
        ArtistCategoryEntry(key: "0:2", title: "其他女歌手", groupID: "netease_artist_group_other", groupTitle: "其他", area: 0, type: 2),
        ArtistCategoryEntry(key: "0:3", title: "其他组合/乐队", groupID: "netease_artist_group_other", groupTitle: "其他", area: 0, type: 3)
    ]

    public static func parseArtistCards(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["artists"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { parseArtistCard(from: $0, scope: scope) }
    }

    public static func parseArtistCardsPage(
        _ data: Data,
        key: String,
        offset: Int,
        limit: Int = 60,
        scope: ResourceScope
    ) -> (items: [MediaCardModel], nextCursor: PageCursor?) {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["artists"] as? [[String: Any]] else {
            return ([], nil)
        }
        let items = list.compactMap { parseArtistCard(from: $0, scope: scope) }
        let moreFlag = (root["more"] as? Bool) ?? (items.count >= limit)
        let nextOffset = offset + items.count
        let nextCursor: PageCursor? = (moreFlag && !items.isEmpty)
            ? PageCursor(
                opaqueToken: "netease_artist_cat:\(nextOffset):\(key)",
                providerID: .neteaseMusic,
                scope: scope,
                routeFingerprint: "netease_artist_cat:\(key)"
            )
            : nil
        return (items, nextCursor)
    }

    public static func buildArtistCategorySections(
        firstItems: [MediaCardModel],
        firstNextCursor: PageCursor? = nil,
        scope: ResourceScope
    ) -> [BrowseSectionModel] {
        artistCategories.enumerated().map { idx, entry in
            let lazy = BrowseRoute(
                providerID: .neteaseMusic,
                scope: scope,
                kind: .section(id: "netease_artist_cat:\(entry.key)", title: entry.title)
            )
            let items = (idx == 0) ? firstItems : []
            return BrowseSectionModel(
                id: "netease_artist_cat_\(entry.key)",
                title: entry.title,
                items: items,
                nextCursor: (idx == 0) ? firstNextCursor : nil,
                groupID: entry.groupID,
                groupTitle: entry.groupTitle,
                lazyRoute: items.isEmpty ? lazy : nil
            )
        }
    }

    public struct ArtistFilterParams: Sendable, Hashable {
        public let area: Int
        public let type: Int
        public let initial: Int

        public static let defaultAll = ArtistFilterParams(area: -1, type: -1, initial: -1)

        public init(area: Int = -1, type: Int = -1, initial: Int = -1) {
            self.area = area
            self.type = type
            self.initial = initial
        }

        public var isAllDefault: Bool {
            area == -1 && type == -1 && initial == -1
        }

        public var encodedParams: String {
            "area=\(area)&type=\(type)&initial=\(initial)"
        }

        public static func decode(from params: String?) -> ArtistFilterParams {
            guard let params, !params.isEmpty else { return .defaultAll }
            var area = -1
            var type = -1
            var initial = -1
            for pair in params.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                guard kv.count == 2, let val = Int(kv[1]) else { continue }
                switch kv[0] {
                case "area": area = val
                case "type": type = val
                case "initial": initial = val
                default: break
                }
            }
            return ArtistFilterParams(area: area, type: type, initial: initial)
        }
    }

    public static func parseArtistListPage(
        _ data: Data,
        route: BrowseRoute,
        scope: ResourceScope,
        filter: ArtistFilterParams,
        chips: [BrowseChipModel]
    ) -> BrowsePageModel {
        let cards: [MediaCardModel]
        if !data.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = root["artists"] as? [[String: Any]] {
            cards = list.compactMap { parseArtistCard(from: $0, scope: scope) }
        } else {
            cards = []
        }

        let areaTags: [(Int, String)] = [
            (-1, "全部"), (7, "华语"), (96, "欧美"), (8, "日本"), (16, "韩国"), (0, "其他")
        ]
        let typeTags: [(Int, String)] = [
            (-1, "全部"), (1, "男歌手"), (2, "女歌手"), (3, "乐队/组合")
        ]
        var initialTags: [(Int, String)] = [(-1, "热门")]
        for ascii in 65...90 {
            if let scalar = UnicodeScalar(ascii) {
                initialTags.append((ascii, String(scalar)))
            }
        }
        initialTags.append((0, "#"))

        func makeRoute(_ next: ArtistFilterParams) -> BrowseRoute {
            BrowseRoute(
                providerID: .neteaseMusic,
                scope: scope,
                kind: .chip(
                    tabID: "discover",
                    browseID: "artists",
                    params: next.isAllDefault ? nil : next.encodedParams,
                    title: "歌手"
                )
            )
        }

        let initialMenu = BrowseFilterMenuModel(
            title: "首字母",
            options: initialTags.map { id, name in
                let next = ArtistFilterParams(area: filter.area, type: filter.type, initial: id)
                return BrowseFilterOption(
                    id: "initial:\(id)",
                    title: name,
                    isSelected: id == filter.initial,
                    route: makeRoute(next)
                )
            }
        )
        let areaMenu = BrowseFilterMenuModel(
            title: "语种",
            options: areaTags.map { id, name in
                let next = ArtistFilterParams(area: id, type: filter.type, initial: filter.initial)
                return BrowseFilterOption(
                    id: "area:\(id)",
                    title: name,
                    isSelected: id == filter.area,
                    route: makeRoute(next)
                )
            }
        )
        let typeMenu = BrowseFilterMenuModel(
            title: "分类",
            options: typeTags.map { id, name in
                let next = ArtistFilterParams(area: filter.area, type: id, initial: filter.initial)
                return BrowseFilterOption(
                    id: "type:\(id)",
                    title: name,
                    isSelected: id == filter.type,
                    route: makeRoute(next)
                )
            }
        )

        var activeParts: [String] = []
        if filter.area != -1, let name = areaTags.first(where: { $0.0 == filter.area })?.1 {
            activeParts.append(name)
        }
        if filter.type != -1, let name = typeTags.first(where: { $0.0 == filter.type })?.1 {
            activeParts.append(name)
        }
        if filter.initial != -1, let name = initialTags.first(where: { $0.0 == filter.initial })?.1 {
            activeParts.append(name)
        }
        let sectionTitle = activeParts.isEmpty ? "热门歌手" : activeParts.joined(separator: " · ")

        return BrowsePageModel(
            route: route,
            title: "歌手",
            sections: [
                BrowseSectionModel(id: "netease_artists_hot", title: sectionTitle, items: cards)
            ],
            chips: chips,
            sidebarFilterMenus: [initialMenu, areaMenu, typeMenu]
        )
    }

    // MARK: - Artist Detail (歌手详情)

    public static func parseArtistDetail(
        artistData: Data,
        albumsData: Data?,
        descData: Data?,
        artistID: String,
        fallbackName: String? = nil,
        fallbackArtworkURL: URL? = nil
    ) -> MusicArtistDetail {
        var resolvedName = (fallbackName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedArtwork = fallbackArtworkURL
        var briefDesc = ""
        var totalSongsCount = 0
        var totalAlbumsCount = 0
        var tracks: [MusicTrack] = []
        var albums: [MusicAlbum] = []

        if !artistData.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: artistData) as? [String: Any] {
            if let artistDict = root["artist"] as? [String: Any] {
                let name = stringValue(artistDict["name"])
                if !name.isEmpty { resolvedName = name }
                if let url = normalizeHTTPSURL((artistDict["img1v1Url"] as? String) ?? (artistDict["picUrl"] as? String)) {
                    resolvedArtwork = url
                }
                briefDesc = stringValue(artistDict["briefDesc"])
                totalSongsCount = intValue(artistDict["musicSize"])
                totalAlbumsCount = intValue(artistDict["albumSize"])
            }
            if let hotSongs = root["hotSongs"] as? [[String: Any]] {
                tracks = hotSongs.compactMap { parseTrack(from: $0) }
            }
        }

        if let albumsData, !albumsData.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: albumsData) as? [String: Any],
           let hotAlbums = root["hotAlbums"] as? [[String: Any]] {
            albums = hotAlbums.compactMap { item -> MusicAlbum? in
                let albumID = stringValue(item["id"])
                let albumName = stringValue(item["name"])
                guard !albumID.isEmpty, !albumName.isEmpty else { return nil }
                let size = intValue(item["size"])
                let publishTime = int64Value(item["publishTime"])
                let releaseDateStr = formatDateString(timestampMs: publishTime)
                let releaseDate: Date? = publishTime > 0
                    ? Date(timeIntervalSince1970: TimeInterval(publishTime) / 1000.0)
                    : nil
                let artistName = resolvedName.isEmpty ? "网易云音乐" : resolvedName
                let subtitle = releaseDateStr.isEmpty ? artistName : "\(artistName) · \(releaseDateStr)"
                return MusicAlbum(
                    id: albumID,
                    title: albumName,
                    artistName: subtitle,
                    artworkURL: normalizeHTTPSURL((item["picUrl"] as? String) ?? (item["blurPicUrl"] as? String)),
                    trackCount: size,
                    releaseDate: releaseDate,
                    providerID: ProviderID.neteaseMusic.rawValue,
                    providerAlbumID: albumID
                )
            }
        }

        var notesParts: [String] = []
        if let descData, !descData.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: descData) as? [String: Any] {
            let fullBrief = stringValue(root["briefDesc"])
            if !fullBrief.isEmpty {
                notesParts.append(fullBrief)
            }
            if let introductions = root["introduction"] as? [[String: Any]] {
                for intro in introductions.prefix(3) {
                    let ti = stringValue(intro["ti"])
                    let txt = stringValue(intro["txt"])
                    if !ti.isEmpty && !txt.isEmpty {
                        notesParts.append("\(ti)\n\(txt)")
                    }
                }
            }
        }
        if notesParts.isEmpty && !briefDesc.isEmpty {
            notesParts.append(briefDesc)
        }

        if resolvedName.isEmpty, let first = tracks.first {
            resolvedName = first.artistName
        }
        if resolvedName.isEmpty {
            resolvedName = "歌手"
        }

        let artist = MusicArtist(
            id: artistID,
            name: resolvedName,
            artworkURL: resolvedArtwork,
            providerID: ProviderID.neteaseMusic.rawValue,
            providerArtistID: artistID
        )

        let songsTitle = totalSongsCount > 0 ? "热门单曲 (\(totalSongsCount))" : "热门单曲"
        let albumsTitle = totalAlbumsCount > 0 ? "专辑 (\(totalAlbumsCount))" : "专辑"

        let views: [ArtistViewSection] = [
            ArtistViewSection(
                id: "netease_artist_top_songs",
                kind: .topSongs,
                title: songsTitle,
                items: tracks.map { .track($0) }
            ),
            ArtistViewSection(
                id: "netease_artist_albums",
                kind: .fullAlbums,
                title: albumsTitle,
                items: albums.map { .album($0) }
            )
        ]

        var statsTags: [String] = []
        if totalSongsCount > 0 { statsTags.append("单曲 \(totalSongsCount)") }
        if totalAlbumsCount > 0 { statsTags.append("专辑 \(totalAlbumsCount)") }
        if statsTags.isEmpty { statsTags.append("网易云歌手") }

        return MusicArtistDetail(
            artist: artist,
            editorialNotes: notesParts.isEmpty ? nil : notesParts.joined(separator: "\n\n"),
            genreNames: statsTags,
            isFavorited: false,
            isSuggestLess: false,
            isRatingKnown: false,
            views: views
        )
    }

    // MARK: - Search & Hot Search (搜索与热搜)

    public static func parseHotSearchQueries(_ data: Data, limit: Int = 5) -> [String] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var queries: [String] = []
        var seen: Set<String> = []

        // `/weapi/search/hot/detail` format: { data: [ { searchWord: "..." } ] }
        if let list = root["data"] as? [[String: Any]] {
            for item in list {
                let word = stringValue(item["searchWord"])
                guard !word.isEmpty, seen.insert(word).inserted else { continue }
                queries.append(word)
                if queries.count >= max(1, limit) { return queries }
            }
        }

        // `/weapi/search/hot` fallback format: { result: { hots: [ { first: "..." } ] } }
        if let result = root["result"] as? [String: Any],
           let hots = result["hots"] as? [[String: Any]] {
            for item in hots {
                let word = stringValue(item["first"])
                guard !word.isEmpty, seen.insert(word).inserted else { continue }
                queries.append(word)
                if queries.count >= max(1, limit) { return queries }
            }
        }

        return queries
    }

    public static func parseSearchBundle(
        songsData: Data?,
        albumsData: Data?,
        playlistsData: Data?,
        artistsData: Data?,
        query: String,
        limit: Int = 30,
        route: BrowseRoute,
        scope: ResourceScope
    ) -> BrowsePageModel {
        let topResult = parseSearchTopArtist(from: artistsData, query: query, scope: scope)

        let (songItems, songNext) = parseSearchResultItems(
            data: songsData,
            searchType: 1,
            query: query,
            offset: 0,
            limit: limit,
            scope: scope,
            routeFingerprint: "netease_search:1:\(query)"
        )
        let (albumItems, albumNext) = parseSearchResultItems(
            data: albumsData,
            searchType: 10,
            query: query,
            offset: 0,
            limit: limit,
            scope: scope,
            routeFingerprint: "netease_search:10:\(query)"
        )
        let (playlistItems, playlistNext) = parseSearchResultItems(
            data: playlistsData,
            searchType: 1000,
            query: query,
            offset: 0,
            limit: limit,
            scope: scope,
            routeFingerprint: "netease_search:1000:\(query)"
        )

        let sections: [BrowseSectionModel] = [
            BrowseSectionModel(id: "netease_search_songs", title: "单曲", items: songItems, nextCursor: songNext),
            BrowseSectionModel(id: "netease_search_albums", title: "专辑", items: albumItems, nextCursor: albumNext),
            BrowseSectionModel(id: "netease_search_playlists", title: "歌单", items: playlistItems, nextCursor: playlistNext)
        ]

        return BrowsePageModel(
            route: route,
            title: "搜索: \(query)",
            sections: sections,
            topResult: topResult
        )
    }

    public static func parseSearchPage(
        _ data: Data,
        query: String,
        searchType: Int,
        offset: Int,
        limit: Int = 30,
        scope: ResourceScope,
        routeFingerprint: String
    ) -> BrowseSectionModel {
        let (items, nextCursor) = parseSearchResultItems(
            data: data,
            searchType: searchType,
            query: query,
            offset: offset,
            limit: limit,
            scope: scope,
            routeFingerprint: routeFingerprint
        )
        return BrowseSectionModel(id: routeFingerprint, title: "", items: items, nextCursor: nextCursor)
    }

    private static func parseSearchTopArtist(
        from artistsData: Data?,
        query: String,
        scope: ResourceScope
    ) -> SearchTopResultModel? {
        guard let artistsData, !artistsData.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: artistsData) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let artists = result["artists"] as? [[String: Any]],
              let first = artists.first,
              let card = parseArtistCard(from: first, scope: scope) else {
            return nil
        }

        // Only surface top artist card when query reasonably matches the artist name
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lowerName = card.title.lowercased()
        let matches = lowerName == trimmedQuery
            || lowerName.contains(trimmedQuery)
            || trimmedQuery.contains(lowerName)
        guard matches else { return nil }

        let playAction = SearchTopResultAction(
            id: "netease_top_artist_play_\(card.identity.opaqueID)",
            title: "播放热门",
            symbolName: "play.fill",
            browseID: card.identity.opaqueID,
            isShuffle: false
        )
        return SearchTopResultModel(card: card, actions: [playAction], relatedItems: [])
    }

    private static func parseSearchResultItems(
        data: Data?,
        searchType: Int,
        query: String,
        offset: Int,
        limit: Int,
        scope: ResourceScope,
        routeFingerprint: String
    ) -> (items: [MediaCardModel], nextCursor: PageCursor?) {
        guard let data, !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any] else {
            return ([], nil)
        }

        let items: [MediaCardModel]
        let totalCount: Int

        switch searchType {
        case 1:
            let raw = (result["songs"] as? [[String: Any]]) ?? []
            items = raw.compactMap { parseSongCard(from: $0, scope: scope) }
            totalCount = intValue(result["songCount"])
        case 10:
            let raw = (result["albums"] as? [[String: Any]]) ?? []
            items = raw.compactMap { parseAlbumCard(from: $0, scope: scope) }
            totalCount = intValue(result["albumCount"])
        case 1000:
            let raw = (result["playlists"] as? [[String: Any]]) ?? []
            items = raw.compactMap { parsePlaylistCard(from: $0, scope: scope) }
            totalCount = intValue(result["playlistCount"])
        default:
            items = []
            totalCount = 0
        }

        let nextOffset = offset + items.count
        let hasMore = !items.isEmpty && (nextOffset < totalCount || (totalCount == 0 && items.count >= limit))
        let nextCursor: PageCursor? = hasMore
            ? PageCursor(
                opaqueToken: "netease_search:\(searchType):\(nextOffset):\(query)",
                providerID: .neteaseMusic,
                scope: scope,
                routeFingerprint: routeFingerprint
            )
            : nil

        return (items, nextCursor)
    }
}
