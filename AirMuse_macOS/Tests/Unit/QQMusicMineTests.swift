import XCTest
import Domain
import Infrastructure
@testable import Providers

private final class QQMineMockTransport: HTTPTransportProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [HTTPRequest] = []
    var handler: (@Sendable (HTTPRequest) async throws -> HTTPResponse)?

    var requests: [HTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    func send(_ request: HTTPRequest, timeoutSeconds: TimeInterval) async throws -> HTTPResponse {
        lock.lock()
        _requests.append(request)
        lock.unlock()
        if let handler {
            return try await handler(request)
        }
        return HTTPResponse(statusCode: 200, headers: [:], data: Data())
    }
}

final class QQMusicMineTests: XCTestCase {

    private let wechatCookie = "wxuin=99887766; qm_keyst=W_X_test_key; euin=oK6l7Kvi7w**"

    private func makeClient(transport: QQMineMockTransport, cookie: String? = nil) -> QQMusicWebClient {
        let token = cookie ?? wechatCookie
        return QQMusicWebClient(transport: transport) { token }
    }

    // MARK: - WeChat Auth Helpers

    func testWeChatAuthParameters() {
        let map = QQMusicCookieAuth.parseCookieHeader(wechatCookie)
        XCTAssertEqual(QQMusicCookieAuth.tmeLoginType(from: map), "1")
        XCTAssertEqual(QQMusicCookieAuth.encryptUin(from: map), "oK6l7Kvi7w**")
        XCTAssertEqual(QQMusicCookieAuth.gTK(from: map), QQMusicCookieAuth.hash33(for: "W_X_test_key"))
    }

    // MARK: - Empty List With total == 0 Skips Fallback

    func testCollectedAlbumsTotalZeroSkipsFallback() async throws {
        let transport = QQMineMockTransport()
        transport.handler = { req in
            let body = #"{"code":0,"req":{"code":0,"data":{"total":0,"v_list":[]}}}"#
            return HTTPResponse(statusCode: 200, headers: [:], data: Data(body.utf8))
        }
        let client = makeClient(transport: transport)
        _ = try await client.fetchMineCollectedAlbumsData(offset: 0, size: 30)

        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(transport.requests[0].url.host, "u.y.qq.com")
    }

    func testCollectedPlaylistsTotalZeroSkipsCollectedFallback() async throws {
        let transport = QQMineMockTransport()
        transport.handler = { req in
            let body = #"""
            {
              "code": 0,
              "created": {"code": 0, "data": {"v_playlist": [{"dirId": 201, "tid": 123456, "dirName": "我喜欢"}]}},
              "collected": {"code": 0, "data": {"total": 0, "v_list": []}}
            }
            """#
            return HTTPResponse(statusCode: 200, headers: [:], data: Data(body.utf8))
        }
        let client = makeClient(transport: transport)
        _ = try await client.fetchMinePlaylistsBundleData(favOffset: 0, favSize: 50)

        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(transport.requests[0].url.host, "u.y.qq.com")
    }

    // MARK: - Primary Error Propagation

    func testMineAlbumsThrowsWhenPrimaryAndFallbackFail() async {
        let transport = QQMineMockTransport()
        transport.handler = { _ in
            throw URLError(.notConnectedToInternet)
        }
        let client = makeClient(transport: transport)
        do {
            _ = try await client.fetchMineCollectedAlbumsData(offset: 0, size: 30)
            XCTFail("Expected error to be propagated instead of returning empty Data")
        } catch let err as CoreError {
            XCTAssertEqual(err, .offline)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    // MARK: - Fallback Cache Boundary Safety

    func testAlbumFavoriteFallbackDoesNotFalselyMarkUnloadedItemsFalseWhenIncomplete() async throws {
        let transport = QQMineMockTransport()
        transport.handler = { req in
            guard let bodyData = req.body,
                  let text = String(data: bodyData, encoding: .utf8) else {
                return HTTPResponse(statusCode: 200, headers: [:], data: Data())
            }
            if text.contains("IsAlbumFan") {
                return HTTPResponse(statusCode: 200, headers: [:], data: Data(#"{"code":0,"req":{"code":500001,"data":{}}}"#.utf8))
            }
            if text.contains("GetAlbumFavInfo_v2") {
                let json = #"{"code":0,"req":{"code":0,"data":{"total":150,"v_list":[{"mid":"ALB_IN_PAGE1"}]}}}"#
                return HTTPResponse(statusCode: 200, headers: [:], data: Data(json.utf8))
            }
            return HTTPResponse(statusCode: 200, headers: [:], data: Data())
        }

        let client = makeClient(transport: transport)
        let statuses = try await client.queryAlbumFavoriteStatuses(albumMids: ["ALB_IN_PAGE1", "ALB_BEYOND_100"])
        XCTAssertEqual(statuses["ALB_IN_PAGE1"], true)
        XCTAssertNil(statuses["ALB_BEYOND_100"], "Must not falsely report false when cache is incomplete")
    }

    func testPlaylistFavoriteFallbackReportsFalseOnlyWhenCacheComplete() async throws {
        let transport = QQMineMockTransport()
        transport.handler = { req in
            guard let bodyData = req.body,
                  let text = String(data: bodyData, encoding: .utf8) else {
                return HTTPResponse(statusCode: 200, headers: [:], data: Data())
            }
            if text.contains("IsPlaylistFan") {
                return HTTPResponse(statusCode: 200, headers: [:], data: Data(#"{"code":0,"req":{"code":500001,"data":{}}}"#.utf8))
            }
            if text.contains("GetPlaylistFavInfo_v2") {
                let json = #"""
                {
                  "code": 0,
                  "created": {"code": 0, "data": {"v_playlist": [{"dirId": 201, "tid": 111, "dirName": "我喜欢"}]}},
                  "collected": {"code": 0, "data": {"total": 1, "v_list": [{"tid": 9001, "dissname": "A"}]}}
                }
                """#
                return HTTPResponse(statusCode: 200, headers: [:], data: Data(json.utf8))
            }
            return HTTPResponse(statusCode: 200, headers: [:], data: Data())
        }

        let client = makeClient(transport: transport)
        let statuses = try await client.queryPlaylistFavoriteStatuses(playlistIDs: ["9001", "9002"])
        XCTAssertEqual(statuses["9001"], true)
        XCTAssertEqual(statuses["9002"], false)
    }

    // MARK: - Encrypt UIN Backoff

    func testResolveEncryptUinBacksOffAfterFailure() async throws {
        let transport = QQMineMockTransport()
        transport.handler = { req in
            if req.url.path.contains("fcg_get_profile_homepage") {
                return HTTPResponse(statusCode: 500, headers: [:], data: Data())
            }
            let body = #"{"code":0,"req":{"code":0,"data":{"total":0,"v_list":[]}}}"#
            return HTTPResponse(statusCode: 200, headers: [:], data: Data(body.utf8))
        }
        // Omit euin cookie so resolveEncryptUin must hit homepage CGI
        let client = makeClient(transport: transport, cookie: "wxuin=99887766; qm_keyst=W_X_test_key")
        _ = try await client.fetchMineCollectedAlbumsData(offset: 0, size: 30)
        _ = try await client.fetchMineCollectedAlbumsData(offset: 0, size: 30)

        let profileCalls = transport.requests.filter { $0.url.path.contains("fcg_get_profile_homepage") }
        XCTAssertEqual(profileCalls.count, 1, "Should back off instead of retrying failed encrypt_uin lookup on every request")
    }

    // MARK: - Offline Mine Parsers

    func testParseMineCollectedAlbumsClassicCGIWithUnixTimestamp() {
        let json = #"""
        {
          "code": 0,
          "data": {
            "totalalbum": 2,
            "albumlist": [
              {
                "albummid": "001ABC",
                "albumname": "测试专辑",
                "singername": "周深",
                "pubtime": 1704067200
              }
            ]
          }
        }
        """#
        let scope = ResourceScope.catalog(region: "CN")
        let section = QQMusicHomeParser.parseMineCollectedAlbumsPage(Data(json.utf8), offset: 0, scope: scope)
        XCTAssertEqual(section.items.count, 1)
        XCTAssertEqual(section.items[0].identity.opaqueID, "001ABC")
        XCTAssertEqual(section.items[0].subtitle, "周深 · 2024-01-01")
        XCTAssertEqual(section.nextCursor?.opaqueToken, "qq_mine_albums:1")
    }

    func testParseMinePlaylistsFiltersLikeDirAndParsesFallbackKeys() {
        let json = #"""
        {
          "created": {
            "code": 0,
            "data": {
              "disslist": [
                {"dirid": 201, "tid": 100, "dirname": "我喜欢"},
                {"dirid": 1, "tid": 200, "dirname": "通勤歌单", "song_cnt": 12}
              ]
            }
          },
          "collected": {
            "code": 0,
            "data": {
              "cdlist": [
                {"dissid": 200, "dissname": "重复歌单"},
                {"dissid": 300, "dissname": "收藏的歌单", "creator": {"name": "官方"}, "songnum": 20}
              ]
            }
          }
        }
        """#
        let scope = ResourceScope.catalog(region: "CN")
        let section = QQMusicHomeParser.parseMinePlaylistsSection(Data(json.utf8), scope: scope)
        XCTAssertEqual(section.items.map(\.identity.opaqueID), ["200", "300"])
        XCTAssertEqual(section.items[0].subtitle, "自建歌单 · 12 首")
        XCTAssertEqual(section.items[1].subtitle, "收藏歌单 · 官方 · 20 首")
    }

    func testParseMineFollowedSingersClassicCGIFallback() {
        let json = #"""
        {
          "code": 0,
          "data": {
            "totalnum": 1,
            "list": [
              {"singermid": "003fA5G40k6hKc", "singername": "周深"}
            ]
          }
        }
        """#
        let scope = ResourceScope.catalog(region: "CN")
        let section = QQMusicHomeParser.parseMineFollowedSingersPage(Data(json.utf8), offset: 0, scope: scope)
        XCTAssertEqual(section.items.count, 1)
        XCTAssertEqual(section.items[0].identity.kind, .artist)
        XCTAssertEqual(section.items[0].identity.opaqueID, "003fA5G40k6hKc")
        XCTAssertEqual(section.items[0].title, "周深")
        XCTAssertNil(section.nextCursor)
    }
}
