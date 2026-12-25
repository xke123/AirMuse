import Foundation
import Testing
import Domain
import Infrastructure
@testable import Providers

private final class QQMockHTTPTransport: HTTPTransportProtocol, @unchecked Sendable {
    var handler: (@Sendable (HTTPRequest) async throws -> HTTPResponse)?

    func send(_ request: HTTPRequest, timeoutSeconds: TimeInterval) async throws -> HTTPResponse {
        if let handler {
            return try await handler(request)
        }
        return HTTPResponse(statusCode: 200, headers: [:], data: Data(), url: URL(string: "https://mock.local")!)
    }
}

@Suite("QQMusicPhase1Tests")
struct QQMusicPhase1Tests {

    // MARK: - Cookie Auth

    @Test func testCookieAuthDetectsQQAndWeChatSessions() {
        let qqHeader = "Cookie: uin=o0123456789; qqmusic_key=Q_H_L_abc123; other=foo"
        let qqMap = QQMusicCookieAuth.parseCookieHeader(qqHeader)
        #expect(QQMusicCookieAuth.hasAuthCookies(in: qqMap))
        #expect(QQMusicCookieAuth.extractAccountID(from: qqMap) == "123456789")
        #expect(QQMusicCookieAuth.displayName(from: qqMap) == "QQ 用户 (6789)")

        let wxHeader = "wxuin=99887766; qm_keyst=W_X_xyz"
        let wxMap = QQMusicCookieAuth.parseCookieHeader(wxHeader)
        #expect(QQMusicCookieAuth.hasAuthCookies(in: wxMap))
        #expect(QQMusicCookieAuth.extractAccountID(from: wxMap) == "99887766")
        #expect(QQMusicCookieAuth.displayName(from: wxMap) == "微信用户 (7766)")

        let missingKey = QQMusicCookieAuth.parseCookieHeader("uin=o0123456789")
        #expect(!(QQMusicCookieAuth.hasAuthCookies(in: missingKey)))
    }

    // MARK: - Home Page Parser

    @Test func testHomePageParserExtractsNewSongsAndHotPlaylists() {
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

        #expect(page.title == "音乐馆")
        #expect(page.sections.count == 2)

        let songsSection = page.sections[0]
        #expect(songsSection.title == "新歌首发")
        #expect(songsSection.items.count == 1)
        let firstSong = songsSection.items[0]
        #expect(firstSong.identity.providerID == .qqMusic)
        #expect(firstSong.identity.kind == .song)
        #expect(firstSong.identity.opaqueID == "0049wyRF4YeWqz")
        #expect(firstSong.title == "Enough")
        #expect(firstSong.subtitle == "周深")
        #expect(firstSong.track?.durationMs == 178_000)
        #expect(firstSong.track?.providerID == ProviderID.qqMusic.rawValue)
        #expect(firstSong.track?.providerTrackID == "0049wyRF4YeWqz")

        let playlistsSection = page.sections[1]
        #expect(playlistsSection.title == "歌单推荐")
        #expect(playlistsSection.items.count == 1)
        let firstPlaylist = playlistsSection.items[0]
        #expect(firstPlaylist.identity.kind == .playlist)
        #expect(firstPlaylist.identity.opaqueID == "8967478774")
        #expect(firstPlaylist.subtitle == "1.7亿次播放")
        #expect(firstPlaylist.artworkURL?.scheme == "https")
    }

    // MARK: - Auth Backend

    @Test func testAuthBackendVerifiesValidCookies() async throws {
        let transport = QQMockHTTPTransport()
        transport.handler = { req in
            #expect(req.url.host == "y.qq.com")
            #expect(req.headers["Cookie"] != nil)
            return HTTPResponse(statusCode: 200, headers: [:], data: Data("<html>ok</html>".utf8), url: URL(string: "https://mock.local")!)
        }
        let backend = QQMusicAuthBackend(transport: transport)
        let result = try await backend.verifyUserToken("uin=o0987654321; qqmusic_key=Q_H_L_token", clientToken: "v1")
        #expect(result.isValid)
        #expect(result.storefront == "CN")
        #expect(result.serverAccountID == "987654321")
        #expect(result.accountName == "QQ 用户 (4321)")
    }

    @Test func testAuthBackendRejectsMissingCredentials() async {
        let backend = QQMusicAuthBackend(transport: QQMockHTTPTransport())
        do {
            _ = try await backend.verifyUserToken("foo=bar", clientToken: "v1")
            Issue.record("Expected userCredentialInvalid")
        } catch let err as CoreError {
            #expect(err == .userCredentialInvalid)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
