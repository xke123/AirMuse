import Foundation
import Domain
import Infrastructure

// MARK: - SpotifyAdapter

/// `PlatformAdapter` & `PlatformBrowseProvider` for Spotify backed by
/// the official Web API (`SpotifyWebClient`) and the lazy `SpotifyWebEngine` (Web Playback SDK).
public final class SpotifyAdapter: PlatformAdapter, PlatformBrowseProvider, @unchecked Sendable {
    public let descriptor: PlatformDescriptor
    public let provider: SpotifyProvider
    public let webClient: SpotifyWebClient?
    private let engineFactory: @Sendable () async -> any PlaybackEngineProtocol

    public var catalogProvider: (any MusicCatalogProvider)? { nil }
    public var libraryProvider: (any MusicLibraryProvider)? { nil }
    public var searchProvider: (any MusicSearchProvider)? { nil }
    public var mutationProvider: (any MediaResourceMutationProvider)? { nil }
    public var authProvider: (any MusicAuthenticationProvider)? { provider }
    public var browseProvider: (any PlatformBrowseProvider)? { self }
    public var lyricsProvider: (any MusicLyricsProvider)? { nil }

    public var providerID: ProviderID { .spotify }

    public init(
        provider: SpotifyProvider,
        webClient: SpotifyWebClient? = nil,
        descriptor: PlatformDescriptor = SpotifyAdapterFactory.defaultDescriptor,
        engineFactory: @escaping @Sendable () async -> any PlaybackEngineProtocol
    ) {
        self.provider = provider
        self.webClient = webClient
        self.descriptor = descriptor
        self.engineFactory = engineFactory
    }

    public func makePlaybackEngine() async -> (any PlaybackEngineProtocol)? {
        await engineFactory()
    }

    // MARK: - PlatformBrowseProvider

    public func fetchBrowsePage(route: BrowseRoute, session: SessionContext?) async throws -> BrowsePageModel {
        guard route.providerID == .spotify else {
            throw CoreError.unsupported("Route provider \(route.providerID.rawValue) does not match spotify")
        }
        guard let client = webClient else {
            throw CoreError.engineUnavailable("Spotify 数据客户端尚未初始化")
        }

        let scope = route.scope
        switch route.kind {
        case .tab(let tabID):
            switch tabID {
            case "home":
                var sections: [BrowseSectionModel] = []
                if let recentData = try? await client.getRecentlyPlayed(limit: 20),
                   let recentSec = SpotifyWebParser.parseRecentlyPlayedSection(data: recentData, scope: scope) {
                    sections.append(recentSec)
                }
                if let playlistData = try? await client.getUserPlaylists(limit: 20),
                   let playlistSec = SpotifyWebParser.parsePlaylistsSection(data: playlistData, scope: scope) {
                    sections.append(playlistSec)
                }
                return BrowsePageModel(route: route, title: "首页", sections: sections)

            case "library":
                let libScope: ResourceScope = scope.isLibrary
                    ? scope
                    : .library(accountID: session?.accountID ?? "", region: session?.storefront)
                var sections: [BrowseSectionModel] = []
                async let savedTask = try? client.getSavedTracks(limit: 30)
                async let playlistsTask = try? client.getUserPlaylists(limit: 30)
                let (savedData, playlistsData) = await (savedTask, playlistsTask)
                if let savedData,
                   let sec = SpotifyWebParser.parseSavedTracksSection(data: savedData, scope: libScope) {
                    sections.append(sec)
                }
                if let playlistsData,
                   let sec = SpotifyWebParser.parsePlaylistsSection(data: playlistsData, scope: libScope) {
                    sections.append(sec)
                }
                return BrowsePageModel(route: route, title: "媒体库", sections: sections)

            default:
                throw CoreError.unsupported("Unknown Spotify tab: \(tabID)")
            }

        case .search(let query, _, _):
            let data = try await client.search(query: query)
            return SpotifyWebParser.parseSearchPage(data: data, route: route, query: query, scope: scope)

        default:
            return BrowsePageModel(route: route, title: "Spotify", sections: [])
        }
    }

    public func fetchNextBrowsePage(cursor: PageCursor, session: SessionContext?) async throws -> BrowsePageModel {
        throw CoreError.unsupported("Spotify 分页加载将在后续版本支持")
    }

    public func fetchSectionPage(cursor: PageCursor, session: SessionContext?) async throws -> BrowseSectionModel {
        throw CoreError.unsupported("Spotify 分类分页将在后续版本支持")
    }

    public func fetchCollectionTracks(
        identity: ResourceIdentity,
        cursor: PageCursor?,
        session: SessionContext?
    ) async throws -> CollectionTrackPage {
        guard identity.providerID == .spotify else {
            throw CoreError.unsupported("Identity provider mismatch")
        }
        guard let client = webClient else {
            throw CoreError.engineUnavailable("Spotify 数据客户端尚未初始化")
        }
        let data: Data
        if identity.kind == .album {
            data = try await client.getAlbumTracks(albumID: identity.opaqueID)
        } else {
            data = try await client.getPlaylistItems(playlistID: identity.opaqueID)
        }
        return SpotifyWebParser.parseCollectionTracks(data: data, identity: identity)
    }

    public func fetchArtistDetail(identity: ResourceIdentity, session: SessionContext?) async throws -> MusicArtistDetail {
        throw CoreError.unsupported("Spotify 艺人详情页将在后续版本支持")
    }
}

// MARK: - SpotifyAdapterFactory

public final class SpotifyAdapterFactory: PlatformAdapterFactory, @unchecked Sendable {
    public static let defaultDescriptor = PlatformDescriptor(
        providerID: .spotify,
        displayName: "Spotify",
        symbolName: "waveform.circle.fill",
        isAvailableInProduction: true,
        supportedBrowseTabs: [
            BrowseTabDescriptor(id: "home", title: "首页", symbolName: "house"),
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
    private let adapterBuilder: @Sendable () async -> SpotifyAdapter

    public init(
        descriptor: PlatformDescriptor = SpotifyAdapterFactory.defaultDescriptor,
        adapterBuilder: @escaping @Sendable () async -> SpotifyAdapter
    ) {
        self.descriptor = descriptor
        self.adapterBuilder = adapterBuilder
    }

    public func makeAdapter() async -> any PlatformAdapter {
        await adapterBuilder()
    }
}
