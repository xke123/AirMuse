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
                return YouTubeMusicInnerTubeParser.parseBrowsePage(
                    data: data,
                    route: route,
                    scope: scope,
                    routeFingerprint: "tab:home",
                    fallbackSectionTitle: "为你推荐",
                    defaultTabID: "home",
                    pageTitle: "首页"
                )

            case "explore", "browse":
                async let exploreDataTask = client.browse(browseId: "FEmusic_explore")
                async let chartsDataTask = client.browse(browseId: "FEmusic_charts")

                var sections: [BrowseSectionModel] = []
                var chips: [BrowseChipModel] = []
                var nextPageCursor: PageCursor?
                if let exploreData = try? await exploreDataTask {
                    let explorePage = YouTubeMusicInnerTubeParser.parseBrowsePage(
                        data: exploreData,
                        route: route,
                        scope: scope,
                        routeFingerprint: "tab:explore",
                        fallbackSectionTitle: "探索",
                        defaultTabID: "explore",
                        pageTitle: "探索"
                    )
                    sections.append(contentsOf: explorePage.sections)
                    chips = explorePage.chips
                    nextPageCursor = explorePage.nextPageCursor
                }
                if chips.isEmpty {
                    chips = Self.defaultExploreChips(scope: scope)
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
                return BrowsePageModel(
                    route: route,
                    title: "探索",
                    sections: sections,
                    chips: chips,
                    nextPageCursor: nextPageCursor
                )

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
                let libChips = Self.defaultLibraryChips(scope: libScope)
                return BrowsePageModel(route: route, title: "媒体库", sections: combined, chips: libChips)

            default:
                throw CoreError.unsupported("Unknown YouTube Music tab: \(tabID)")
            }

        case .chip(let tabID, let browseID, let params, let title):
            let effectiveScope: ResourceScope = (tabID == "library")
                ? (scope.isLibrary ? scope : .library(accountID: session?.accountID ?? "", region: session?.storefront))
                : scope
            let isCharts = (browseID == "FEmusic_charts")
            let data = try await client.browse(
                browseId: browseID,
                params: isCharts ? nil : params,
                formData: isCharts ? ["selectedValues": ["TW"]] : nil,
                glOverride: isCharts ? "TW" : nil
            )
            let fp = "chip:\(tabID):\(browseID):\(isCharts ? "TW" : (params ?? title))"
            var page = YouTubeMusicInnerTubeParser.parseBrowsePage(
                data: data,
                route: route,
                scope: effectiveScope,
                routeFingerprint: fp,
                fallbackSectionTitle: title,
                defaultTabID: tabID,
                pageTitle: title
            )
            if isCharts {
                let defaultCode = "TW"
                let baseMenu = page.filterMenu ?? Self.defaultChartCountriesMenu(selectedCode: defaultCode, tabID: tabID, browseID: browseID, scope: effectiveScope)
                let matchedOption = baseMenu.options.first { opt in
                    opt.id.uppercased() == defaultCode
                        || opt.title.contains("台湾")
                        || opt.title.contains("台灣")
                        || opt.title.lowercased().contains("taiwan")
                }
                let normalizedTitle = matchedOption?.title ?? "台湾"
                let normalizedMenu = BrowseFilterMenuModel(
                    title: normalizedTitle,
                    options: baseMenu.options.map { opt in
                        let isMatch = (matchedOption != nil) ? (opt.id == matchedOption?.id) : (opt.id.uppercased() == defaultCode)
                        return BrowseFilterOption(id: opt.id, title: opt.title, isSelected: isMatch, route: opt.route)
                    }
                )
                page = BrowsePageModel(route: page.route, title: page.title, sections: page.sections, chips: page.chips, nextPageCursor: page.nextPageCursor, filterMenu: normalizedMenu)
            }
            return page

        case .chartCountry(let tabID, let browseID, let countryCode, let title):
            let data: Data
            if countryCode.count == 2 {
                let upper = countryCode.uppercased()
                data = try await client.browse(
                    browseId: browseID,
                    params: nil,
                    formData: ["selectedValues": [upper]],
                    glOverride: upper == "ZZ" ? nil : upper
                )
            } else {
                data = try await client.browseContinuation(countryCode)
            }
            let fp = "chart:\(tabID):\(browseID):\(countryCode)"
            var page = YouTubeMusicInnerTubeParser.parseBrowsePage(
                data: data,
                route: route,
                scope: scope,
                routeFingerprint: fp,
                fallbackSectionTitle: title,
                defaultTabID: tabID,
                pageTitle: title
            )
            let menu = page.filterMenu ?? Self.defaultChartCountriesMenu(selectedCode: countryCode, tabID: tabID, browseID: browseID, scope: scope)
            let normalizedTitle = menu.options.first(where: { $0.id == countryCode || $0.title == title })?.title ?? title
            let normalizedMenu = BrowseFilterMenuModel(
                title: normalizedTitle,
                options: menu.options.map { opt in
                    let isMatch = (opt.id == countryCode || opt.title == title)
                    return BrowseFilterOption(id: opt.id, title: opt.title, isSelected: isMatch, route: opt.route)
                }
            )
            page = BrowsePageModel(route: page.route, title: page.title, sections: page.sections, chips: page.chips, nextPageCursor: page.nextPageCursor, filterMenu: normalizedMenu)
            return page

        case .browseTarget(let browseID, let params, let title):
            let data = try await client.browse(browseId: browseID, params: params)
            let fp = "target:\(browseID):\(params ?? "")"
            return YouTubeMusicInnerTubeParser.parseBrowsePage(
                data: data,
                route: route,
                scope: scope,
                routeFingerprint: fp,
                fallbackSectionTitle: title,
                defaultTabID: "home",
                pageTitle: title
            )

        case .search(let query, let scopeStr, let chipParams):
            let effectiveParams = (chipParams?.isEmpty == false) ? chipParams : ((scopeStr == "library") ? "EgeKAQQoAEAB" : nil)
            let data = try await client.search(query: query, params: effectiveParams)
            return YouTubeMusicInnerTubeParser.parseSearchPage(
                data: data,
                route: route,
                query: query,
                scopeStr: scopeStr,
                scope: scope
            )

        case .section(let id, let title):
            let parts = id.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let browseID = parts.first ?? id
            let params = parts.count > 1 ? parts[1] : nil
            let data = try await client.browse(browseId: browseID, params: params)
            return YouTubeMusicInnerTubeParser.parseBrowsePage(
                data: data,
                route: route,
                scope: scope,
                routeFingerprint: "section:\(id)",
                fallbackSectionTitle: title ?? id,
                defaultTabID: "explore",
                pageTitle: title ?? id
            )

        case .detail(let identity):
            return BrowsePageModel(route: route, title: identity.opaqueID, sections: [])
        }
    }

    private static func defaultChartCountriesMenu(
        selectedCode: String,
        tabID: String,
        browseID: String,
        scope: ResourceScope
    ) -> BrowseFilterMenuModel {
        let countries: [(String, String)] = [
            ("ZZ", "全球"),
            ("US", "美国"),
            ("JP", "日本"),
            ("KR", "韩国"),
            ("TW", "台湾"),
            ("HK", "香港"),
            ("GB", "英国"),
            ("SG", "新加坡"),
            ("CA", "加拿大"),
            ("AU", "澳大利亚"),
            ("DE", "德国"),
            ("FR", "法国")
        ]
        let normalized = countries.contains(where: { $0.0 == selectedCode.uppercased() }) ? selectedCode.uppercased() : "TW"
        let options = countries.map { code, name in
            BrowseFilterOption(
                id: code,
                title: name,
                isSelected: code == normalized,
                route: BrowseRoute(providerID: .youtubeMusic, scope: scope, kind: .chartCountry(tabID: tabID, browseID: browseID, countryCode: code, title: name))
            )
        }
        let currentTitle = countries.first(where: { $0.0 == normalized })?.1 ?? "全球"
        return BrowseFilterMenuModel(title: currentTitle, options: options)
    }

    private static func defaultExploreChips(scope: ResourceScope) -> [BrowseChipModel] {
        let entries: [(String, String)] = [
            ("新发行", "FEmusic_new_releases"),
            ("排行榜", "FEmusic_charts"),
            ("心情与流派", "FEmusic_moods_and_genres"),
            ("播客", "FEmusic_podcasts")
        ]
        let deselect = BrowseRoute(providerID: .youtubeMusic, scope: scope, kind: .tab(id: "explore"))
        return entries.map { title, browseID in
            BrowseChipModel(
                id: "explore:\(browseID)",
                title: title,
                isSelected: false,
                route: BrowseRoute(providerID: .youtubeMusic, scope: scope, kind: .chip(tabID: "explore", browseID: browseID, params: nil, title: title)),
                deselectRoute: deselect
            )
        }
    }

    private static func defaultLibraryChips(scope: ResourceScope) -> [BrowseChipModel] {
        let entries: [(String, String)] = [
            ("喜欢的音乐", "VLLM"),
            ("歌单", "FEmusic_liked_playlists"),
            ("歌曲", "FEmusic_liked_videos"),
            ("专辑", "FEmusic_liked_albums"),
            ("艺人", "FEmusic_library_corpus_track_artists"),
            ("订阅", "FEmusic_library_corpus_artists"),
            ("播放历史", "FEmusic_history")
        ]
        let deselect = BrowseRoute(providerID: .youtubeMusic, scope: scope, kind: .tab(id: "library"))
        return entries.map { title, browseID in
            BrowseChipModel(
                id: "library:\(browseID)",
                title: title,
                isSelected: false,
                route: BrowseRoute(providerID: .youtubeMusic, scope: scope, kind: .chip(tabID: "library", browseID: browseID, params: nil, title: title)),
                deselectRoute: deselect
            )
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

    public func fetchNextBrowsePage(cursor: PageCursor, session: SessionContext?) async throws -> BrowsePageModel {
        guard cursor.providerID == .youtubeMusic else {
            throw CoreError.invalidCursor
        }
        guard let client = innerTubeClient else {
            throw CoreError.engineUnavailable("YouTube Music 数据客户端尚未初始化")
        }
        let data = try await client.browseContinuation(cursor.opaqueToken)
        let dummyRoute = BrowseRoute(providerID: .youtubeMusic, scope: cursor.scope, kind: .section(id: cursor.routeFingerprint, title: nil))
        return YouTubeMusicInnerTubeParser.parseBrowsePage(
            data: data,
            route: dummyRoute,
            scope: cursor.scope,
            routeFingerprint: cursor.routeFingerprint,
            fallbackSectionTitle: ""
        )
    }

    public func fetchSectionPage(cursor: PageCursor, session: SessionContext?) async throws -> BrowseSectionModel {
        guard cursor.providerID == .youtubeMusic else {
            throw CoreError.invalidCursor
        }
        guard let client = innerTubeClient else {
            throw CoreError.engineUnavailable("YouTube Music 数据客户端尚未初始化")
        }

        if cursor.routeFingerprint.hasPrefix("search") {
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
