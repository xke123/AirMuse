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

    public init(
        transport: any HTTPTransportProtocol = URLSessionHTTPTransport(),
        cookieProvider: @escaping CookieProvider
    ) {
        self.transport = transport
        self.cookieProvider = cookieProvider
    }

    /// Fetches the Music Hall homepage (`https://y.qq.com/`) HTML.
    public func fetchHomePageHTML() async throws -> String {
        try await fetchHTML(urlString: "\(QQMusicCookieAuth.origin)/")
    }

    /// Fetches a playlist detail page HTML (`https://y.qq.com/n/ryqq/playlist/{id}`).
    public func fetchPlaylistPageHTML(playlistID: String) async throws -> String {
        try await fetchHTML(urlString: "\(QQMusicCookieAuth.origin)/n/ryqq/playlist/\(playlistID)")
    }

    /// Fetches playlists for a homepage / plaza category tag via `playlist.PlayListPlazaServer.get_playlist_by_category`.
    public func fetchPlaylistsByCategoryData(categoryID: Int, page: Int = 1, size: Int = 30) async throws -> Data {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req": [
                "module": "playlist.PlayListPlazaServer",
                "method": "get_playlist_by_category",
                "param": [
                    "id": categoryID,
                    "curPage": max(1, page),
                    "size": size,
                    "order": 5,
                    "titleid": categoryID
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
