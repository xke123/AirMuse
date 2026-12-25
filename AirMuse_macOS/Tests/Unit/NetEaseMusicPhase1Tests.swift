import Foundation
import Testing
import Domain
import Infrastructure
@testable import Providers

private final class NetEaseMockHTTPTransport: HTTPTransportProtocol, @unchecked Sendable {
    var handler: (@Sendable (HTTPRequest) async throws -> HTTPResponse)?

    func send(_ request: HTTPRequest, timeoutSeconds: TimeInterval) async throws -> HTTPResponse {
        if let handler {
            return try await handler(request)
        }
        return HTTPResponse(statusCode: 200, headers: [:], data: Data(), url: URL(string: "https://mock.local")!)
    }
}

@Suite("NetEaseMusicPhase1Tests")
struct NetEaseMusicPhase1Tests {

    // MARK: - Crypto (weapi & eapi)

    @Test func testWeapiEncryptionProducesDeterministicParamsAnd256HexEncSecKey() throws {
        let fixedKey = Data("0123456789abcdef".utf8)
        let payload = try NetEaseMusicCrypto.encryptWeapi(
            jsonString: "{\"csrf_token\":\"\"}",
            secretKey: fixedKey
        )

        #expect(!(payload.params.isEmpty))
        #expect(payload.encSecKey.count == 256)
        #expect(payload.encSecKey.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        #expect(payload.formEncodedString.contains("params="))
        #expect(payload.formEncodedString.contains("&encSecKey="))

        let payload2 = try NetEaseMusicCrypto.encryptWeapi(
            jsonString: "{\"csrf_token\":\"\"}",
            secretKey: fixedKey
        )
        #expect(payload == payload2)
    }

    @Test func testEapiEncryptionProducesUppercaseHexAndRoundTripsDecrypt() throws {
        let apiPath = "/api/song/enhance/player/url/v1"
        let jsonString = "{\"ids\":\"[186016]\",\"level\":\"exhigh\",\"encodeType\":\"aac\"}"
        let payload = try NetEaseMusicCrypto.encryptEapi(apiPath: apiPath, jsonString: jsonString)

        #expect(!(payload.params.isEmpty))
        #expect(payload.params.count % 32 == 0)
        #expect(payload.params.allSatisfy { $0.isHexDigit && !$0.isLowercase })

        var cipherBytes: [UInt8] = []
        var idx = payload.params.startIndex
        while idx < payload.params.endIndex {
            let next = payload.params.index(idx, offsetBy: 2)
            cipherBytes.append(UInt8(payload.params[idx..<next], radix: 16)!)
            idx = next
        }
        let decrypted = try NetEaseMusicCrypto.decryptEapiResponse(Data(cipherBytes))
        let decryptedText = String(decoding: decrypted, as: UTF8.self)
        #expect(decryptedText.hasPrefix("\(apiPath)-36cd479b6b5-\(jsonString)-36cd479b6b5-"))
    }

    // MARK: - Cookie Auth

    @Test func testCookieAuthParsesFullHeaderAndBareToken() {
        let header = "Cookie: MUSIC_U=abcdef0123456789abcdef; __csrf=deadbeef1234; NMTID=xyz"
        let map = NetEaseMusicCookieAuth.parseCookieHeader(header)
        #expect(NetEaseMusicCookieAuth.hasAuthCookies(in: map))
        #expect(NetEaseMusicCookieAuth.csrfToken(from: map) == "deadbeef1234")
        #expect(NetEaseMusicCookieAuth.musicUToken(from: map) == "abcdef0123456789abcdef")

        let bareMap = NetEaseMusicCookieAuth.parseCookieHeader("0123456789abcdef0123456789abcdef")
        #expect(NetEaseMusicCookieAuth.hasAuthCookies(in: bareMap))
        #expect(NetEaseMusicCookieAuth.csrfToken(from: bareMap) == "")

        let invalidMap = NetEaseMusicCookieAuth.parseCookieHeader("__csrf=onlycsrf; MUSIC_U=short")
        #expect(!(NetEaseMusicCookieAuth.hasAuthCookies(in: invalidMap)))
    }

    // MARK: - Auth Backend

    @Test func testAuthBackendVerifiesValidVIPAccount() async throws {
        let transport = NetEaseMockHTTPTransport()
        transport.handler = { req in
            #expect(req.url.host == "music.163.com")
            #expect(req.url.path.contains("/weapi/w/nuser/account/get"))
            #expect(req.method == .post)
            #expect(req.body != nil)
            let json = """
            {
              "code": 200,
              "account": { "id": 12345678, "vipType": 11, "anonimousUser": false },
              "profile": { "userId": 12345678, "nickname": "乐志测试账号", "vipType": 11, "avatarUrl": "https://music.163.com/" }
            }
            """
            return HTTPResponse(statusCode: 200, headers: [:], data: Data(json.utf8), url: URL(string: "https://mock.local")!)
        }

        let backend = NetEaseMusicAuthBackend(transport: transport)
        let result = try await backend.verifyUserToken(
            "MUSIC_U=abcdef0123456789abcdef; __csrf=abc123",
            clientToken: "v1"
        )
        #expect(result.isValid)
        #expect(result.storefront == "CN")
        #expect(result.serverAccountID == "12345678")
        #expect(result.accountName == "乐志测试账号")
        #expect(result.subscriptionState == .active)
    }

    @Test func testAuthBackendRejectsAnonymousOrExpiredAccountResponse() async {
        let transport = NetEaseMockHTTPTransport()
        transport.handler = { _ in
            let json = """
            { "code": 200, "account": null, "profile": null }
            """
            return HTTPResponse(statusCode: 200, headers: [:], data: Data(json.utf8), url: URL(string: "https://mock.local")!)
        }

        let backend = NetEaseMusicAuthBackend(transport: transport)
        do {
            _ = try await backend.verifyUserToken("MUSIC_U=abcdef0123456789abcdef", clientToken: "v1")
            Issue.record("Expected userCredentialInvalid")
        } catch let err as CoreError {
            #expect(err == .userCredentialInvalid)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    // MARK: - Song Playable URL Resolution

    @Test func testSongPlayableURLParsingHandlesFullTrialAndUnavailableTracks() async throws {
        let fullJSON = """
        {
          "code": 200,
          "data": [{
            "id": 186016,
            "url": "http://music.163.com/",
            "br": 320000,
            "size": 9876543,
            "type": "mp3",
            "level": "exhigh",
            "time": 269000,
            "fee": 8,
            "freeTrialInfo": null
          }]
        }
        """
        let fullInfo = NetEaseMusicWebClient.parseSongPlayableInfo(Data(fullJSON.utf8), expectedSongID: "186016")
        #expect(fullInfo != nil)
        #expect(fullInfo?.isPlayable == true)
        #expect(!(fullInfo?.isTrial == true))
        #expect(fullInfo?.url?.absoluteString == "https://music.163.com/")
        #expect(fullInfo?.bitrate == 320000)
        #expect(fullInfo?.durationMs == 269000)

        let trialJSON = """
        {
          "code": 200,
          "data": [{
            "id": 1901371647,
            "url": "https://music.163.com/",
            "br": 128000,
            "size": 480000,
            "type": "m4a",
            "level": "standard",
            "time": 30000,
            "fee": 1,
            "freeTrialInfo": { "start": 15, "end": 45 }
          }]
        }
        """
        let trialInfo = NetEaseMusicWebClient.parseSongPlayableInfo(Data(trialJSON.utf8), expectedSongID: "1901371647")
        #expect(trialInfo?.isPlayable == true)
        #expect(trialInfo?.isTrial == true)
        #expect(trialInfo?.freeTrialStartSec == 15)
        #expect(trialInfo?.freeTrialEndSec == 45)

        let greyJSON = """
        {
          "code": 200,
          "data": [{
            "id": 999999,
            "url": null,
            "br": 0,
            "size": 0,
            "fee": 4
          }]
        }
        """
        let greyInfo = NetEaseMusicWebClient.parseSongPlayableInfo(Data(greyJSON.utf8), expectedSongID: "999999")
        #expect(greyInfo != nil)
        #expect(!(greyInfo?.isPlayable == true))
        #expect(greyInfo?.url == nil)
    }
}
