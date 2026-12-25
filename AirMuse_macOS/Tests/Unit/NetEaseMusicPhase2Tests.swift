import Foundation
import Testing
import Domain
import Infrastructure
@testable import Providers

private final class NetEasePhase2MockTransport: HTTPTransportProtocol, @unchecked Sendable {
    var handler: (@Sendable (HTTPRequest) async throws -> HTTPResponse)?

    func send(_ request: HTTPRequest, timeoutSeconds: TimeInterval) async throws -> HTTPResponse {
        if let handler {
            return try await handler(request)
        }
        return HTTPResponse(statusCode: 200, headers: [:], data: Data(), url: URL(string: "https://mock.local")!)
    }
}

@Suite("NetEaseMusicPhase2Tests")
struct NetEaseMusicPhase2Tests {

    // MARK: - Direct Official Lyrics

    @Test func testLyricsParserMergesSyncedLyricsAndTranslations() {
        let json = """
        {
          "code": 200,
          "lrc": {
            "lyric": "[00:01.00]Hello world\\n[00:05.50]Second line\\n"
          },
          "tlyric": {
            "lyric": "[00:01.10]你好世界\\n[00:05.50]第二行\\n"
          }
        }
        """
        let doc = NetEaseMusicLyricsProvider.parseLyricsDocument(
            Data(json.utf8),
            trackKey: "netease_music:186016",
            songID: "186016"
        )
        #expect(doc != nil)
        #expect(doc?.isSynced == true)
        #expect(doc?.sourceName == "网易云音乐")
        #expect(doc?.confidenceScore == 100)
        #expect(doc?.lines.count == 2)
        #expect(doc?.lines[0].text == "Hello world")
        #expect(doc?.lines[0].translation == "你好世界")
        #expect(doc?.lines[1].text == "Second line")
        #expect(doc?.lines[1].translation == "第二行")
    }

    @Test func testLyricsParserHandlesInstrumentalAndPlainLyrics() {
        let instrumentalJSON = """
        { "code": 200, "nolyric": true }
        """
        let instDoc = NetEaseMusicLyricsProvider.parseLyricsDocument(
            Data(instrumentalJSON.utf8),
            trackKey: "netease_music:100",
            songID: "100"
        )
        #expect(instDoc?.statusText == "纯音乐")
        #expect(!(instDoc?.isSynced == true))

        let plainJSON = """
        { "code": 200, "lrc": { "lyric": "First untimed line\\nSecond untimed line" } }
        """
        let plainDoc = NetEaseMusicLyricsProvider.parseLyricsDocument(
            Data(plainJSON.utf8),
            trackKey: "netease_music:200",
            songID: "200"
        )
        #expect(!(plainDoc?.isSynced == true))
        #expect(plainDoc?.lines.count == 2)
    }

    @Test func testLyricsProviderSkipsNonNetEaseTracks() async throws {
        let client = NetEaseMusicWebClient(transport: NetEasePhase2MockTransport()) { nil }
        let provider = NetEaseMusicLyricsProvider(webClient: client)

        let qqTrack = MusicTrack(
            id: "001",
            title: "Test",
            artistName: "Artist",
            albumTitle: "Album",
            durationMs: 180_000,
            providerID: ProviderID.qqMusic.rawValue,
            providerTrackID: "001"
        )
        let result = try await provider.fetchLyrics(for: qqTrack)
        #expect(result == nil)
    }

    // MARK: - Native AVPlayer Engine

    @Test func testNativeEngineRejectsStaleSessionAndReportsUnavailableTrack() async throws {
        let transport = NetEasePhase2MockTransport()
        transport.handler = { _ in
            let greyJSON = """
            { "code": 200, "data": [{ "id": 999999, "url": null, "br": 0, "fee": 1 }] }
            """
            return HTTPResponse(statusCode: 200, headers: [:], data: Data(greyJSON.utf8), url: URL(string: "https://mock.local")!)
        }
        let client = NetEaseMusicWebClient(transport: transport) { "MUSIC_U=abcdef0123456789abcdef" }
        let host = await MainActor.run { NetEaseAVPlayerHost() }
        let engine = NetEaseMusicNativeEngine(webClient: client, playerHost: host)

        let session = SessionContext(
            providerID: ProviderID.neteaseMusic.rawValue,
            accountID: "12345",
            storefront: "CN",
            sessionID: UUID(),
            generation: 1
        )
        try await engine.prepare(sessionContext: session, deadlineSeconds: 5)
        let eid = await engine.engineInstanceID

        // Stale session must be rejected
        let staleCtx = PlaybackOperationContext(
            sessionID: UUID(),
            engineInstanceID: eid,
            operationID: 1,
            trackID: "999999"
        )
        do {
            try await engine.execute(.play, context: staleCtx)
            Issue.record("Expected staleSession")
        } catch let err as CoreError {
            #expect(err == .staleSession)
        }

        // Valid session + unavailable grey track emits buffering then failed
        let stream = await engine.events()
        let validCtx = PlaybackOperationContext(
            sessionID: session.sessionID,
            engineInstanceID: eid,
            operationID: 2,
            trackID: "999999"
        )
        try await engine.execute(.playItem(id: "999999", kind: .song, startIndex: 0), context: validCtx)

        var sawFailed = false
        for await event in stream {
            if case .stateChanged(let ctx, .failed(let msg)) = event, ctx == validCtx {
                #expect(msg.contains("黑胶 VIP") || msg.contains("不可播放"))
                sawFailed = true
                break
            }
        }
        #expect(sawFailed)
        await engine.isolateAndReset()
    }
}
