import Foundation
import Domain
import Infrastructure

// MARK: - QQMusicWebClient
extension QQMusicWebClient {
    // MARK: - Authenticated Context & Mine / Mutation Endpoints

    struct AuthContext: Sendable {
        let uin: String
        let key: String
        let gtk: Int
        let loginType: String
        let euin: String
        let cookieMap: [String: String]
    }

    func requireAuthContext() async throws -> AuthContext {
        let map = await currentCookieMap()
        guard !map.isEmpty,
              QQMusicCookieAuth.hasAuthCookies(in: map),
              let uin = QQMusicCookieAuth.extractAccountID(from: map),
              !uin.isEmpty else {
            throw MediaActionError.notAuthenticated
        }
        if lastAuthAccountKey != uin {
            lastAuthAccountKey = uin
            cachedEncryptUin = nil
            encryptUinRetryAfter = nil
            cachedLikePlaylistTid = nil
            trackNumericInfoCache.removeAll()
            cachedCollectedAlbumMids.removeAll()
            hasLoadedCollectedAlbumsCache = false
            collectedAlbumsCacheComplete = false
            cachedCollectedPlaylistIDs.removeAll()
            hasLoadedCollectedPlaylistsCache = false
            collectedPlaylistsCacheComplete = false
        }
        let key = QQMusicCookieAuth.sessionKey(from: map) ?? ""
        let gtk = QQMusicCookieAuth.gTK(from: map)
        let loginType = QQMusicCookieAuth.tmeLoginType(from: map)
        let euin = QQMusicCookieAuth.encryptUin(from: map) ?? cachedEncryptUin ?? uin
        if cachedEncryptUin == nil, let found = QQMusicCookieAuth.encryptUin(from: map), !found.isEmpty {
            cachedEncryptUin = found
        }
        return AuthContext(
            uin: uin,
            key: key,
            gtk: gtk,
            loginType: loginType,
            euin: euin,
            cookieMap: map
        )
    }

    func webAuthComm(_ auth: AuthContext) -> [String: Any] {
        [
            "ct": 24,
            "cv": 4747474,
            "platform": "yqq.json",
            "uin": auth.uin,
            "qq": auth.uin,
            "authst": auth.key,
            "g_tk": auth.gtk,
            "g_tk_new_20200303": auth.gtk,
            "tmeAppID": "qqmusic",
            "tmeLoginType": auth.loginType,
            "format": "json",
            "inCharset": "utf-8",
            "outCharset": "utf-8",
            "notice": 0,
            "needNewCode": 1
        ]
    }

    func webkitAuthComm(_ auth: AuthContext) -> [String: Any] {
        [
            "ct": 20,
            "cv": 2276,
            "platform": "wk_v17",
            "uin": auth.uin,
            "qq": auth.uin,
            "authst": auth.key,
            "g_tk": auth.gtk,
            "g_tk_new_20200303": auth.gtk,
            "tmeAppID": "qqmusic",
            "tmeLoginType": auth.loginType,
            "format": "json",
            "notice": 0,
            "needNewCode": 1
        ]
    }

    func androidWriteComm(_ auth: AuthContext) -> [String: Any] {
        [
            "ct": 11,
            "cv": 14090008,
            "v": 14090008,
            "chid": "10003505",
            "tmeAppID": "qqmusic",
            "tmeLoginType": auth.loginType,
            "qq": auth.uin,
            "authst": auth.key,
            "format": "json"
        ]
    }

    /// Resolves the user's `encrypt_uin` (`euin`) via profile homepage CGI when not present in cookies.
    private func resolveEncryptUin(auth: AuthContext) async -> String {
        if let cached = cachedEncryptUin, !cached.isEmpty {
            return cached
        }
        if let fromCookie = QQMusicCookieAuth.encryptUin(from: auth.cookieMap), !fromCookie.isEmpty {
            cachedEncryptUin = fromCookie
            encryptUinRetryAfter = nil
            return fromCookie
        }
        if let retryAfter = encryptUinRetryAfter, Date() < retryAfter {
            return auth.euin
        }
        var comps = URLComponents(string: "https://c6.y.qq.com/rsc/fcgi-bin/fcg_get_profile_homepage.fcg")
        comps?.queryItems = [
            URLQueryItem(name: "userid", value: auth.uin),
            URLQueryItem(name: "cid", value: "205360838"),
            URLQueryItem(name: "ct", value: "20"),
            URLQueryItem(name: "cv", value: "2276"),
            URLQueryItem(name: "reqfrom", value: "1"),
            URLQueryItem(name: "reqtype", value: "0"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "uin", value: auth.uin),
            URLQueryItem(name: "g_tk", value: String(auth.gtk)),
            URLQueryItem(name: "g_tk_new_20200303", value: String(auth.gtk)),
            URLQueryItem(name: "platform", value: "yqq.json")
        ]
        if let urlString = comps?.url?.absoluteString,
           let data = try? await getJSONData(urlString: urlString, referer: "https://y.qq.com/portal/profile.html"),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let body = root["data"] as? [String: Any],
           let creator = body["creator"] as? [String: Any],
           let euin = (creator["encrypt_uin"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !euin.isEmpty {
            cachedEncryptUin = euin
            encryptUinRetryAfter = nil
            AppLogger.shared.log(category: .network, level: .debug, message: "QQ 音乐已解析 encrypt_uin (长度=\(euin.count))")
            return euin
        }
        encryptUinRetryAfter = Date().addingTimeInterval(30)
        AppLogger.shared.log(category: .network, level: .warn, message: "QQ 音乐未能从主页接口获取 encrypt_uin，30 秒内退避使用原始账号标识")
        return auth.euin
    }

    @discardableResult
    func verifyMusicUResponse(
        _ data: Data,
        key: String = "req",
        checkConcernDataCode: Bool = false
    ) throws -> [String: Any] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MediaActionError.serverError("QQ 音乐返回数据格式异常")
        }
        let outerCode = (root["code"] as? Int) ?? (root["code"] as? NSNumber)?.intValue ?? 0
        if outerCode != 0 {
            throw MediaActionError.serverError("QQ 音乐请求失败 (code=\(outerCode))")
        }
        guard let block = root[key] as? [String: Any] else {
            throw MediaActionError.serverError("QQ 音乐返回缺少业务响应")
        }
        let blockCode = (block["code"] as? Int) ?? (block["code"] as? NSNumber)?.intValue ?? 0
        if blockCode != 0 {
            if blockCode == 1000 || blockCode == 1001 || blockCode == 200001 {
                throw MediaActionError.notAuthenticated
            }
            throw MediaActionError.serverError("QQ 音乐操作失败 (code=\(blockCode))")
        }
        let dataDict = (block["data"] as? [String: Any]) ?? [:]
        if let retCode = (dataDict["retCode"] as? Int) ?? (dataDict["retCode"] as? NSNumber)?.intValue,
           retCode != 0 {
            let msg = (dataDict["retMsg"] as? String) ?? (dataDict["msg"] as? String) ?? "操作未生效 (retCode=\(retCode))"
            throw MediaActionError.serverError(msg)
        }
        if checkConcernDataCode,
           let innerCode = (dataDict["code"] as? Int) ?? (dataDict["code"] as? NSNumber)?.intValue,
           innerCode != 0 {
            let msg = (dataDict["msg"] as? String) ?? "关注操作失败 (code=\(innerCode))"
            throw MediaActionError.serverError(msg)
        }
        return dataDict
    }

    /// Fetches the authenticated user's "我喜欢" songs (`dirid == 201`) with pagination.
    public func fetchMineLikedSongsData(offset: Int = 0, count: Int = 60) async throws -> Data {
        let auth = try await requireAuthContext()
        let safeOffset = max(0, offset)
        let safeCount = max(1, count)
        let payload: [String: Any] = [
            "comm": webAuthComm(auth),
            "req": [
                "module": "music.srfDissInfo.DissInfo",
                "method": "CgiGetDiss",
                "param": [
                    "disstid": 0,
                    "dirid": 201,
                    "tag": true,
                    "userinfo": true,
                    "orderlist": true,
                    "song_begin": safeOffset,
                    "song_num": safeCount
                ]
            ]
        ]
        let data = try await postMusicUData(payload: payload)
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let req = root["req"] as? [String: Any],
           let body = req["data"] as? [String: Any] {
            if let dirInfo = body["dirinfo"] as? [String: Any] {
                let tid = (dirInfo["id"] as? Int64)
                    ?? (dirInfo["id"] as? Int).map(Int64.init)
                    ?? (dirInfo["id"] as? NSNumber)?.int64Value
                    ?? (dirInfo["tid"] as? Int64)
                    ?? (dirInfo["tid"] as? NSNumber)?.int64Value
                if let tid, tid > 0 {
                    cachedLikePlaylistTid = tid
                }
            }
            if let songlist = body["songlist"] as? [[String: Any]], !songlist.isEmpty {
                return data
            }
        }
        if let tid = await resolveLikePlaylistTid(auth: auth), tid > 0 {
            return try await fetchPlaylistDetailData(playlistID: String(tid), begin: safeOffset, count: safeCount)
        }
        return data
    }

    /// Fetches the authenticated user's collected albums with pagination (with classic CGI fallback).
    public func fetchMineCollectedAlbumsData(offset: Int = 0, size: Int = 30) async throws -> Data {
        let auth = try await requireAuthContext()
        let safeOffset = max(0, offset)
        let safeSize = max(1, size)
        let euin = await resolveEncryptUin(auth: auth)
        let payload: [String: Any] = [
            "comm": webAuthComm(auth),
            "req": [
                "module": "music.musicasset.AlbumFavRead",
                "method": "GetAlbumFavInfo_v2",
                "param": [
                    "euin": euin,
                    "offset": safeOffset,
                    "size": safeSize
                ]
            ]
        ]
        var primaryData = Data()
        var primaryError: Error?
        do {
            primaryData = try await postMusicUData(payload: payload)
        } catch {
            primaryError = error
        }
        if !primaryData.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: primaryData) as? [String: Any],
           let req = root["req"] as? [String: Any] {
            let reqCode = (req["code"] as? Int) ?? (req["code"] as? NSNumber)?.intValue ?? -1
            let body = req["data"] as? [String: Any]
            let list = (body?["v_list"] as? [[String: Any]]) ?? (body?["albumlist"] as? [[String: Any]]) ?? []
            let total = (body?["total"] as? Int) ?? (body?["total"] as? NSNumber)?.intValue
            let totalText = total.map(String.init) ?? "unknown"
            AppLogger.shared.log(
                category: .network,
                level: .debug,
                message: "QQ 音乐我的专辑主接口响应: reqCode=\(reqCode), items=\(list.count), total=\(totalText)"
            )
            if reqCode == 0 && (!list.isEmpty || total == 0) {
                cacheCollectedAlbums(from: list, reset: safeOffset == 0, total: total, pageSize: safeSize)
                return primaryData
            }
        }

        // Fallback to classic CGI: c.y.qq.com/fav/fcgi-bin/fcg_get_profile_order_asset.fcg (reqtype=2)
        var comps = URLComponents(string: "https://c.y.qq.com/fav/fcgi-bin/fcg_get_profile_order_asset.fcg")
        comps?.queryItems = [
            URLQueryItem(name: "ct", value: "20"),
            URLQueryItem(name: "cid", value: "205360956"),
            URLQueryItem(name: "userid", value: auth.uin),
            URLQueryItem(name: "reqtype", value: "2"),
            URLQueryItem(name: "sin", value: String(safeOffset)),
            URLQueryItem(name: "ein", value: String(safeOffset + safeSize)),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "g_tk", value: String(auth.gtk)),
            URLQueryItem(name: "g_tk_new_20200303", value: String(auth.gtk))
        ]
        if let urlString = comps?.url?.absoluteString,
           let cgiData = try? await getJSONData(urlString: urlString, referer: "https://y.qq.com/portal/profile.html"),
           let root = try? JSONSerialization.jsonObject(with: cgiData) as? [String: Any],
           let body = root["data"] as? [String: Any] {
            let cgiCode = (root["code"] as? Int) ?? (root["code"] as? NSNumber)?.intValue ?? -1
            let list = (body["albumlist"] as? [[String: Any]]) ?? (body["v_list"] as? [[String: Any]]) ?? []
            let total = (body["totalalbum"] as? Int) ?? (body["total"] as? Int) ?? (body["totalalbum"] as? NSNumber)?.intValue ?? (body["total"] as? NSNumber)?.intValue
            AppLogger.shared.log(
                category: .network,
                level: .debug,
                message: "QQ 音乐我的专辑回退接口响应: code=\(cgiCode), items=\(list.count)"
            )
            if !list.isEmpty || (cgiCode == 0 && total == 0) {
                cacheCollectedAlbums(from: list, reset: safeOffset == 0, total: total, pageSize: safeSize)
                return cgiData
            }
        }
        if let primaryError {
            throw primaryError
        }
        return primaryData
    }

    private func cacheCollectedAlbums(from list: [[String: Any]], reset: Bool, total: Int? = nil, pageSize: Int? = nil) {
        if reset {
            cachedCollectedAlbumMids.removeAll()
        }
        for item in list {
            let mid = ((item["mid"] as? String)
                ?? (item["album_mid"] as? String)
                ?? (item["albummid"] as? String)
                ?? (item["albumMID"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !mid.isEmpty {
                cachedCollectedAlbumMids.insert(mid)
            }
        }
        hasLoadedCollectedAlbumsCache = true
        if let total {
            collectedAlbumsCacheComplete = cachedCollectedAlbumMids.count >= total
        } else if let pageSize, reset {
            collectedAlbumsCacheComplete = list.count < pageSize
        }
    }

    /// Fetches both created playlists and collected playlists (with classic CGI fallbacks for each).
    public func fetchMinePlaylistsBundleData(favOffset: Int = 0, favSize: Int = 50) async throws -> Data {
        let auth = try await requireAuthContext()
        let safeOffset = max(0, favOffset)
        let safeSize = max(1, favSize)
        let euin = await resolveEncryptUin(auth: auth)
        let payload: [String: Any] = [
            "comm": webAuthComm(auth),
            "created": [
                "module": "music.musicasset.PlaylistBaseRead",
                "method": "GetPlaylistByUin",
                "param": [
                    "uin": auth.uin
                ]
            ],
            "collected": [
                "module": "music.musicasset.PlaylistFavRead",
                "method": "GetPlaylistFavInfo_v2",
                "param": [
                    "uin": euin,
                    "offset": safeOffset,
                    "size": safeSize
                ]
            ]
        ]
        var primaryData = Data()
        var primaryError: Error?
        do {
            primaryData = try await postMusicUData(payload: payload)
        } catch {
            primaryError = error
        }
        let primaryRoot = (try? JSONSerialization.jsonObject(with: primaryData) as? [String: Any]) ?? [:]

        var createdDataDict = (primaryRoot["created"] as? [String: Any])?["data"] as? [String: Any]
        var createdList = (createdDataDict?["v_playlist"] as? [[String: Any]])
            ?? (createdDataDict?["disslist"] as? [[String: Any]])
            ?? []
        let createdCode = ((primaryRoot["created"] as? [String: Any])?["code"] as? Int)
            ?? ((primaryRoot["created"] as? [String: Any])?["code"] as? NSNumber)?.intValue
            ?? -1

        var collectedDataDict = (primaryRoot["collected"] as? [String: Any])?["data"] as? [String: Any]
        var collectedList = (collectedDataDict?["v_list"] as? [[String: Any]])
            ?? (collectedDataDict?["cdlist"] as? [[String: Any]])
            ?? []
        let collectedCode = ((primaryRoot["collected"] as? [String: Any])?["code"] as? Int)
            ?? ((primaryRoot["collected"] as? [String: Any])?["code"] as? NSNumber)?.intValue
            ?? -1
        var collectedTotal = (collectedDataDict?["total"] as? Int)
            ?? (collectedDataDict?["total"] as? NSNumber)?.intValue

        AppLogger.shared.log(
            category: .network,
            level: .debug,
            message: "QQ 音乐我的歌单主接口响应: created(code=\(createdCode), count=\(createdList.count)), collected(code=\(collectedCode), count=\(collectedList.count))"
        )

        // Fallback for created playlists: c.y.qq.com/rsc/fcgi-bin/fcg_user_created_diss
        if createdCode != 0 || createdList.isEmpty {
            var comps = URLComponents(string: "https://c.y.qq.com/rsc/fcgi-bin/fcg_user_created_diss")
            comps?.queryItems = [
                URLQueryItem(name: "hostuin", value: auth.uin),
                URLQueryItem(name: "sin", value: "0"),
                URLQueryItem(name: "size", value: "200"),
                URLQueryItem(name: "format", value: "json"),
                URLQueryItem(name: "g_tk", value: String(auth.gtk)),
                URLQueryItem(name: "g_tk_new_20200303", value: String(auth.gtk))
            ]
            if let urlString = comps?.url?.absoluteString,
               let cgiData = try? await getJSONData(urlString: urlString, referer: "https://y.qq.com/portal/profile.html"),
               let root = try? JSONSerialization.jsonObject(with: cgiData) as? [String: Any],
               let body = root["data"] as? [String: Any],
               let list = body["disslist"] as? [[String: Any]], !list.isEmpty {
                createdDataDict = body
                createdList = list
                AppLogger.shared.log(category: .network, level: .debug, message: "QQ 音乐自建歌单回退接口响应: count=\(list.count)")
            }
        }

        // Fallback for collected playlists: c.y.qq.com/fav/fcgi-bin/fcg_get_profile_order_asset.fcg (reqtype=3)
        if collectedCode != 0 || (collectedList.isEmpty && collectedTotal != 0) {
            var comps = URLComponents(string: "https://c.y.qq.com/fav/fcgi-bin/fcg_get_profile_order_asset.fcg")
            comps?.queryItems = [
                URLQueryItem(name: "ct", value: "20"),
                URLQueryItem(name: "cid", value: "205360956"),
                URLQueryItem(name: "userid", value: auth.uin),
                URLQueryItem(name: "reqtype", value: "3"),
                URLQueryItem(name: "sin", value: String(safeOffset)),
                URLQueryItem(name: "ein", value: String(safeOffset + safeSize)),
                URLQueryItem(name: "format", value: "json"),
                URLQueryItem(name: "g_tk", value: String(auth.gtk)),
                URLQueryItem(name: "g_tk_new_20200303", value: String(auth.gtk))
            ]
            if let urlString = comps?.url?.absoluteString,
               let cgiData = try? await getJSONData(urlString: urlString, referer: "https://y.qq.com/portal/profile.html"),
               let root = try? JSONSerialization.jsonObject(with: cgiData) as? [String: Any],
               let body = root["data"] as? [String: Any],
               let list = body["cdlist"] as? [[String: Any]], !list.isEmpty {
                collectedDataDict = body
                collectedList = list
                collectedTotal = (body["totaldiss"] as? Int) ?? (body["total"] as? Int) ?? (body["totaldiss"] as? NSNumber)?.intValue ?? (body["total"] as? NSNumber)?.intValue ?? collectedTotal
                AppLogger.shared.log(category: .network, level: .debug, message: "QQ 音乐收藏歌单回退接口响应: count=\(list.count)")
            }
        }

        for item in createdList {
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
                }
            }
        }

        if safeOffset == 0 {
            cachedCollectedPlaylistIDs.removeAll()
        }
        for item in collectedList {
            let rawID = item["tid"] ?? item["dissid"] ?? item["id"]
            if let n = rawID as? Int64, n > 0 {
                cachedCollectedPlaylistIDs.insert(String(n))
            } else if let n = rawID as? Int, n > 0 {
                cachedCollectedPlaylistIDs.insert(String(n))
            } else if let n = rawID as? NSNumber, n.int64Value > 0 {
                cachedCollectedPlaylistIDs.insert(n.stringValue)
            } else if let s = rawID as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                cachedCollectedPlaylistIDs.insert(s.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        if collectedCode == 0 || !collectedList.isEmpty {
            hasLoadedCollectedPlaylistsCache = true
            if let collectedTotal {
                collectedPlaylistsCacheComplete = cachedCollectedPlaylistIDs.count >= collectedTotal
            } else if safeOffset == 0 {
                collectedPlaylistsCacheComplete = collectedList.count < safeSize
            }
        }

        if createdDataDict == nil && collectedDataDict == nil, let primaryError {
            throw primaryError
        }

        var merged: [String: Any] = [:]
        if let createdDataDict {
            merged["created"] = ["code": 0, "data": createdDataDict]
        }
        if let collectedDataDict {
            merged["collected"] = ["code": 0, "data": collectedDataDict]
        }
        return (try? JSONSerialization.data(withJSONObject: merged, options: [])) ?? primaryData
    }

    /// Fetches the authenticated user's followed singers with pagination (with classic CGI fallback).
    public func fetchMineFollowedSingersData(offset: Int = 0, size: Int = 30) async throws -> Data {
        let auth = try await requireAuthContext()
        let safeOffset = max(0, offset)
        let safeSize = max(1, size)
        let payload: [String: Any] = [
            "comm": webkitAuthComm(auth),
            "req": [
                "module": "music.concern.RelationList",
                "method": "GetFollowSingerList",
                "param": [
                    "From": safeOffset,
                    "Size": safeSize
                ]
            ]
        ]
        var primaryData = Data()
        var primaryError: Error?
        do {
            primaryData = try await postMusicUData(payload: payload)
        } catch {
            primaryError = error
        }
        if !primaryData.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: primaryData) as? [String: Any],
           let req = root["req"] as? [String: Any] {
            let reqCode = (req["code"] as? Int) ?? (req["code"] as? NSNumber)?.intValue ?? -1
            let body = req["data"] as? [String: Any]
            let list = (body?["List"] as? [[String: Any]])
                ?? (body?["list"] as? [[String: Any]])
                ?? (body?["SingerList"] as? [[String: Any]])
                ?? (body?["singerlist"] as? [[String: Any]])
                ?? (body?["vec_singer"] as? [[String: Any]])
                ?? []
            let keysSummary = body.map { $0.keys.sorted().joined(separator: ",") } ?? "nil"
            let total = (body?["Total"] as? Int) ?? (body?["Total"] as? NSNumber)?.intValue ?? (body?["total"] as? Int) ?? (body?["total"] as? NSNumber)?.intValue
            let totalText = total.map(String.init) ?? "unknown"
            AppLogger.shared.log(
                category: .network,
                level: .debug,
                message: "QQ 音乐关注歌手主接口响应: reqCode=\(reqCode), items=\(list.count), total=\(totalText), keys=[\(keysSummary)]"
            )
            if reqCode == 0 && (!list.isEmpty || total == 0) {
                return primaryData
            }
        }

        // Fallback to classic CGI: c.y.qq.com/rsc/fcgi-bin/friend_follow_or_listen_list.fcg (cmd=1)
        var comps = URLComponents(string: "https://c.y.qq.com/rsc/fcgi-bin/friend_follow_or_listen_list.fcg")
        comps?.queryItems = [
            URLQueryItem(name: "utf8", value: "1"),
            URLQueryItem(name: "outCharset", value: "utf-8"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "g_tk", value: String(auth.gtk)),
            URLQueryItem(name: "g_tk_new_20200303", value: String(auth.gtk)),
            URLQueryItem(name: "uin", value: auth.uin),
            URLQueryItem(name: "hostuin", value: auth.uin),
            URLQueryItem(name: "start", value: String(safeOffset)),
            URLQueryItem(name: "num", value: String(safeSize)),
            URLQueryItem(name: "cmd", value: "1")
        ]
        if let urlString = comps?.url?.absoluteString,
           let cgiData = try? await getJSONData(urlString: urlString, referer: "https://y.qq.com/portal/profile.html"),
           let root = try? JSONSerialization.jsonObject(with: cgiData) as? [String: Any],
           let body = root["data"] as? [String: Any] {
            let cgiCode = (root["code"] as? Int) ?? (root["code"] as? NSNumber)?.intValue ?? -1
            let list = (body["list"] as? [[String: Any]]) ?? (body["List"] as? [[String: Any]]) ?? []
            AppLogger.shared.log(
                category: .network,
                level: .debug,
                message: "QQ 音乐关注歌手回退接口响应: code=\(cgiCode), items=\(list.count)"
            )
            if !list.isEmpty {
                return cgiData
            }
        }
        if let primaryError {
            throw primaryError
        }
        return primaryData
    }

}
