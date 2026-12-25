import Foundation
import Domain

// MARK: - NetEaseMusicParser + Mine (我的音乐)

extension NetEaseMusicParser {

    public struct UserPlaylistsBundle: Sendable {
        public let likedPlaylistID: String?
        public let createdPlaylists: [MediaCardModel]
        public let collectedPlaylists: [MediaCardModel]
    }

    /// Splits `/weapi/user/playlist` into the user's "我喜欢的音乐" playlist ID,
    /// created playlists (`创建的歌单`), and collected playlists (`收藏的歌单`).
    public static func parseUserPlaylists(
        _ data: Data,
        currentUserID: String,
        scope: ResourceScope
    ) -> UserPlaylistsBundle {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["playlist"] as? [[String: Any]] else {
            return UserPlaylistsBundle(likedPlaylistID: nil, createdPlaylists: [], collectedPlaylists: [])
        }

        var likedPlaylistID: String?
        var created: [MediaCardModel] = []
        var collected: [MediaCardModel] = []

        for item in list {
            let pid = stringValue(item["id"])
            guard !pid.isEmpty else { continue }
            let specialType = intValue(item["specialType"])
            let subscribed = (item["subscribed"] as? Bool) ?? false
            let creatorID = stringValue((item["creator"] as? [String: Any])?["userId"])
            let isOwnedByCurrentUser = !subscribed && (creatorID.isEmpty || creatorID == currentUserID)

            if specialType == 5 && isOwnedByCurrentUser {
                if likedPlaylistID == nil {
                    likedPlaylistID = pid
                }
                continue
            }

            guard let card = parseUserPlaylistCard(from: item, scope: scope) else { continue }
            if isOwnedByCurrentUser {
                created.append(card)
            } else {
                collected.append(card)
            }
        }

        return UserPlaylistsBundle(
            likedPlaylistID: likedPlaylistID,
            createdPlaylists: created,
            collectedPlaylists: collected
        )
    }

    private static func parseUserPlaylistCard(from dict: [String: Any], scope: ResourceScope) -> MediaCardModel? {
        let id = stringValue(dict["id"])
        let name = stringValue(dict["name"])
        guard !id.isEmpty, !name.isEmpty else { return nil }

        let trackCount = intValue(dict["trackCount"])
        let playCount = int64Value(dict["playCount"])
        let subtitle: String
        if trackCount > 0 {
            subtitle = "\(trackCount) 首歌曲"
        } else if playCount > 0 {
            subtitle = formatPlayCount(playCount)
        } else {
            subtitle = "歌单"
        }

        let coverURL = normalizeHTTPSURL(
            (dict["coverImgUrl"] as? String)
                ?? (dict["picUrl"] as? String)
        )

        return MediaCardModel(
            identity: ResourceIdentity(
                providerID: .neteaseMusic,
                kind: .playlist,
                opaqueID: id,
                scope: scope
            ),
            title: name,
            subtitle: subtitle,
            artworkURL: coverURL,
            track: nil
        )
    }

    /// Parses `/weapi/song/like/get` into an array of liked song ID strings.
    public static func parseLikedSongIDs(_ data: Data) -> [String] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawIDs = root["ids"] as? [Any] else {
            return []
        }
        return rawIDs.compactMap { raw in
            let s = stringValue(raw)
            return s.isEmpty ? nil : s
        }
    }

    /// Builds a mine playlist tracks section (used for both "我喜欢的音乐" and each playlist under "创建的歌单").
    public static func buildMinePlaylistTracksSection(
        sectionID: String,
        title: String,
        tracks: [MusicTrack],
        nextOffset: Int?,
        playlistID: String?,
        cursorPrefix: String,
        groupID: String? = nil,
        groupTitle: String? = nil,
        scope: ResourceScope
    ) -> BrowseSectionModel {
        let items: [MediaCardModel] = tracks.map { track in
            MediaCardModel(
                identity: ResourceIdentity(
                    providerID: .neteaseMusic,
                    kind: .song,
                    opaqueID: track.id,
                    scope: scope
                ),
                title: track.title,
                subtitle: track.artistName,
                artworkURL: track.artworkURL,
                track: track
            )
        }
        let cursor: PageCursor?
        if let nextOffset, let playlistID, !playlistID.isEmpty {
            cursor = PageCursor(
                opaqueToken: "\(cursorPrefix):\(playlistID):\(nextOffset)",
                providerID: .neteaseMusic,
                scope: scope,
                routeFingerprint: "mine:\(sectionID)"
            )
        } else {
            cursor = nil
        }
        return BrowseSectionModel(
            id: sectionID,
            title: title,
            items: items,
            nextCursor: cursor,
            groupID: groupID,
            groupTitle: groupTitle
        )
    }

    /// Builds the "我喜欢的音乐" section from a page of tracks.
    public static func buildMineLikedSongsSection(
        tracks: [MusicTrack],
        nextOffset: Int?,
        playlistID: String?,
        scope: ResourceScope
    ) -> BrowseSectionModel {
        buildMinePlaylistTracksSection(
            sectionID: "netease_mine_songs",
            title: "我喜欢的音乐",
            tracks: tracks,
            nextOffset: nextOffset,
            playlistID: playlistID,
            cursorPrefix: "netease_mine_songs",
            scope: scope
        )
    }

    /// Parses `/weapi/artist/sublist` into the "我的歌手" section with pagination cursor.
    public static func parseFollowedArtistsSection(
        _ data: Data,
        offset: Int,
        scope: ResourceScope
    ) -> BrowseSectionModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else {
            return BrowseSectionModel(id: "netease_mine_artists", title: "我的歌手", items: [])
        }

        let items: [MediaCardModel] = list.compactMap { dict in
            let id = stringValue(dict["id"])
            let name = stringValue(dict["name"])
            guard !id.isEmpty, !name.isEmpty else { return nil }
            let albumSize = intValue(dict["albumSize"])
            let mvSize = intValue(dict["mvSize"])
            var stats: [String] = []
            if albumSize > 0 { stats.append("\(albumSize)张专辑") }
            if mvSize > 0 { stats.append("\(mvSize)个MV") }
            let subtitle = stats.isEmpty ? "歌手" : stats.joined(separator: " · ")
            let picURL = normalizeHTTPSURL(
                (dict["picUrl"] as? String)
                    ?? (dict["img1v1Url"] as? String)
            )
            return MediaCardModel(
                identity: ResourceIdentity(
                    providerID: .neteaseMusic,
                    kind: .artist,
                    opaqueID: id,
                    scope: scope
                ),
                title: name,
                subtitle: subtitle,
                artworkURL: picURL,
                track: nil
            )
        }

        let hasMore = (root["hasMore"] as? Bool) ?? false
        let nextCursor: PageCursor? = (hasMore && !items.isEmpty)
            ? PageCursor(
                opaqueToken: "netease_mine_artists:\(offset + items.count)",
                providerID: .neteaseMusic,
                scope: scope,
                routeFingerprint: "mine:artists"
            )
            : nil

        return BrowseSectionModel(
            id: "netease_mine_artists",
            title: "我的歌手",
            items: items,
            nextCursor: nextCursor
        )
    }

    /// Parses `/weapi/album/sublist` into the "收藏的专辑" section with pagination cursor.
    public static func parseCollectedAlbumsSection(
        _ data: Data,
        offset: Int,
        scope: ResourceScope
    ) -> BrowseSectionModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else {
            return BrowseSectionModel(id: "netease_mine_albums", title: "收藏的专辑", items: [])
        }

        let items = list.compactMap { parseAlbumCard(from: $0, scope: scope) }
        let hasMore = (root["hasMore"] as? Bool) ?? false
        let nextCursor: PageCursor? = (hasMore && !items.isEmpty)
            ? PageCursor(
                opaqueToken: "netease_mine_albums:\(offset + items.count)",
                providerID: .neteaseMusic,
                scope: scope,
                routeFingerprint: "mine:albums"
            )
            : nil

        return BrowseSectionModel(
            id: "netease_mine_albums",
            title: "收藏的专辑",
            items: items,
            nextCursor: nextCursor
        )
    }
}
