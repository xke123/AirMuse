import Foundation
import Domain
import Infrastructure

// MARK: - QQMusicWebClient

/// Lightweight HTTP client for QQ Music (`https://y.qq.com/` SSR pages and `musicu.fcg` JSON endpoints).
/// Returns `Sendable` raw `String`/`Data` payloads so parsers remain pure and Swift 6 concurrency-safe.
public actor QQMusicWebClient {
    public typealias CookieProvider = @Sendable () async -> String?

    private let transport: any HTTPTransportProtocol
    private let cookieProvider: CookieProvider

    private var lastAuthAccountKey: String?
    private var cachedEncryptUin: String?
    private var cachedLikePlaylistTid: Int64?
    private var trackNumericInfoCache: [String: (id: Int64, type: Int)] = [:]
    private var cachedCollectedAlbumMids: Set<String> = []
    private var cachedCollectedPlaylistIDs: Set<String> = []

    public init(
        transport: any HTTPTransportProtocol = URLSessionHTTPTransport(),
        cookieProvider: @escaping CookieProvider
    ) {
        self.transport = transport
        self.cookieProvider = cookieProvider
    }

    public func hasAuthenticatedSession() async -> Bool {
        guard let raw = await cookieProvider(), !raw.isEmpty else { return false }
        let map = QQMusicCookieAuth.parseCookieHeader(raw)
        return QQMusicCookieAuth.hasAuthCookies(in: map)
    }

    public func currentAccountID() async -> String? {
        guard let raw = await cookieProvider(), !raw.isEmpty else { return nil }
        let map = QQMusicCookieAuth.parseCookieHeader(raw)
        guard QQMusicCookieAuth.hasAuthCookies(in: map) else { return nil }
        return QQMusicCookieAuth.extractAccountID(from: map)
    }

    /// Fetches the Music Hall homepage (`https://y.qq.com/`) HTML.
    public func fetchHomePageHTML() async throws -> String {
        try await fetchHTML(urlString: "\(QQMusicCookieAuth.origin)/")
    }

    /// Fetches a playlist detail page HTML (`https://y.qq.com/n/ryqq/playlist/{id}`).
    public func fetchPlaylistPageHTML(playlistID: String) async throws -> String {
        try await fetchHTML(urlString: "\(QQMusicCookieAuth.origin)/n/ryqq/playlist/\(playlistID)")
    }

    /// Fetches playlists for a homepage / plaza category tag via `music.playlist.PlayListCategory.get_category_content`.
    public func fetchPlaylistsByCategoryData(categoryID: Int, page: Int = 1, size: Int = 30) async throws -> Data {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "music.playlist.PlayListCategory",
                "method": "get_category_content",
                "param": [
                    "category_id": categoryID,
                    "size": size,
                    "caller": "0",
                    "page": max(0, page - 1)
                ]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches new song releases for a region/language type (`5=最新, 1=内地, 6=港台, 2=欧美, 4=韩国, 3=日本`).
    public func fetchNewSongsData(type: Int) async throws -> Data {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "newsong.NewSongServer",
                "method": "get_new_song_info",
                "param": ["type": type]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches tracks inside a playlist via `music.srfDissInfo.aiDissInfo.uniform_get_Dissinfo`.
    public func fetchPlaylistDetailData(
        playlistID: String,
        begin: Int = 0,
        count: Int = 60
    ) async throws -> Data {
        guard let numericID = Int64(playlistID.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return Data()
        }
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "music.srfDissInfo.aiDissInfo",
                "method": "uniform_get_Dissinfo",
                "param": [
                    "disstid": numericID,
                    "userinfo": 1,
                    "tag": 1,
                    "orderlist": 1,
                    "song_begin": max(0, begin),
                    "song_num": max(1, count),
                    "onlysonglist": 0
                ]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches all QQ Music charts grouped by category (`巅峰榜`, `地区榜`, `特色榜`, `全球榜`).
    public func fetchToplistAllData() async throws -> Data {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "musicToplist.ToplistInfoServer",
                "method": "GetAll",
                "param": [String: Any]()
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches the song list for a specific QQ Music chart (`topId` + optional `period`).
    public func fetchToplistDetailData(
        topID: Int,
        period: String = "",
        offset: Int = 0,
        num: Int = 100
    ) async throws -> Data {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "musicToplist.ToplistInfoServer",
                "method": "GetDetail",
                "param": [
                    "topId": topID,
                    "offset": max(0, offset),
                    "num": max(1, num),
                    "period": period
                ]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches regional tabs for New Albums (`内地`, `港台`, `欧美`, `韩国`, `日本`).
    public func fetchNewAlbumAreasData() async throws -> Data {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "newalbum.NewAlbumServer",
                "method": "get_new_album_area",
                "param": [String: Any]()
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches new album releases for a given region area ID (`1=内地, 2=港台, 3=欧美, 4=韩国, 5=日本`).
    public func fetchNewAlbumsData(
        area: Int,
        sin: Int = 0,
        num: Int = 30
    ) async throws -> Data {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "newalbum.NewAlbumServer",
                "method": "get_new_album_info",
                "param": [
                    "area": area,
                    "sin": max(0, sin),
                    "num": max(1, num)
                ]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches tracks inside an album by `albumMid`.
    public func fetchAlbumSongsData(
        albumMid: String,
        begin: Int = 0,
        num: Int = 60
    ) async throws -> Data {
        let trimmed = albumMid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Data() }
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "music.musichallAlbum.AlbumSongList",
                "method": "GetAlbumSongList",
                "param": [
                    "albumMid": trimmed,
                    "begin": max(0, begin),
                    "num": max(1, num),
                    "order": 2
                ]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches all grouped playlist category tags (`热门`, `语种`, `流派`, `主题`, `心情`, `场景`, etc.).
    public func fetchPlaylistAllTagsData() async throws -> Data {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "music.playlist.PlaylistSquare",
                "method": "GetAllTag",
                "param": [String: Any]()
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches all QQ Music Radar / Radio station groups.
    public func fetchRadioListData() async throws -> Data {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "pf.radiosvr",
                "method": "GetRadiolist",
                "param": ["ct": "24"]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches tracks for a specific QQ Music Radar / Radio station ID.
    public func fetchRadioSongsData(radioID: Int, num: Int = 20) async throws -> Data {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "pf.radiosvr",
                "method": "GetRadiosonglist",
                "param": [
                    "id": radioID,
                    "firstplay": 1,
                    "num": max(1, num)
                ]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches filtered singer list and all 4 filter tag dimensions (`index`, `area`, `sex`, `genre`).
    public func fetchSingerListData(
        area: Int = -100,
        sex: Int = -100,
        genre: Int = -100,
        index: Int = -100,
        sin: Int = 0,
        page: Int = 1
    ) async throws -> Data {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "Music.SingerListServer",
                "method": "get_singer_list",
                "param": [
                    "area": area,
                    "sex": sex,
                    "genre": genre,
                    "index": index,
                    "sin": max(0, sin),
                    "cur_page": max(1, page)
                ]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches a singer's hot songs, albums, and profile/bio in a single batched `musicu.fcg` request.
    public func fetchSingerDetailBundleData(
        singerMid: String,
        songCount: Int = 50,
        albumCount: Int = 50
    ) async throws -> Data {
        let trimmed = singerMid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Data() }
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "songs": [
                "module": "musichall.song_list_server",
                "method": "GetSingerSongList",
                "param": [
                    "singerMid": trimmed,
                    "order": 1,
                    "begin": 0,
                    "num": max(1, songCount)
                ]
            ],
            "albums": [
                "module": "music.musichallAlbum.AlbumListServer",
                "method": "GetAlbumList",
                "param": [
                    "singerMid": trimmed,
                    "order": 0,
                    "begin": 0,
                    "num": max(1, albumCount)
                ]
            ],
            "info": [
                "module": "music.musichallSinger.SingerInfoInter",
                "method": "GetSingerDetail",
                "param": [
                    "singer_mids": [trimmed],
                    "ex_singer": 1,
                    "wiki_singer": 1,
                    "group_singer": 1,
                    "pic": 1,
                    "photos": 0
                ]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches QQ Music real-time hot search queries.
    public func fetchHotSearchData() async throws -> Data {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "tencent_musicsoso_hotkey.HotkeyService",
                "method": "GetHotkeyForQQMusicMobile",
                "param": [
                    "remoteplace": "txt.mac.search",
                    "searchid": "1"
                ]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches QQ Music search results for songs (+ related singer `zhida`), albums, and playlists in one request.
    public func fetchSearchBundleData(
        query: String,
        numPerPage: Int = 30
    ) async throws -> Data {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Data() }
        let count = max(1, numPerPage)
        let payload: [String: Any] = [
            "comm": ["ct": 20, "cv": 1957, "uin": "0", "format": "json"],
            "songs": [
                "module": "music.search.SearchCgiService",
                "method": "DoSearchForQQMusicDesktop",
                "param": [
                    "query": trimmed,
                    "search_type": 0,
                    "num_per_page": count,
                    "page_num": 1,
                    "grp": 1
                ]
            ],
            "albums": [
                "module": "music.search.SearchCgiService",
                "method": "DoSearchForQQMusicDesktop",
                "param": [
                    "query": trimmed,
                    "search_type": 2,
                    "num_per_page": count,
                    "page_num": 1,
                    "grp": 1
                ]
            ],
            "playlists": [
                "module": "music.search.SearchCgiService",
                "method": "DoSearchForQQMusicDesktop",
                "param": [
                    "query": trimmed,
                    "search_type": 3,
                    "num_per_page": count,
                    "page_num": 1,
                    "grp": 1
                ]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    /// Fetches a specific pagination page for a QQ Music search category (`0=单曲, 2=专辑, 3=歌单`).
    public func fetchSearchPageData(
        query: String,
        searchType: Int,
        page: Int,
        numPerPage: Int = 30
    ) async throws -> Data {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Data() }
        let payload: [String: Any] = [
            "comm": ["ct": 20, "cv": 1957, "uin": "0", "format": "json"],
            "req": [
                "module": "music.search.SearchCgiService",
                "method": "DoSearchForQQMusicDesktop",
                "param": [
                    "query": trimmed,
                    "search_type": searchType,
                    "num_per_page": max(1, numPerPage),
                    "page_num": max(1, page),
                    "grp": 1
                ]
            ]
        ]
        return try await postMusicUData(payload: payload)
    }

    // MARK: - Authenticated Context & Mine / Mutation Endpoints

    private struct AuthContext: Sendable {
        let uin: String
        let key: String
        let gtk: Int
        let loginType: String
        let euin: String
        let cookieMap: [String: String]
    }

    private func requireAuthContext() async throws -> AuthContext {
        guard let raw = await cookieProvider(), !raw.isEmpty else {
            throw MediaActionError.notAuthenticated
        }
        let map = QQMusicCookieAuth.parseCookieHeader(raw)
        guard QQMusicCookieAuth.hasAuthCookies(in: map),
              let uin = QQMusicCookieAuth.extractAccountID(from: map),
              !uin.isEmpty else {
            throw MediaActionError.notAuthenticated
        }
        if lastAuthAccountKey != uin {
            lastAuthAccountKey = uin
            cachedEncryptUin = nil
            cachedLikePlaylistTid = nil
            cachedCollectedAlbumMids.removeAll()
            cachedCollectedPlaylistIDs.removeAll()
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

    private func webAuthComm(_ auth: AuthContext) -> [String: Any] {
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

    private func webkitAuthComm(_ auth: AuthContext) -> [String: Any] {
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

    private func androidWriteComm(_ auth: AuthContext) -> [String: Any] {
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
            return fromCookie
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
            AppLogger.shared.log(category: .network, level: .info, message: "QQ 音乐已解析 encrypt_uin (长度=\(euin.count))")
            return euin
        }
        AppLogger.shared.log(category: .network, level: .warn, message: "QQ 音乐未能从主页接口获取 encrypt_uin，回退使用原始账号标识")
        return auth.euin
    }

    @discardableResult
    private func verifyMusicUResponse(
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
        let primaryData = (try? await postMusicUData(payload: payload)) ?? Data()
        if let root = try? JSONSerialization.jsonObject(with: primaryData) as? [String: Any],
           let req = root["req"] as? [String: Any] {
            let reqCode = (req["code"] as? Int) ?? (req["code"] as? NSNumber)?.intValue ?? -1
            let body = req["data"] as? [String: Any]
            let list = (body?["v_list"] as? [[String: Any]]) ?? (body?["albumlist"] as? [[String: Any]]) ?? []
            AppLogger.shared.log(
                category: .network,
                level: .info,
                message: "QQ 音乐我的专辑主接口响应: reqCode=\(reqCode), items=\(list.count)"
            )
            if reqCode == 0 && !list.isEmpty {
                cacheCollectedAlbums(from: list, reset: safeOffset == 0)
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
            AppLogger.shared.log(
                category: .network,
                level: .info,
                message: "QQ 音乐我的专辑回退接口响应: code=\(cgiCode), items=\(list.count)"
            )
            if !list.isEmpty {
                cacheCollectedAlbums(from: list, reset: safeOffset == 0)
                return cgiData
            }
        }
        return primaryData
    }

    private func cacheCollectedAlbums(from list: [[String: Any]], reset: Bool) {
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
        let primaryData = (try? await postMusicUData(payload: payload)) ?? Data()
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

        AppLogger.shared.log(
            category: .network,
            level: .info,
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
                AppLogger.shared.log(category: .network, level: .info, message: "QQ 音乐自建歌单回退接口响应: count=\(list.count)")
            }
        }

        // Fallback for collected playlists: c.y.qq.com/fav/fcgi-bin/fcg_get_profile_order_asset.fcg (reqtype=3)
        if collectedCode != 0 || collectedList.isEmpty {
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
                AppLogger.shared.log(category: .network, level: .info, message: "QQ 音乐收藏歌单回退接口响应: count=\(list.count)")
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
        let primaryData = (try? await postMusicUData(payload: payload)) ?? Data()
        if let root = try? JSONSerialization.jsonObject(with: primaryData) as? [String: Any],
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
            AppLogger.shared.log(
                category: .network,
                level: .info,
                message: "QQ 音乐关注歌手主接口响应: reqCode=\(reqCode), items=\(list.count), keys=[\(keysSummary)]"
            )
            if reqCode == 0 && !list.isEmpty {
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
                level: .info,
                message: "QQ 音乐关注歌手回退接口响应: code=\(cgiCode), items=\(list.count)"
            )
            if !list.isEmpty {
                return cgiData
            }
        }
        return primaryData
    }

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
        if cachedCollectedAlbumMids.isEmpty {
            _ = try? await fetchMineCollectedAlbumsData(offset: 0, size: 100)
        }
        var fallback: [String: Bool] = [:]
        for mid in cleaned {
            fallback[mid] = cachedCollectedAlbumMids.contains(mid)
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
        if cachedCollectedPlaylistIDs.isEmpty {
            _ = try? await fetchMinePlaylistsBundleData(favOffset: 0, favSize: 100)
        }
        var fallback: [String: Bool] = [:]
        for (idStr, _) in numericPairs {
            fallback[idStr] = cachedCollectedPlaylistIDs.contains(idStr)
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
                trackNumericInfoCache[trimmed] = info
                return info
            }
        }
        throw MediaActionError.serverError("无法解析歌曲编号，请稍后重试")
    }

    private func resolveLikePlaylistTid(auth: AuthContext) async -> Int64? {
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
            "comm": androidWriteComm(auth),
            "req": [
                "module": "music.musicasset.PlaylistFavWrite",
                "method": enabled ? "FavPlaylist" : "CancelFavPlaylist",
                "param": [
                    "v_tid": [tid]
                ]
            ]
        ]
        let data = try await postMusicUData(payload: payload)
        _ = try verifyMusicUResponse(data)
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

    // MARK: - Low-Level Transport

    private func postMusicUData(payload: [String: Any]) async throws -> Data {
        guard let url = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg") else {
            throw CoreError.transport(statusCode: nil, message: "Invalid QQ Music API URL")
        }
        let bodyData = try JSONSerialization.data(withJSONObject: payload, options: [])

        var headers: [String: String] = [
            "User-Agent": QQMusicCookieAuth.desktopSafariUserAgent,
            "Accept-Language": "zh-CN,zh;q=0.9",
            "Content-Type": "application/json; charset=utf-8",
            "Referer": "\(QQMusicCookieAuth.origin)/",
            "Origin": QQMusicCookieAuth.origin
        ]
        if let cookie = await cookieProvider(), !cookie.isEmpty {
            headers["Cookie"] = QQMusicCookieAuth.normalizeCookieHeader(cookie)
        }

        let request = HTTPRequest(
            method: .post,
            url: url,
            headers: headers,
            body: bodyData,
            policy: RequestPolicy(
                totalDeadlineSeconds: 18.0,
                attemptTimeoutSeconds: 12.0,
                maxRetries: 1,
                priority: .normal,
                authScope: .publicCatalog(providerID: ProviderID.qqMusic.rawValue, storefront: "CN")
            )
        )

        let response: HTTPResponse
        do {
            response = try await transport.send(request, timeoutSeconds: 12.0)
        } catch let err as URLError {
            if err.code == .notConnectedToInternet || err.code == .networkConnectionLost {
                throw CoreError.offline
            }
            if err.code == .timedOut {
                throw CoreError.timeout
            }
            throw CoreError.transport(statusCode: nil, message: err.localizedDescription)
        }

        guard (200..<300).contains(response.statusCode) else {
            throw CoreError.server(statusCode: response.statusCode, message: "QQ 音乐接口请求失败 (HTTP \(response.statusCode))")
        }

        return response.data
    }

    private func getJSONData(urlString: String, referer: String) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw CoreError.transport(statusCode: nil, message: "Invalid QQ Music URL: \(urlString)")
        }

        var headers: [String: String] = [
            "User-Agent": QQMusicCookieAuth.desktopSafariUserAgent,
            "Accept": "application/json, text/plain, */*",
            "Accept-Language": "zh-CN,zh;q=0.9",
            "Referer": referer,
            "Origin": QQMusicCookieAuth.origin
        ]
        if let cookie = await cookieProvider(), !cookie.isEmpty {
            headers["Cookie"] = QQMusicCookieAuth.normalizeCookieHeader(cookie)
        }

        let request = HTTPRequest(
            method: .get,
            url: url,
            headers: headers,
            policy: RequestPolicy(
                totalDeadlineSeconds: 18.0,
                attemptTimeoutSeconds: 12.0,
                maxRetries: 1,
                priority: .normal,
                authScope: .publicCatalog(providerID: ProviderID.qqMusic.rawValue, storefront: "CN")
            )
        )

        let response: HTTPResponse
        do {
            response = try await transport.send(request, timeoutSeconds: 12.0)
        } catch let err as URLError {
            if err.code == .notConnectedToInternet || err.code == .networkConnectionLost {
                throw CoreError.offline
            }
            if err.code == .timedOut {
                throw CoreError.timeout
            }
            throw CoreError.transport(statusCode: nil, message: err.localizedDescription)
        }

        guard (200..<300).contains(response.statusCode) else {
            throw CoreError.server(statusCode: response.statusCode, message: "QQ 音乐接口请求失败 (HTTP \(response.statusCode))")
        }

        return response.data
    }

    private func fetchHTML(urlString: String) async throws -> String {
        guard let url = URL(string: urlString) else {
            throw CoreError.transport(statusCode: nil, message: "Invalid QQ Music URL: \(urlString)")
        }

        var headers: [String: String] = [
            "User-Agent": QQMusicCookieAuth.desktopSafariUserAgent,
            "Accept-Language": "zh-CN,zh;q=0.9",
            "Referer": "\(QQMusicCookieAuth.origin)/"
        ]
        if let cookie = await cookieProvider(), !cookie.isEmpty {
            headers["Cookie"] = QQMusicCookieAuth.normalizeCookieHeader(cookie)
        }

        let request = HTTPRequest(
            method: .get,
            url: url,
            headers: headers,
            policy: RequestPolicy(
                totalDeadlineSeconds: 18.0,
                attemptTimeoutSeconds: 12.0,
                maxRetries: 1,
                priority: .normal,
                authScope: .publicCatalog(providerID: ProviderID.qqMusic.rawValue, storefront: "CN")
            )
        )

        let response: HTTPResponse
        do {
            response = try await transport.send(request, timeoutSeconds: 12.0)
        } catch let err as URLError {
            if err.code == .notConnectedToInternet || err.code == .networkConnectionLost {
                throw CoreError.offline
            }
            if err.code == .timedOut {
                throw CoreError.timeout
            }
            throw CoreError.transport(statusCode: nil, message: err.localizedDescription)
        }

        guard (200..<300).contains(response.statusCode) else {
            throw CoreError.server(statusCode: response.statusCode, message: "QQ 音乐页面请求失败 (HTTP \(response.statusCode))")
        }

        return String(decoding: response.data, as: UTF8.self)
    }
}
