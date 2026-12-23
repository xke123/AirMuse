import Foundation
import Domain

// MARK: - QQMusicHomeParser
extension QQMusicHomeParser {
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

}
