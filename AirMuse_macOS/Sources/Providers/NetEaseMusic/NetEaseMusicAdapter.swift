import Foundation
import Domain
import Infrastructure

// MARK: - NetEaseMusicAdapter

/// `PlatformAdapter` & `PlatformBrowseProvider` for NetEase Cloud Music (`music.163.com`)
/// backed by `NetEaseMusicWebClient`, `NetEaseMusicNativeEngine` (AVPlayer),
/// `NetEaseMusicLyricsProvider`, and `NetEaseMusicMutationProvider`.
public final class NetEaseMusicAdapter: PlatformAdapter, PlatformBrowseProvider, @unchecked Sendable {
    public let descriptor: PlatformDescriptor
    public let provider: NetEaseMusicProvider
    public let webClient: NetEaseMusicWebClient?
    private let neteaseLyricsProvider: NetEaseMusicLyricsProvider?
    private let neteaseMutationProvider: NetEaseMusicMutationProvider?
    private let engineFactory: @Sendable () async -> any PlaybackEngineProtocol

    public var catalogProvider: (any MusicCatalogProvider)? { nil }
    public var libraryProvider: (any MusicLibraryProvider)? { nil }
    public var searchProvider: (any MusicSearchProvider)? { nil }
    public var mutationProvider: (any MediaResourceMutationProvider)? { neteaseMutationProvider }
    public var authProvider: (any MusicAuthenticationProvider)? { provider }
    public var browseProvider: (any PlatformBrowseProvider)? { self }
    public var lyricsProvider: (any MusicLyricsProvider)? { neteaseLyricsProvider }

    public var providerID: ProviderID { .neteaseMusic }

    public init(
        provider: NetEaseMusicProvider,
        webClient: NetEaseMusicWebClient? = nil,
        lyricsProvider: NetEaseMusicLyricsProvider? = nil,
        descriptor: PlatformDescriptor = NetEaseMusicAdapterFactory.defaultDescriptor,
        engineFactory: @escaping @Sendable () async -> any PlaybackEngineProtocol
    ) {
        self.provider = provider
        self.webClient = webClient
        self.neteaseLyricsProvider = lyricsProvider ?? webClient.map { NetEaseMusicLyricsProvider(webClient: $0) }
        self.neteaseMutationProvider = webClient.map { NetEaseMusicMutationProvider(webClient: $0) }
        self.descriptor = descriptor
        self.engineFactory = engineFactory
    }

    public func makePlaybackEngine() async -> (any PlaybackEngineProtocol)? {
        await engineFactory()
    }

    // MARK: - PlatformBrowseProvider

    public func fetchBrowsePage(route: BrowseRoute, session: SessionContext?) async throws -> BrowsePageModel {
        guard route.providerID == .neteaseMusic else {
            throw CoreError.unsupported("Route provider \(route.providerID.rawValue) does not match netease_music")
        }
        guard let client = webClient else {
            throw CoreError.engineUnavailable("网易云音乐数据客户端尚未初始化")
        }

        let scope = route.scope
        switch route.kind {
        case .tab(let tabID):
            switch tabID {
            case "home", "browse":
                return try await fetchHomePage(client: client, route: route, scope: scope)
            case "discover":
                return try await fetchToplistPage(client: client, route: route, scope: scope)
            case "playlists":
                return try await fetchPlaylistPlazaPage(client: client, route: route, scope: scope)
            case "podcast", "radar":
                return await fetchPodcastPage(client: client, route: route, scope: scope)
            case "mine", "library":
                return try await fetchMinePage(client: client, route: route, scope: scope)
            default:
                throw CoreError.unsupported("网易云音乐暂未开放该浏览栏目: \(tabID)")
            }

        case .chip(_, let browseID, _, let title):
            switch browseID {
            case "charts":
                return try await fetchToplistPage(client: client, route: route, scope: scope)
            case "new_albums":
                return try await fetchNewAlbumsPage(client: client, route: route, scope: scope)
            case "artists":
                return try await fetchArtistsPage(client: client, route: route, scope: scope)
            default:
                return BrowsePageModel(
                    route: route,
                    title: title,
                    sections: [
                        BrowseSectionModel(id: "netease_chip_\(browseID)", title: title, items: [])
                    ],
                    chips: Self.discoverChips(scope: scope, selectedID: browseID)
                )
            }

        case .section(let id, let title):
            return try await fetchSectionRoute(
                id: id,
                title: title,
                route: route,
                scope: scope,
                client: client
            )

        case .search(let query, _, _):
            return await fetchSearchPage(client: client, query: query, route: route, scope: scope)

        case .detail(let identity):
            return BrowsePageModel(route: route, title: identity.opaqueID, sections: [])

        default:
            throw CoreError.unsupported("网易云音乐暂未开放该页面")
        }
    }

    public func fetchNextBrowsePage(cursor: PageCursor, session: SessionContext?) async throws -> BrowsePageModel {
        throw CoreError.invalidCursor
    }

    public func fetchSectionPage(cursor: PageCursor, session: SessionContext?) async throws -> BrowseSectionModel {
        guard cursor.providerID == .neteaseMusic,
              let client = webClient,
              let token = NetEaseCursorToken(rawToken: cursor.opaqueToken) else {
            throw CoreError.invalidCursor
        }

        switch token {
        case .search(let searchType, let offset, let query):
            let data = try await client.fetchSearchData(query: query, type: searchType, offset: offset, limit: 30)
            return NetEaseMusicParser.parseSearchPage(
                data,
                query: query,
                searchType: searchType,
                offset: offset,
                limit: 30,
                scope: cursor.scope,
                routeFingerprint: cursor.routeFingerprint
            )

        case .mineSongs(let playlistID, let offset):
            return try await fetchMineLikedSongsSection(
                client: client,
                playlistID: playlistID,
                userID: nil,
                begin: offset,
                pageSize: 60,
                scope: cursor.scope
            )

        case .mineCreatedPlaylistPage(let playlistID, let offset):
            return try await fetchMineCreatedPlaylistSection(
                client: client,
                playlistID: playlistID,
                title: "创建的歌单",
                begin: offset,
                pageSize: 60,
                scope: cursor.scope
            )

        case .mineCollectedPlaylistPage(let playlistID, let offset):
            return try await fetchMineCollectedPlaylistSection(
                client: client,
                playlistID: playlistID,
                title: "收藏的歌单",
                begin: offset,
                pageSize: 60,
                scope: cursor.scope
            )

        case .mineArtists(let offset):
            let data = try await client.fetchFollowedArtistsData(offset: offset, limit: 50)
            return NetEaseMusicParser.parseFollowedArtistsSection(data, offset: offset, scope: cursor.scope)

        case .mineAlbums(let offset):
            let data = try await client.fetchCollectedAlbumsData(offset: offset, limit: 50)
            return NetEaseMusicParser.parseCollectedAlbumsSection(data, offset: offset, scope: cursor.scope)

        case .homePlaylists(let category, let offset):
            let data = try await client.fetchTopPlaylistsData(category: category, order: "hot", offset: offset, limit: 30)
            let page = NetEaseMusicParser.parseTopPlaylistsPage(
                data,
                category: category,
                offset: offset,
                limit: 30,
                cursorPrefix: "netease_home_pl",
                scope: cursor.scope
            )
            return BrowseSectionModel(id: cursor.routeFingerprint, title: category, items: page.items, nextCursor: page.nextCursor)

        case .plazaCategory(let category, let offset):
            let data = try await client.fetchTopPlaylistsData(category: category, order: "hot", offset: offset, limit: 30)
            let page = NetEaseMusicParser.parseTopPlaylistsPage(
                data,
                category: category,
                offset: offset,
                limit: 30,
                cursorPrefix: "netease_pl_cat",
                scope: cursor.scope
            )
            return BrowseSectionModel(id: cursor.routeFingerprint, title: category, items: page.items, nextCursor: page.nextCursor)

        case .newAlbums(let area, let offset):
            let data = try await client.fetchNewAlbumsData(area: area, offset: offset, limit: 30)
            let page = NetEaseMusicParser.parseNewAlbumsPage(data, area: area, offset: offset, limit: 30, scope: cursor.scope)
            return BrowseSectionModel(id: cursor.routeFingerprint, title: "新碟", items: page.items, nextCursor: page.nextCursor)

        case .artistCategory(let key, let offset):
            let page = try await fetchArtistCategoryPage(client: client, key: key, offset: offset, scope: cursor.scope)
            return BrowseSectionModel(id: cursor.routeFingerprint, title: "歌手", items: page.items, nextCursor: page.nextCursor)

        case .podcastPrograms(let subKey, let offset):
            let data: Data
            switch subKey {
            case "toplist":
                data = try await client.fetchProgramToplistData(limit: 30, offset: offset)
            default:
                data = try await client.fetchRecommendedProgramsData(limit: 30, offset: offset)
            }
            let page = NetEaseMusicParser.parsePodcastProgramsPage(data, subKey: subKey, offset: offset, limit: 30, scope: cursor.scope)
            return BrowseSectionModel(id: cursor.routeFingerprint, title: "播客", items: page.items, nextCursor: page.nextCursor)

        case .podcastCategory(let cateID, let offset):
            let data = try await client.fetchDJRadiosByCategoryData(cateID: cateID, offset: offset, limit: 30)
            let page = NetEaseMusicParser.parseDJRadiosCategoryPage(data, cateID: cateID, offset: offset, limit: 30, scope: cursor.scope)
            return BrowseSectionModel(id: cursor.routeFingerprint, title: "播客分类", items: page.items, nextCursor: page.nextCursor)
        }
    }

    public func fetchCollectionTracks(
        identity: ResourceIdentity,
        cursor: PageCursor?,
        session: SessionContext?
    ) async throws -> CollectionTrackPage {
        guard identity.providerID == .neteaseMusic else {
            throw CoreError.unsupported("Identity provider mismatch")
        }
        guard let client = webClient else {
            throw CoreError.engineUnavailable("网易云音乐数据客户端尚未初始化")
        }

        let begin = cursor.flatMap { Int($0.opaqueToken) } ?? 0
        let pageSize = 60

        switch identity.kind {
        case .album:
            let data = try await client.fetchAlbumDetailData(albumID: identity.opaqueID)
            return NetEaseMusicParser.parseAlbumDetailData(
                data,
                begin: begin,
                pageSize: pageSize,
                identity: identity
            )

        case .artist:
            guard begin == 0 else { return CollectionTrackPage(tracks: []) }
            let artistData = try await client.fetchArtistTopSongsData(artistID: identity.opaqueID)
            let detail = NetEaseMusicParser.parseArtistDetail(
                artistData: artistData,
                albumsData: nil,
                descData: nil,
                artistID: identity.opaqueID
            )
            let topSongs: [MusicTrack] = detail.views.first(where: { $0.kind == .topSongs })?.items.compactMap {
                if case .track(let track) = $0 { return track } else { return nil }
            } ?? []
            return CollectionTrackPage(tracks: topSongs, nextCursor: nil, totalCount: topSongs.count)

        case .playlist:
            if identity.opaqueID == "netease_fm" {
                guard begin == 0 else { return CollectionTrackPage(tracks: []) }
                let fmData = try await client.fetchPersonalFMData()
                return NetEaseMusicParser.parsePersonalFMTracks(fmData, identity: identity)
            }

            if identity.opaqueID.hasPrefix("netease_djradio:") {
                let radioID = String(identity.opaqueID.dropFirst("netease_djradio:".count))
                let data = try await client.fetchDJRadioProgramsData(radioID: radioID, offset: begin, limit: pageSize)
                return NetEaseMusicParser.parseDJRadioProgramsPage(data, begin: begin, pageSize: pageSize, identity: identity)
            }

            return try await fetchPaginatedPlaylistTracks(
                client: client,
                playlistID: identity.opaqueID,
                begin: begin,
                pageSize: pageSize,
                identity: identity
            )

        default:
            return CollectionTrackPage(tracks: [])
        }
    }

    public func fetchArtistDetail(identity: ResourceIdentity, session: SessionContext?) async throws -> MusicArtistDetail {
        guard identity.providerID == .neteaseMusic else {
            throw CoreError.unsupported("Identity provider mismatch")
        }
        guard let client = webClient else {
            throw CoreError.engineUnavailable("网易云音乐数据客户端尚未初始化")
        }

        async let artistTask = client.fetchArtistTopSongsData(artistID: identity.opaqueID)
        async let albumsTask: Data? = try? await client.fetchArtistAlbumsData(artistID: identity.opaqueID, offset: 0, limit: 50)
        async let descTask: Data? = try? await client.fetchArtistDescData(artistID: identity.opaqueID)

        let artistData = try await artistTask
        let albumsData = await albumsTask
        let descData = await descTask

        return NetEaseMusicParser.parseArtistDetail(
            artistData: artistData,
            albumsData: albumsData,
            descData: descData,
            artistID: identity.opaqueID
        )
    }
}

// MARK: - NetEaseMusicAdapterFactory

public final class NetEaseMusicAdapterFactory: PlatformAdapterFactory, @unchecked Sendable {
    public static let defaultDescriptor = PlatformDescriptor(
        providerID: .neteaseMusic,
        displayName: "网易云音乐",
        symbolName: "music.note",
        isAvailableInProduction: true,
        supportedBrowseTabs: [
            BrowseTabDescriptor(id: "home", title: "首页", symbolName: "house"),
            BrowseTabDescriptor(id: "discover", title: "新发现", symbolName: "safari"),
            BrowseTabDescriptor(id: "playlists", title: "歌单", symbolName: "music.note.list"),
            BrowseTabDescriptor(id: "podcast", title: "播客", symbolName: "dot.radiowaves.left.and.right"),
            BrowseTabDescriptor(id: "mine", title: "我的", symbolName: "person.crop.circle")
        ],
        capabilities: MusicProviderCapabilities(
            canBrowseCatalog: true,
            canBrowseLibrary: true,
            canSearch: true,
            canFetchLyrics: true,
            catalogSearch: .supported,
            libraryAccess: .requiresAuthorization,
            playback: .requiresAuthorization,
            lyricsAccess: .supported,
            radioStations: .unsupported,
            requiresAuthentication: true
        )
    )

    public let descriptor: PlatformDescriptor
    private let adapterBuilder: @Sendable () async -> NetEaseMusicAdapter

    public init(
        descriptor: PlatformDescriptor = NetEaseMusicAdapterFactory.defaultDescriptor,
        adapterBuilder: @escaping @Sendable () async -> NetEaseMusicAdapter
    ) {
        self.descriptor = descriptor
        self.adapterBuilder = adapterBuilder
    }

    public func makeAdapter() async -> any PlatformAdapter {
        await adapterBuilder()
    }
}
