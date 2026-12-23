import Foundation

// MARK: - PageCursor

/// Opaque pagination cursor owned and interpreted exclusively by the originating adapter.
/// Bound to provider, scope, and route fingerprint to prevent cross-platform/account/query reuse.
public struct PageCursor: Sendable, Hashable, Codable {
    public let opaqueToken: String
    public let providerID: ProviderID
    public let scope: ResourceScope
    public let routeFingerprint: String

    public init(
        opaqueToken: String,
        providerID: ProviderID,
        scope: ResourceScope,
        routeFingerprint: String
    ) {
        self.opaqueToken = opaqueToken
        self.providerID = providerID
        self.scope = scope
        self.routeFingerprint = routeFingerprint
    }

    public func matches(
        providerID: ProviderID,
        scope: ResourceScope,
        routeFingerprint: String
    ) -> Bool {
        self.providerID == providerID &&
        self.scope == scope &&
        self.routeFingerprint == routeFingerprint &&
        !opaqueToken.isEmpty
    }
}

// MARK: - Page

public struct Page<Element: Sendable>: Sendable {
    public let items: [Element]
    public let next: PageCursor?
    public let totalCount: Int?

    public init(items: [Element], next: PageCursor? = nil, totalCount: Int? = nil) {
        self.items = items
        self.next = next
        self.totalCount = totalCount
    }
}

// MARK: - CollectionTrackPage

public struct CollectionTrackPage: Sendable {
    public let tracks: [MusicTrack]
    public let nextCursor: PageCursor?
    public let totalCount: Int?

    public init(tracks: [MusicTrack], nextCursor: PageCursor? = nil, totalCount: Int? = nil) {
        self.tracks = tracks
        self.nextCursor = nextCursor
        self.totalCount = totalCount
    }
}

// MARK: - BrowseRoute & Generic Presentation Models

public struct BrowseTabDescriptor: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let symbolName: String

    public init(id: String, title: String, symbolName: String) {
        self.id = id
        self.title = title
        self.symbolName = symbolName
    }
}

public struct BrowseRoute: Sendable, Hashable, Codable {
    public enum Kind: Sendable, Hashable, Codable {
        case tab(id: String)
        case chip(tabID: String, browseID: String, params: String?, title: String)
        case chartCountry(tabID: String, browseID: String, countryCode: String, title: String)
        case browseTarget(browseID: String, params: String?, title: String)
        case section(id: String, title: String?)
        case search(query: String, scope: String?, params: String? = nil)
        case detail(ResourceIdentity)
    }

    public let providerID: ProviderID
    public let scope: ResourceScope
    public let kind: Kind

    public init(providerID: ProviderID, scope: ResourceScope, kind: Kind) {
        self.providerID = providerID
        self.scope = scope
        self.kind = kind
    }
}

public struct BrowseChipModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let isSelected: Bool
    public let route: BrowseRoute
    public let deselectRoute: BrowseRoute?

    public init(
        id: String,
        title: String,
        isSelected: Bool = false,
        route: BrowseRoute,
        deselectRoute: BrowseRoute? = nil
    ) {
        self.id = id
        self.title = title
        self.isSelected = isSelected
        self.route = route
        self.deselectRoute = deselectRoute
    }
}

public enum BrowseSectionAction: Sendable, Hashable, Codable {
    case browseMore(title: String, route: BrowseRoute)
    case playAll(title: String, playlistID: String?, videoID: String?, params: String?)
}

public struct MediaCardModel: Sendable, Hashable, Identifiable {
    public let id: String
    public let identity: ResourceIdentity
    public let title: String
    public let subtitle: String
    public let artworkURL: URL?
    public let isExplicit: Bool
    public let track: MusicTrack?
    public let stationKind: StationKind?

    public init(
        identity: ResourceIdentity,
        title: String,
        subtitle: String,
        artworkURL: URL? = nil,
        isExplicit: Bool = false,
        track: MusicTrack? = nil,
        stationKind: StationKind? = nil
    ) {
        self.id = identity.scopedKey
        self.identity = identity
        self.title = title
        self.subtitle = subtitle
        self.artworkURL = artworkURL
        self.isExplicit = isExplicit
        self.track = track
        self.stationKind = stationKind
    }
}

public struct BrowseSectionModel: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let items: [MediaCardModel]
    public let nextCursor: PageCursor?
    public let action: BrowseSectionAction?
    public let groupID: String?
    public let groupTitle: String?
    public let lazyRoute: BrowseRoute?

    public init(
        id: String,
        title: String,
        items: [MediaCardModel],
        nextCursor: PageCursor? = nil,
        action: BrowseSectionAction? = nil,
        groupID: String? = nil,
        groupTitle: String? = nil,
        lazyRoute: BrowseRoute? = nil
    ) {
        self.id = id
        self.title = title
        self.items = items
        self.nextCursor = nextCursor
        self.action = action
        self.groupID = groupID
        self.groupTitle = groupTitle
        self.lazyRoute = lazyRoute
    }
}

public struct BrowseFilterOption: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let isSelected: Bool
    public let route: BrowseRoute

    public init(id: String, title: String, isSelected: Bool = false, route: BrowseRoute) {
        self.id = id
        self.title = title
        self.isSelected = isSelected
        self.route = route
    }
}

public struct BrowseFilterMenuModel: Sendable, Hashable, Codable {
    public let title: String
    public let options: [BrowseFilterOption]

    public init(title: String, options: [BrowseFilterOption]) {
        self.title = title
        self.options = options
    }
}

public struct SearchTopResultAction: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let symbolName: String
    public let playlistID: String?
    public let videoID: String?
    public let params: String?
    public let browseID: String?
    public let isShuffle: Bool

    public init(
        id: String,
        title: String,
        symbolName: String,
        playlistID: String? = nil,
        videoID: String? = nil,
        params: String? = nil,
        browseID: String? = nil,
        isShuffle: Bool = false
    ) {
        self.id = id
        self.title = title
        self.symbolName = symbolName
        self.playlistID = playlistID
        self.videoID = videoID
        self.params = params
        self.browseID = browseID
        self.isShuffle = isShuffle
    }
}

public struct SearchTopResultModel: Sendable, Hashable {
    public let card: MediaCardModel
    public let actions: [SearchTopResultAction]
    public let relatedItems: [MediaCardModel]

    public init(
        card: MediaCardModel,
        actions: [SearchTopResultAction] = [],
        relatedItems: [MediaCardModel] = []
    ) {
        self.card = card
        self.actions = actions
        self.relatedItems = relatedItems
    }
}

public struct BrowsePageModel: Sendable {
    public let route: BrowseRoute
    public let title: String
    public let sections: [BrowseSectionModel]
    public let chips: [BrowseChipModel]
    public let nextPageCursor: PageCursor?
    public let filterMenu: BrowseFilterMenuModel?
    public let sidebarFilterMenus: [BrowseFilterMenuModel]
    public let topResult: SearchTopResultModel?

    public init(
        route: BrowseRoute,
        title: String,
        sections: [BrowseSectionModel],
        chips: [BrowseChipModel] = [],
        nextPageCursor: PageCursor? = nil,
        filterMenu: BrowseFilterMenuModel? = nil,
        sidebarFilterMenus: [BrowseFilterMenuModel] = [],
        topResult: SearchTopResultModel? = nil
    ) {
        self.route = route
        self.title = title
        self.sections = sections
        self.chips = chips
        self.nextPageCursor = nextPageCursor
        self.filterMenu = filterMenu
        self.sidebarFilterMenus = sidebarFilterMenus
        self.topResult = topResult
    }
}
