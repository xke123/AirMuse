import XCTest
import Domain
import Infrastructure
@testable import Providers

private final class QQMockHTTPTransport: HTTPTransportProtocol, @unchecked Sendable {
    var handler: (@Sendable (HTTPRequest) async throws -> HTTPResponse)?

    func send(_ request: HTTPRequest, timeoutSeconds: TimeInterval) async throws -> HTTPResponse {
        if let handler {
            return try await handler(request)
        }
        return HTTPResponse(statusCode: 200, headers: [:], data: Data())
    }
}

final class QQMusicPhase1Tests: XCTestCase {

    // MARK: - Cookie Auth

    func testCookieAuthDetectsQQAndWeChatSessions() {
        let qqHeader = "Cookie: uin=o0123456789; qqmusic_key=Q_H_L_abc123; other=foo"
        let qqMap = QQMusicCookieAuth.parseCookieHeader(qqHeader)
        XCTAssertTrue(QQMusicCookieAuth.hasAuthCookies(in: qqMap))
        XCTAssertEqual(QQMusicCookieAuth.extractAccountID(from: qqMap), "123456789")
        XCTAssertEqual(QQMusicCookieAuth.displayName(from: qqMap), "QQ 用户 (6789)")

        let wxHeader = "wxuin=99887766; qm_keyst=W_X_xyz"
        let wxMap = QQMusicCookieAuth.parseCookieHeader(wxHeader)
        XCTAssertTrue(QQMusicCookieAuth.hasAuthCookies(in: wxMap))
        XCTAssertEqual(QQMusicCookieAuth.extractAccountID(from: wxMap), "99887766")
        XCTAssertEqual(QQMusicCookieAuth.displayName(from: wxMap), "微信用户 (7766)")

        let missingKey = QQMusicCookieAuth.parseCookieHeader("uin=o0123456789")
        XCTAssertFalse(QQMusicCookieAuth.hasAuthCookies(in: missingKey))
    }

    // MARK: - Home Page Parser

    func testHomePageParserExtractsNewSongsAndHotPlaylists() {
        let html = """
        <!doctype html><html><head></head><body>
        <script>window.__INITIAL_DATA__ = {
          "newSonglist": [
            {
              "mid": "0049wyRF4YeWqz",
              "name": "Enough",
              "title": "Enough",
              "interval": 178,
              "subtitle": undefined,
              "singer": [{"id": 199509, "mid": "003fA5G40k6hKc", "name": "周深"}],
              "album": {"id": 110739891, "mid": "004cbkZ94Dt0hS", "name": "SHEN", "pmid": "004cbkZ94Dt0hS_1"}
            }
          ],
          "hotRecommend": [
            {
              "dissid": 8967478774,
              "dissname": "抖音热歌：全网循环超好听",
              "imgurl": "https://y.qq.com/",
              "listennum": 165057327
            }
          ]
        };</script></body></html>
        """

        let route = BrowseRoute(providerID: .qqMusic, scope: .catalog(region: "CN"), kind: .tab(id: "home"))
        let page = QQMusicHomeParser.parseHomePage(html: html, route: route, scope: .catalog(region: "CN"))

        XCTAssertEqual(page.title, "音乐馆")
        XCTAssertEqual(page.sections.count, 2)

        let songsSection = page.sections[0]
        XCTAssertEqual(songsSection.title, "新歌首发")
        XCTAssertEqual(songsSection.items.count, 1)
        let firstSong = songsSection.items[0]
        XCTAssertEqual(firstSong.identity.providerID, .qqMusic)
        XCTAssertEqual(firstSong.identity.kind, .song)
        XCTAssertEqual(firstSong.identity.opaqueID, "0049wyRF4YeWqz")
        XCTAssertEqual(firstSong.title, "Enough")
        XCTAssertEqual(firstSong.subtitle, "周深")
        XCTAssertEqual(firstSong.track?.durationMs, 178_000)
        XCTAssertEqual(firstSong.track?.providerID, ProviderID.qqMusic.rawValue)
        XCTAssertEqual(firstSong.track?.providerTrackID, "0049wyRF4YeWqz")

        let playlistsSection = page.sections[1]
        XCTAssertEqual(playlistsSection.title, "歌单推荐")
        XCTAssertEqual(playlistsSection.items.count, 1)
        let firstPlaylist = playlistsSection.items[0]
        XCTAssertEqual(firstPlaylist.identity.kind, .playlist)
        XCTAssertEqual(firstPlaylist.identity.opaqueID, "8967478774")
        XCTAssertEqual(firstPlaylist.subtitle, "1.7亿次播放")
        XCTAssertEqual(firstPlaylist.artworkURL?.scheme, "https")
    }

    // MARK: - Auth Backend

    func testAuthBackendVerifiesValidCookies() async throws {
        let transport = QQMockHTTPTransport()
        transport.handler = { req in
            XCTAssertEqual(req.url.host, "y.qq.com")
            XCTAssertNotNil(req.headers["Cookie"])
            return HTTPResponse(statusCode: 200, headers: [:], data: Data("<html>ok</html>".utf8))
        }
        let backend = QQMusicAuthBackend(transport: transport)
        let result = try await backend.verifyUserToken("uin=o0987654321; qqmusic_key=Q_H_L_token", clientToken: "v1")
        XCTAssertTrue(result.isValid)
        XCTAssertEqual(result.storefront, "CN")
        XCTAssertEqual(result.serverAccountID, "987654321")
        XCTAssertEqual(result.accountName, "QQ 用户 (4321)")
    }

    func testAuthBackendRejectsMissingCredentials() async {
        let backend = QQMusicAuthBackend(transport: QQMockHTTPTransport())
        do {
            _ = try await backend.verifyUserToken("foo=bar", clientToken: "v1")
            XCTFail("Expected userCredentialInvalid")
        } catch let err as CoreError {
            XCTAssertEqual(err, .userCredentialInvalid)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
