import Foundation
import Domain
import Infrastructure

// MARK: - QQMusicAdapter

/// `PlatformAdapter` & `PlatformBrowseProvider` for QQ Music (`y.qq.com`) backed by
/// `QQMusicWebClient` (SSR `__INITIAL_DATA__` + `musicu.fcg`) and the lazy `QQMusicWebEngine`.
public final class QQMusicAdapter: PlatformAdapter, PlatformBrowseProvider, @unchecked Sendable {
    public let descriptor: PlatformDescriptor
    public let provider: QQMusicProvider
    public let webClient: QQMusicWebClient?
    private let qqMutationProvider: QQMusicMutationProvider?
    private let engineFactory: @Sendable () async -> any PlaybackEngineProtocol

    public var catalogProvider: (any MusicCatalogProvider)? { nil }
    public var libraryProvider: (any MusicLibraryProvider)? { nil }
    public var searchProvider: (any MusicSearchProvider)? { nil }
    public var mutationProvider: (any MediaResourceMutationProvider)? { qqMutationProvider }
    public var authProvider: (any MusicAuthenticationProvider)? { provider }
    public var browseProvider: (any PlatformBrowseProvider)? { self }
    public var lyricsProvider: (any MusicLyricsProvider)? { nil }

    public var providerID: ProviderID { .qqMusic }

    public init(
        provider: QQMusicProvider,
        webClient: QQMusicWebClient? = nil,
        descriptor: PlatformDescriptor = QQMusicAdapterFactory.defaultDescriptor,
        engineFactory: @escaping @Sendable () async -> any PlaybackEngineProtocol
    ) {
        self.provider = provider
        self.webClient = webClient
        self.qqMutationProvider = webClient.map { QQMusicMutationProvider(webClient: $0) }
        self.descriptor = descriptor
        self.engineFactory = engineFactory
    }

    public func makePlaybackEngine() async -> (any PlaybackEngineProtocol)? {
        await engineFactory()
    }

    // MARK: - PlatformBrowseProvider

    public func fetchBrowsePage(route: BrowseRoute, session: SessionContext?) async throws -> BrowsePageModel {
        guard route.providerID == .qqMusic else {
            throw CoreError.unsupported("Route provider \(route.providerID.rawValue) does not match qq_music")
        }
        guard let client = webClient else {
            throw CoreError.engineUnavailable("QQ 音乐数据客户端尚未初始化")
        }

        let scope = route.scope
        switch route.kind {
        case .tab(let tabID):
            switch tabID {
            case "home", "browse":
                let html = try await client.fetchHomePageHTML()
                return QQMusicHomeParser.parseHomePage(html: html, route: route, scope: scope)

            case "discover":
                return try await fetchToplistPage(client: client, route: route, scope: scope)

            case "playlists":
                return try await fetchPlaylistPlazaPage(client: client, route: route, scope: scope)

            case "radar":
                let radioData = try await client.fetchRadioListData()
                return QQMusicHomeParser.parseRadioListPage(radioData, route: route, scope: scope)

            case "mine", "library":
                return try await fetchMinePage(client: client, route: route, scope: scope)

            default:
                throw CoreError.unsupported("QQ 音乐暂未开放该浏览栏目: \(tabID)")
            }

        case .chip(_, let browseID, let params, let title):
            switch browseID {
            case "charts":
                return try await fetchToplistPage(client: client, route: route, scope: scope)

            case "new_albums":
                return try await fetchNewAlbumsPage(client: client, route: route, scope: scope)

            case "artists":
                let filter = QQMusicHomeParser.SingerFilterParams.decode(from: params)
                let data = try await client.fetchSingerListData(
                    area: filter.area,
                    sex: filter.sex,
                    genre: filter.genre,
                    index: filter.index,
                    sin: 0,
                    page: 1
                )
                return QQMusicHomeParser.parseSingerListPage(
                    data,
                    route: route,
                    scope: scope,
                    filter: filter,
                    chips: Self.discoverChips(scope: scope, selectedID: "artists")
                )

            default:
                return BrowsePageModel(
                    route: route,
                    title: title,
                    sections: [
                        BrowseSectionModel(id: "qq_chip_\(browseID)", title: title, items: [])
                    ],
                    chips: Self.discoverChips(scope: scope, selectedID: browseID)
                )
            }

        case .section(let id, let title):
            if id.hasPrefix("qq_home_pl:"),
               let catID = Int(id.dropFirst("qq_home_pl:".count)) {
                let data = try await client.fetchPlaylistsByCategoryData(categoryID: catID, page: 1, size: 30)
                let cards = QQMusicHomeParser.parsePlaylistsByCategoryData(data, scope: scope)
                let secTitle = title ?? "热门歌单"
                return BrowsePageModel(
                    route: route,
                    title: secTitle,
                    sections: [
                        BrowseSectionModel(
                            id: id,
                            title: secTitle,
                            items: cards,
                            groupID: QQMusicHomeParser.hotPlaylistsGroupID,
                            groupTitle: QQMusicHomeParser.hotPlaylistsGroupTitle
                        )
                    ]
                )
            }

            if id.hasPrefix("qq_pl_cat:"),
               let catID = Int(id.dropFirst("qq_pl_cat:".count)) {
                let data = try await client.fetchPlaylistsByCategoryData(categoryID: catID, page: 1, size: 30)
                let cards = QQMusicHomeParser.parsePlaylistsByCategoryData(data, scope: scope)
                let secTitle = title ?? "分类歌单"
                return BrowsePageModel(
                    route: route,
                    title: secTitle,
                    sections: [
                        BrowseSectionModel(id: id, title: secTitle, items: cards)
                    ]
                )
            }

            if id.hasPrefix("qq_home_ns:"),
               let typeID = Int(id.dropFirst("qq_home_ns:".count)) {
                let data = try await client.fetchNewSongsData(type: typeID)
                let cards = QQMusicHomeParser.parseNewSongsData(data, scope: scope)
                let secTitle = title ?? "新歌首发"
                return BrowsePageModel(
                    route: route,
                    title: secTitle,
                    sections: [
                        BrowseSectionModel(
                            id: id,
                            title: secTitle,
                            items: cards,
                            groupID: QQMusicHomeParser.newSongsGroupID,
                            groupTitle: QQMusicHomeParser.newSongsGroupTitle
                        )
                    ]
                )
            }

            if id.hasPrefix("qq_toplist:") {
                let rest = String(id.dropFirst("qq_toplist:".count))
                let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                if let topIDStr = parts.first, let topID = Int(topIDStr) {
                    let period = parts.count > 1 ? String(parts[1]) : ""
                    let data = try await client.fetchToplistDetailData(topID: topID, period: period, offset: 0, num: 100)
                    let cards = QQMusicHomeParser.parseToplistDetailData(data, scope: scope)
                    let secTitle = title ?? "排行榜"
                    return BrowsePageModel(
                        route: route,
                        title: secTitle,
                        sections: [
                            BrowseSectionModel(id: id, title: secTitle, items: cards)
                        ]
                    )
                }
            }

            if id.hasPrefix("qq_new_album:"),
               let areaID = Int(id.dropFirst("qq_new_album:".count)) {
                let data = try await client.fetchNewAlbumsData(area: areaID, sin: 0, num: 30)
                let cards = QQMusicHomeParser.parseNewAlbumsData(data, scope: scope)
                let secTitle = title ?? "新碟"
                return BrowsePageModel(
                    route: route,
                    title: secTitle,
                    sections: [
                        BrowseSectionModel(id: id, title: secTitle, items: cards)
                    ]
                )
            }

            if id == "qq_hot_search" {
                let data = try await client.fetchHotSearchData()
                let queries = QQMusicHomeParser.parseHotSearchQueries(data, limit: 5)
                let cards = queries.enumerated().map { idx, q in
                    MediaCardModel(
                        identity: ResourceIdentity(providerID: .qqMusic, kind: .section, opaqueID: "hot_\(idx)", scope: scope),
                        title: q,
                        subtitle: "热门搜索"
                    )
                }
                return BrowsePageModel(
                    route: route,
                    title: "热门搜索",
                    sections: [BrowseSectionModel(id: "qq_hot_search", title: "热门搜索", items: cards)]
                )
            }

            if id == "qq_mine:songs" {
                let data = try await client.fetchMineLikedSongsData(offset: 0, count: 60)
                let sec = QQMusicHomeParser.parseMineLikedSongsPage(data, offset: 0, scope: scope)
                return BrowsePageModel(route: route, title: "歌曲", sections: [sec])
            }

            if id == "qq_mine:albums" {
                let data = try await client.fetchMineCollectedAlbumsData(offset: 0, size: 30)
                let sec = QQMusicHomeParser.parseMineCollectedAlbumsPage(data, offset: 0, scope: scope)
                return BrowsePageModel(route: route, title: "专辑", sections: [sec])
            }

            if id == "qq_mine:playlists" {
                let data = try await client.fetchMinePlaylistsBundleData(favOffset: 0, favSize: 50)
                let sec = QQMusicHomeParser.parseMinePlaylistsSection(data, scope: scope)
                return BrowsePageModel(route: route, title: "歌单", sections: [sec])
            }

            if id == "qq_mine:artists" {
                let data = try await client.fetchMineFollowedSingersData(offset: 0, size: 30)
                let sec = QQMusicHomeParser.parseMineFollowedSingersPage(data, offset: 0, scope: scope)
                return BrowsePageModel(route: route, title: "歌手", sections: [sec])
            }

            return BrowsePageModel(route: route, title: title ?? id, sections: [])

        case .search(let query, _, _):
            let data = try await client.fetchSearchBundleData(query: query, numPerPage: 30)
            return QQMusicHomeParser.parseSearchBundleData(data, query: query, route: route, scope: scope)

        case .detail(let identity):
            return BrowsePageModel(route: route, title: identity.opaqueID, sections: [])

        default:
            throw CoreError.unsupported("QQ 音乐暂未开放该页面")
        }
    }

    private func fetchToplistPage(
        client: QQMusicWebClient,
        route: BrowseRoute,
        scope: ResourceScope
    ) async throws -> BrowsePageModel {
        let allData = try await client.fetchToplistAllData()
        let entries = QQMusicHomeParser.parseToplistCatalog(allData)
        var firstItems: [MediaCardModel] = []
        if let first = entries.first,
           let detailData = try? await client.fetchToplistDetailData(
               topID: first.topID,
               period: first.period,
               offset: 0,
               num: 100
           ) {
            firstItems = QQMusicHomeParser.parseToplistDetailData(detailData, scope: scope)
        }
        let sections = QQMusicHomeParser.buildToplistSections(
            entries: entries,
            firstItems: firstItems,
            scope: scope
        )
        return BrowsePageModel(
            route: route,
            title: "排行榜",
            sections: sections,
            chips: Self.discoverChips(scope: scope, selectedID: "charts")
        )
    }

    private func fetchNewAlbumsPage(
        client: QQMusicWebClient,
        route: BrowseRoute,
        scope: ResourceScope
    ) async throws -> BrowsePageModel {
        let areaData = (try? await client.fetchNewAlbumAreasData()) ?? Data()
        let areas = QQMusicHomeParser.parseNewAlbumAreas(areaData)
        var firstItems: [MediaCardModel] = []
        if let first = areas.first,
           let albumsData = try? await client.fetchNewAlbumsData(area: first.id, sin: 0, num: 30) {
            firstItems = QQMusicHomeParser.parseNewAlbumsData(albumsData, scope: scope)
        }
        let sections: [BrowseSectionModel] = areas.enumerated().map { idx, area in
            let lazy = BrowseRoute(
                providerID: .qqMusic,
                scope: scope,
                kind: .section(id: "qq_new_album:\(area.id)", title: area.name)
            )
            let items = (idx == 0) ? firstItems : []
            return BrowseSectionModel(
                id: "qq_new_album_\(area.id)",
                title: area.name,
                items: items,
                lazyRoute: items.isEmpty ? lazy : nil
            )
        }
        return BrowsePageModel(
            route: route,
            title: "新碟",
            sections: sections,
            chips: Self.discoverChips(scope: scope, selectedID: "new_albums")
        )
    }

    private func fetchPlaylistPlazaPage(
        client: QQMusicWebClient,
        route: BrowseRoute,
        scope: ResourceScope
    ) async throws -> BrowsePageModel {
        let tagsData = try await client.fetchPlaylistAllTagsData()
        let tags = QQMusicHomeParser.parsePlaylistAllTags(tagsData)
        var firstItems: [MediaCardModel] = []
        if let first = tags.first,
           let plData = try? await client.fetchPlaylistsByCategoryData(categoryID: first.id, page: 1, size: 30) {
            firstItems = QQMusicHomeParser.parsePlaylistsByCategoryData(plData, scope: scope)
        }
        let sections = QQMusicHomeParser.buildPlaylistCategorySections(
            tags: tags,
            firstItems: firstItems,
            scope: scope
        )
        return BrowsePageModel(
            route: route,
            title: "歌单",
            sections: sections
        )
    }

    private func fetchMinePage(
        client: QQMusicWebClient,
        route: BrowseRoute,
        scope: ResourceScope
    ) async throws -> BrowsePageModel {
        let likedData = try await client.fetchMineLikedSongsData(offset: 0, count: 60)
        let songsSection = QQMusicHomeParser.parseMineLikedSongsPage(likedData, offset: 0, scope: scope)
        let albumsSection = BrowseSectionModel(
            id: "qq_mine_albums",
            title: "专辑",
            items: [],
            lazyRoute: BrowseRoute(providerID: .qqMusic, scope: scope, kind: .section(id: "qq_mine:albums", title: "专辑"))
        )
        let playlistsSection = BrowseSectionModel(
            id: "qq_mine_playlists",
            title: "歌单",
            items: [],
            lazyRoute: BrowseRoute(providerID: .qqMusic, scope: scope, kind: .section(id: "qq_mine:playlists", title: "歌单"))
        )
        let artistsSection = BrowseSectionModel(
            id: "qq_mine_artists",
            title: "歌手",
            items: [],
            lazyRoute: BrowseRoute(providerID: .qqMusic, scope: scope, kind: .section(id: "qq_mine:artists", title: "歌手"))
        )
        return BrowsePageModel(
            route: route,
            title: "我的",
            sections: [songsSection, albumsSection, playlistsSection, artistsSection]
        )
    }

    private static func discoverChips(scope: ResourceScope, selectedID: String = "charts") -> [BrowseChipModel] {
        let entries: [(String, String)] = [
            ("排行榜", "charts"),
            ("新碟", "new_albums"),
            ("歌手", "artists")
        ]
        let deselect = BrowseRoute(providerID: .qqMusic, scope: scope, kind: .tab(id: "discover"))
        return entries.map { title, browseID in
            BrowseChipModel(
                id: "qq_discover:\(browseID)",
                title: title,
                isSelected: browseID == selectedID,
                route: BrowseRoute(
                    providerID: .qqMusic,
                    scope: scope,
                    kind: .chip(tabID: "discover", browseID: browseID, params: nil, title: title)
                ),
                deselectRoute: deselect
            )
        }
    }

    public func fetchNextBrowsePage(cursor: PageCursor, session: SessionContext?) async throws -> BrowsePageModel {
        throw CoreError.invalidCursor
    }

    public func fetchSectionPage(cursor: PageCursor, session: SessionContext?) async throws -> BrowseSectionModel {
        guard cursor.providerID == .qqMusic, let client = webClient else {
            throw CoreError.invalidCursor
        }
        let token = cursor.opaqueToken
        if token.hasPrefix("qq_search:") {
            let rest = String(token.dropFirst("qq_search:".count))
            let parts = rest.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3,
                  let searchType = Int(parts[0]),
                  let pageNum = Int(parts[1]) else {
                throw CoreError.invalidCursor
            }
            let query = String(parts[2])
            let data = try await client.fetchSearchPageData(query: query, searchType: searchType, page: pageNum, numPerPage: 30)
            return QQMusicHomeParser.parseSearchPageData(
                data,
                query: query,
                searchType: searchType,
                scope: cursor.scope,
                routeFingerprint: cursor.routeFingerprint
            )
        }
        if token.hasPrefix("qq_mine_songs:"),
           let offset = Int(token.dropFirst("qq_mine_songs:".count)) {
            let data = try await client.fetchMineLikedSongsData(offset: offset, count: 60)
            return QQMusicHomeParser.parseMineLikedSongsPage(data, offset: offset, scope: cursor.scope)
        }
        if token.hasPrefix("qq_mine_albums:"),
           let offset = Int(token.dropFirst("qq_mine_albums:".count)) {
            let data = try await client.fetchMineCollectedAlbumsData(offset: offset, size: 30)
            return QQMusicHomeParser.parseMineCollectedAlbumsPage(data, offset: offset, scope: cursor.scope)
        }
        if token.hasPrefix("qq_mine_artists:"),
           let offset = Int(token.dropFirst("qq_mine_artists:".count)) {
            let data = try await client.fetchMineFollowedSingersData(offset: offset, size: 30)
            return QQMusicHomeParser.parseMineFollowedSingersPage(data, offset: offset, scope: cursor.scope)
        }
        throw CoreError.invalidCursor
    }

    public func fetchCollectionTracks(
        identity: ResourceIdentity,
        cursor: PageCursor?,
        session: SessionContext?
    ) async throws -> CollectionTrackPage {
        guard identity.providerID == .qqMusic else {
            throw CoreError.unsupported("Identity provider mismatch")
        }
        guard let client = webClient else {
            throw CoreError.engineUnavailable("QQ 音乐数据客户端尚未初始化")
        }

        let begin = cursor.flatMap { Int($0.opaqueToken) } ?? 0
        let pageSize = 60

        switch identity.kind {
        case .album:
            let data = try await client.fetchAlbumSongsData(albumMid: identity.opaqueID, begin: begin, num: pageSize)
            return QQMusicHomeParser.parseAlbumDetailData(data, begin: begin, identity: identity)

        case .artist:
            guard begin == 0 else { return CollectionTrackPage(tracks: []) }
            let data = try await client.fetchSingerDetailBundleData(singerMid: identity.opaqueID, songCount: 50, albumCount: 1)
            let detail = QQMusicHomeParser.parseSingerDetailData(data, singerMid: identity.opaqueID)
            let topSongs: [MusicTrack] = detail.views.first(where: { $0.kind == .topSongs })?.items.compactMap {
                if case .track(let t) = $0 { return t } else { return nil }
            } ?? []
            return CollectionTrackPage(tracks: topSongs, nextCursor: nil, totalCount: topSongs.count)

        case .playlist:
            if identity.opaqueID.hasPrefix("qq_radio:"),
               let radioID = Int(identity.opaqueID.dropFirst("qq_radio:".count)) {
                guard begin == 0 else { return CollectionTrackPage(tracks: []) }
                let radioData = try await client.fetchRadioSongsData(radioID: radioID, num: 20)
                return QQMusicHomeParser.parseRadioSongsData(radioData, identity: identity)
            }

            if let detailData = try? await client.fetchPlaylistDetailData(playlistID: identity.opaqueID, begin: begin, count: pageSize) {
                let page = QQMusicHomeParser.parsePlaylistDetailData(detailData, begin: begin, identity: identity)
                if !page.tracks.isEmpty {
                    return page
                }
            }

            guard begin == 0 else {
                return CollectionTrackPage(tracks: [])
            }
            let html = try await client.fetchPlaylistPageHTML(playlistID: identity.opaqueID)
            return QQMusicHomeParser.parsePlaylistTracks(html: html, identity: identity)

        default:
            return CollectionTrackPage(tracks: [])
        }
    }

    public func fetchArtistDetail(identity: ResourceIdentity, session: SessionContext?) async throws -> MusicArtistDetail {
        guard identity.providerID == .qqMusic else {
            throw CoreError.unsupported("Identity provider mismatch")
        }
        guard let client = webClient else {
            throw CoreError.engineUnavailable("QQ 音乐数据客户端尚未初始化")
        }
        let data = try await client.fetchSingerDetailBundleData(singerMid: identity.opaqueID, songCount: 50, albumCount: 50)
        return QQMusicHomeParser.parseSingerDetailData(data, singerMid: identity.opaqueID)
    }
}

// MARK: - QQMusicAdapterFactory

public final class QQMusicAdapterFactory: PlatformAdapterFactory, @unchecked Sendable {
    public static let defaultDescriptor = PlatformDescriptor(
        providerID: .qqMusic,
        displayName: "QQ 音乐",
        symbolName: "music.note",
        isAvailableInProduction: true,
        supportedBrowseTabs: [
            BrowseTabDescriptor(id: "home", title: "首页", symbolName: "house"),
            BrowseTabDescriptor(id: "discover", title: "新发现", symbolName: "safari"),
            BrowseTabDescriptor(id: "playlists", title: "歌单", symbolName: "music.note.list"),
            BrowseTabDescriptor(id: "radar", title: "雷达", symbolName: "dot.radiowaves.left.and.right"),
            BrowseTabDescriptor(id: "mine", title: "我的", symbolName: "person.crop.circle")
        ],
        capabilities: MusicProviderCapabilities(
            canBrowseCatalog: true,
            canBrowseLibrary: true,
            canSearch: true,
            canFetchLyrics: false,
            catalogSearch: .supported,
            libraryAccess: .requiresAuthorization,
            playback: .requiresAuthorization,
            lyricsAccess: .unsupported,
            radioStations: .unsupported,
            requiresAuthentication: true
        )
    )

    public let descriptor: PlatformDescriptor
    private let adapterBuilder: @Sendable () async -> QQMusicAdapter

    public init(
        descriptor: PlatformDescriptor = QQMusicAdapterFactory.defaultDescriptor,
        adapterBuilder: @escaping @Sendable () async -> QQMusicAdapter
    ) {
        self.descriptor = descriptor
        self.adapterBuilder = adapterBuilder
    }

    public func makeAdapter() async -> any PlatformAdapter {
        await adapterBuilder()
    }
}

// MARK: - QQMusicMutationProvider

public actor QQMusicMutationProvider: MediaResourceMutationProvider {
    private let webClient: QQMusicWebClient

    public init(webClient: QQMusicWebClient) {
        self.webClient = webClient
    }

    public func mediaActionCapabilities(for resource: MediaResourceReference) async -> MediaActionCapabilities {
        let isAuth = await webClient.hasAuthenticatedSession()
        let supportsFavorite: Bool
        switch resource.kind {
        case .song, .queueEntry, .album, .artist:
            supportsFavorite = true
        case .playlist(let ownership):
            let id = resource.catalogID ?? resource.canonicalID
            supportsFavorite = ownership != .personal && !id.hasPrefix("qq_radio:")
        case .station:
            supportsFavorite = false
        }
        return MediaActionCapabilities(
            isAuthenticated: isAuth,
            canPlay: true,
            canReadLibraryMembership: false,
            canAddToLibrary: false,
            canRemoveFromLibrary: false,
            canReadFavorite: isAuth && supportsFavorite,
            canSetFavorite: isAuth && supportsFavorite,
            canStartSongStation: false,
            canStartArtistStation: false,
            canReorderQueue: true,
            canRemoveFromQueue: true
        )
    }

    public func fetchResourceState(_ resource: MediaResourceReference) async throws -> MediaResourceState {
        let map = try await fetchResourceStates(for: [resource])
        return map[resource.normalizedKey] ?? .unknown
    }

    public func fetchResourceStates(for resources: [MediaResourceReference]) async throws -> [String: MediaResourceState] {
        guard !resources.isEmpty else { return [:] }
        guard await webClient.hasAuthenticatedSession() else { return [:] }

        var songRefs: [MediaResourceReference] = []
        var albumRefs: [MediaResourceReference] = []
        var playlistRefs: [MediaResourceReference] = []
        var artistRefs: [MediaResourceReference] = []

        for r in resources {
            switch r.kind {
            case .song, .queueEntry:
                songRefs.append(r)
            case .album:
                albumRefs.append(r)
            case .playlist(let ownership):
                let id = r.catalogID ?? r.canonicalID
                if ownership != .personal && !id.hasPrefix("qq_radio:") {
                    playlistRefs.append(r)
                }
            case .artist:
                artistRefs.append(r)
            case .station:
                break
            }
        }

        var result: [String: MediaResourceState] = [:]

        let songMids = songRefs.map { $0.catalogID ?? $0.canonicalID }
        let albumMids = albumRefs.map { $0.catalogID ?? $0.canonicalID }
        let playlistIDs = playlistRefs.map { $0.catalogID ?? $0.canonicalID }
        let singerMids = artistRefs.map { $0.catalogID ?? $0.canonicalID }

        async let songStatusesTask: [String: Bool]? = songMids.isEmpty
            ? nil
            : (try? await webClient.querySongFavoriteStatuses(songMids: songMids))
        async let albumStatusesTask: [String: Bool]? = albumMids.isEmpty
            ? nil
            : (try? await webClient.queryAlbumFavoriteStatuses(albumMids: albumMids))
        async let playlistStatusesTask: [String: Bool]? = playlistIDs.isEmpty
            ? nil
            : (try? await webClient.queryPlaylistFavoriteStatuses(playlistIDs: playlistIDs))
        async let singerStatusesTask: [String: Bool]? = singerMids.isEmpty
            ? nil
            : (try? await webClient.querySingerFollowStatuses(singerMids: singerMids))

        let (songStatuses, albumStatuses, playlistStatuses, singerStatuses) = await (
            songStatusesTask,
            albumStatusesTask,
            playlistStatusesTask,
            singerStatusesTask
        )

        if let statuses = songStatuses {
            for r in songRefs {
                let id = r.catalogID ?? r.canonicalID
                if let fav = statuses[id] {
                    result[r.normalizedKey] = MediaResourceState(libraryMembership: .unknown, favorite: .known(fav))
                }
            }
        }

        if let statuses = albumStatuses {
            for r in albumRefs {
                let id = r.catalogID ?? r.canonicalID
                if let fav = statuses[id] {
                    result[r.normalizedKey] = MediaResourceState(libraryMembership: .unknown, favorite: .known(fav))
                }
            }
        }

        if let statuses = playlistStatuses {
            for r in playlistRefs {
                let id = r.catalogID ?? r.canonicalID
                if let fav = statuses[id] {
                    result[r.normalizedKey] = MediaResourceState(libraryMembership: .unknown, favorite: .known(fav))
                }
            }
        }

        if let statuses = singerStatuses {
            for r in artistRefs {
                let id = r.catalogID ?? r.canonicalID
                if let fav = statuses[id] {
                    result[r.normalizedKey] = MediaResourceState(libraryMembership: .unknown, favorite: .known(fav))
                }
            }
        }

        return result
    }

    public func addToLibrary(_ resource: MediaResourceReference) async throws -> MediaMutationReceipt {
        throw MediaActionError.unsupportedCapability("QQ 音乐请使用喜欢、收藏或关注操作")
    }

    public func removeFromLibrary(_ resource: MediaResourceReference) async throws -> MediaMutationReceipt {
        throw MediaActionError.unsupportedCapability("QQ 音乐请使用取消喜欢、取消收藏或取消关注操作")
    }

    public func setFavorite(_ resource: MediaResourceReference, enabled: Bool) async throws -> MediaMutationReceipt {
        let id = resource.catalogID ?? resource.canonicalID
        switch resource.kind {
        case .song, .queueEntry:
            try await webClient.setSongFavorite(songMid: id, enabled: enabled)
            return MediaMutationReceipt(
                state: MediaResourceState(libraryMembership: .unknown, favorite: .known(enabled)),
                message: enabled ? "已添加到我喜欢：\(resource.title)" : "已取消喜欢：\(resource.title)"
            )
        case .album:
            try await webClient.setAlbumFavorite(albumMid: id, enabled: enabled)
            return MediaMutationReceipt(
                state: MediaResourceState(libraryMembership: .unknown, favorite: .known(enabled)),
                message: enabled ? "已收藏专辑：\(resource.title)" : "已取消收藏专辑：\(resource.title)"
            )
        case .playlist(let ownership):
            guard ownership != .personal, !id.hasPrefix("qq_radio:") else {
                throw MediaActionError.unsupportedCapability("该歌单不支持收藏操作")
            }
            try await webClient.setPlaylistFavorite(playlistID: id, enabled: enabled)
            return MediaMutationReceipt(
                state: MediaResourceState(libraryMembership: .unknown, favorite: .known(enabled)),
                message: enabled ? "已收藏歌单：\(resource.title)" : "已取消收藏歌单：\(resource.title)"
            )
        case .artist:
            try await webClient.setSingerFollow(singerMid: id, enabled: enabled)
            return MediaMutationReceipt(
                state: MediaResourceState(libraryMembership: .unknown, favorite: .known(enabled)),
                message: enabled ? "已关注歌手：\(resource.title)" : "已取消关注：\(resource.title)"
            )
        case .station:
            throw MediaActionError.unsupportedCapability("电台不支持收藏操作")
        }
    }
}
