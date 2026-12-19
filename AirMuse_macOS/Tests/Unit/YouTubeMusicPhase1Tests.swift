import Foundation
import Testing
@testable import Domain
@testable import Infrastructure
@testable import PlatformRuntime
@testable import Playback
@testable import Providers

// MARK: - Mock Transport

private actor MockYTMHTTPTransport: HTTPTransportProtocol {
    private let statusCode: Int
    private let body: Data
    private(set) var lastRequest: HTTPRequest?

    init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.body = body
    }

    func send(_ request: HTTPRequest, timeoutSeconds: TimeInterval) async throws -> HTTPResponse {
        lastRequest = request
        return HTTPResponse(statusCode: statusCode, headers: [:], data: body, url: request.url)
    }
}

@Suite("YouTubeMusicPhase1")
struct YouTubeMusicPhase1Tests {

    @Test("Cookie header parser strips prefix, trims whitespace, and extracts SAPISID")
    func cookieParsingAndSapisidExtraction() {
        let raw = "  Cookie: SID=abc123;  __Secure-3PAPISID=sec_sapisid_99 ; SAPISID=plain_sapisid; PREF=hl=zh-CN  "
        let parsed = YouTubeMusicCookieAuth.parseCookieHeader(raw)
        #expect(parsed["SID"] == "abc123")
        #expect(parsed["__Secure-3PAPISID"] == "sec_sapisid_99")
        #expect(parsed["SAPISID"] == "plain_sapisid")
        #expect(parsed["PREF"] == "hl=zh-CN")
        #expect(YouTubeMusicCookieAuth.sapisidValue(from: parsed) == "sec_sapisid_99")

        let onlyPlain = YouTubeMusicCookieAuth.parseCookieHeader("SAPISID=fallback_1")
        #expect(YouTubeMusicCookieAuth.sapisidValue(from: onlyPlain) == "fallback_1")

        let missing = YouTubeMusicCookieAuth.parseCookieHeader("SID=only_sid")
        #expect(YouTubeMusicCookieAuth.sapisidValue(from: missing) == nil)
    }

    @Test("SAPISIDHASH generates deterministic SHA-1 format")
    func sapisidHashFormat() {
        let header = YouTubeMusicCookieAuth.buildSapisidHash(
            sapisid: "test_secret",
            origin: "https://music.youtube.com",
            timestamp: 1700000000
        )
        #expect(header.hasPrefix("SAPISIDHASH 1700000000_"))
        let parts = header.split(separator: "_")
        #expect(parts.count == 2)
        #expect(parts[1].count == 40) // SHA-1 hex digest length
    }

    @Test("makeHTTPCookies creates persistent secure .youtube.com cookies")
    func makeHTTPCookiesBuildsValidCookies() {
        let cookies = YouTubeMusicCookieAuth.makeHTTPCookies(from: "SAPISID=abc; __Secure-3PAPISID=xyz")
        #expect(cookies.count == 2)
        for cookie in cookies {
            #expect(cookie.domain == ".youtube.com")
            #expect(cookie.isSecure)
            #expect(cookie.path == "/")
        }
    }

    @Test("YouTubeMusicAuthBackend parses signed-in account_menu JSON and sends SAPISIDHASH header")
    func authBackendVerifiesAccountMenu() async throws {
        let sampleJSON = """
        {
          "responseContext": {
            "serviceTrackingParams": [
              { "service": "GFEEDBACK", "params": [ { "key": "gl", "value": "US" } ] }
            ]
          },
          "actions": [
            {
              "openPopupAction": {
                "popup": {
                  "multiPageMenuRenderer": {
                    "header": {
                      "activeAccountHeaderRenderer": {
                        "accountName": { "runs": [ { "text": "Xiaoke Music" } ] },
                        "channelHandle": { "simpleText": "@xiaoke" },
                        "accountBadges": [ { "liveBadge": "Music Premium" } ]
                      }
                    }
                  }
                }
              }
            }
          ]
        }
        """.data(using: .utf8)!

        let transport = MockYTMHTTPTransport(statusCode: 200, body: sampleJSON)
        let backend = YouTubeMusicAuthBackend(transport: transport)
        let result = try await backend.verifyUserToken("SAPISID=secret; SID=123", clientToken: "1.20250101.01.00")

        #expect(result.isValid)
        #expect(result.accountName == "Xiaoke Music")
        #expect(result.serverAccountID == "@xiaoke")
        #expect(result.storefront == "US")
        #expect(result.subscriptionState == .active)

        let req = await transport.lastRequest
        #expect(req?.headers["Authorization"]?.hasPrefix("SAPISIDHASH ") == true)
        #expect(req?.headers["Origin"] == "https://music.youtube.com")
    }

    @Test("YouTubeMusicAuthBackend rejects missing SAPISID and HTTP 401")
    func authBackendRejectsInvalidCredentials() async {
        let transport = MockYTMHTTPTransport(statusCode: 401, body: Data())
        let backend = YouTubeMusicAuthBackend(transport: transport)

        await #expect(throws: CoreError.userCredentialInvalid) {
            _ = try await backend.verifyUserToken("SID=no_sapisid", clientToken: "")
        }

        await #expect(throws: CoreError.userCredentialInvalid) {
            _ = try await backend.verifyUserToken("SAPISID=expired", clientToken: "")
        }
    }

    @Test("ProviderSessionRegistry registers YouTubeMusicAdapterFactory as production-available")
    func registryContainsYouTubeMusic() async throws {
        let ytFactory = YouTubeMusicAdapterFactory {
            let backend = YouTubeMusicAuthBackend(transport: MockYTMHTTPTransport(statusCode: 401, body: Data()))
            let coord = SessionCoordinator(
                providerID: ProviderID.youtubeMusic.rawValue,
                vault: CredentialVault(store: InMemorySecureKeyValueStore()),
                backend: backend
            )
            let provider = YouTubeMusicProvider(sessionCoordinator: coord)
            let runtime = await MainActor.run { YouTubeMusicWebRuntime(dataStore: .nonPersistent()) }
            let engine = YouTubeMusicWebEngine(runtime: runtime)
            return YouTubeMusicAdapter(provider: provider) { engine }
        }
        let registry = ProviderSessionRegistry(initialFactories: [ytFactory])
        let descriptors = await registry.registeredDescriptors(includeNonProduction: false)
        #expect(descriptors.map(\.providerID) == [.youtubeMusic])

        let adapter = try await registry.activate(providerID: .youtubeMusic)
        #expect(adapter.descriptor.displayName == "YouTube Music")
        let engine = await adapter.makePlaybackEngine()
        #expect(engine != nil)
    }

    @Test("PlaybackCoordinatorV2 switches EngineRouter from Apple Music to YouTube Music engine for YTM tracks")
    func coordinatorRoutesYouTubeMusicTrackToYTMEngine() async throws {
        let appleEngine = SpyPlaybackEngine()
        let ytmEngine = SpyPlaybackEngine()

        let appleFactory = FakeAdapterFactory(providerID: .appleMusic, displayName: "Apple Music", engine: appleEngine)
        let ytmFactory = FakeAdapterFactory(providerID: .youtubeMusic, displayName: "YouTube Music", engine: ytmEngine)

        let registry = ProviderSessionRegistry(initialFactories: [appleFactory, ytmFactory])
        let router = EngineRouter(registry: registry)
        let store = PlaybackStore()
        let coordinator = PlaybackCoordinatorV2(store: store, engine: router)

        let amSession = SessionContext(providerID: "apple_music", accountID: "am_1", storefront: "cn", sessionID: UUID(), generation: 1)
        let ytmSession = SessionContext(providerID: "youtube_music", accountID: "ytm_1", storefront: "US", sessionID: UUID(), generation: 1)

        await coordinator.start(session: amSession)
        await coordinator.updateProviderSession(amSession, for: .appleMusic)
        await coordinator.updateProviderSession(ytmSession, for: .youtubeMusic)
        try await router.prepare(sessionContext: amSession, deadlineSeconds: 5.0)
        await coordinator.markActiveEngineProvider(.appleMusic)

        // Play Apple Music track first -> hits Apple Music engine
        let amTrack = MusicTrack(
            id: "12345",
            title: "AM Song",
            artistName: "AM Artist",
            albumTitle: "AM Album",
            durationMs: 180_000,
            providerID: "apple_music",
            providerTrackID: "12345"
        )
        let amEntry = QueueEntry(track: amTrack, origin: .unknown)
        _ = try await coordinator.submitIntent(.replaceAndPlay, entries: [amEntry], startIndex: 0)

        #expect(await appleEngine.playedItemIDs == ["12345"])
        #expect(await ytmEngine.playedItemIDs.isEmpty)

        // Now play YouTube Music track -> EngineRouter switches to YTM engine and stops Apple Music engine
        let ytmTrack = MusicTrack(
            id: "z_ht8PQ6ZM0",
            title: "YTM Song",
            artistName: "YTM Artist",
            albumTitle: "",
            durationMs: 210_000,
            providerID: "youtube_music",
            providerTrackID: "z_ht8PQ6ZM0"
        )
        let ytmEntry = QueueEntry(track: ytmTrack, origin: .unknown)
        _ = try await coordinator.submitIntent(.replaceAndPlay, entries: [ytmEntry], startIndex: 0)

        #expect(await ytmEngine.playedItemIDs == ["z_ht8PQ6ZM0"])
        #expect(await appleEngine.playedItemIDs == ["12345"])
        #expect(await appleEngine.didStop == true)
    }
}

private actor SpyPlaybackEngine: PlaybackEngineProtocol {
    let instanceID = UUID()
    private var activeSession: SessionContext?
    private(set) var playedItemIDs: [String] = []
    private(set) var didStop: Bool = false

    var engineInstanceID: UUID { instanceID }

    func events() async -> AsyncStream<EngineEvent> {
        AsyncStream { _ in }
    }

    func prepare(sessionContext: SessionContext, deadlineSeconds: TimeInterval) async throws {
        activeSession = sessionContext
    }

    func execute(_ command: EngineCommand, context: PlaybackOperationContext) async throws {
        guard let session = activeSession, session.sessionID == context.sessionID else {
            throw CoreError.staleSession
        }
        switch command {
        case .playItem(let id, _, _):
            playedItemIDs.append(id)
        case .stop:
            didStop = true
        default:
            break
        }
    }

    func isolateAndReset() async {
        activeSession = nil
    }
}

private struct FakeAdapterFactory: PlatformAdapterFactory {
    let descriptor: PlatformDescriptor
    let engine: any PlaybackEngineProtocol

    init(providerID: ProviderID, displayName: String, engine: any PlaybackEngineProtocol) {
        self.descriptor = PlatformDescriptor(
            providerID: providerID,
            displayName: displayName,
            symbolName: "music.note",
            isAvailableInProduction: true,
            supportedBrowseTabs: [],
            capabilities: MusicProviderCapabilities()
        )
        self.engine = engine
    }

    func makeAdapter() async -> any PlatformAdapter {
        FakeAdapter(descriptor: descriptor, engine: engine)
    }
}

private final class FakeAdapter: PlatformAdapter, @unchecked Sendable {
    let descriptor: PlatformDescriptor
    private let engine: any PlaybackEngineProtocol
    var catalogProvider: (any MusicCatalogProvider)? { nil }
    var libraryProvider: (any MusicLibraryProvider)? { nil }
    var searchProvider: (any MusicSearchProvider)? { nil }
    var mutationProvider: (any MediaResourceMutationProvider)? { nil }
    var authProvider: (any MusicAuthenticationProvider)? { nil }
    var browseProvider: (any PlatformBrowseProvider)? { nil }
    var lyricsProvider: (any MusicLyricsProvider)? { nil }

    init(descriptor: PlatformDescriptor, engine: any PlaybackEngineProtocol) {
        self.descriptor = descriptor
        self.engine = engine
    }

    func makePlaybackEngine() async -> (any PlaybackEngineProtocol)? {
        engine
    }
}

private final class InMemorySecureKeyValueStore: SecureKeyValueStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    func save(_ value: String, forKey key: String) throws {
        lock.lock(); defer { lock.unlock() }
        storage[key] = value
    }

    func load(key: String) throws -> String {
        lock.lock(); defer { lock.unlock() }
        guard let value = storage[key] else {
            throw KeychainError.itemNotFound
        }
        return value
    }

    func delete(key: String) throws {
        lock.lock(); defer { lock.unlock() }
        storage.removeValue(forKey: key)
    }

    func exists(key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return storage[key] != nil
    }
}
