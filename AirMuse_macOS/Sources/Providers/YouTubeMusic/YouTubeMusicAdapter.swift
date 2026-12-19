import Foundation
import Domain
import Infrastructure

// MARK: - YouTubeMusicAdapter

/// `PlatformAdapter` & `PlatformBrowseProvider` for YouTube Music backed by
/// `YouTubeMusicInnerTubeClient` (`WEB_REMIX`) and the lazy `YouTubeMusicWebEngine`.
public final class YouTubeMusicAdapter: PlatformAdapter, PlatformBrowseProvider, @unchecked Sendable {
    public let descriptor: PlatformDescriptor
    public let provider: YouTubeMusicProvider
    public let innerTubeClient: YouTubeMusicInnerTubeClient?
    private let engineFactory: @Sendable () async -> any PlaybackEngineProtocol

    public var catalogProvider: (any MusicCatalogProvider)? { nil }
    public var libraryProvider: (any MusicLibraryProvider)? { nil }
    public var searchProvider: (any MusicSearchProvider)? { nil }
    public var mutationProvider: (any MediaResourceMutationProvider)? { nil }
    public var authProvider: (any MusicAuthenticationProvider)? { provider }
    public var browseProvider: (any PlatformBrowseProvider)? { self }
    public var lyricsProvider: (any MusicLyricsProvider)? { nil }

    public var providerID: ProviderID { .youtubeMusic }

    public init(
        provider: YouTubeMusicProvider,
        innerTubeClient: YouTubeMusicInnerTubeClient? = nil,
        descriptor: PlatformDescriptor = YouTubeMusicAdapterFactory.defaultDescriptor,
        engineFactory: @escaping @Sendable () async -> any PlaybackEngineProtocol
    ) {
        self.provider = provider
        self.innerTubeClient = innerTubeClient
        self.descriptor = descriptor
        self.engineFactory = engineFactory
    }

    public func makePlaybackEngine() async -> (any PlaybackEngineProtocol)? {
        await engineFactory()
    }

    // MARK: - PlatformBrowseProvider

    public func fetchBrowsePage(route: BrowseRoute, session: SessionContext?) async throws -> BrowsePageModel {
        guard route.providerID == .youtubeMusic else {
            throw CoreError.unsupported("Route provider \(route.providerID.rawValue) does not match youtube_music")
        }
        guard let client = innerTubeClient else {
            throw CoreError.engineUnavailable("YouTube Music 数据客户端尚未初始化")
        }

        let scope = route.scope
        switch route.kind {
        case .tab(let tabID):
            switch tabID {
            case "home":
                let data = try await client.browse(browseId: "FEmusic_home")
                let sections = YouTubeMusicInnerTubeParser.parseBrowseSections(
                    data: data,
                    scope: scope,
                    routeFingerprint: "tab:home",
                    fallbackSectionTitle: "为你推荐"
                )
                return BrowsePageModel(route: route, title: "主页", sections: sections)

            case "explore", "browse":
                async let exploreDataTask = client.browse(browseId: "FEmusic_explore")
                async let chartsDataTask = client.browse(browseId: "FEmusic_charts")

                var sections: [BrowseSectionModel] = []
                if let exploreData = try? await exploreDataTask {
                    sections.append(contentsOf: YouTubeMusicInnerTubeParser.parseBrowseSections(
                        data: exploreData,
                        scope: scope,
                        routeFingerprint: "tab:explore",
                        fallbackSectionTitle: "探索"
                    ))
                }
                if let chartsData = try? await chartsDataTask {
                    let existingTitles = Set(sections.map(\.title))
                    let chartSections = YouTubeMusicInnerTubeParser.parseBrowseSections(
                        data: chartsData,
                        scope: scope,
                        routeFingerprint: "tab:explore:charts",
                        fallbackSectionTitle: "排行榜"
                    )
                    for sec in chartSections where !existingTitles.contains(sec.title) {
                        sections.append(sec)
                    }
                }
                return BrowsePageModel(route: route, title: "探索", sections: sections)

            case "library":
                let libScope: ResourceScope = scope.isLibrary
                    ? scope
                    : .library(accountID: session?.accountID ?? "", region: session?.storefront)
                async let likedMusicTask = fetchLibrarySection(
                    client: client, browseId: "VLLM", title: "喜欢的音乐", scope: libScope, key: "ytm_lib_liked"
                )
                async let playlistsTask = fetchLibrarySection(
                    client: client, browseId: "FEmusic_liked_playlists", title: "歌单", scope: libScope, key: "ytm_lib_playlists"
                )
                async let songsTask = fetchLibrarySection(
                    client: client, browseId: "FEmusic_liked_videos", title: "歌曲", scope: libScope, key: "ytm_lib_songs"
                )
                async let albumsTask = fetchLibrarySection(
                    client: client, browseId: "FEmusic_liked_albums", title: "专辑", scope: libScope, key: "ytm_lib_albums"
                )
                async let artistsTask = fetchLibrarySection(
                    client: client, browseId: "FEmusic_library_corpus_track_artists", title: "艺人", scope: libScope, key: "ytm_lib_artists"
                )
                async let subsTask = fetchLibrarySection(
                    client: client, browseId: "FEmusic_library_corpus_artists", title: "订阅", scope: libScope, key: "ytm_lib_subs"
                )
                async let historyTask = fetchLibrarySection(
                    client: client, browseId: "FEmusic_history", title: "播放历史", scope: libScope, key: "ytm_lib_history"
                )
                let combined = await (
                    likedMusicTask + playlistsTask + songsTask + albumsTask + artistsTask + subsTask + historyTask
                )
                return BrowsePageModel(route: route, title: "媒体库", sections: combined)

            default:
                throw CoreError.unsupported("Unknown YouTube Music tab: \(tabID)")
            }

        case .search(let query, let scopeStr):
            let params: String? = (scopeStr == "library") ? "EgeKAQQoAEAB" : nil
            let data = try await client.search(query: query, params: params)
            let sections = YouTubeMusicInnerTubeParser.parseSearchSections(
                data: data,
                query: query,
                scope: scope
            )
            return BrowsePageModel(route: route, title: "搜索: \(query)", sections: sections)

        case .section(let id, let title):
            return BrowsePageModel(route: route, title: title ?? id, sections: [])

        case .detail(let identity):
            return BrowsePageModel(route: route, title: identity.opaqueID, sections: [])
        }
    }

    private func fetchLibrarySection(
        client: YouTubeMusicInnerTubeClient,
        browseId: String,
        title: String,
        scope: ResourceScope,
        key: String
    ) async -> [BrowseSectionModel] {
        guard let data = try? await client.browse(browseId: browseId) else {
            return []
        }
        let parsed = YouTubeMusicInnerTubeParser.parseBrowseSections(
            data: data,
            scope: scope,
            routeFingerprint: "tab:library:\(key)",
            fallbackSectionTitle: title
        )
        let allItems = parsed.flatMap(\.items)
        guard !allItems.isEmpty else { return [] }
        return [BrowseSectionModel(id: key, title: title, items: allItems, nextCursor: parsed.first?.nextCursor)]
    }

    public func fetchSectionPage(cursor: PageCursor, session: SessionContext?) async throws -> BrowseSectionModel {
        guard cursor.providerID == .youtubeMusic else {
            throw CoreError.invalidCursor
        }
        guard let client = innerTubeClient else {
            throw CoreError.engineUnavailable("YouTube Music 数据客户端尚未初始化")
        }

        if cursor.routeFingerprint.hasPrefix("search:") {
            let data = try await client.searchContinuation(cursor.opaqueToken)
            let query = String(cursor.routeFingerprint.dropFirst("search:".count)).components(separatedBy: ":").first ?? ""
            let sections = YouTubeMusicInnerTubeParser.parseSearchSections(data: data, query: query, scope: cursor.scope)
            return sections.first ?? BrowseSectionModel(id: cursor.routeFingerprint, title: "", items: [])
        } else {
            let data = try await client.browseContinuation(cursor.opaqueToken)
            let sections = YouTubeMusicInnerTubeParser.parseBrowseSections(
                data: data,
                scope: cursor.scope,
                routeFingerprint: cursor.routeFingerprint,
                fallbackSectionTitle: ""
            )
            return sections.first ?? BrowseSectionModel(id: cursor.routeFingerprint, title: "", items: [])
        }
    }

    public func fetchCollectionTracks(
        identity: ResourceIdentity,
        cursor: PageCursor?,
        session: SessionContext?
    ) async throws -> CollectionTrackPage {
        guard identity.providerID == .youtubeMusic else {
            throw CoreError.unsupported("Identity provider mismatch")
        }
        guard let client = innerTubeClient else {
            throw CoreError.engineUnavailable("YouTube Music 数据客户端尚未初始化")
        }

        let fingerprint = "collection:\(identity.kind.rawValue):\(identity.opaqueID)"
        let data: Data
        if let cursor {
            guard cursor.matches(providerID: .youtubeMusic, scope: identity.scope, routeFingerprint: fingerprint) else {
                throw CoreError.invalidCursor
            }
            data = try await client.browseContinuation(cursor.opaqueToken)
        } else {
            let browseID = YouTubeMusicInnerTubeParser.normalizeCollectionBrowseID(identity.opaqueID, kind: identity.kind)
            data = try await client.browse(browseId: browseID)
        }
        return YouTubeMusicInnerTubeParser.parseCollectionTracks(data: data, identity: identity, fingerprint: fingerprint)
    }

    public func fetchArtistDetail(identity: ResourceIdentity, session: SessionContext?) async throws -> MusicArtistDetail {
        guard identity.providerID == .youtubeMusic else {
            throw CoreError.unsupported("Identity provider mismatch")
        }
        guard let client = innerTubeClient else {
            throw CoreError.engineUnavailable("YouTube Music 数据客户端尚未初始化")
        }
        let data = try await client.browse(browseId: identity.opaqueID)
        return YouTubeMusicInnerTubeParser.parseArtistDetail(data: data, artistID: identity.opaqueID)
    }
}

// MARK: - YouTubeMusicAdapterFactory

public final class YouTubeMusicAdapterFactory: PlatformAdapterFactory, @unchecked Sendable {
    public static let defaultDescriptor = PlatformDescriptor(
        providerID: .youtubeMusic,
        displayName: "YouTube Music",
        symbolName: "play.circle.fill",
        isAvailableInProduction: true,
        supportedBrowseTabs: [
            BrowseTabDescriptor(id: "home", title: "首页", symbolName: "house"),
            BrowseTabDescriptor(id: "explore", title: "探索", symbolName: "safari"),
            BrowseTabDescriptor(id: "library", title: "媒体库", symbolName: "music.note.list")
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
    private let adapterBuilder: @Sendable () async -> YouTubeMusicAdapter

    public init(
        descriptor: PlatformDescriptor = YouTubeMusicAdapterFactory.defaultDescriptor,
        adapterBuilder: @escaping @Sendable () async -> YouTubeMusicAdapter
    ) {
        self.descriptor = descriptor
        self.adapterBuilder = adapterBuilder
    }

    public func makeAdapter() async -> any PlatformAdapter {
        await adapterBuilder()
    }
}
