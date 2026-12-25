import Foundation
import Domain
import Infrastructure

// MARK: - NetEaseMusicMutationProvider

/// Dedicated mutation provider for NetEase Cloud Music favorites, collections, and artist follows.
/// Separated from `NetEaseMusicAdapter` to keep read-only browsing and write mutations cleanly isolated.
public actor NetEaseMusicMutationProvider: MediaResourceMutationProvider {
    private let webClient: NetEaseMusicWebClient

    public init(webClient: NetEaseMusicWebClient) {
        self.webClient = webClient
    }

    public func mediaActionCapabilities(for resource: MediaResourceReference) async -> MediaActionCapabilities {
        let isAuth = await webClient.hasAuthenticatedSession()
        let supportsFavorite = Self.supportsFavoriteAction(for: resource)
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
            case .playlist:
                if Self.supportsFavoriteAction(for: r) {
                    playlistRefs.append(r)
                }
            case .artist:
                artistRefs.append(r)
            case .station:
                break
            }
        }

        let songIDs = songRefs.map { $0.catalogID ?? $0.canonicalID }
        let albumIDs = albumRefs.map { $0.catalogID ?? $0.canonicalID }
        let playlistIDs = playlistRefs.map { $0.catalogID ?? $0.canonicalID }
        let artistIDs = artistRefs.map { $0.catalogID ?? $0.canonicalID }

        async let songStatusesTask: [String: Bool]? = songIDs.isEmpty
            ? nil
            : (try? await webClient.querySongFavoriteStatuses(songIDs: songIDs))
        async let albumStatusesTask: [String: Bool]? = albumIDs.isEmpty
            ? nil
            : (try? await webClient.queryAlbumFavoriteStatuses(albumIDs: albumIDs))
        async let playlistStatusesTask: [String: Bool]? = playlistIDs.isEmpty
            ? nil
            : (try? await webClient.queryPlaylistFavoriteStatuses(playlistIDs: playlistIDs))
        async let artistStatusesTask: [String: Bool]? = artistIDs.isEmpty
            ? nil
            : (try? await webClient.queryArtistFollowStatuses(artistIDs: artistIDs))

        let (songStatuses, albumStatuses, playlistStatuses, artistStatuses) = await (
            songStatusesTask,
            albumStatusesTask,
            playlistStatusesTask,
            artistStatusesTask
        )

        var result: [String: MediaResourceState] = [:]
        Self.mergeFavoriteStatuses(songStatuses, for: songRefs, into: &result)
        Self.mergeFavoriteStatuses(albumStatuses, for: albumRefs, into: &result)
        Self.mergeFavoriteStatuses(playlistStatuses, for: playlistRefs, into: &result)
        Self.mergeFavoriteStatuses(artistStatuses, for: artistRefs, into: &result)
        return result
    }

    public func addToLibrary(_ resource: MediaResourceReference) async throws -> MediaMutationReceipt {
        throw MediaActionError.unsupportedCapability("网易云音乐请使用喜欢、收藏或关注操作")
    }

    public func removeFromLibrary(_ resource: MediaResourceReference) async throws -> MediaMutationReceipt {
        throw MediaActionError.unsupportedCapability("网易云音乐请使用取消喜欢、取消收藏或取消关注操作")
    }

    public func setFavorite(_ resource: MediaResourceReference, enabled: Bool) async throws -> MediaMutationReceipt {
        let id = resource.catalogID ?? resource.canonicalID
        switch resource.kind {
        case .song, .queueEntry:
            try await webClient.setSongFavorite(songID: id, enabled: enabled)
            return MediaMutationReceipt(
                state: MediaResourceState(libraryMembership: .unknown, favorite: .known(enabled)),
                message: enabled ? "已添加到我喜欢的音乐：\(resource.title)" : "已取消喜欢：\(resource.title)"
            )
        case .album:
            try await webClient.setAlbumFavorite(albumID: id, enabled: enabled)
            return MediaMutationReceipt(
                state: MediaResourceState(libraryMembership: .unknown, favorite: .known(enabled)),
                message: enabled ? "已收藏专辑：\(resource.title)" : "已取消收藏专辑：\(resource.title)"
            )
        case .playlist:
            guard Self.supportsFavoriteAction(for: resource) else {
                throw MediaActionError.unsupportedCapability("该歌单不支持收藏操作")
            }
            try await webClient.setPlaylistFavorite(playlistID: id, enabled: enabled)
            return MediaMutationReceipt(
                state: MediaResourceState(libraryMembership: .unknown, favorite: .known(enabled)),
                message: enabled ? "已收藏歌单：\(resource.title)" : "已取消收藏歌单：\(resource.title)"
            )
        case .artist:
            try await webClient.setArtistFollow(artistID: id, enabled: enabled)
            return MediaMutationReceipt(
                state: MediaResourceState(libraryMembership: .unknown, favorite: .known(enabled)),
                message: enabled ? "已关注歌手：\(resource.title)" : "已取消关注歌手：\(resource.title)"
            )
        case .station:
            throw MediaActionError.unsupportedCapability("播客与电台不支持收藏操作")
        }
    }

    // MARK: - Helpers

    private static func supportsFavoriteAction(for resource: MediaResourceReference) -> Bool {
        switch resource.kind {
        case .song, .queueEntry, .album, .artist:
            return true
        case .playlist(let ownership):
            let id = resource.catalogID ?? resource.canonicalID
            return ownership != .personal && id != "netease_fm" && !id.hasPrefix("netease_djradio:")
        case .station:
            return false
        }
    }

    private static func mergeFavoriteStatuses(
        _ statuses: [String: Bool]?,
        for refs: [MediaResourceReference],
        into result: inout [String: MediaResourceState]
    ) {
        guard let statuses else { return }
        for r in refs {
            let id = r.catalogID ?? r.canonicalID
            if let fav = statuses[id] {
                result[r.normalizedKey] = MediaResourceState(libraryMembership: .unknown, favorite: .known(fav))
            }
        }
    }
}
