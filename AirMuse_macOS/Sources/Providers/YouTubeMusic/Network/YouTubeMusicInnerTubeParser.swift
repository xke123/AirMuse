import Foundation
import Domain

// MARK: - YouTubeMusicInnerTubeParser

/// Pure, strictly `Sendable` parser converting YouTube Music (`WEB_REMIX`) InnerTube JSON payloads
/// into M.log generic `BrowseSectionModel`, `CollectionTrackPage`, and `MusicArtistDetail` models.
public enum YouTubeMusicInnerTubeParser: Sendable {

    // MARK: - Public Entry Points

    public static func parseBrowsePage(
        data: Data,
        route: BrowseRoute,
        scope: ResourceScope,
        routeFingerprint: String,
        fallbackSectionTitle: String = "YouTube Music",
        defaultTabID: String = "home",
        pageTitle: String = ""
    ) -> BrowsePageModel {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return BrowsePageModel(route: route, title: pageTitle.isEmpty ? fallbackSectionTitle : pageTitle, sections: [])
        }
        var sections = parseBrowseSections(
            data: data,
            scope: scope,
            routeFingerprint: routeFingerprint,
            fallbackSectionTitle: fallbackSectionTitle
        )
        var chips = parseChips(from: root, scope: scope, defaultTabID: defaultTabID)
        if chips.isEmpty && defaultTabID == "explore" {
            if let navSectionIdx = sections.firstIndex(where: { !$0.items.isEmpty && $0.items.allSatisfy { $0.identity.kind == .section } }) {
                let navSection = sections[navSectionIdx]
                let deselectRoute = BrowseRoute(providerID: .youtubeMusic, scope: scope, kind: .tab(id: "explore"))
                chips = navSection.items.map { card in
                    let parts = card.identity.opaqueID.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                    let bID = parts.first ?? card.identity.opaqueID
                    let params = parts.count > 1 ? parts[1] : nil
                    let chipRoute = BrowseRoute(
                        providerID: .youtubeMusic,
                        scope: scope,
                        kind: .chip(tabID: "explore", browseID: bID, params: params, title: card.title)
                    )
                    return BrowseChipModel(
                        id: card.identity.opaqueID,
                        title: card.title,
                        isSelected: false,
                        route: chipRoute,
                        deselectRoute: deselectRoute
                    )
                }
                sections.remove(at: navSectionIdx)
            }
        }
        let nextPageToken = extractPageContinuationToken(from: root)
        let nextPageCursor = nextPageToken.map {
            PageCursor(
                opaqueToken: $0,
                providerID: .youtubeMusic,
                scope: scope,
                routeFingerprint: "\(routeFingerprint):page"
            )
        }
        let browseID: String
        switch route.kind {
        case .chip(_, let bID, _, _): browseID = bID
        case .chartCountry(_, let bID, _, _): browseID = bID
        case .browseTarget(let bID, _, _): browseID = bID
        default: browseID = (defaultTabID == "explore") ? "FEmusic_explore" : "FEmusic_home"
        }
        let filterMenu = parseFilterMenu(from: root, scope: scope, defaultTabID: defaultTabID, browseID: browseID)
        let resolvedTitle = pageTitle.isEmpty ? (extractPageHeaderTitle(from: root) ?? fallbackSectionTitle) : pageTitle
        return BrowsePageModel(
            route: route,
            title: resolvedTitle,
            sections: sections,
            chips: chips,
            nextPageCursor: nextPageCursor,
            filterMenu: filterMenu
        )
    }

    public static func parseBrowseSections(
        data: Data,
        scope: ResourceScope,
        routeFingerprint: String,
        fallbackSectionTitle: String = "YouTube Music"
    ) -> [BrowseSectionModel] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var sections: [BrowseSectionModel] = []
        let containers = collectSectionContainers(from: root)

        for (idx, container) in containers.enumerated() {
            if let carousel = container["musicCarouselShelfRenderer"] as? [String: Any] {
                if let sec = parseCarouselShelf(carousel, index: idx, scope: scope, routeFingerprint: routeFingerprint, fallbackTitle: fallbackSectionTitle) {
                    sections.append(sec)
                }
            } else if let contCarousel = container["musicCarouselShelfContinuation"] as? [String: Any] {
                if let sec = parseCarouselShelf(contCarousel, index: idx, scope: scope, routeFingerprint: routeFingerprint, fallbackTitle: fallbackSectionTitle) {
                    sections.append(sec)
                }
            } else if let shelf = container["musicShelfRenderer"] as? [String: Any] {
                if let sec = parseMusicShelf(shelf, index: idx, scope: scope, routeFingerprint: routeFingerprint, fallbackTitle: fallbackSectionTitle) {
                    sections.append(sec)
                }
            } else if let playlistShelf = container["musicPlaylistShelfRenderer"] as? [String: Any] {
                if let sec = parsePlaylistShelf(playlistShelf, index: idx, scope: scope, routeFingerprint: routeFingerprint, fallbackTitle: fallbackSectionTitle) {
                    sections.append(sec)
                }
            } else if let grid = container["gridRenderer"] as? [String: Any] {
                if let sec = parseGrid(grid, index: idx, scope: scope, routeFingerprint: routeFingerprint, fallbackTitle: fallbackSectionTitle) {
                    sections.append(sec)
                }
            } else if let contShelf = container["musicShelfContinuation"] as? [String: Any] {
                if let sec = parseMusicShelf(contShelf, index: idx, scope: scope, routeFingerprint: routeFingerprint, fallbackTitle: fallbackSectionTitle) {
                    sections.append(sec)
                }
            } else if let contPlaylist = container["musicPlaylistShelfContinuation"] as? [String: Any] {
                if let sec = parsePlaylistShelf(contPlaylist, index: idx, scope: scope, routeFingerprint: routeFingerprint, fallbackTitle: fallbackSectionTitle) {
                    sections.append(sec)
                }
            } else if let contGrid = container["gridContinuation"] as? [String: Any] {
                if let sec = parseGrid(contGrid, index: idx, scope: scope, routeFingerprint: routeFingerprint, fallbackTitle: fallbackSectionTitle) {
                    sections.append(sec)
                }
            } else if let sectionListCont = container["sectionListContinuation"] as? [String: Any],
                      let nested = sectionListCont["contents"] as? [[String: Any]] {
                for (nIdx, item) in nested.enumerated() {
                    if let c = item["musicCarouselShelfRenderer"] as? [String: Any],
                       let sec = parseCarouselShelf(c, index: idx * 100 + nIdx, scope: scope, routeFingerprint: routeFingerprint, fallbackTitle: fallbackSectionTitle) {
                        sections.append(sec)
                    } else if let s = item["musicShelfRenderer"] as? [String: Any],
                              let sec = parseMusicShelf(s, index: idx * 100 + nIdx, scope: scope, routeFingerprint: routeFingerprint, fallbackTitle: fallbackSectionTitle) {
                        sections.append(sec)
                    } else if let g = item["gridRenderer"] as? [String: Any],
                              let sec = parseGrid(g, index: idx * 100 + nIdx, scope: scope, routeFingerprint: routeFingerprint, fallbackTitle: fallbackSectionTitle) {
                        sections.append(sec)
                    }
                }
            }
        }

        return sections
    }

    public static func parseSearchPage(
        data: Data,
        route: BrowseRoute,
        query: String,
        scopeStr: String?,
        scope: ResourceScope
    ) -> BrowsePageModel {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return BrowsePageModel(route: route, title: "搜索: \(query)", sections: [])
        }

        let chips = parseSearchChips(from: root, query: query, scopeStr: scopeStr, scope: scope)
        var topResult: SearchTopResultModel?
        var sections: [BrowseSectionModel] = []
        let fingerprintBase = "search:\(query)"

        if let contContents = root["continuationContents"] as? [String: Any],
           let shelfCont = contContents["musicShelfContinuation"] as? [String: Any] {
            if let sec = parseMusicShelf(shelfCont, index: 0, scope: scope, routeFingerprint: fingerprintBase, fallbackTitle: "搜索结果") {
                sections.append(sec)
            }
            return BrowsePageModel(route: route, title: "搜索: \(query)", sections: sections, chips: chips)
        }

        var looseItems: [MediaCardModel] = []
        var looseNextToken: String?
        let containers = collectSectionContainers(from: root)
        for (idx, container) in containers.enumerated() {
            if let cardShelf = container["musicCardShelfRenderer"] as? [String: Any] {
                if topResult == nil, let parsedTop = parseTopResultCard(cardShelf, scope: scope) {
                    topResult = parsedTop
                } else if let sec = parseCardShelf(cardShelf, scope: scope) {
                    sections.append(sec)
                }
            } else if let shelf = container["musicShelfRenderer"] as? [String: Any] {
                if let sec = parseMusicShelf(shelf, index: idx, scope: scope, routeFingerprint: fingerprintBase, fallbackTitle: "搜索结果") {
                    sections.append(sec)
                }
            } else if let itemSection = container["itemSectionRenderer"] as? [String: Any] {
                let innerContents = (itemSection["contents"] as? [[String: Any]]) ?? []
                for (innerIdx, entry) in innerContents.enumerated() {
                    if let shelf = entry["musicShelfRenderer"] as? [String: Any],
                       let sec = parseMusicShelf(shelf, index: idx * 100 + innerIdx, scope: scope, routeFingerprint: fingerprintBase, fallbackTitle: "搜索结果") {
                        sections.append(sec)
                    } else if let card = parseLooseSearchItem(entry, scope: scope) {
                        looseItems.append(card)
                    }
                }
                if looseNextToken == nil {
                    looseNextToken = extractContinuationToken(from: itemSection)
                }
            } else if let card = parseLooseSearchItem(container, scope: scope) {
                looseItems.append(card)
            }
        }

        if !looseItems.isEmpty {
            let resolvedToken = looseNextToken ?? extractPageContinuationToken(from: root)
            let secID = "\(fingerprintBase):items"
            let nextCursor = resolvedToken.map {
                PageCursor(opaqueToken: $0, providerID: .youtubeMusic, scope: scope, routeFingerprint: secID)
            }
            sections.append(BrowseSectionModel(id: secID, title: "搜索结果", items: looseItems, nextCursor: nextCursor))
        }

        return BrowsePageModel(
            route: route,
            title: "搜索: \(query)",
            sections: sections,
            chips: chips,
            topResult: topResult
        )
    }

    private static func parseLooseSearchItem(_ entry: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any] {
            return parseResponsiveListItem(row, scope: scope)
        }
        if let twoRow = entry["musicTwoRowItemRenderer"] as? [String: Any] {
            return parseTwoRowItem(twoRow, scope: scope)
        }
        if let multiRow = entry["musicMultiRowListItemRenderer"] as? [String: Any] {
            return parseMultiRowListItem(multiRow, scope: scope)
        }
        return nil
    }

    public static func parseSearchSections(
        data: Data,
        query: String,
        scope: ResourceScope
    ) -> [BrowseSectionModel] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var sections: [BrowseSectionModel] = []
        let fingerprintBase = "search:\(query)"

        // Handle search continuation responses directly
        if let contContents = root["continuationContents"] as? [String: Any],
           let shelfCont = contContents["musicShelfContinuation"] as? [String: Any] {
            if let sec = parseMusicShelf(shelfCont, index: 0, scope: scope, routeFingerprint: fingerprintBase, fallbackTitle: "搜索结果") {
                return [sec]
            }
            return []
        }

        var looseItems: [MediaCardModel] = []
        var looseNextToken: String?
        let containers = collectSectionContainers(from: root)
        for (idx, container) in containers.enumerated() {
            if let cardShelf = container["musicCardShelfRenderer"] as? [String: Any] {
                if let sec = parseCardShelf(cardShelf, scope: scope) {
                    sections.append(sec)
                }
            } else if let shelf = container["musicShelfRenderer"] as? [String: Any] {
                if let sec = parseMusicShelf(shelf, index: idx, scope: scope, routeFingerprint: fingerprintBase, fallbackTitle: "搜索结果") {
                    sections.append(sec)
                }
            } else if let itemSection = container["itemSectionRenderer"] as? [String: Any] {
                let innerContents = (itemSection["contents"] as? [[String: Any]]) ?? []
                for (innerIdx, entry) in innerContents.enumerated() {
                    if let shelf = entry["musicShelfRenderer"] as? [String: Any],
                       let sec = parseMusicShelf(shelf, index: idx * 100 + innerIdx, scope: scope, routeFingerprint: fingerprintBase, fallbackTitle: "搜索结果") {
                        sections.append(sec)
                    } else if let card = parseLooseSearchItem(entry, scope: scope) {
                        looseItems.append(card)
                    }
                }
                if looseNextToken == nil {
                    looseNextToken = extractContinuationToken(from: itemSection)
                }
            } else if let card = parseLooseSearchItem(container, scope: scope) {
                looseItems.append(card)
            }
        }

        if !looseItems.isEmpty {
            let resolvedToken = looseNextToken ?? extractPageContinuationToken(from: root)
            let secID = "\(fingerprintBase):items"
            let nextCursor = resolvedToken.map {
                PageCursor(opaqueToken: $0, providerID: .youtubeMusic, scope: scope, routeFingerprint: secID)
            }
            sections.append(BrowseSectionModel(id: secID, title: "搜索结果", items: looseItems, nextCursor: nextCursor))
        }

        return sections
    }

    public static func parseCollectionTracks(
        data: Data,
        identity: ResourceIdentity,
        fingerprint: String
    ) -> CollectionTrackPage {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return CollectionTrackPage(tracks: [])
        }

        let headerMeta = extractCollectionHeaderMetadata(from: root)
        var tracks: [MusicTrack] = []
        var nextToken: String?

        let containers = collectSectionContainers(from: root)
        for container in containers {
            let shelf = (container["musicPlaylistShelfRenderer"] as? [String: Any])
                ?? (container["musicShelfRenderer"] as? [String: Any])
                ?? (container["musicPlaylistShelfContinuation"] as? [String: Any])
                ?? (container["musicShelfContinuation"] as? [String: Any])
            guard let shelf else { continue }

            let contents = (shelf["contents"] as? [[String: Any]]) ?? []
            for entry in contents {
                if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any],
                   let card = parseResponsiveListItem(
                    row,
                    scope: identity.scope,
                    fallbackAlbumTitle: identity.kind == .album ? headerMeta.title : nil,
                    fallbackAlbumID: identity.kind == .album ? identity.opaqueID : nil,
                    fallbackArtworkURL: headerMeta.artworkURL
                   ),
                   let track = card.track {
                    tracks.append(track)
                }
            }
            if nextToken == nil {
                nextToken = extractContinuationToken(from: shelf)
            }
        }

        let nextCursor = nextToken.map {
            PageCursor(
                opaqueToken: $0,
                providerID: .youtubeMusic,
                scope: identity.scope,
                routeFingerprint: fingerprint
            )
        }
        return CollectionTrackPage(tracks: tracks, nextCursor: nextCursor, totalCount: tracks.isEmpty ? nil : tracks.count)
    }

    public static func parseArtistDetail(data: Data, artistID: String) -> MusicArtistDetail {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return MusicArtistDetail(artist: MusicArtist(id: artistID, name: "艺人", source: .youtubeMusic))
        }

        var name = "艺人"
        var artworkURL: URL?
        var bio: String?

        if let header = root["header"] as? [String: Any] {
            if let immersive = header["musicImmersiveHeaderRenderer"] as? [String: Any] {
                name = extractText(from: immersive["title"]) ?? name
                artworkURL = extractBestArtworkURL(from: immersive["thumbnail"])
                bio = extractText(from: immersive["description"])
            } else if let visual = header["musicVisualHeaderRenderer"] as? [String: Any] {
                name = extractText(from: visual["title"]) ?? name
                artworkURL = extractBestArtworkURL(from: visual["foregroundThumbnail"]) ?? extractBestArtworkURL(from: visual["thumbnail"])
            }
        }

        var views: [ArtistViewSection] = []
        let scope: ResourceScope = .catalog(region: nil)
        let containers = collectSectionContainers(from: root)

        for (idx, container) in containers.enumerated() {
            let title: String
            let items: [MusicSearchItem]
            let kind: ArtistViewKind

            if let shelf = container["musicShelfRenderer"] as? [String: Any] {
                title = extractText(from: shelf["title"]) ?? "热门歌曲"
                items = ((shelf["contents"] as? [[String: Any]]) ?? []).compactMap { entry in
                    guard let row = entry["musicResponsiveListItemRenderer"] as? [String: Any],
                          let card = parseResponsiveListItem(row, scope: scope, fallbackArtworkURL: artworkURL) else {
                        return nil
                    }
                    return searchItem(from: card)
                }
                kind = classifyArtistViewKind(title: title, defaultKind: .topSongs)
            } else if let carousel = container["musicCarouselShelfRenderer"] as? [String: Any] {
                let headerObj = (carousel["header"] as? [String: Any])?["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any]
                title = extractText(from: headerObj?["title"]) ?? "作品"
                items = ((carousel["contents"] as? [[String: Any]]) ?? []).compactMap { entry in
                    if let twoRow = entry["musicTwoRowItemRenderer"] as? [String: Any],
                       let card = parseTwoRowItem(twoRow, scope: scope) {
                        return searchItem(from: card)
                    }
                    if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any],
                       let card = parseResponsiveListItem(row, scope: scope, fallbackArtworkURL: artworkURL) {
                        return searchItem(from: card)
                    }
                    return nil
                }
                kind = classifyArtistViewKind(title: title, defaultKind: .fullAlbums)
            } else {
                continue
            }

            if !items.isEmpty {
                views.append(ArtistViewSection(id: "ytm-artist-\(idx)", kind: kind, title: title, items: items))
            }
        }

        let artist = MusicArtist(id: artistID, name: name, artworkURL: artworkURL, source: .youtubeMusic)
        return MusicArtistDetail(artist: artist, editorialNotes: bio, views: views)
    }

    // MARK: - ID Normalization

    public static func normalizeCollectionBrowseID(_ id: String, kind: ResourceKind) -> String {
        if id.hasPrefix("FEmusic_") || id.hasPrefix("VL") || id.hasPrefix("MPREb_") {
            return id
        }
        switch kind {
        case .playlist:
            return "VL\(id)"
        case .album:
            if id.hasPrefix("OLAK5uy_") {
                return "VL\(id)"
            }
            return id
        default:
            return id
        }
    }

    // MARK: - Shared Helpers

    public static func extractText(from node: Any?) -> String? {
        guard let dict = node as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String, !simple.isEmpty {
            return simple
        }
        if let runs = dict["runs"] as? [[String: Any]] {
            let text = runs.compactMap { $0["text"] as? String }.joined()
            return text.isEmpty ? nil : text
        }
        return nil
    }

    public static func extractBestArtworkURL(from node: Any?) -> URL? {
        guard let dict = node as? [String: Any] else { return nil }
        let thumbnails: [[String: Any]]?
        if let musicThumb = dict["musicThumbnailRenderer"] as? [String: Any],
           let inner = musicThumb["thumbnail"] as? [String: Any] {
            thumbnails = inner["thumbnails"] as? [[String: Any]]
        } else if let cropped = dict["croppedSquareThumbnailRenderer"] as? [String: Any],
                  let inner = cropped["thumbnail"] as? [String: Any] {
            thumbnails = inner["thumbnails"] as? [[String: Any]]
        } else if let inner = dict["thumbnail"] as? [String: Any] {
            thumbnails = inner["thumbnails"] as? [[String: Any]]
        } else {
            thumbnails = dict["thumbnails"] as? [[String: Any]]
        }

        guard let bestRaw = thumbnails?.last?["url"] as? String, !bestRaw.isEmpty else {
            return nil
        }
        let upgraded = upscaleThumbnailURL(bestRaw)
        return URL(string: upgraded)
    }

    public static func parseDurationMs(_ text: String?) -> Int64 {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return 0
        }
        let parts = raw.split(separator: ":").compactMap { Int64($0) }
        guard parts.count >= 2, parts.count <= 3 else { return 0 }
        if parts.count == 2 {
            return (parts[0] * 60 + parts[1]) * 1000
        } else {
            return (parts[0] * 3600 + parts[1] * 60 + parts[2]) * 1000
        }
    }

    private static func upscaleThumbnailURL(_ urlString: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"=w\d+-h\d+[^&]*"#) else {
            return urlString
        }
        let range = NSRange(urlString.startIndex..., in: urlString)
        return regex.stringByReplacingMatches(in: urlString, range: range, withTemplate: "=w544-h544-l90-rj")
    }

    // MARK: - Section Container Traversal

    private static func collectSectionContainers(from root: [String: Any]) -> [[String: Any]] {
        var result: [[String: Any]] = []

        if let cont = root["continuationContents"] as? [String: Any] {
            result.append(cont)
        }

        if let actions = root["onResponseReceivedActions"] as? [[String: Any]] {
            for action in actions {
                if let append = action["appendContinuationItemsAction"] as? [String: Any],
                   let items = append["continuationItems"] as? [[String: Any]] {
                    result.append(contentsOf: items)
                }
            }
        }

        if let contents = root["contents"] as? [String: Any] {
            if let single = contents["singleColumnBrowseResultsRenderer"] as? [String: Any],
               let tabs = single["tabs"] as? [[String: Any]] {
                for tab in tabs {
                    if let tabRenderer = tab["tabRenderer"] as? [String: Any],
                       let sectionList = (tabRenderer["content"] as? [String: Any])?["sectionListRenderer"] as? [String: Any],
                       let listContents = sectionList["contents"] as? [[String: Any]] {
                        result.append(contentsOf: listContents)
                    }
                }
            }
            if let twoCol = contents["twoColumnBrowseResultsRenderer"] as? [String: Any] {
                if let secondary = twoCol["secondaryContents"] as? [String: Any],
                   let sectionList = secondary["sectionListRenderer"] as? [String: Any],
                   let listContents = sectionList["contents"] as? [[String: Any]] {
                    result.append(contentsOf: listContents)
                }
                if let tabs = twoCol["tabs"] as? [[String: Any]] {
                    for tab in tabs {
                        if let tabRenderer = tab["tabRenderer"] as? [String: Any],
                           let sectionList = (tabRenderer["content"] as? [String: Any])?["sectionListRenderer"] as? [String: Any],
                           let listContents = sectionList["contents"] as? [[String: Any]] {
                            result.append(contentsOf: listContents)
                        }
                    }
                }
            }
            if let tabbed = contents["tabbedSearchResultsRenderer"] as? [String: Any],
               let tabs = tabbed["tabs"] as? [[String: Any]] {
                for tab in tabs {
                    if let tabRenderer = tab["tabRenderer"] as? [String: Any],
                       let sectionList = (tabRenderer["content"] as? [String: Any])?["sectionListRenderer"] as? [String: Any],
                       let listContents = sectionList["contents"] as? [[String: Any]] {
                        result.append(contentsOf: listContents)
                    }
                }
            }
        }

        return result
    }

    // MARK: - Video Filtering (Keep Pure Audio Songs Only)

    private static let videoOnlySectionTitles: Set<String> = [
        "视频", "音乐视频", "推荐音乐视频", "热门音乐视频", "新发行音乐视频",
        "videos", "music videos", "recommended music videos", "top music videos", "new music videos"
    ]

    public static func isVideoOnlySectionTitle(_ title: String) -> Bool {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return videoOnlySectionTitles.contains(normalized)
    }

    public static func extractMusicVideoType(from navEndpoint: [String: Any]?) -> String? {
        guard let watch = navEndpoint?["watchEndpoint"] as? [String: Any],
              let configs = watch["watchEndpointMusicSupportedConfigs"] as? [String: Any],
              let musicConfig = configs["watchEndpointMusicConfig"] as? [String: Any],
              let type = musicConfig["musicVideoType"] as? String,
              !type.isEmpty else {
            return nil
        }
        return type
    }

    /// Returns `true` for MVs, UGC videos, podcast episodes, and video-labeled rows.
    /// Pure audio tracks (`MUSIC_VIDEO_TYPE_ATV` or unlabeled audio entries) return `false`.
    public static func isMusicVideoOrUGC(navEndpoint: [String: Any]?, subtitle: String? = nil) -> Bool {
        if let videoType = extractMusicVideoType(from: navEndpoint) {
            return videoType != "MUSIC_VIDEO_TYPE_ATV"
        }
        if let subtitle {
            let first = subtitle.components(separatedBy: " • ").first?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            if first == "视频" || first == "video" {
                return true
            }
        }
        return false
    }

    // MARK: - Shelf Parsers

    private static func parseCarouselShelf(
        _ shelf: [String: Any],
        index: Int,
        scope: ResourceScope,
        routeFingerprint: String,
        fallbackTitle: String
    ) -> BrowseSectionModel? {
        let header = (shelf["header"] as? [String: Any])?["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any]
        let title = extractText(from: header?["title"]) ?? fallbackTitle
        let action = extractSectionAction(fromHeader: header, scope: scope, sectionTitle: title)
        let contents = (shelf["contents"] as? [[String: Any]]) ?? []
        let items = contents.compactMap { entry -> MediaCardModel? in
            if let twoRow = entry["musicTwoRowItemRenderer"] as? [String: Any] {
                return parseTwoRowItem(twoRow, scope: scope)
            }
            if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any] {
                return parseResponsiveListItem(row, scope: scope)
            }
            if let multiRow = entry["musicMultiRowListItemRenderer"] as? [String: Any] {
                return parseMultiRowListItem(multiRow, scope: scope)
            }
            if let navBtn = entry["musicNavigationButtonRenderer"] as? [String: Any] {
                return parseNavigationButton(navBtn, scope: scope)
            }
            return nil
        }
        guard !items.isEmpty else { return nil }
        let secID = "\(routeFingerprint):carousel:\(index)"
        let next = extractContinuationToken(from: shelf).map {
            PageCursor(opaqueToken: $0, providerID: .youtubeMusic, scope: scope, routeFingerprint: secID)
        }
        return BrowseSectionModel(id: secID, title: title, items: items, nextCursor: next, action: action)
    }

    private static func parseMusicShelf(
        _ shelf: [String: Any],
        index: Int,
        scope: ResourceScope,
        routeFingerprint: String,
        fallbackTitle: String
    ) -> BrowseSectionModel? {
        let title = extractText(from: shelf["title"]) ?? fallbackTitle
        let action = extractSectionAction(fromBottomEndpoint: shelf["bottomEndpoint"] as? [String: Any], bottomText: extractText(from: shelf["bottomText"]), scope: scope, sectionTitle: title)
        let contents = (shelf["contents"] as? [[String: Any]]) ?? []
        let items = contents.compactMap { entry -> MediaCardModel? in
            if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any] {
                return parseResponsiveListItem(row, scope: scope)
            }
            if let twoRow = entry["musicTwoRowItemRenderer"] as? [String: Any] {
                return parseTwoRowItem(twoRow, scope: scope)
            }
            if let multiRow = entry["musicMultiRowListItemRenderer"] as? [String: Any] {
                return parseMultiRowListItem(multiRow, scope: scope)
            }
            if let navBtn = entry["musicNavigationButtonRenderer"] as? [String: Any] {
                return parseNavigationButton(navBtn, scope: scope)
            }
            return nil
        }
        guard !items.isEmpty else { return nil }
        let secID = "\(routeFingerprint):shelf:\(index)"
        let next = extractContinuationToken(from: shelf).map {
            PageCursor(opaqueToken: $0, providerID: .youtubeMusic, scope: scope, routeFingerprint: secID)
        }
        return BrowseSectionModel(id: secID, title: title, items: items, nextCursor: next, action: action)
    }

    private static func parsePlaylistShelf(
        _ shelf: [String: Any],
        index: Int,
        scope: ResourceScope,
        routeFingerprint: String,
        fallbackTitle: String
    ) -> BrowseSectionModel? {
        let contents = (shelf["contents"] as? [[String: Any]]) ?? []
        let items = contents.compactMap { entry -> MediaCardModel? in
            guard let row = entry["musicResponsiveListItemRenderer"] as? [String: Any] else { return nil }
            return parseResponsiveListItem(row, scope: scope)
        }
        guard !items.isEmpty else { return nil }
        let secID = "\(routeFingerprint):playlist:\(index)"
        let next = extractContinuationToken(from: shelf).map {
            PageCursor(opaqueToken: $0, providerID: .youtubeMusic, scope: scope, routeFingerprint: secID)
        }
        return BrowseSectionModel(id: secID, title: fallbackTitle, items: items, nextCursor: next)
    }

    private static func parseGrid(
        _ grid: [String: Any],
        index: Int,
        scope: ResourceScope,
        routeFingerprint: String,
        fallbackTitle: String
    ) -> BrowseSectionModel? {
        let header = (grid["header"] as? [String: Any])?["gridHeaderRenderer"] as? [String: Any]
        let title = extractText(from: header?["title"]) ?? fallbackTitle
        let entries = (grid["items"] as? [[String: Any]]) ?? []
        let items = entries.compactMap { entry -> MediaCardModel? in
            if let twoRow = entry["musicTwoRowItemRenderer"] as? [String: Any] {
                return parseTwoRowItem(twoRow, scope: scope)
            }
            if let navBtn = entry["musicNavigationButtonRenderer"] as? [String: Any] {
                return parseNavigationButton(navBtn, scope: scope)
            }
            if let multiRow = entry["musicMultiRowListItemRenderer"] as? [String: Any] {
                return parseMultiRowListItem(multiRow, scope: scope)
            }
            return nil
        }
        guard !items.isEmpty else { return nil }
        let secID = "\(routeFingerprint):grid:\(index)"
        let next = extractContinuationToken(from: grid).map {
            PageCursor(opaqueToken: $0, providerID: .youtubeMusic, scope: scope, routeFingerprint: secID)
        }
        return BrowseSectionModel(id: secID, title: title, items: items, nextCursor: next)
    }

    private static func parseTopResultCard(_ card: [String: Any], scope: ResourceScope) -> SearchTopResultModel? {
        let title = extractText(from: card["title"]) ?? ""
        let subtitle = extractText(from: card["subtitle"]) ?? ""
        let artworkURL = extractBestArtworkURL(from: card["thumbnail"])
        let nav = (card["onTap"] as? [String: Any]) ?? (card["navigationEndpoint"] as? [String: Any])
        guard let mainCard = buildCard(
            title: title,
            subtitle: subtitle,
            artworkURL: artworkURL,
            navEndpoint: nav,
            scope: scope,
            durationMs: 0
        ) else {
            return nil
        }

        var actions: [SearchTopResultAction] = []
        if let rawButtons = card["buttons"] as? [[String: Any]] {
            for (idx, entry) in rawButtons.enumerated() {
                guard let btn = entry["buttonRenderer"] as? [String: Any] else { continue }
                let btnTitle = extractText(from: btn["text"]) ?? ""
                guard !btnTitle.isEmpty else { continue }
                let iconType = ((btn["icon"] as? [String: Any])?["iconType"] as? String)?.uppercased() ?? ""
                let symbolName: String
                let isShuffle: Bool
                switch iconType {
                case "MUSIC_SHUFFLE", "SHUFFLE":
                    symbolName = "shuffle"
                    isShuffle = true
                case "MIX", "RADIO", "MUSIC_RADIO":
                    symbolName = "dot.radiowaves.left.and.right"
                    isShuffle = false
                case "PLAY_ARROW", "PLAY":
                    symbolName = "play.fill"
                    isShuffle = false
                default:
                    if btnTitle.contains("随机") || btnTitle.lowercased().contains("shuffle") {
                        symbolName = "shuffle"
                        isShuffle = true
                    } else if btnTitle.contains("合辑") || btnTitle.contains("电台") || btnTitle.lowercased().contains("radio") || btnTitle.lowercased().contains("mix") {
                        symbolName = "dot.radiowaves.left.and.right"
                        isShuffle = false
                    } else {
                        symbolName = "play.fill"
                        isShuffle = false
                    }
                }

                let command = (btn["command"] as? [String: Any]) ?? (btn["navigationEndpoint"] as? [String: Any])
                let watch = command?["watchEndpoint"] as? [String: Any]
                let watchPlaylist = command?["watchPlaylistEndpoint"] as? [String: Any]
                let browse = command?["browseEndpoint"] as? [String: Any]

                let playlistID = (watchPlaylist?["playlistId"] as? String) ?? (watch?["playlistId"] as? String)
                let videoID = watch?["videoId"] as? String
                let params = (watchPlaylist?["params"] as? String) ?? (watch?["params"] as? String) ?? (browse?["params"] as? String)
                let browseID = browse?["browseId"] as? String

                actions.append(SearchTopResultAction(
                    id: "topAction:\(idx):\(btnTitle)",
                    title: btnTitle,
                    symbolName: symbolName,
                    playlistID: playlistID,
                    videoID: videoID,
                    params: params,
                    browseID: browseID,
                    isShuffle: isShuffle
                ))
            }
        }

        var relatedItems: [MediaCardModel] = []
        if let contents = card["contents"] as? [[String: Any]] {
            for entry in contents {
                if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any],
                   let subCard = parseResponsiveListItem(row, scope: scope) {
                    relatedItems.append(subCard)
                }
            }
        }

        return SearchTopResultModel(card: mainCard, actions: actions, relatedItems: relatedItems)
    }

    private static func parseSearchChips(
        from root: [String: Any],
        query: String,
        scopeStr: String?,
        scope: ResourceScope
    ) -> [BrowseChipModel] {
        var chipNodes: [[String: Any]] = []

        func collectChips(from sectionList: [String: Any]?) {
            guard let header = sectionList?["header"] as? [String: Any],
                  let cloud = header["chipCloudRenderer"] as? [String: Any],
                  let chips = cloud["chips"] as? [[String: Any]] else {
                return
            }
            chipNodes.append(contentsOf: chips)
        }

        if let contents = root["contents"] as? [String: Any],
           let tabbed = contents["tabbedSearchResultsRenderer"] as? [String: Any],
           let tabs = tabbed["tabs"] as? [[String: Any]] {
            for tab in tabs {
                let sectionList = ((tab["tabRenderer"] as? [String: Any])?["content"] as? [String: Any])?["sectionListRenderer"] as? [String: Any]
                collectChips(from: sectionList)
            }
        }
        if let header = root["header"] as? [String: Any],
           let cloud = header["chipCloudRenderer"] as? [String: Any],
           let chips = cloud["chips"] as? [[String: Any]] {
            chipNodes.append(contentsOf: chips)
        }

        var result: [BrowseChipModel] = []
        var seenIDs = Set<String>()
        let deselectRoute = BrowseRoute(
            providerID: .youtubeMusic,
            scope: scope,
            kind: .search(query: query, scope: scopeStr, params: nil)
        )

        for (idx, entry) in chipNodes.enumerated() {
            guard let chip = entry["chipCloudChipRenderer"] as? [String: Any],
                  let title = extractText(from: chip["text"]), !title.isEmpty else {
                continue
            }
            let isSelected = (chip["isSelected"] as? Bool) ?? false
            let searchEndpoint = (chip["navigationEndpoint"] as? [String: Any])?["searchEndpoint"] as? [String: Any]
            let chipQuery = (searchEndpoint?["query"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? query
            let chipParams = searchEndpoint?["params"] as? String

            let chipID = "searchChip:\(chipParams ?? title):\(idx)"
            guard !seenIDs.contains(chipID) else { continue }
            seenIDs.insert(chipID)

            let route = BrowseRoute(
                providerID: .youtubeMusic,
                scope: scope,
                kind: .search(query: chipQuery, scope: scopeStr, params: chipParams)
            )
            result.append(BrowseChipModel(
                id: chipID,
                title: title,
                isSelected: isSelected,
                route: route,
                deselectRoute: deselectRoute
            ))
        }

        return result
    }

    private static func parseCardShelf(_ card: [String: Any], scope: ResourceScope) -> BrowseSectionModel? {
        let title = extractText(from: card["title"]) ?? ""
        let subtitle = extractText(from: card["subtitle"]) ?? ""
        let artworkURL = extractBestArtworkURL(from: card["thumbnail"])
        let headerTitle = extractText(from: (card["header"] as? [String: Any])?["musicCardShelfHeaderBasicRenderer"].flatMap { ($0 as? [String: Any])?["title"] }) ?? "最佳结果"

        var items: [MediaCardModel] = []
        if let nav = card["onTap"] as? [String: Any],
           let mainCard = buildCard(title: title, subtitle: subtitle, artworkURL: artworkURL, navEndpoint: nav, scope: scope, durationMs: 0) {
            items.append(mainCard)
        }
        if let contents = card["contents"] as? [[String: Any]] {
            for entry in contents {
                if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any],
                   let subCard = parseResponsiveListItem(row, scope: scope) {
                    items.append(subCard)
                }
            }
        }
        guard !items.isEmpty else { return nil }
        return BrowseSectionModel(id: "search:top", title: headerTitle, items: items)
    }

    // MARK: - Item Parsers

    private static func parseTwoRowItem(_ renderer: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        guard let title = extractText(from: renderer["title"]), !title.isEmpty else { return nil }
        let subtitle = extractText(from: renderer["subtitle"]) ?? ""
        let artworkURL = extractBestArtworkURL(from: renderer["thumbnailRenderer"])
        let nav = renderer["navigationEndpoint"] as? [String: Any]
        return buildCard(title: title, subtitle: subtitle, artworkURL: artworkURL, navEndpoint: nav, scope: scope, durationMs: 0)
    }

    private static func parseNavigationButton(_ renderer: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        guard let title = extractText(from: renderer["buttonText"]), !title.isEmpty else { return nil }
        let nav = renderer["clickCommand"] as? [String: Any]
        guard let browse = nav?["browseEndpoint"] as? [String: Any],
              let browseID = browse["browseId"] as? String, !browseID.isEmpty else {
            return nil
        }
        let params = browse["params"] as? String
        let opaqueID = (params?.isEmpty == false) ? "\(browseID)|\(params!)" : browseID
        let identity = ResourceIdentity(providerID: .youtubeMusic, kind: .section, opaqueID: opaqueID, scope: scope)
        return MediaCardModel(identity: identity, title: title, subtitle: "流派与心情", artworkURL: nil)
    }

    private static func parseMultiRowListItem(_ renderer: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        guard let title = extractText(from: renderer["title"]), !title.isEmpty else { return nil }
        let subtitle = extractText(from: renderer["subtitle"]) ?? extractText(from: renderer["description"]) ?? ""
        let artworkURL = extractBestArtworkURL(from: renderer["thumbnail"])
        let nav = (renderer["onTap"] as? [String: Any]) ?? (renderer["navigationEndpoint"] as? [String: Any])
        return buildCard(title: title, subtitle: subtitle, artworkURL: artworkURL, navEndpoint: nav, scope: scope, durationMs: 0)
    }

    private static func parseResponsiveListItem(
        _ renderer: [String: Any],
        scope: ResourceScope,
        fallbackAlbumTitle: String? = nil,
        fallbackAlbumID: String? = nil,
        fallbackArtworkURL: URL? = nil
    ) -> MediaCardModel? {
        let flexCols = (renderer["flexColumns"] as? [[String: Any]]) ?? []
        guard !flexCols.isEmpty else { return nil }

        let titleCol = (flexCols[0]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])
        guard let title = extractText(from: titleCol?["text"]), !title.isEmpty else { return nil }

        let subtitleCol = flexCols.count > 1 ? (flexCols[1]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any]) : nil
        let rawSubtitle = extractText(from: subtitleCol?["text"]) ?? ""

        // Duration from fixedColumns[0] or trailing bullet segment
        var durationMs: Int64 = 0
        if let fixedCols = renderer["fixedColumns"] as? [[String: Any]],
           let firstFixed = fixedCols.first?["musicResponsiveListItemFixedColumnRenderer"] as? [String: Any] {
            durationMs = parseDurationMs(extractText(from: firstFixed["text"]))
        }

        let subtitleParts = rawSubtitle.components(separatedBy: " • ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var artistName = subtitleParts.first ?? rawSubtitle
        var albumTitle = fallbackAlbumTitle ?? ""
        if subtitleParts.count >= 2 {
            // Strip trailing duration token (e.g. "3:45") if present
            if durationMs == 0, let last = subtitleParts.last, last.contains(":") {
                let parsed = parseDurationMs(last)
                if parsed > 0 {
                    durationMs = parsed
                }
            }
            if ["歌曲", "Song", "视频", "Video"].contains(subtitleParts[0]) && subtitleParts.count >= 2 {
                artistName = subtitleParts[1]
                if albumTitle.isEmpty && subtitleParts.count >= 3 && !subtitleParts[2].contains(":") {
                    albumTitle = subtitleParts[2]
                }
            } else if albumTitle.isEmpty && subtitleParts.count >= 2 && !subtitleParts[1].contains(":") {
                albumTitle = subtitleParts[1]
            }
        }

        let artworkURL = extractBestArtworkURL(from: renderer["thumbnail"]) ?? fallbackArtworkURL

        let playNav = ((((renderer["overlay"] as? [String: Any])?["musicItemThumbnailOverlayRenderer"] as? [String: Any])?["content"] as? [String: Any])?["musicPlayButtonRenderer"] as? [String: Any])?["playNavigationEndpoint"] as? [String: Any]
        let titleRuns = ((titleCol?["text"] as? [String: Any])?["runs"] as? [[String: Any]]) ?? []
        let titleNav = titleRuns.first?["navigationEndpoint"] as? [String: Any]

        var videoID = (renderer["playlistItemData"] as? [String: Any])?["videoId"] as? String
        if videoID == nil || videoID?.isEmpty == true {
            videoID = (playNav?["watchEndpoint"] as? [String: Any])?["videoId"] as? String
        }
        if videoID == nil || videoID?.isEmpty == true {
            videoID = (titleNav?["watchEndpoint"] as? [String: Any])?["videoId"] as? String
        }

        if let videoID, !videoID.isEmpty {
            let track = MusicTrack(
                id: videoID,
                title: title,
                artistName: artistName,
                albumTitle: albumTitle,
                durationMs: durationMs,
                artworkURL: artworkURL,
                providerID: ProviderID.youtubeMusic.rawValue,
                providerTrackID: videoID,
                albumID: fallbackAlbumID,
                isLibrary: scope.isLibrary
            )
            let identity = ResourceIdentity(providerID: .youtubeMusic, kind: .song, opaqueID: videoID, scope: scope)
            return MediaCardModel(
                identity: identity,
                title: title,
                subtitle: rawSubtitle.isEmpty ? artistName : rawSubtitle,
                artworkURL: artworkURL,
                track: track
            )
        }

        // Otherwise inspect browseEndpoint (albums, playlists, artists)
        let nav = renderer["navigationEndpoint"] as? [String: Any]
        return buildCard(title: title, subtitle: rawSubtitle, artworkURL: artworkURL, navEndpoint: nav, scope: scope, durationMs: durationMs)
    }

    private static func buildCard(
        title: String,
        subtitle: String,
        artworkURL: URL?,
        navEndpoint: [String: Any]?,
        scope: ResourceScope,
        durationMs: Int64
    ) -> MediaCardModel? {
        guard let navEndpoint else { return nil }

        if let watch = navEndpoint["watchEndpoint"] as? [String: Any],
           let videoID = watch["videoId"] as? String, !videoID.isEmpty {
            let artistPart = subtitle.components(separatedBy: " • ").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? subtitle
            let track = MusicTrack(
                id: videoID,
                title: title,
                artistName: artistPart,
                albumTitle: "",
                durationMs: durationMs,
                artworkURL: artworkURL,
                providerID: ProviderID.youtubeMusic.rawValue,
                providerTrackID: videoID,
                isLibrary: scope.isLibrary
            )
            let identity = ResourceIdentity(providerID: .youtubeMusic, kind: .song, opaqueID: videoID, scope: scope)
            return MediaCardModel(identity: identity, title: title, subtitle: subtitle, artworkURL: artworkURL, track: track)
        }

        if let browse = navEndpoint["browseEndpoint"] as? [String: Any],
           let browseID = browse["browseId"] as? String, !browseID.isEmpty {
            let pageType = ((browse["browseEndpointContextSupportedConfigs"] as? [String: Any])?["browseEndpointContextMusicConfig"] as? [String: Any])?["pageType"] as? String ?? ""
            let kind: ResourceKind
            if pageType == "MUSIC_PAGE_TYPE_ALBUM" || browseID.hasPrefix("MPREb_") {
                kind = .album
            } else if pageType == "MUSIC_PAGE_TYPE_ARTIST" || browseID.hasPrefix("UC") {
                kind = .artist
            } else {
                kind = .playlist
            }
            let identity = ResourceIdentity(providerID: .youtubeMusic, kind: kind, opaqueID: browseID, scope: scope)
            return MediaCardModel(identity: identity, title: title, subtitle: subtitle, artworkURL: artworkURL)
        }

        if let watchPlaylist = navEndpoint["watchPlaylistEndpoint"] as? [String: Any],
           let playlistID = watchPlaylist["playlistId"] as? String, !playlistID.isEmpty {
            let kind: ResourceKind = playlistID.hasPrefix("RDAM") ? .station : .playlist
            let identity = ResourceIdentity(providerID: .youtubeMusic, kind: kind, opaqueID: playlistID, scope: scope)
            return MediaCardModel(identity: identity, title: title, subtitle: subtitle, artworkURL: artworkURL)
        }

        return nil
    }

    // MARK: - Header & Continuation Helpers

    private static func parseChips(
        from root: [String: Any],
        scope: ResourceScope,
        defaultTabID: String
    ) -> [BrowseChipModel] {
        var chipNodes: [[String: Any]] = []

        func collectChips(from sectionList: [String: Any]?) {
            guard let header = sectionList?["header"] as? [String: Any],
                  let cloud = header["chipCloudRenderer"] as? [String: Any],
                  let chips = cloud["chips"] as? [[String: Any]] else {
                return
            }
            chipNodes.append(contentsOf: chips)
        }

        if let contents = root["contents"] as? [String: Any] {
            if let single = contents["singleColumnBrowseResultsRenderer"] as? [String: Any],
               let tabs = single["tabs"] as? [[String: Any]] {
                for tab in tabs {
                    let sectionList = ((tab["tabRenderer"] as? [String: Any])?["content"] as? [String: Any])?["sectionListRenderer"] as? [String: Any]
                    collectChips(from: sectionList)
                }
            }
            if let twoCol = contents["twoColumnBrowseResultsRenderer"] as? [String: Any] {
                let secondary = (twoCol["secondaryContents"] as? [String: Any])?["sectionListRenderer"] as? [String: Any]
                collectChips(from: secondary)
            }
        }
        if let header = root["header"] as? [String: Any],
           let cloud = header["chipCloudRenderer"] as? [String: Any],
           let chips = cloud["chips"] as? [[String: Any]] {
            chipNodes.append(contentsOf: chips)
        }

        var result: [BrowseChipModel] = []
        var seenIDs = Set<String>()

        for (idx, entry) in chipNodes.enumerated() {
            guard let chip = entry["chipCloudChipRenderer"] as? [String: Any],
                  let title = extractText(from: chip["text"]), !title.isEmpty else {
                continue
            }
            let isSelected = (chip["isSelected"] as? Bool) ?? false
            let navBrowse = (chip["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any]
            let browseID = (navBrowse?["browseId"] as? String) ?? "FEmusic_home"
            let params = navBrowse?["params"] as? String

            let deselectBrowse = (chip["onDeselectedCommand"] as? [String: Any])?["browseEndpoint"] as? [String: Any]
            let deselectRoute: BrowseRoute?
            if let deselectBrowseID = deselectBrowse?["browseId"] as? String, !deselectBrowseID.isEmpty {
                deselectRoute = BrowseRoute(
                    providerID: .youtubeMusic,
                    scope: scope,
                    kind: .tab(id: defaultTabID)
                )
            } else {
                deselectRoute = BrowseRoute(
                    providerID: .youtubeMusic,
                    scope: scope,
                    kind: .tab(id: defaultTabID)
                )
            }

            let chipID = params.map { "\(browseID):\($0)" } ?? "\(browseID):\(title):\(idx)"
            guard !seenIDs.contains(chipID) else { continue }
            seenIDs.insert(chipID)

            let route = BrowseRoute(
                providerID: .youtubeMusic,
                scope: scope,
                kind: .chip(tabID: defaultTabID, browseID: browseID, params: params, title: title)
            )
            result.append(BrowseChipModel(
                id: chipID,
                title: title,
                isSelected: isSelected,
                route: route,
                deselectRoute: deselectRoute
            ))
        }

        return result
    }

    private static func extractSectionAction(
        fromHeader header: [String: Any]?,
        scope: ResourceScope,
        sectionTitle: String
    ) -> BrowseSectionAction? {
        guard let btn = (header?["moreContentButton"] as? [String: Any])?["buttonRenderer"] as? [String: Any] else {
            return nil
        }
        let text = extractText(from: btn["text"])
        let nav = btn["navigationEndpoint"] as? [String: Any]
        return extractSectionAction(fromBottomEndpoint: nav, bottomText: text, scope: scope, sectionTitle: sectionTitle)
    }

    private static func extractSectionAction(
        fromBottomEndpoint nav: [String: Any]?,
        bottomText: String?,
        scope: ResourceScope,
        sectionTitle: String
    ) -> BrowseSectionAction? {
        guard let nav else { return nil }
        if let browse = nav["browseEndpoint"] as? [String: Any],
           let browseID = browse["browseId"] as? String, !browseID.isEmpty {
            let params = browse["params"] as? String
            let label = (bottomText?.isEmpty == false) ? bottomText! : "更多"
            let targetRoute = BrowseRoute(
                providerID: .youtubeMusic,
                scope: scope,
                kind: .browseTarget(browseID: browseID, params: params, title: sectionTitle)
            )
            return .browseMore(title: label, route: targetRoute)
        }
        if let watchPlaylist = nav["watchPlaylistEndpoint"] as? [String: Any] {
            let label = (bottomText?.isEmpty == false) ? bottomText! : "全部播放"
            return .playAll(
                title: label,
                playlistID: watchPlaylist["playlistId"] as? String,
                videoID: nil,
                params: watchPlaylist["params"] as? String
            )
        }
        if let watch = nav["watchEndpoint"] as? [String: Any] {
            let label = (bottomText?.isEmpty == false) ? bottomText! : "全部播放"
            return .playAll(
                title: label,
                playlistID: watch["playlistId"] as? String,
                videoID: watch["videoId"] as? String,
                params: watch["params"] as? String
            )
        }
        return nil
    }

    private static func extractPageContinuationToken(from root: [String: Any]) -> String? {
        if let cont = root["continuationContents"] as? [String: Any],
           let secCont = cont["sectionListContinuation"] as? [String: Any],
           let token = extractContinuationToken(from: secCont) {
            return token
        }
        if let contents = root["contents"] as? [String: Any] {
            if let single = contents["singleColumnBrowseResultsRenderer"] as? [String: Any],
               let tabs = single["tabs"] as? [[String: Any]] {
                for tab in tabs {
                    if let sectionList = ((tab["tabRenderer"] as? [String: Any])?["content"] as? [String: Any])?["sectionListRenderer"] as? [String: Any],
                       let token = extractContinuationToken(from: sectionList) {
                        return token
                    }
                }
            }
            if let twoCol = contents["twoColumnBrowseResultsRenderer"] as? [String: Any],
               let secondary = (twoCol["secondaryContents"] as? [String: Any])?["sectionListRenderer"] as? [String: Any],
               let token = extractContinuationToken(from: secondary) {
                return token
            }
        }
        return nil
    }

    private static func parseFilterMenu(
        from root: [String: Any],
        scope: ResourceScope,
        defaultTabID: String,
        browseID: String
    ) -> BrowseFilterMenuModel? {
        var sortButtons: [[String: Any]] = []

        func inspectSectionList(_ sectionList: [String: Any]?) {
            guard let sectionList else { return }
            if let contents = sectionList["contents"] as? [[String: Any]] {
                for item in contents {
                    if let shelf = item["musicShelfRenderer"] as? [String: Any],
                       let subheaders = shelf["subheaders"] as? [[String: Any]] {
                        for sub in subheaders {
                            if let aligned = sub["musicSideAlignedItemRenderer"] as? [String: Any],
                               let startItems = aligned["startItems"] as? [[String: Any]] {
                                for s in startItems {
                                    if let btn = s["musicSortFilterButtonRenderer"] as? [String: Any] {
                                        sortButtons.append(btn)
                                    }
                                }
                            }
                        }
                    }
                    if let btn = item["musicSortFilterButtonRenderer"] as? [String: Any] {
                        sortButtons.append(btn)
                    }
                }
            }
        }

        if let contents = root["contents"] as? [String: Any],
           let single = contents["singleColumnBrowseResultsRenderer"] as? [String: Any],
           let tabs = single["tabs"] as? [[String: Any]] {
            for tab in tabs {
                let sectionList = ((tab["tabRenderer"] as? [String: Any])?["content"] as? [String: Any])?["sectionListRenderer"] as? [String: Any]
                inspectSectionList(sectionList)
            }
        }

        guard let btn = sortButtons.first,
              let menuRenderer = (btn["menu"] as? [String: Any])?["musicMultiSelectMenuRenderer"] as? [String: Any],
              let rawOptions = menuRenderer["options"] as? [[String: Any]] else {
            return nil
        }

        let currentTitle = extractText(from: btn["title"]) ?? "全球"
        var options: [BrowseFilterOption] = []
        var seenCodes = Set<String>()

        for (idx, entry) in rawOptions.enumerated() {
            guard let item = entry["musicMultiSelectMenuItemRenderer"] as? [String: Any],
                  let optTitle = extractText(from: item["title"]), !optTitle.isEmpty else {
                continue
            }
            let selected = (item["selected"] as? Bool) ?? (optTitle == currentTitle)
            var code: String?

            if let selectedCmd = item["selectedCommand"] as? [String: Any],
               let reload = selectedCmd["browseSectionListReloadEndpoint"] as? [String: Any],
               let cont = reload["continuation"] as? [String: Any] {
                code = (cont["reloadContinuationData"] as? [String: Any])?["continuation"] as? String
            }
            if code == nil, let formData = item["formData"] as? [String: Any],
               let vals = formData["selectedValues"] as? [String],
               let firstVal = vals.first, !firstVal.isEmpty {
                code = firstVal
            }
            if code == nil, let formKey = item["formItemEntityKey"] as? String, !formKey.isEmpty {
                code = Self.inferCountryCode(fromFormKey: formKey, title: optTitle)
            }
            let resolvedCode = code ?? Self.inferCountryCode(fromFormKey: nil, title: optTitle) ?? "opt_\(idx)"
            guard !seenCodes.contains(resolvedCode) else { continue }
            seenCodes.insert(resolvedCode)

            let optRoute = BrowseRoute(
                providerID: .youtubeMusic,
                scope: scope,
                kind: .chartCountry(tabID: defaultTabID, browseID: browseID, countryCode: resolvedCode, title: optTitle)
            )
            options.append(BrowseFilterOption(id: resolvedCode, title: optTitle, isSelected: selected, route: optRoute))
        }

        guard !options.isEmpty else { return nil }
        return BrowseFilterMenuModel(title: currentTitle, options: options)
    }

    private static func inferCountryCode(fromFormKey key: String?, title: String) -> String? {
        if let key, key.count >= 2 {
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.range(of: #"^[A-Z]{2}$"#, options: .regularExpression) != nil {
                return trimmed
            }
            if let regex = try? NSRegularExpression(pattern: #"\b([A-Z]{2})\b"#),
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let range = Range(match.range(at: 1), in: trimmed) {
                return String(trimmed[range])
            }
        }
        let lower = title.lowercased()
        let map: [(String, String)] = [
            ("全球", "ZZ"), ("global", "ZZ"),
            ("美国", "US"), ("united states", "US"),
            ("日本", "JP"), ("japan", "JP"),
            ("韩国", "KR"), ("south korea", "KR"),
            ("台湾", "TW"), ("taiwan", "TW"),
            ("香港", "HK"), ("hong kong", "HK"),
            ("英国", "GB"), ("united kingdom", "GB"),
            ("新加坡", "SG"), ("singapore", "SG"),
            ("加拿大", "CA"), ("canada", "CA"),
            ("澳大利亚", "AU"), ("australia", "AU"),
            ("德国", "DE"), ("germany", "DE"),
            ("法国", "FR"), ("france", "FR")
        ]
        for (needle, code) in map where lower.contains(needle) {
            return code
        }
        return nil
    }

    private static func extractPageHeaderTitle(from root: [String: Any]) -> String? {
        if let header = root["header"] as? [String: Any] {
            if let musicHeader = header["musicHeaderRenderer"] as? [String: Any] {
                return extractText(from: musicHeader["title"])
            }
            if let responsive = header["musicResponsiveHeaderRenderer"] as? [String: Any] {
                return extractText(from: responsive["title"])
            }
            if let detail = header["musicDetailHeaderRenderer"] as? [String: Any] {
                return extractText(from: detail["title"])
            }
        }
        return nil
    }

    private static func extractCollectionHeaderMetadata(from root: [String: Any]) -> (title: String?, artworkURL: URL?) {
        if let header = root["header"] as? [String: Any] {
            if let responsive = header["musicResponsiveHeaderRenderer"] as? [String: Any] {
                return (extractText(from: responsive["title"]), extractBestArtworkURL(from: responsive["thumbnail"]))
            }
            if let detail = header["musicDetailHeaderRenderer"] as? [String: Any] {
                return (extractText(from: detail["title"]), extractBestArtworkURL(from: detail["thumbnail"]))
            }
            if let editable = header["musicEditablePlaylistDetailHeaderRenderer"] as? [String: Any],
               let inner = (editable["header"] as? [String: Any])?["musicDetailHeaderRenderer"] as? [String: Any] {
                return (extractText(from: inner["title"]), extractBestArtworkURL(from: inner["thumbnail"]))
            }
        }
        // twoColumnBrowseResultsRenderer puts header inside tabs[0].tabRenderer.content.sectionListRenderer.contents[0]
        if let twoCol = (root["contents"] as? [String: Any])?["twoColumnBrowseResultsRenderer"] as? [String: Any],
           let tabs = twoCol["tabs"] as? [[String: Any]],
           let sectionContents = (((tabs.first?["tabRenderer"] as? [String: Any])?["content"] as? [String: Any])?["sectionListRenderer"] as? [String: Any])?["contents"] as? [[String: Any]],
           let first = sectionContents.first {
            if let responsive = first["musicResponsiveHeaderRenderer"] as? [String: Any] {
                return (extractText(from: responsive["title"]), extractBestArtworkURL(from: responsive["thumbnail"]))
            }
            if let editable = first["musicEditablePlaylistDetailHeaderRenderer"] as? [String: Any],
               let inner = (editable["header"] as? [String: Any])?["musicResponsiveHeaderRenderer"] as? [String: Any] {
                return (extractText(from: inner["title"]), extractBestArtworkURL(from: inner["thumbnail"]))
            }
        }
        return (nil, nil)
    }

    private static func extractContinuationToken(from shelf: [String: Any]) -> String? {
        if let continuations = shelf["continuations"] as? [[String: Any]] {
            for cont in continuations {
                if let next = cont["nextContinuationData"] as? [String: Any],
                   let token = next["continuation"] as? String, !token.isEmpty {
                    return token
                }
            }
        }
        if let contents = shelf["contents"] as? [[String: Any]] {
            for item in contents.reversed() {
                if let contItem = item["continuationItemRenderer"] as? [String: Any],
                   let endpoint = contItem["continuationEndpoint"] as? [String: Any],
                   let cmd = endpoint["continuationCommand"] as? [String: Any],
                   let token = cmd["token"] as? String, !token.isEmpty {
                    return token
                }
            }
        }
        return nil
    }

    private static func searchItem(from card: MediaCardModel) -> MusicSearchItem {
        switch card.identity.kind {
        case .song:
            let track = card.track ?? MusicTrack(
                id: card.identity.opaqueID,
                title: card.title,
                artistName: card.subtitle,
                artworkURL: card.artworkURL,
                source: .youtubeMusic
            )
            return .track(track)
        case .album:
            return .album(MusicAlbum(
                id: card.identity.opaqueID,
                title: card.title,
                artistName: card.subtitle,
                artworkURL: card.artworkURL,
                source: .youtubeMusic
            ))
        case .artist:
            return .artist(MusicArtist(
                id: card.identity.opaqueID,
                name: card.title,
                artworkURL: card.artworkURL,
                source: .youtubeMusic
            ))
        default:
            return .playlist(MusicPlaylist(
                id: card.identity.opaqueID,
                name: card.title,
                description: card.subtitle,
                artworkURL: card.artworkURL,
                providerID: ProviderID.youtubeMusic.rawValue,
                providerPlaylistID: card.identity.opaqueID
            ))
        }
    }

    private static func classifyArtistViewKind(title: String, defaultKind: ArtistViewKind) -> ArtistViewKind {
        let lower = title.lowercased()
        if lower.contains("song") || lower.contains("歌曲") { return .topSongs }
        if lower.contains("album") || lower.contains("专辑") { return .fullAlbums }
        if lower.contains("single") || lower.contains("单曲") { return .singles }
        if lower.contains("playlist") || lower.contains("歌单") { return .featuredPlaylists }
        if lower.contains("like") || lower.contains("fans") || lower.contains("相似") { return .similarArtists }
        return defaultKind
    }
}
