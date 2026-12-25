import XCTest
@testable import Providers
@testable import Domain

final class NetEaseMusicPhase3Tests: XCTestCase {

    // MARK: - Track Parsing

    func testParseTrackSupportsBothV3AndNewSongsSchemas() {
        let httpCover = "http://" + "music.163.com" + "/cover/18905.jpg"
        let httpsCover = "https://" + "music.163.com" + "/cover/18918.jpg"

        let v3Dict: [String: Any] = [
            "id": 186016,
            "name": "晴天",
            "ar": [["id": 6452, "name": "周杰伦"]],
            "al": ["id": 18905, "name": "叶惠美", "picUrl": httpCover],
            "dt": 269000,
            "fee": 1
        ]
        let v3Track = NetEaseMusicParser.parseTrack(from: v3Dict)
        XCTAssertNotNil(v3Track)
        XCTAssertEqual(v3Track?.id, "186016")
        XCTAssertEqual(v3Track?.title, "晴天")
        XCTAssertEqual(v3Track?.artistName, "周杰伦")
        XCTAssertEqual(v3Track?.albumTitle, "叶惠美")
        XCTAssertEqual(v3Track?.durationMs, 269000)
        XCTAssertEqual(v3Track?.isVIP, true)
        XCTAssertEqual(v3Track?.artworkURL?.scheme, "https")

        let fmDict: [String: Any] = [
            "id": 200001,
            "name": "夜曲",
            "artists": [["id": 6452, "name": "周杰伦"]],
            "album": ["id": 18918, "name": "十一月的萧邦", "picUrl": httpsCover],
            "duration": 226000,
            "fee": 8
        ]
        let fmTrack = NetEaseMusicParser.parseTrack(from: fmDict)
        XCTAssertNotNil(fmTrack)
        XCTAssertEqual(fmTrack?.id, "200001")
        XCTAssertEqual(fmTrack?.durationMs, 226000)
        XCTAssertEqual(fmTrack?.isVIP, false)
    }

    // MARK: - Home Page, Playlist Plaza, New Albums & Podcasts

    func testParseHomePageBuildsTwoCollapsibleGroups() {
        let hotJSON = """
        {
          "code": 200,
          "playlists": [
            { "id": 2001, "name": "粤语女声：永远心仪", "playCount": 1250000 }
          ]
        }
        """
        let personalizedJSON = """
        {
          "code": 200,
          "result": [
            { "id": 1001, "name": "个性化华语精选", "playCount": 880000 }
          ]
        }
        """
        let newSongsJSON = """
        {
          "code": 200,
          "result": [
            {
              "id": 5001,
              "name": "新歌一号",
              "song": {
                "id": 5001,
                "name": "新歌一号",
                "artists": [{ "name": "歌手A" }],
                "album": { "id": 900, "name": "新专辑" },
                "duration": 210000,
                "fee": 0
              }
            }
          ]
        }
        """
        let route = BrowseRoute(providerID: .neteaseMusic, scope: .catalog, kind: .tab(id: "home"))
        let page = NetEaseMusicParser.parseHomePage(
            hotPlaylistsData: Data(hotJSON.utf8),
            personalizedPlaylistsData: Data(personalizedJSON.utf8),
            dailyRecommendData: nil,
            dailySongsData: nil,
            personalizedNewSongsData: Data(newSongsJSON.utf8),
            route: route,
            scope: .catalog
        )

        XCTAssertEqual(page.title, "首页")
        XCTAssertEqual(page.sections.first?.groupTitle, "热门推荐")
        XCTAssertEqual(page.sections.first?.title, "全部")
        XCTAssertEqual(page.sections.first?.items.first?.title, "粤语女声：永远心仪")
        XCTAssertEqual(page.sections.first?.items.first?.subtitle, "125.0万次播放")
        let personalSongs = page.sections.first(where: { $0.id == "netease_home_daily_songs" })
        XCTAssertEqual(personalSongs?.groupTitle, "个性化推荐")
        XCTAssertEqual(personalSongs?.items.first?.title, "新歌一号")
        let personalPlaylists = page.sections.first(where: { $0.id == "netease_home_daily_pl" })
        XCTAssertEqual(personalPlaylists?.groupTitle, "个性化推荐")
        XCTAssertEqual(personalPlaylists?.items.first?.title, "个性化华语精选")
    }

    func testPlaylistPlazaNewAlbumsAndPodcastDefaults() {
        // 歌单页左侧首项为「全部歌单」
        let cats = NetEaseMusicParser.parsePlaylistCatalogue(Data())
        XCTAssertEqual(cats.first?.displayTitle, "全部歌单")
        XCTAssertNil(cats.first?.groupID)

        // 新碟默认首项为「热门新碟」
        XCTAssertEqual(NetEaseMusicParser.newAlbumAreas.first?.code, "HOT")
        XCTAssertEqual(NetEaseMusicParser.newAlbumAreas.first?.name, "热门新碟")

        // 播客页默认显示「推荐节目」且可解析为可播放曲目
        let programJSON = """
        {
          "code": 200,
          "programs": [
            {
              "id": 3001,
              "name": "深夜电台第一期",
              "duration": 180000,
              "listenerCount": 52000,
              "dj": { "nickname": "主播小K" },
              "radio": { "name": "夜听播客" },
              "mainSong": { "id": 90001, "name": "深夜电台第一期", "duration": 180000 }
            }
          ]
        }
        """
        let route = BrowseRoute(providerID: .neteaseMusic, scope: .catalog, kind: .tab(id: "podcast"))
        let podcastPage = NetEaseMusicParser.buildPodcastPage(
            recommendedProgramsData: Data(programJSON.utf8),
            route: route,
            scope: .catalog
        )
        XCTAssertEqual(podcastPage.title, "播客")
        XCTAssertEqual(podcastPage.sections.first?.title, "推荐节目")
        XCTAssertEqual(podcastPage.sections.first?.items.count, 1)
        XCTAssertEqual(podcastPage.sections.first?.items.first?.track?.id, "90001")
    }

    // MARK: - Toplist & Playlist Detail Pagination

    func testParseToplistCatalogSeparatesOfficialAndFeatured() {
        let json = """
        {
          "code": 200,
          "list": [
            { "id": 19723756, "name": "飙升榜", "ToplistType": "S", "updateFrequency": "每天更新" },
            { "id": 991319590, "name": "云音乐说唱榜", "updateFrequency": "每周五更新" }
          ]
        }
        """
        let entries = NetEaseMusicParser.parseToplistCatalog(Data(json.utf8))
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].groupTitle, "官方榜")
        XCTAssertEqual(entries[1].groupTitle, "全球与精选榜")
    }

    func testParsePlaylistDetailMetaExtractsAllTrackIDsForPagination() {
        let json = """
        {
          "code": 200,
          "playlist": {
            "trackCount": 120,
            "tracks": [
              { "id": 11, "name": "Song 11", "ar": [{"name": "A"}], "al": {"id": 1, "name": "Alb"}, "dt": 180000 }
            ],
            "trackIds": [
              { "id": 11 },
              { "id": 12 },
              { "id": 13 }
            ]
          }
        }
        """
        let meta = NetEaseMusicParser.parsePlaylistDetailMeta(Data(json.utf8))
        XCTAssertEqual(meta.totalCount, 120)
        XCTAssertEqual(meta.embeddedTracks.count, 1)
        XCTAssertEqual(meta.allTrackIDs, ["11", "12", "13"])
    }

    // MARK: - Artist Filter, Detail & Search

    func testArtistFilterParamsRoundTrip() {
        let params = NetEaseMusicParser.ArtistFilterParams(area: 7, type: 1, initial: 65)
        let decoded = NetEaseMusicParser.ArtistFilterParams.decode(from: params.encodedParams)
        XCTAssertEqual(decoded, params)
    }

    func testParseHotSearchAndSearchBundle() {
        let hotJSON = """
        {
          "code": 200,
          "data": [
            { "searchWord": "周杰伦" },
            { "searchWord": "林俊杰" },
            { "searchWord": "周杰伦" }
          ]
        }
        """
        let hot = NetEaseMusicParser.parseHotSearchQueries(Data(hotJSON.utf8), limit: 5)
        XCTAssertEqual(hot, ["周杰伦", "林俊杰"])

        let songsJSON = """
        {
          "code": 200,
          "result": {
            "songCount": 100,
            "songs": [
              { "id": 186016, "name": "晴天", "ar": [{"name": "周杰伦"}], "al": {"id": 18905, "name": "叶惠美"}, "dt": 269000 }
            ]
          }
        }
        """
        let artistsJSON = """
        {
          "code": 200,
          "result": {
            "artists": [
              { "id": 6452, "name": "周杰伦", "musicSize": 500, "albumSize": 35 }
            ]
          }
        }
        """
        let route = BrowseRoute(providerID: .neteaseMusic, scope: .catalog, kind: .search(query: "周杰伦", filter: nil, scope: .catalog))
        let page = NetEaseMusicParser.parseSearchBundle(
            songsData: Data(songsJSON.utf8),
            albumsData: nil,
            playlistsData: nil,
            artistsData: Data(artistsJSON.utf8),
            query: "周杰伦",
            limit: 30,
            route: route,
            scope: .catalog
        )

        XCTAssertEqual(page.topResult?.card.title, "周杰伦")
        XCTAssertEqual(page.sections.count, 3)
        XCTAssertEqual(page.sections[0].items.count, 1)
        XCTAssertEqual(page.sections[0].nextCursor?.opaqueToken, "netease_search:1:1:周杰伦")
    }
}
