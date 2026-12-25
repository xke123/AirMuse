import Foundation
import Testing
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
        lock.withLock {
            _requests.append(request)
        }
        if let handler {
            return try await handler(request)
        }
        return HTTPResponse(statusCode: 200, headers: [:], data: Data(), url: URL(string: "https://mock.local")!)
    }
}

@Suite("QQMusicMineTests")
struct QQMusicMineTests {

    private let wechatCookie = "wxuin=99887766; qm_keyst=W_X_test_key; euin=oK6l7Kvi7w**"

    private func makeClient(transport: QQMineMockTransport, cookie: String? = nil) -> QQMusicWebClient {
        let token = cookie ?? wechatCookie
        return QQMusicWebClient(transport: transport) { token }
    }

    // MARK: - WeChat Auth Helpers

    @Test func testWeChatAuthParameters() {
        let map = QQMusicCookieAuth.parseCookieHeader(wechatCookie)
        #expect(QQMusicCookieAuth.tmeLoginType(from: map) == "1")
        #expect(QQMusicCookieAuth.encryptUin(from: map) == "oK6l7Kvi7w**")
        #expect(QQMusicCookieAuth.gTK(from: map) == QQMusicCookieAuth.hash33(for: "W_X_test_key"))
    }

    // MARK: - Empty List With total == 0 Skips Fallback

    @Test func testCollectedAlbumsTotalZeroSkipsFallback() async throws {
        let transport = QQMineMockTransport()
        transport.handler = { req in
            let body = #"{"code":0,"req":{"code":0,"data":{"total":0,"v_list":[]}}}"#
            return HTTPResponse(statusCode: 200, headers: [:], data: Data(body.utf8), url: URL(string: "https://mock.local")!)
        }
        let client = makeClient(transport: transport)
        _ = try await client.fetchMineCollectedAlbumsData(offset: 0, size: 30)

        #expect(transport.requests.count == 1)
        #expect(transport.requests[0].url.host == "u.y.qq.com")
    }

    @Test func testCollectedPlaylistsTotalZeroSkipsCollectedFallback() async throws {
        let transport = QQMineMockTransport()
        transport.handler = { req in
            let body = #"""
            {
              "code": 0,
              "created": {"code": 0, "data": {"v_playlist": [{"dirId": 201, "tid": 123456, "dirName": "我喜欢"}]}},
              "collected": {"code": 0, "data": {"total": 0, "v_list": []}}
            }
            """#
            return HTTPResponse(statusCode: 200, headers: [:], data: Data(body.utf8), url: URL(string: "https://mock.local")!)
        }
        let client = makeClient(transport: transport)
        _ = try await client.fetchMinePlaylistsBundleData(favOffset: 0, favSize: 50)

        #expect(transport.requests.count == 1)
        #expect(transport.requests[0].url.host == "u.y.qq.com")
    }

    // MARK: - Primary Error Propagation

    @Test func testMineAlbumsThrowsWhenPrimaryAndFallbackFail() async {
        let transport = QQMineMockTransport()
        transport.handler = { _ in
            throw URLError(.notConnectedToInternet)
        }
        let client = makeClient(transport: transport)
        do {
            _ = try await client.fetchMineCollectedAlbumsData(offset: 0, size: 30)
            Issue.record("Expected error to be propagated instead of returning empty Data")
        } catch let err as CoreError {
            #expect(err == .offline)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    // MARK: - Fallback Cache Boundary Safety

    @Test func testAlbumFavoriteFallbackDoesNotFalselyMarkUnloadedItemsFalseWhenIncomplete() async throws {
        let transport = QQMineMockTransport()
        transport.handler = { req in
            guard let bodyData = req.body,
                  let text = String(data: bodyData, encoding: .utf8) else {
                return HTTPResponse(statusCode: 200, headers: [:], data: Data(), url: URL(string: "https://mock.local")!)
            }
            if text.contains("IsAlbumFan") {
                return HTTPResponse(statusCode: 200, headers: [:], data: Data(#"{"code":0,"req":{"code":500001,"data":{}}}"#.utf8), url: URL(string: "https://mock.local")!)
            }
            if text.contains("GetAlbumFavInfo_v2") {
                let json = #"{"code":0,"req":{"code":0,"data":{"total":150,"v_list":[{"mid":"ALB_IN_PAGE1"}]}}}"#
                return HTTPResponse(statusCode: 200, headers: [:], data: Data(json.utf8), url: URL(string: "https://mock.local")!)
            }
            return HTTPResponse(statusCode: 200, headers: [:], data: Data(), url: URL(string: "https://mock.local")!)
        }

        let client = makeClient(transport: transport)
        let statuses = try await client.queryAlbumFavoriteStatuses(albumMids: ["ALB_IN_PAGE1", "ALB_BEYOND_100"])
        #expect(statuses["ALB_IN_PAGE1"] == true)
        #expect(statuses["ALB_BEYOND_100"] == nil, "Must not falsely report false when cache is incomplete")
    }

    @Test func testPlaylistFavoriteFallbackReportsFalseOnlyWhenCacheComplete() async throws {
        let transport = QQMineMockTransport()
        transport.handler = { req in
            guard let bodyData = req.body,
                  let text = String(data: bodyData, encoding: .utf8) else {
                return HTTPResponse(statusCode: 200, headers: [:], data: Data(), url: URL(string: "https://mock.local")!)
            }
            if text.contains("IsPlaylistFan") {
                return HTTPResponse(statusCode: 200, headers: [:], data: Data(#"{"code":0,"req":{"code":500001,"data":{}}}"#.utf8), url: URL(string: "https://mock.local")!)
            }
            if text.contains("GetPlaylistFavInfo_v2") {
                let json = #"""
                {
                  "code": 0,
                  "created": {"code": 0, "data": {"v_playlist": [{"dirId": 201, "tid": 111, "dirName": "我喜欢"}]}},
                  "collected": {"code": 0, "data": {"total": 1, "v_list": [{"tid": 9001, "dissname": "A"}]}}
                }
                """#
                return HTTPResponse(statusCode: 200, headers: [:], data: Data(json.utf8), url: URL(string: "https://mock.local")!)
            }
            return HTTPResponse(statusCode: 200, headers: [:], data: Data(), url: URL(string: "https://mock.local")!)
        }

        let client = makeClient(transport: transport)
        let statuses = try await client.queryPlaylistFavoriteStatuses(playlistIDs: ["9001", "9002"])
        #expect(statuses["9001"] == true)
        #expect(statuses["9002"] == false)
    }

    // MARK: - Encrypt UIN Backoff

    @Test func testResolveEncryptUinBacksOffAfterFailure() async throws {
        let transport = QQMineMockTransport()
        transport.handler = { req in
            if req.url.path.contains("fcg_get_profile_homepage") {
                return HTTPResponse(statusCode: 500, headers: [:], data: Data(), url: URL(string: "https://mock.local")!)
            }
            let body = #"{"code":0,"req":{"code":0,"data":{"total":0,"v_list":[]}}}"#
            return HTTPResponse(statusCode: 200, headers: [:], data: Data(body.utf8), url: URL(string: "https://mock.local")!)
        }
        // Omit euin cookie so resolveEncryptUin must hit homepage CGI
        let client = makeClient(transport: transport, cookie: "wxuin=99887766; qm_keyst=W_X_test_key")
        _ = try await client.fetchMineCollectedAlbumsData(offset: 0, size: 30)
        _ = try await client.fetchMineCollectedAlbumsData(offset: 0, size: 30)

        let profileCalls = transport.requests.filter { $0.url.path.contains("fcg_get_profile_homepage") }
        #expect(profileCalls.count == 1, "Should back off instead of retrying failed encrypt_uin lookup on every request")
    }

    // MARK: - Offline Mine Parsers

    @Test func testParseMineCollectedAlbumsClassicCGIWithUnixTimestamp() {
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
        #expect(section.items.count == 1)
        #expect(section.items[0].identity.opaqueID == "001ABC")
        #expect(section.items[0].subtitle == "周深 · 2024-01-01")
        #expect(section.nextCursor?.opaqueToken == "qq_mine_albums:1")
    }

    @Test func testParseMinePlaylistsFiltersLikeDirAndParsesFallbackKeys() {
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
        #expect(section.items.map(\.identity.opaqueID) == ["200", "300"])
        #expect(section.items[0].subtitle == "自建歌单 · 12 首")
        #expect(section.items[1].subtitle == "收藏歌单 · 官方 · 20 首")
    }

    @Test func testParseMineFollowedSingersClassicCGIFallback() {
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
        #expect(section.items.count == 1)
        #expect(section.items[0].identity.kind == .artist)
        #expect(section.items[0].identity.opaqueID == "003fA5G40k6hKc")
        #expect(section.items[0].title == "周深")
        #expect(section.nextCursor == nil)
    }
}
