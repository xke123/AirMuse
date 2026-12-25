import Foundation
import Domain

// MARK: - NetEaseCursorToken

/// Strongly-typed pagination cursor tokens for NetEase Cloud Music sections.
/// Centralizes encoding and parsing to avoid fragile stringly-typed prefix matching across files.
public enum NetEaseCursorToken: Sendable, Equatable {
    case search(searchType: Int, offset: Int, query: String)
    case mineSongs(playlistID: String, offset: Int)
    case mineCreatedPlaylistPage(playlistID: String, offset: Int)
    case mineCollectedPlaylistPage(playlistID: String, offset: Int)
    case mineArtists(offset: Int)
    case mineAlbums(offset: Int)
    case homePlaylists(category: String, offset: Int)
    case plazaCategory(category: String, offset: Int)
    case newAlbums(area: String, offset: Int)
    case artistCategory(key: String, offset: Int)
    case podcastPrograms(subKey: String, offset: Int)
    case podcastCategory(cateID: Int, offset: Int)

    public var rawValue: String {
        switch self {
        case .search(let searchType, let offset, let query):
            return "netease_search:\(searchType):\(offset):\(query)"
        case .mineSongs(let playlistID, let offset):
            return "netease_mine_songs:\(playlistID):\(offset)"
        case .mineCreatedPlaylistPage(let playlistID, let offset):
            return "netease_mine_pl_page:\(playlistID):\(offset)"
        case .mineCollectedPlaylistPage(let playlistID, let offset):
            return "netease_mine_col_pl_page:\(playlistID):\(offset)"
        case .mineArtists(let offset):
            return "netease_mine_artists:\(offset)"
        case .mineAlbums(let offset):
            return "netease_mine_albums:\(offset)"
        case .homePlaylists(let category, let offset):
            return "netease_home_pl:\(offset):\(category)"
        case .plazaCategory(let category, let offset):
            return "netease_pl_cat:\(offset):\(category)"
        case .newAlbums(let area, let offset):
            return "netease_new_album:\(area):\(offset)"
        case .artistCategory(let key, let offset):
            return "netease_artist_cat:\(offset):\(key)"
        case .podcastPrograms(let subKey, let offset):
            return "netease_podcast:\(subKey):\(offset)"
        case .podcastCategory(let cateID, let offset):
            return "netease_podcast_cat:\(cateID):\(offset)"
        }
    }

    public init?(rawToken: String) {
        if rawToken.hasPrefix("netease_search:") {
            let rest = String(rawToken.dropFirst("netease_search:".count))
            let parts = rest.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3,
                  let searchType = Int(parts[0]),
                  let offset = Int(parts[1]) else {
                return nil
            }
            self = .search(searchType: searchType, offset: offset, query: String(parts[2]))
            return
        }

        if rawToken.hasPrefix("netease_mine_songs:") {
            let rest = String(rawToken.dropFirst("netease_mine_songs:".count))
            let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let offset = Int(parts[1]) else { return nil }
            self = .mineSongs(playlistID: String(parts[0]), offset: offset)
            return
        }

        if rawToken.hasPrefix("netease_mine_pl_page:") {
            let rest = String(rawToken.dropFirst("netease_mine_pl_page:".count))
            let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let offset = Int(parts[1]) else { return nil }
            self = .mineCreatedPlaylistPage(playlistID: String(parts[0]), offset: offset)
            return
        }

        if rawToken.hasPrefix("netease_mine_col_pl_page:") {
            let rest = String(rawToken.dropFirst("netease_mine_col_pl_page:".count))
            let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let offset = Int(parts[1]) else { return nil }
            self = .mineCollectedPlaylistPage(playlistID: String(parts[0]), offset: offset)
            return
        }

        if rawToken.hasPrefix("netease_mine_artists:"),
           let offset = Int(rawToken.dropFirst("netease_mine_artists:".count)) {
            self = .mineArtists(offset: offset)
            return
        }

        if rawToken.hasPrefix("netease_mine_albums:"),
           let offset = Int(rawToken.dropFirst("netease_mine_albums:".count)) {
            self = .mineAlbums(offset: offset)
            return
        }

        if rawToken.hasPrefix("netease_home_pl:") {
            let rest = String(rawToken.dropFirst("netease_home_pl:".count))
            let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let offset = Int(parts[0]) else { return nil }
            self = .homePlaylists(category: String(parts[1]), offset: offset)
            return
        }

        if rawToken.hasPrefix("netease_pl_cat:") {
            let rest = String(rawToken.dropFirst("netease_pl_cat:".count))
            let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let offset = Int(parts[0]) else { return nil }
            self = .plazaCategory(category: String(parts[1]), offset: offset)
            return
        }

        if rawToken.hasPrefix("netease_new_album:") {
            let rest = String(rawToken.dropFirst("netease_new_album:".count))
            let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let offset = Int(parts[1]) else { return nil }
            self = .newAlbums(area: String(parts[0]), offset: offset)
            return
        }

        if rawToken.hasPrefix("netease_artist_cat:") {
            let rest = String(rawToken.dropFirst("netease_artist_cat:".count))
            let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let offset = Int(parts[0]) else { return nil }
            self = .artistCategory(key: String(parts[1]), offset: offset)
            return
        }

        if rawToken.hasPrefix("netease_podcast:") {
            let rest = String(rawToken.dropFirst("netease_podcast:".count))
            let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let offset = Int(parts[1]) else { return nil }
            self = .podcastPrograms(subKey: String(parts[0]), offset: offset)
            return
        }

        if rawToken.hasPrefix("netease_podcast_cat:") {
            let rest = String(rawToken.dropFirst("netease_podcast_cat:".count))
            let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let cateID = Int(parts[0]), let offset = Int(parts[1]) else {
                return nil
            }
            self = .podcastCategory(cateID: cateID, offset: offset)
            return
        }

        return nil
    }

    public func makePageCursor(scope: ResourceScope, routeFingerprint: String) -> PageCursor {
        PageCursor(
            opaqueToken: rawValue,
            providerID: .neteaseMusic,
            scope: scope,
            routeFingerprint: routeFingerprint
        )
    }
}

// MARK: - NetEaseSectionRouteID

/// Strongly-typed section route identifiers for lazy-loaded NetEase Cloud Music sidebar items.
public enum NetEaseSectionRouteID: Sendable, Equatable {
    case homePlaylist(category: String)
    case homePersonal(subKey: String)
    case plazaCategory(category: String)
    case podcastCategory(cateID: Int)
    case podcastSection(subKey: String)
    case mineSongs
    case mineArtists
    case mineAlbums
    case mineCreatedPlaylist(playlistID: String)
    case mineCollectedPlaylist(playlistID: String)
    case toplist(playlistID: String)
    case artistCategory(key: String)
    case newAlbum(areaCode: String)
    case hotSearch

    public var rawValue: String {
        switch self {
        case .homePlaylist(let category): return "netease_home_pl:\(category)"
        case .homePersonal(let subKey): return "netease_home_personal:\(subKey)"
        case .plazaCategory(let category): return "netease_pl_cat:\(category)"
        case .podcastCategory(let cateID): return "netease_podcast_cat:\(cateID)"
        case .podcastSection(let subKey): return "netease_podcast:\(subKey)"
        case .mineSongs: return "netease_mine:songs"
        case .mineArtists: return "netease_mine:artists"
        case .mineAlbums: return "netease_mine:albums"
        case .mineCreatedPlaylist(let playlistID): return "netease_mine_pl:\(playlistID)"
        case .mineCollectedPlaylist(let playlistID): return "netease_mine_col_pl:\(playlistID)"
        case .toplist(let playlistID): return "netease_toplist:\(playlistID)"
        case .artistCategory(let key): return "netease_artist_cat:\(key)"
        case .newAlbum(let areaCode): return "netease_new_album:\(areaCode)"
        case .hotSearch: return "netease_hot_search"
        }
    }

    public init?(rawID: String) {
        if rawID == "netease_mine:songs" {
            self = .mineSongs
            return
        }
        if rawID == "netease_mine:artists" {
            self = .mineArtists
            return
        }
        if rawID == "netease_mine:albums" {
            self = .mineAlbums
            return
        }
        if rawID == "netease_hot_search" {
            self = .hotSearch
            return
        }
        if rawID.hasPrefix("netease_home_pl:") {
            self = .homePlaylist(category: String(rawID.dropFirst("netease_home_pl:".count)))
            return
        }
        if rawID.hasPrefix("netease_home_personal:") {
            self = .homePersonal(subKey: String(rawID.dropFirst("netease_home_personal:".count)))
            return
        }
        if rawID.hasPrefix("netease_pl_cat:") {
            self = .plazaCategory(category: String(rawID.dropFirst("netease_pl_cat:".count)))
            return
        }
        if rawID.hasPrefix("netease_podcast_cat:"),
           let cateID = Int(rawID.dropFirst("netease_podcast_cat:".count)) {
            self = .podcastCategory(cateID: cateID)
            return
        }
        if rawID.hasPrefix("netease_podcast:") {
            self = .podcastSection(subKey: String(rawID.dropFirst("netease_podcast:".count)))
            return
        }
        if rawID.hasPrefix("netease_mine_pl:") {
            self = .mineCreatedPlaylist(playlistID: String(rawID.dropFirst("netease_mine_pl:".count)))
            return
        }
        if rawID.hasPrefix("netease_mine_col_pl:") {
            self = .mineCollectedPlaylist(playlistID: String(rawID.dropFirst("netease_mine_col_pl:".count)))
            return
        }
        if rawID.hasPrefix("netease_toplist:") {
            self = .toplist(playlistID: String(rawID.dropFirst("netease_toplist:".count)))
            return
        }
        if rawID.hasPrefix("netease_artist_cat:") {
            self = .artistCategory(key: String(rawID.dropFirst("netease_artist_cat:".count)))
            return
        }
        if rawID.hasPrefix("netease_new_album:") {
            self = .newAlbum(areaCode: String(rawID.dropFirst("netease_new_album:".count)))
            return
        }
        return nil
    }

    public func makeBrowseRoute(scope: ResourceScope, title: String) -> BrowseRoute {
        BrowseRoute(
            providerID: .neteaseMusic,
            scope: scope,
            kind: .section(id: rawValue, title: title)
        )
    }
}
