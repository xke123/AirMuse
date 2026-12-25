import Foundation
import Domain
import Infrastructure

// MARK: - NetEaseMusicWebClient + Mutations & Favorite Status

extension NetEaseMusicWebClient {

    // MARK: - Response Verification

    @discardableResult
    static func verifyWeapiMutationResponse(
        _ data: Data,
        fallbackMessage: String
    ) throws -> [String: Any] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MediaActionError.serverError("\(fallbackMessage)：响应格式无效")
        }
        if let code = root["code"] as? Int, code != 200 {
            if code == 301 || code == 401 {
                throw CoreError.userCredentialInvalid
            }
            let serverMsg = (root["message"] as? String)
                ?? (root["msg"] as? String)
                ?? ""
            let detail = serverMsg.isEmpty ? "\(fallbackMessage) (错误码 \(code))" : serverMsg
            throw MediaActionError.serverError(detail)
        }
        return root
    }

    private static func extractStringID(_ raw: Any?) -> String? {
        if let intID = raw as? Int64 {
            return String(intID)
        }
        if let intID = raw as? Int {
            return String(intID)
        }
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    // MARK: - Song Like / Unlike (红心喜欢)

    public func querySongFavoriteStatuses(songIDs: [String]) async throws -> [String: Bool] {
        guard !songIDs.isEmpty else { return [:] }
        guard await hasAuthenticatedSession() else {
            throw CoreError.userCredentialInvalid
        }
        if !isCacheFresh(likedSongsCacheFetchedAt, ttl: userCollectionCacheTTL) {
            let userID = try await resolveCurrentUserID()
            let data = try await fetchLikedSongIDsData(userID: userID)
            let ids = NetEaseMusicParser.parseLikedSongIDs(data)
            cachedLikedSongIDs = Set(ids)
            likedSongsCacheFetchedAt = Date()
        }
        var result: [String: Bool] = [:]
        for id in songIDs {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            result[id] = cachedLikedSongIDs.contains(trimmed)
        }
        return result
    }

    public func setSongFavorite(songID: String, enabled: Bool) async throws {
        guard await hasAuthenticatedSession() else {
            throw CoreError.userCredentialInvalid
        }
        let trimmed = songID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Int64(trimmed) != nil else {
            throw MediaActionError.serverError("无效的网易云歌曲 ID")
        }

        let payload: [String: Any] = [
            "alg": "itembased",
            "trackId": trimmed,
            "like": enabled,
            "time": 25
        ]
        let weapiData = try await postWeapi(
            weapiPath: "/weapi/radio/like",
            payload: payload,
            allowAnonymousFallback: false
        )

        do {
            try Self.verifyWeapiMutationResponse(
                weapiData,
                fallbackMessage: enabled ? "喜欢歌曲失败" : "取消喜欢歌曲失败"
            )
        } catch let err as MediaActionError {
            // Fallback to eapi endpoint if weapi returns a server risk/range error (e.g., code 524 on >32-bit IDs)
            if let eapiData = try? await postEapi(
                apiPath: "/api/radio/like",
                payload: payload,
                allowAnonymousFallback: false
            ), (try? Self.verifyWeapiMutationResponse(
                eapiData,
                fallbackMessage: enabled ? "喜欢歌曲失败" : "取消喜欢歌曲失败"
            )) != nil {
                // eapi fallback succeeded
            } else {
                throw err
            }
        }

        if enabled {
            cachedLikedSongIDs.insert(trimmed)
        } else {
            cachedLikedSongIDs.remove(trimmed)
        }
        invalidatePlaylistDetailCache()
    }

    // MARK: - Album Collect / Uncollect (收藏专辑)

    public func fetchCollectedAlbumsData(
        offset: Int = 0,
        limit: Int = 100
    ) async throws -> Data {
        guard await hasAuthenticatedSession() else {
            throw CoreError.userCredentialInvalid
        }
        let payload: [String: Any] = [
            "limit": limit,
            "offset": offset,
            "total": true
        ]
        return try await postWeapi(
            weapiPath: "/weapi/album/sublist",
            payload: payload,
            allowAnonymousFallback: false
        )
    }

    public func queryAlbumFavoriteStatuses(albumIDs: [String]) async throws -> [String: Bool] {
        guard !albumIDs.isEmpty else { return [:] }
        guard await hasAuthenticatedSession() else {
            throw CoreError.userCredentialInvalid
        }
        if !isCacheFresh(collectedAlbumsCacheFetchedAt, ttl: userCollectionCacheTTL) {
            var collected: Set<String> = []
            var offset = 0
            let pageSize = 100
            for _ in 0..<10 {
                let data = try await fetchCollectedAlbumsData(offset: offset, limit: pageSize)
                guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let list = root["data"] as? [[String: Any]] else {
                    break
                }
                for item in list {
                    if let id = Self.extractStringID(item["id"]) {
                        collected.insert(id)
                    }
                }
                let hasMore = (root["hasMore"] as? Bool) ?? false
                if !hasMore || list.count < pageSize {
                    break
                }
                offset += list.count
            }
            cachedCollectedAlbumIDs = collected
            collectedAlbumsCacheFetchedAt = Date()
        }
        var result: [String: Bool] = [:]
        for id in albumIDs {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            result[id] = cachedCollectedAlbumIDs.contains(trimmed)
        }
        return result
    }

    public func setAlbumFavorite(albumID: String, enabled: Bool) async throws {
        guard await hasAuthenticatedSession() else {
            throw CoreError.userCredentialInvalid
        }
        let trimmed = albumID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Int64(trimmed) != nil else {
            throw MediaActionError.serverError("无效的网易云专辑 ID")
        }
        let path = enabled ? "/weapi/album/sub" : "/weapi/album/unsub"
        let data = try await postWeapi(
            weapiPath: path,
            payload: ["id": trimmed],
            allowAnonymousFallback: false
        )
        try Self.verifyWeapiMutationResponse(
            data,
            fallbackMessage: enabled ? "收藏专辑失败" : "取消收藏专辑失败"
        )
        if enabled {
            cachedCollectedAlbumIDs.insert(trimmed)
        } else {
            cachedCollectedAlbumIDs.remove(trimmed)
        }
    }

    // MARK: - Playlist Collect / Uncollect (收藏歌单)

    public func queryPlaylistFavoriteStatuses(playlistIDs: [String]) async throws -> [String: Bool] {
        guard !playlistIDs.isEmpty else { return [:] }
        guard await hasAuthenticatedSession() else {
            throw CoreError.userCredentialInvalid
        }
        if !isCacheFresh(collectedPlaylistsCacheFetchedAt, ttl: userCollectionCacheTTL) {
            let userID = try await resolveCurrentUserID()
            var collected: Set<String> = []
            var offset = 0
            let pageSize = 100
            for _ in 0..<5 {
                let data = try await fetchUserPlaylistsData(userID: userID, offset: offset, limit: pageSize)
                guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let list = root["playlist"] as? [[String: Any]] else {
                    break
                }
                for item in list {
                    let isSubscribed = (item["subscribed"] as? Bool) ?? false
                    let creatorID = Self.extractStringID((item["creator"] as? [String: Any])?["userId"])
                    let isOwned = (creatorID == userID)
                    if isSubscribed || !isOwned, let id = Self.extractStringID(item["id"]) {
                        collected.insert(id)
                    }
                }
                let more = (root["more"] as? Bool) ?? false
                if !more || list.count < pageSize {
                    break
                }
                offset += list.count
            }
            cachedCollectedPlaylistIDs = collected
            collectedPlaylistsCacheFetchedAt = Date()
        }
        var result: [String: Bool] = [:]
        for id in playlistIDs {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            result[id] = cachedCollectedPlaylistIDs.contains(trimmed)
        }
        return result
    }

    public func setPlaylistFavorite(playlistID: String, enabled: Bool) async throws {
        guard await hasAuthenticatedSession() else {
            throw CoreError.userCredentialInvalid
        }
        let trimmed = playlistID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Int64(trimmed) != nil else {
            throw MediaActionError.serverError("无效的网易云歌单 ID")
        }
        let path = enabled ? "/weapi/playlist/subscribe" : "/weapi/playlist/unsubscribe"
        let data = try await postWeapi(
            weapiPath: path,
            payload: ["id": trimmed],
            allowAnonymousFallback: false
        )
        try Self.verifyWeapiMutationResponse(
            data,
            fallbackMessage: enabled ? "收藏歌单失败" : "取消收藏歌单失败"
        )
        if enabled {
            cachedCollectedPlaylistIDs.insert(trimmed)
        } else {
            cachedCollectedPlaylistIDs.remove(trimmed)
        }
    }

    // MARK: - Artist Follow / Unfollow (关注歌手)

    public func queryArtistFollowStatuses(artistIDs: [String]) async throws -> [String: Bool] {
        guard !artistIDs.isEmpty else { return [:] }
        guard await hasAuthenticatedSession() else {
            throw CoreError.userCredentialInvalid
        }
        if !isCacheFresh(followedArtistsCacheFetchedAt, ttl: userCollectionCacheTTL) {
            var followed: Set<String> = []
            var offset = 0
            let pageSize = 100
            for _ in 0..<10 {
                let data = try await fetchFollowedArtistsData(offset: offset, limit: pageSize)
                guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let list = root["data"] as? [[String: Any]] else {
                    break
                }
                for item in list {
                    if let id = Self.extractStringID(item["id"]) {
                        followed.insert(id)
                    }
                }
                let hasMore = (root["hasMore"] as? Bool) ?? false
                if !hasMore || list.count < pageSize {
                    break
                }
                offset += list.count
            }
            cachedFollowedArtistIDs = followed
            followedArtistsCacheFetchedAt = Date()
        }
        var result: [String: Bool] = [:]
        for id in artistIDs {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            result[id] = cachedFollowedArtistIDs.contains(trimmed)
        }
        return result
    }

    public func setArtistFollow(artistID: String, enabled: Bool) async throws {
        guard await hasAuthenticatedSession() else {
            throw CoreError.userCredentialInvalid
        }
        let trimmed = artistID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Int64(trimmed) != nil else {
            throw MediaActionError.serverError("无效的网易云歌手 ID")
        }
        let path = enabled ? "/weapi/artist/sub" : "/weapi/artist/unsub"
        let payload: [String: Any] = [
            "artistId": trimmed,
            "artistIds": "[\(trimmed)]"
        ]
        let data = try await postWeapi(
            weapiPath: path,
            payload: payload,
            allowAnonymousFallback: false
        )
        try Self.verifyWeapiMutationResponse(
            data,
            fallbackMessage: enabled ? "关注歌手失败" : "取消关注歌手失败"
        )
        if enabled {
            cachedFollowedArtistIDs.insert(trimmed)
        } else {
            cachedFollowedArtistIDs.remove(trimmed)
        }
    }
}
