import Foundation
import Domain
import Infrastructure

// MARK: - NetEaseMusicWebClient + Catalog, Search & Details

extension NetEaseMusicWebClient {

    // MARK: - Home (首页: 推荐歌单 & 新歌速递)

    /// Fetches personalized recommended playlists (`/weapi/personalized/playlist`).
    public func fetchPersonalizedPlaylistsData(limit: Int = 30) async throws -> Data {
        let payload: [String: Any] = [
            "limit": limit,
            "total": true,
            "n": 1000
        ]
        return try await postWeapi(
            weapiPath: "/weapi/personalized/playlist",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Fetches daily recommended playlists for authenticated users (`/weapi/v1/discovery/recommend/resource`).
    public func fetchDailyRecommendPlaylistsData() async throws -> Data {
        return try await postWeapi(
            weapiPath: "/weapi/v1/discovery/recommend/resource",
            payload: [:],
            allowAnonymousFallback: false
        )
    }

    /// Fetches daily recommended songs for authenticated users (`/weapi/v3/discovery/recommend/songs`).
    public func fetchDailyRecommendSongsData() async throws -> Data {
        return try await postWeapi(
            weapiPath: "/weapi/v3/discovery/recommend/songs",
            payload: [:],
            allowAnonymousFallback: false
        )
    }

    /// Fetches personalized recommended new songs (`/weapi/personalized/newsong`).
    public func fetchPersonalizedNewSongsData(limit: Int = 30) async throws -> Data {
        let payload: [String: Any] = [
            "type": "recommend",
            "limit": limit,
            "areaId": 0
        ]
        return try await postWeapi(
            weapiPath: "/weapi/personalized/newsong",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Fetches top/hot playlists by category (`/weapi/playlist/list`).
    public func fetchTopPlaylistsData(
        category: String = "全部",
        order: String = "hot",
        offset: Int = 0,
        limit: Int = 30
    ) async throws -> Data {
        let payload: [String: Any] = [
            "cat": category,
            "order": order,
            "limit": limit,
            "offset": offset,
            "total": true
        ]
        return try await postWeapi(
            weapiPath: "/weapi/playlist/list",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Fetches new songs by region (`/weapi/v1/discovery/new/songs`).
    /// `areaType`: 0=全部, 7=华语, 96=欧美, 8=日本, 16=韩国.
    public func fetchNewSongsData(areaType: Int = 0) async throws -> Data {
        let payload: [String: Any] = [
            "areaId": areaType,
            "total": true
        ]
        return try await postWeapi(
            weapiPath: "/weapi/v1/discovery/new/songs",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    // MARK: - Discover (新发现: 排行榜 / 新碟 / 歌手)

    /// Fetches all official and featured toplists (`/weapi/toplist`).
    public func fetchToplistCatalogData() async throws -> Data {
        return try await postWeapi(
            weapiPath: "/weapi/toplist",
            payload: [:],
            allowAnonymousFallback: true
        )
    }

    /// Fetches hot/featured new albums (`/weapi/discovery/newAlbum`).
    public func fetchHotNewAlbumsData() async throws -> Data {
        return try await postWeapi(
            weapiPath: "/weapi/discovery/newAlbum",
            payload: [:],
            allowAnonymousFallback: true
        )
    }

    /// Fetches new albums by area (`/weapi/album/new`).
    /// `area`: "ALL", "ZH", "EA", "KR", "JP".
    public func fetchNewAlbumsData(
        area: String = "ALL",
        offset: Int = 0,
        limit: Int = 30
    ) async throws -> Data {
        let payload: [String: Any] = [
            "area": area,
            "limit": limit,
            "offset": offset,
            "total": true
        ]
        return try await postWeapi(
            weapiPath: "/weapi/album/new",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Fetches recommended/top artists (`/weapi/artist/top`).
    public func fetchTopArtistsData(
        offset: Int = 0,
        limit: Int = 60
    ) async throws -> Data {
        let payload: [String: Any] = [
            "limit": limit,
            "offset": offset,
            "total": true
        ]
        return try await postWeapi(
            weapiPath: "/weapi/artist/top",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Fetches signed/resident artists (`/weapi/artist/list`, `cat=5001`).
    public func fetchSignedArtistsData(
        offset: Int = 0,
        limit: Int = 60
    ) async throws -> Data {
        let payload: [String: Any] = [
            "categoryCode": "5001",
            "cat": 5001,
            "limit": limit,
            "offset": offset,
            "total": true
        ]
        return try await postWeapi(
            weapiPath: "/weapi/artist/list",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Fetches filtered artist list (`/weapi/v1/artist/list`).
    /// `type`: -1=全部, 1=男歌手, 2=女歌手, 3=乐队/组合
    /// `area`: -1=全部, 7=华语, 96=欧美, 8=日本, 16=韩国, 0=其他
    /// `initial`: -1=热门, 65..90=A..Z, 0=#
    public func fetchArtistListData(
        type: Int = -1,
        area: Int = -1,
        initial: Int = -1,
        offset: Int = 0,
        limit: Int = 60
    ) async throws -> Data {
        let payload: [String: Any] = [
            "type": type,
            "area": area,
            "initial": initial,
            "limit": limit,
            "offset": offset,
            "total": true
        ]
        return try await postWeapi(
            weapiPath: "/weapi/v1/artist/list",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    // MARK: - Playlist Plaza (歌单广场)

    /// Fetches all playlist categories and grouped tags (`/weapi/playlist/catalogue`).
    public func fetchPlaylistCatalogueData() async throws -> Data {
        return try await postWeapi(
            weapiPath: "/weapi/playlist/catalogue",
            payload: [:],
            allowAnonymousFallback: true
        )
    }

    // MARK: - Radar / Roaming (漫游 / 私人 FM)

    /// Fetches a batch of Personal FM tracks (`/weapi/v1/radio/get`).
    public func fetchPersonalFMData() async throws -> Data {
        return try await postWeapi(
            weapiPath: "/weapi/v1/radio/get",
            payload: [:],
            allowAnonymousFallback: true
        )
    }

    /// Fetches curated high-quality playlists (`/weapi/playlist/highquality/list`).
    public func fetchHighQualityPlaylistsData(
        category: String = "全部",
        limit: Int = 30
    ) async throws -> Data {
        let payload: [String: Any] = [
            "cat": category,
            "limit": limit,
            "lasttime": 0,
            "total": true
        ]
        return try await postWeapi(
            weapiPath: "/weapi/playlist/highquality/list",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    // MARK: - Podcasts / DJ Programs (播客与推荐节目)

    /// Fetches recommended podcast / DJ programs (`/weapi/program/recommend/v1`).
    public func fetchRecommendedProgramsData(limit: Int = 30, offset: Int = 0) async throws -> Data {
        let payload: [String: Any] = [
            "cateId": "",
            "limit": limit,
            "offset": offset
        ]
        return try await postWeapi(
            weapiPath: "/weapi/program/recommend/v1",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Fetches podcast / DJ program toplist (`/weapi/program/toplist/v1`).
    public func fetchProgramToplistData(limit: Int = 30, offset: Int = 0) async throws -> Data {
        let payload: [String: Any] = [
            "limit": limit,
            "offset": offset
        ]
        return try await postWeapi(
            weapiPath: "/weapi/program/toplist/v1",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Fetches recommended podcast / DJ radio stations (`/weapi/djradio/recommend/v1`).
    public func fetchRecommendedDJRadiosData(limit: Int = 30) async throws -> Data {
        let payload: [String: Any] = [
            "limit": limit
        ]
        return try await postWeapi(
            weapiPath: "/weapi/djradio/recommend/v1",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Fetches hot podcast / DJ radio stations (`/weapi/djradio/hot/v1`).
    public func fetchHotDJRadiosData(offset: Int = 0, limit: Int = 30) async throws -> Data {
        let payload: [String: Any] = [
            "limit": limit,
            "offset": offset
        ]
        return try await postWeapi(
            weapiPath: "/weapi/djradio/hot/v1",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Fetches podcast / DJ radio category list (`/weapi/djradio/catelist`).
    public func fetchDJRadioCategoriesData() async throws -> Data {
        return try await postWeapi(
            weapiPath: "/weapi/djradio/catelist",
            payload: [:],
            allowAnonymousFallback: true
        )
    }

    /// Fetches hot podcast / DJ radio stations by category (`/weapi/dj/radio/hot`).
    public func fetchDJRadiosByCategoryData(cateID: Int, offset: Int = 0, limit: Int = 30) async throws -> Data {
        let payload: [String: Any] = [
            "cateId": cateID,
            "limit": limit,
            "offset": offset
        ]
        return try await postWeapi(
            weapiPath: "/weapi/dj/radio/hot",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Fetches episodes of a podcast / DJ radio station (`/weapi/dj/program/byradio`).
    public func fetchDJRadioProgramsData(
        radioID: String,
        offset: Int = 0,
        limit: Int = 60
    ) async throws -> Data {
        let numericID = try Self.parseNumericID(radioID, label: "播客")
        let payload: [String: Any] = [
            "radioId": numericID,
            "limit": limit,
            "offset": offset,
            "asc": false
        ]
        return try await postWeapi(
            weapiPath: "/weapi/dj/program/byradio",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    // MARK: - Search & Hot Search (搜索与热搜)

    /// Fetches hot search queries (`/weapi/search/hot/detail`, falling back to `/weapi/search/hot`).
    public func fetchHotSearchData() async throws -> Data {
        if let detailData = try? await postWeapi(
            weapiPath: "/weapi/search/hot/detail",
            payload: [:],
            allowAnonymousFallback: true
        ), !detailData.isEmpty {
            return detailData
        }
        return try await postWeapi(
            weapiPath: "/weapi/search/hot",
            payload: ["type": 1111],
            allowAnonymousFallback: true
        )
    }

    /// Searches NetEase Cloud Music catalog (`/weapi/cloudsearch/get/web`).
    /// `type`: 1=单曲, 10=专辑, 100=歌手, 1000=歌单.
    public func fetchSearchData(
        query: String,
        type: Int,
        offset: Int = 0,
        limit: Int = 30
    ) async throws -> Data {
        let payload: [String: Any] = [
            "s": query,
            "type": type,
            "limit": limit,
            "offset": offset,
            "total": true
        ]
        return try await postWeapi(
            weapiPath: "/weapi/cloudsearch/get/web",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    // MARK: - Details (歌单 / 专辑 / 歌手 / 歌曲批量详情)

    /// Fetches playlist metadata, embedded tracks, and full `trackIds` array (`/weapi/v6/playlist/detail`).
    public func fetchPlaylistDetailData(playlistID: String) async throws -> Data {
        let numericID = try Self.parseNumericID(playlistID, label: "歌单")
        let payload: [String: Any] = [
            "id": numericID,
            "n": 100000,
            "s": 8
        ]
        return try await postWeapi(
            weapiPath: "/weapi/v6/playlist/detail",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Batch-fetches full track objects (`/weapi/v3/song/detail`), automatically chunking >200 IDs.
    public func fetchSongDetailsData(songIDs: [String]) async throws -> Data {
        let validIDs = songIDs.compactMap { Int64($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard !validIDs.isEmpty else {
            return Data("{\"songs\":[]}".utf8)
        }
        let maxBatchSize = 200
        if validIDs.count <= maxBatchSize {
            let cArray = validIDs.map { "{\"id\":\($0)}" }.joined(separator: ",")
            return try await postWeapi(
                weapiPath: "/weapi/v3/song/detail",
                payload: ["c": "[\(cArray)]"],
                allowAnonymousFallback: true
            )
        }
        var mergedSongs: [[String: Any]] = []
        var mergedPrivileges: [[String: Any]] = []
        var start = 0
        while start < validIDs.count {
            let end = min(validIDs.count, start + maxBatchSize)
            let slice = validIDs[start..<end]
            let cArray = slice.map { "{\"id\":\($0)}" }.joined(separator: ",")
            let chunkData = try await postWeapi(
                weapiPath: "/weapi/v3/song/detail",
                payload: ["c": "[\(cArray)]"],
                allowAnonymousFallback: true
            )
            if let root = try? JSONSerialization.jsonObject(with: chunkData) as? [String: Any] {
                if let songs = root["songs"] as? [[String: Any]] {
                    mergedSongs.append(contentsOf: songs)
                }
                if let privs = root["privileges"] as? [[String: Any]] {
                    mergedPrivileges.append(contentsOf: privs)
                }
            }
            start = end
        }
        let combined: [String: Any] = [
            "code": 200,
            "songs": mergedSongs,
            "privileges": mergedPrivileges
        ]
        return (try? JSONSerialization.data(withJSONObject: combined)) ?? Data("{\"songs\":[]}".utf8)
    }

    /// Fetches album metadata and tracklist (`/weapi/v1/album/{id}`).
    public func fetchAlbumDetailData(albumID: String) async throws -> Data {
        let numericID = try Self.parseNumericID(albumID, label: "专辑")
        return try await postWeapi(
            weapiPath: "/weapi/v1/album/\(numericID)",
            payload: [:],
            allowAnonymousFallback: true
        )
    }

    /// Fetches artist profile and top songs (`/weapi/v1/artist/{id}`).
    public func fetchArtistTopSongsData(artistID: String) async throws -> Data {
        let numericID = try Self.parseNumericID(artistID, label: "歌手")
        return try await postWeapi(
            weapiPath: "/weapi/v1/artist/\(numericID)",
            payload: [:],
            allowAnonymousFallback: true
        )
    }

    /// Fetches artist albums (`/weapi/artist/albums/{id}`).
    public func fetchArtistAlbumsData(
        artistID: String,
        offset: Int = 0,
        limit: Int = 50
    ) async throws -> Data {
        let numericID = try Self.parseNumericID(artistID, label: "歌手")
        let payload: [String: Any] = [
            "limit": limit,
            "offset": offset,
            "total": true
        ]
        return try await postWeapi(
            weapiPath: "/weapi/artist/albums/\(numericID)",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    /// Fetches artist biography and introduction sections (`/weapi/artist/desc`).
    public func fetchArtistDescData(artistID: String) async throws -> Data {
        let numericID = try Self.parseNumericID(artistID, label: "歌手")
        return try await postWeapi(
            weapiPath: "/weapi/artist/desc",
            payload: ["id": numericID],
            allowAnonymousFallback: true
        )
    }
}
