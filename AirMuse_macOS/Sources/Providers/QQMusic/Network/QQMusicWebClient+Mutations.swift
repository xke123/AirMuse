import Foundation
import Domain
import Infrastructure

// MARK: - QQMusicWebClient
extension QQMusicWebClient {
    /// Queries whether one or more songs are in the user's "我喜欢" list.
    public func querySongFavoriteStatuses(songMids: [String]) async throws -> [String: Bool] {
        let cleaned = Array(Set(songMids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }))
        guard !cleaned.isEmpty else { return [:] }
        let auth = try await requireAuthContext()
        let payload: [String: Any] = [
            "comm": webAuthComm(auth),
            "req": [
                "module": "music.musicasset.SongFavRead",
                "method": "IsSongFanByMid",
                "param": [
                    "v_songMid": cleaned
                ]
            ]
        ]
        let data = try await postMusicUData(payload: payload)
        let dataDict = try verifyMusicUResponse(data)
        let fanMap = (dataDict["m_fan"] as? [String: Any]) ?? [:]
        var result: [String: Bool] = [:]
        for mid in cleaned {
            if let b = fanMap[mid] as? Bool {
                result[mid] = b
            } else if let n = fanMap[mid] as? Int {
                result[mid] = n != 0
            } else if let n = fanMap[mid] as? NSNumber {
                result[mid] = n.intValue != 0
            }
        }
        return result
    }

    /// Queries whether one or more albums are collected by the user.
    public func queryAlbumFavoriteStatuses(albumMids: [String]) async throws -> [String: Bool] {
        let cleaned = Array(Set(albumMids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }))
        guard !cleaned.isEmpty else { return [:] }
        let auth = try await requireAuthContext()
        let payload: [String: Any] = [
            "comm": webAuthComm(auth),
            "req": [
                "module": "music.musicasset.AlbumFavRead",
                "method": "IsAlbumFan",
                "param": [
                    "v_albumMid": cleaned
                ]
            ]
        ]
        if let data = try? await postMusicUData(payload: payload),
           let dataDict = try? verifyMusicUResponse(data),
           let fanMap = dataDict["m_fan"] as? [String: Any],
           !fanMap.isEmpty {
            var result: [String: Bool] = [:]
            for mid in cleaned {
                let isFan: Bool
                if let b = fanMap[mid] as? Bool {
                    isFan = b
                } else if let n = fanMap[mid] as? Int {
                    isFan = n != 0
                } else if let n = fanMap[mid] as? NSNumber {
                    isFan = n.intValue != 0
                } else {
                    continue
                }
                result[mid] = isFan
                if isFan {
                    cachedCollectedAlbumMids.insert(mid)
                } else {
                    cachedCollectedAlbumMids.remove(mid)
                }
            }
            if !result.isEmpty {
                return result
            }
        }
        if !hasLoadedCollectedAlbumsCache {
            _ = try? await fetchMineCollectedAlbumsData(offset: 0, size: 100)
        }
        guard hasLoadedCollectedAlbumsCache else { return [:] }
        var fallback: [String: Bool] = [:]
        for mid in cleaned {
            if cachedCollectedAlbumMids.contains(mid) {
                fallback[mid] = true
            } else if collectedAlbumsCacheComplete {
                fallback[mid] = false
            }
        }
        return fallback
    }

    /// Queries whether one or more playlists are collected by the user.
    public func queryPlaylistFavoriteStatuses(playlistIDs: [String]) async throws -> [String: Bool] {
        let cleaned = Array(Set(playlistIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }))
        let numericPairs: [(String, Int64)] = cleaned.compactMap { id in
            guard let n = Int64(id), n > 0 else { return nil }
            return (id, n)
        }
        guard !numericPairs.isEmpty else { return [:] }
        let auth = try await requireAuthContext()
        let payload: [String: Any] = [
            "comm": webAuthComm(auth),
            "req": [
                "module": "music.musicasset.PlaylistFavRead",
                "method": "IsPlaylistFan",
                "param": [
                    "v_tid": numericPairs.map(\.1)
                ]
            ]
        ]
        if let data = try? await postMusicUData(payload: payload),
           let dataDict = try? verifyMusicUResponse(data),
           let fanMap = dataDict["m_fan"] as? [String: Any],
           !fanMap.isEmpty {
            var result: [String: Bool] = [:]
            for (idStr, _) in numericPairs {
                let isFan: Bool
                if let b = fanMap[idStr] as? Bool {
                    isFan = b
                } else if let n = fanMap[idStr] as? Int {
                    isFan = n != 0
                } else if let n = fanMap[idStr] as? NSNumber {
                    isFan = n.intValue != 0
                } else {
                    continue
                }
                result[idStr] = isFan
                if isFan {
                    cachedCollectedPlaylistIDs.insert(idStr)
                } else {
                    cachedCollectedPlaylistIDs.remove(idStr)
                }
            }
            if !result.isEmpty {
                return result
            }
        }
        if !hasLoadedCollectedPlaylistsCache {
            _ = try? await fetchMinePlaylistsBundleData(favOffset: 0, favSize: 100)
        }
        guard hasLoadedCollectedPlaylistsCache else { return [:] }
        var fallback: [String: Bool] = [:]
        for (idStr, _) in numericPairs {
            if cachedCollectedPlaylistIDs.contains(idStr) {
                fallback[idStr] = true
            } else if collectedPlaylistsCacheComplete {
                fallback[idStr] = false
            }
        }
        return fallback
    }

    /// Queries whether one or more singers are followed by the user.
    public func querySingerFollowStatuses(singerMids: [String]) async throws -> [String: Bool] {
        let cleaned = Array(Set(singerMids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }))
        guard !cleaned.isEmpty else { return [:] }
        let auth = try await requireAuthContext()
        let userInfos: [[String: Any]] = cleaned.map { mid in
            ["usertype": 1, "userid": mid]
        }
        let payload: [String: Any] = [
            "comm": webkitAuthComm(auth),
            "req": [
                "module": "Concern.ConcernSystemServer",
                "method": "cgi_qry_concern_status",
                "param": [
                    "vec_userinfo": userInfos,
                    "opertype": 5,
                    "encrypt_singerid": 1
                ]
            ]
        ]
        let data = try await postMusicUData(payload: payload)
        let dataDict = try verifyMusicUResponse(data)
        let statusMap = (dataDict["map_singer_status"] as? [String: Any]) ?? [:]
        var result: [String: Bool] = [:]
        for mid in cleaned {
            if let n = statusMap[mid] as? Int {
                result[mid] = (n == 1)
            } else if let n = statusMap[mid] as? NSNumber {
                result[mid] = (n.intValue == 1)
            } else if let b = statusMap[mid] as? Bool {
                result[mid] = b
            }
        }
        return result
    }

    private func resolveTrackNumericInfo(songMid: String) async throws -> (id: Int64, type: Int) {
        let trimmed = songMid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MediaActionError.serverError("歌曲标识无效")
        }
        if let cached = trackNumericInfoCache[trimmed] {
            return cached
        }
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "music.trackInfo.UniformRuleCtrl",
                "method": "CgiGetTrackInfo",
                "param": [
                    "mids": [trimmed],
                    "types": [0],
                    "ctx": 0,
                    "client": 1,
                    "modify_stamp": [0]
                ]
            ]
        ]
        let data = try await postMusicUData(payload: payload)
        let dataDict = try verifyMusicUResponse(data)
        if let tracks = dataDict["tracks"] as? [[String: Any]], let first = tracks.first {
            let songID = (first["id"] as? Int64)
                ?? (first["id"] as? Int).map(Int64.init)
                ?? (first["id"] as? NSNumber)?.int64Value
                ?? 0
            let songType = (first["type"] as? Int)
                ?? (first["type"] as? NSNumber)?.intValue
                ?? 0
            if songID > 0 {
                let info = (id: songID, type: songType)
                if trackNumericInfoCache.count >= Self.maxTrackNumericCacheSize {
                    trackNumericInfoCache.removeAll(keepingCapacity: true)
                }
                trackNumericInfoCache[trimmed] = info
                return info
            }
        }
        throw MediaActionError.serverError("无法解析歌曲编号，请稍后重试")
    }

    func resolveLikePlaylistTid(auth: AuthContext) async -> Int64? {
        if let cached = cachedLikePlaylistTid, cached > 0 {
            return cached
        }
        let payload: [String: Any] = [
            "comm": webAuthComm(auth),
            "req": [
                "module": "music.musicasset.PlaylistBaseRead",
                "method": "GetPlaylistByUin",
                "param": ["uin": auth.uin]
            ]
        ]
        guard let data = try? await postMusicUData(payload: payload),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = (root["req"] as? [String: Any])?["data"] as? [String: Any] else {
            return nil
        }
        let list = (body["v_playlist"] as? [[String: Any]]) ?? (body["disslist"] as? [[String: Any]]) ?? []
        for item in list {
            let dirID = (item["dirId"] as? Int)
                ?? (item["dirid"] as? Int)
                ?? (item["dirId"] as? NSNumber)?.intValue
                ?? (item["dirid"] as? NSNumber)?.intValue
                ?? 0
            if dirID == 201 {
                let tid = (item["tid"] as? Int64)
                    ?? (item["tid"] as? Int).map(Int64.init)
                    ?? (item["tid"] as? NSNumber)?.int64Value
                    ?? (item["dissid"] as? Int64)
                    ?? (item["dissid"] as? NSNumber)?.int64Value
                if let tid, tid > 0 {
                    cachedLikePlaylistTid = tid
                    return tid
                }
            }
        }
        return nil
    }

    /// Adds or removes a song in the user's "我喜欢" playlist (`dirId == 201`).
    public func setSongFavorite(songMid: String, enabled: Bool) async throws {
        let auth = try await requireAuthContext()
        let numeric = try await resolveTrackNumericInfo(songMid: songMid)
        var param: [String: Any] = [
            "dirId": 201,
            "bFmtUtf8": true,
            "dirName": "我喜欢",
            "v_songInfo": [
                [
                    "songId": numeric.id,
                    "songType": numeric.type
                ]
            ]
        ]
        if let tid = await resolveLikePlaylistTid(auth: auth), tid > 0 {
            param["tid"] = tid
        }
        let payload: [String: Any] = [
            "comm": androidWriteComm(auth),
            "req": [
                "module": "music.musicasset.PlaylistDetailWrite",
                "method": enabled ? "AddSonglist" : "DelSonglist",
                "param": param
            ]
        ]
        let data = try await postMusicUData(payload: payload)
        _ = try verifyMusicUResponse(data)
    }

    /// Collects or uncollects an album by `albumMid`.
    public func setAlbumFavorite(albumMid: String, enabled: Bool) async throws {
        let trimmed = albumMid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MediaActionError.serverError("专辑标识无效")
        }
        let auth = try await requireAuthContext()
        let payload: [String: Any] = [
            "comm": androidWriteComm(auth),
            "req": [
                "module": "music.musicasset.AlbumFavWrite",
                "method": enabled ? "FavAlbum" : "CancelFavAlbum",
                "param": [
                    "v_albumMid": [trimmed]
                ]
            ]
        ]
        let data = try await postMusicUData(payload: payload)
        _ = try verifyMusicUResponse(data)
        if enabled {
            cachedCollectedAlbumMids.insert(trimmed)
        } else {
            cachedCollectedAlbumMids.remove(trimmed)
        }
    }

    /// Collects or uncollects a playlist by numeric `playlistID`.
    public func setPlaylistFavorite(playlistID: String, enabled: Bool) async throws {
        let trimmed = playlistID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let tid = Int64(trimmed), tid > 0 else {
            throw MediaActionError.unsupportedCapability("该歌单不支持收藏操作")
        }
        let auth = try await requireAuthContext()
        let payload: [String: Any] = [
            "comm": webAuthComm(auth),
            "req": [
                "module": "music.musicasset.PlaylistFavWrite",
                "method": enabled ? "FavPlaylist" : "CancelFavPlaylist",
                "param": [
                    "v_playlistId": [tid]
                ]
            ]
        ]
        let data = try await postMusicUData(payload: payload)
        do {
            _ = try verifyMusicUResponse(data)
        } catch {
            let rawSnippet = String(decoding: data.prefix(400), as: UTF8.self)
                .replacingOccurrences(of: "\n", with: " ")
            AppLogger.shared.log(
                category: .network,
                level: .warn,
                message: "QQ 音乐歌单\(enabled ? "收藏" : "取消收藏")失败: tid=\(tid), loginType=\(auth.loginType), error=\(error.localizedDescription), raw=\(rawSnippet)"
            )
            throw error
        }
        if enabled {
            cachedCollectedPlaylistIDs.insert(trimmed)
        } else {
            cachedCollectedPlaylistIDs.remove(trimmed)
        }
    }

    /// Follows or unfollows a singer by `singerMid`.
    public func setSingerFollow(singerMid: String, enabled: Bool) async throws {
        let trimmed = singerMid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MediaActionError.serverError("歌手标识无效")
        }
        let auth = try await requireAuthContext()
        let payload: [String: Any] = [
            "comm": webkitAuthComm(auth),
            "req": [
                "module": "Concern.ConcernSystemServer",
                "method": "cgi_concern_user_v2",
                "param": [
                    "opertype": enabled ? 0 : 1,
                    "source": 0,
                    "encrypt_singerid": 1,
                    "userinfo": [
                        "usertype": 1,
                        "userid": trimmed
                    ]
                ]
            ]
        ]
        let data = try await postMusicUData(payload: payload)
        _ = try verifyMusicUResponse(data, checkConcernDataCode: true)
    }

}
