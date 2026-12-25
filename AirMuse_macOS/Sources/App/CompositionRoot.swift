import Foundation
import WebKit
import Domain
import Infrastructure
import PlatformRuntime
import Application
import Playback
import Lyrics
import Providers

// MARK: - DeferredBox

/// Concurrency-safe deferred reference holder for breaking initialization cycles
/// in `CompositionRoot` without unsafe mutable reference boxes.
private actor DeferredBox<Value: Sendable> {
    private var value: Value?

    func set(_ newValue: Value) {
        self.value = newValue
    }

    func get() -> Value? {
        value
    }
}

// MARK: - CompositionRoot

/// Central dependency assembly for M.log Core V2.
/// Replaces scattered `.shared` business singletons with explicit constructor injection.
@MainActor
public final class CompositionRoot {
    public let clock: any ClockProtocol
    public let httpClient: HTTPClient
    public let credentialVault: CredentialVault
    public let cacheDatabase: SQLiteDatabase
    public let sqlCacheStore: SQLiteCacheStore
    public let imageCache: ImageCacheV2
    public let playbackStore: PlaybackStore
    public let playbackSnapshotStore: PlaybackSnapshotStore
    public let playbackCoordinatorV2: PlaybackCoordinatorV2
    public let lyricsEngine: LyricsEngine
    public let lyricsRepository: LyricsRepositoryV2
    public let webRuntime: WebRuntime
    public let webEngine: AppleMusicWebEngine
    public let sessionCoordinator: SessionCoordinator
    public let webLoginController: WebLoginController
    public let appleMusicProvider: AppleMusicProvider
    public let youtubeMusicWebRuntime: YouTubeMusicWebRuntime
    public let youtubeMusicWebEngine: YouTubeMusicWebEngine
    public let youtubeMusicSessionCoordinator: SessionCoordinator
    public let youtubeMusicWebLoginController: YouTubeMusicWebLoginController
    public let youtubeMusicProvider: YouTubeMusicProvider
    public let qqMusicWebRuntime: QQMusicWebRuntime
    public let qqMusicWebEngine: QQMusicWebEngine
    public let qqMusicSessionCoordinator: SessionCoordinator
    public let qqMusicWebLoginController: QQMusicWebLoginController
    public let qqMusicProvider: QQMusicProvider
    public let neteaseMusicSessionCoordinator: SessionCoordinator
    public let neteaseMusicWebLoginController: NetEaseMusicWebLoginController
    public let neteaseMusicWebClient: NetEaseMusicWebClient
    public let neteaseMusicProvider: NetEaseMusicProvider
    public let neteaseMusicLyricsProvider: NetEaseMusicLyricsProvider
    public let neteaseMusicEngine: NetEaseMusicNativeEngine
    public let spotifyWebRuntime: SpotifyWebRuntime
    public let spotifyWebEngine: SpotifyWebEngine
    public let spotifySessionCoordinator: SessionCoordinator
    public let spotifyOAuthController: SpotifyOAuthController
    public let spotifyWebClient: SpotifyWebClient
    public let spotifyProvider: SpotifyProvider
    public let providerRegistry: ProviderSessionRegistry
    public let engineRouter: EngineRouter

    public init(
        clock: any ClockProtocol = SystemClock(),
        transport: any HTTPTransportProtocol = URLSessionHTTPTransport(),
        secureStore: any SecureKeyValueStore = AppPrivateStore.shared,
        imageCache: ImageCacheV2 = .shared,
        ampClient: AppleMusicAmpClient = .shared,
        cacheDatabaseURL: URL? = nil
    ) {
        self.clock = clock
        let client = HTTPClient(transport: transport, clock: clock, maxConcurrentRequests: 6)
        self.httpClient = client
        let vault = CredentialVault(store: secureStore)
        self.credentialVault = vault

        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dbURL: URL = cacheDatabaseURL ?? cachesDir.appendingPathComponent("M.log/core_v2_cache.sqlite")
        self.cacheDatabase = SQLiteDatabase(dbURL: dbURL)
        let cacheStore = SQLiteCacheStore(dbURL: dbURL, clock: clock)
        self.sqlCacheStore = cacheStore
        self.imageCache = imageCache

        let store = PlaybackStore()
        self.playbackStore = store
        let snapshotStore = PlaybackSnapshotStore()
        self.playbackSnapshotStore = snapshotStore

        let runtime = WebRuntime()
        self.webRuntime = runtime
        let engine = AppleMusicWebEngine(runtime: runtime, clock: clock) { ctx in
            let rec = try? await vault.load(providerID: ctx.providerID, accountID: ctx.accountID, kind: .user)
            return rec?.value
        }
        self.webEngine = engine

        let authBackend = AmpSessionAuthBackend(ampClient: ampClient)
        let coordinator = SessionCoordinator(
            providerID: "apple_music",
            vault: vault,
            backend: authBackend,
            clock: clock,
            onEngineIsolate: {
                await engine.isolateAndReset()
            },
            onClearWebSessionData: {
                await { @MainActor in
                    let ds = runtime.dataStore
                    let types = WKWebsiteDataStore.allWebsiteDataTypes()
                    let records = await ds.dataRecords(ofTypes: types)
                    await ds.removeData(ofTypes: types, for: records)
                }()
            }
        )
        self.sessionCoordinator = coordinator
        self.webLoginController = WebLoginController(dataStore: runtime.dataStore, sessionCoordinator: coordinator)

        self.lyricsEngine = LyricsEngine(store: store)
        let lyricsDBURL = cachesDir.appendingPathComponent("M.log/lyrics_v2.sqlite")
        self.lyricsRepository = LyricsRepositoryV2(store: store, dbURL: lyricsDBURL)
        let libraryRepo = LibraryRepositoryV2(cache: cacheStore, sessionCoordinator: coordinator)
        let provider = AppleMusicProvider(
            sessionAdapter: CoreV2SessionAdapter(sessionCoordinator: coordinator),
            libraryRepository: libraryRepo
        )
        self.appleMusicProvider = provider

        let factory = AppleMusicAdapterFactory {
            AppleMusicAdapter(provider: provider) { engine }
        }

        // Isolated persistent YouTube Music session & lazy WebKit engine
        let ytmDataStore = WKWebsiteDataStore(forIdentifier: YouTubeMusicCookieAuth.dataStoreIdentifier)
        let ytmRuntime = YouTubeMusicWebRuntime(dataStore: ytmDataStore)
        self.youtubeMusicWebRuntime = ytmRuntime
        let ytmEngine = YouTubeMusicWebEngine(runtime: ytmRuntime)
        self.youtubeMusicWebEngine = ytmEngine

        let ytmAuthBackend = YouTubeMusicAuthBackend(transport: transport)
        let ytmCoordinator = SessionCoordinator(
            providerID: ProviderID.youtubeMusic.rawValue,
            vault: vault,
            backend: ytmAuthBackend,
            clock: clock,
            onEngineIsolate: {
                await ytmEngine.isolateAndReset()
            },
            onClearWebSessionData: {
                await { @MainActor in
                    let types = WKWebsiteDataStore.allWebsiteDataTypes()
                    let records = await ytmDataStore.dataRecords(ofTypes: types)
                    await ytmDataStore.removeData(ofTypes: types, for: records)
                }()
            }
        )
        self.youtubeMusicSessionCoordinator = ytmCoordinator
        self.youtubeMusicWebLoginController = YouTubeMusicWebLoginController(
            dataStore: ytmDataStore,
            sessionCoordinator: ytmCoordinator
        )
        let ytmInnerTubeClient = YouTubeMusicInnerTubeClient(transport: transport) {
            guard let ctx = await ytmCoordinator.snapshot.context,
                  let rec = try? await vault.load(providerID: ctx.providerID, accountID: ctx.accountID, kind: .user),
                  !rec.value.isEmpty else {
                return nil
            }
            return (cookieHeader: rec.value, storefront: ctx.storefront)
        }
        let ytmProvider = YouTubeMusicProvider(sessionCoordinator: ytmCoordinator)
        self.youtubeMusicProvider = ytmProvider

        let ytmFactory = YouTubeMusicAdapterFactory {
            YouTubeMusicAdapter(provider: ytmProvider, innerTubeClient: ytmInnerTubeClient) { ytmEngine }
        }

        // Isolated persistent QQ Music session & lazy WebKit engine (Plan A)
        let qqDataStore = WKWebsiteDataStore(forIdentifier: QQMusicCookieAuth.dataStoreIdentifier)
        let qqRuntime = QQMusicWebRuntime(dataStore: qqDataStore)
        self.qqMusicWebRuntime = qqRuntime
        let qqEngine = QQMusicWebEngine(runtime: qqRuntime)
        self.qqMusicWebEngine = qqEngine

        let qqAuthBackend = QQMusicAuthBackend(transport: transport)
        let qqCoordinator = SessionCoordinator(
            providerID: ProviderID.qqMusic.rawValue,
            vault: vault,
            backend: qqAuthBackend,
            clock: clock,
            onEngineIsolate: {
                await qqEngine.isolateAndReset()
            },
            onClearWebSessionData: {
                await { @MainActor in
                    let types = WKWebsiteDataStore.allWebsiteDataTypes()
                    let records = await qqDataStore.dataRecords(ofTypes: types)
                    await qqDataStore.removeData(ofTypes: types, for: records)
                }()
            }
        )
        self.qqMusicSessionCoordinator = qqCoordinator
        self.qqMusicWebLoginController = QQMusicWebLoginController(
            dataStore: qqDataStore,
            sessionCoordinator: qqCoordinator
        )
        let qqWebClient = QQMusicWebClient(transport: transport) {
            guard let ctx = await qqCoordinator.snapshot.context,
                  let rec = try? await vault.load(providerID: ctx.providerID, accountID: ctx.accountID, kind: .user),
                  !rec.value.isEmpty else {
                return nil
            }
            return rec.value
        }
        let qqProvider = QQMusicProvider(sessionCoordinator: qqCoordinator)
        self.qqMusicProvider = qqProvider

        let qqFactory = QQMusicAdapterFactory {
            QQMusicAdapter(provider: qqProvider, webClient: qqWebClient) { qqEngine }
        }

        // Isolated persistent NetEase Cloud Music session, native AVPlayer engine & direct lyrics
        let neteaseDataStore = WKWebsiteDataStore(forIdentifier: NetEaseMusicCookieAuth.dataStoreIdentifier)
        let neteasePlayerHost = NetEaseAVPlayerHost()
        let neteaseEngineBox = DeferredBox<NetEaseMusicNativeEngine>()

        let neteaseAuthBackend = NetEaseMusicAuthBackend(transport: transport)
        let neteaseCoordinator = SessionCoordinator(
            providerID: ProviderID.neteaseMusic.rawValue,
            vault: vault,
            backend: neteaseAuthBackend,
            clock: clock,
            onEngineIsolate: {
                await neteaseEngineBox.get()?.isolateAndReset()
            },
            onClearWebSessionData: {
                await { @MainActor in
                    let types = WKWebsiteDataStore.allWebsiteDataTypes()
                    let records = await neteaseDataStore.dataRecords(ofTypes: types)
                    await neteaseDataStore.removeData(ofTypes: types, for: records)
                }()
            }
        )
        self.neteaseMusicSessionCoordinator = neteaseCoordinator
        self.neteaseMusicWebLoginController = NetEaseMusicWebLoginController(
            dataStore: neteaseDataStore,
            sessionCoordinator: neteaseCoordinator
        )
        let neteaseWebClient = NetEaseMusicWebClient(transport: transport) {
            guard let ctx = await neteaseCoordinator.snapshot.context,
                  let rec = try? await vault.load(providerID: ctx.providerID, accountID: ctx.accountID, kind: .user),
                  !rec.value.isEmpty else {
                return nil
            }
            return rec.value
        }
        self.neteaseMusicWebClient = neteaseWebClient
        let neteaseEngine = NetEaseMusicNativeEngine(webClient: neteaseWebClient, playerHost: neteasePlayerHost)
        Task { await neteaseEngineBox.set(neteaseEngine) }
        self.neteaseMusicEngine = neteaseEngine
        let neteaseLyrics = NetEaseMusicLyricsProvider(webClient: neteaseWebClient)
        self.neteaseMusicLyricsProvider = neteaseLyrics
        let neteaseProvider = NetEaseMusicProvider(sessionCoordinator: neteaseCoordinator)
        self.neteaseMusicProvider = neteaseProvider

        let neteaseFactory = NetEaseMusicAdapterFactory {
            NetEaseMusicAdapter(
                provider: neteaseProvider,
                webClient: neteaseWebClient,
                lyricsProvider: neteaseLyrics
            ) { neteaseEngine }
        }

        // Isolated persistent Spotify session (OAuth 2.0 PKCE + Web Playback SDK)
        let spotifyDataStore = WKWebsiteDataStore(forIdentifier: SpotifyAuthConfig.dataStoreIdentifier)
        let spotifyOAuthBox = DeferredBox<SpotifyOAuthController>()
        let spotifyTokenProvider: @Sendable () async -> String? = {
            await spotifyOAuthBox.get()?.validAccessToken()
        }
        let spotifyRuntime = SpotifyWebRuntime(dataStore: spotifyDataStore, tokenProvider: spotifyTokenProvider)
        self.spotifyWebRuntime = spotifyRuntime
        let spotifyClient = SpotifyWebClient(transport: transport, tokenProvider: spotifyTokenProvider)
        self.spotifyWebClient = spotifyClient
        let spotifyEngine = SpotifyWebEngine(runtime: spotifyRuntime, webClient: spotifyClient, tokenProvider: spotifyTokenProvider)
        self.spotifyWebEngine = spotifyEngine

        let spotifyAuthBackend = SpotifyAuthBackend(transport: transport)
        let spotifyCoordinator = SessionCoordinator(
            providerID: ProviderID.spotify.rawValue,
            vault: vault,
            backend: spotifyAuthBackend,
            clock: clock,
            onEngineIsolate: {
                await spotifyEngine.isolateAndReset()
            },
            onClearWebSessionData: {
                await { @MainActor in
                    let types = WKWebsiteDataStore.allWebsiteDataTypes()
                    let records = await spotifyDataStore.dataRecords(ofTypes: types)
                    await spotifyDataStore.removeData(ofTypes: types, for: records)
                }()
            }
        )
        self.spotifySessionCoordinator = spotifyCoordinator
        let spotifyOAuth = SpotifyOAuthController(
            dataStore: spotifyDataStore,
            sessionCoordinator: spotifyCoordinator,
            vault: vault,
            transport: transport
        )
        Task { await spotifyOAuthBox.set(spotifyOAuth) }
        self.spotifyOAuthController = spotifyOAuth
        let spotifyProv = SpotifyProvider(sessionCoordinator: spotifyCoordinator)
        self.spotifyProvider = spotifyProv

        let spotifyFactory = SpotifyAdapterFactory {
            SpotifyAdapter(provider: spotifyProv, webClient: spotifyClient) { spotifyEngine }
        }

        let registry = ProviderSessionRegistry(initialFactories: [factory, ytmFactory, qqFactory, neteaseFactory, spotifyFactory])
        self.providerRegistry = registry
        let router = EngineRouter(registry: registry)
        self.engineRouter = router
        self.playbackCoordinatorV2 = PlaybackCoordinatorV2(
            store: store,
            engine: router,
            clock: clock,
            snapshotStore: snapshotStore
        )
        Task {
            await self.lyricsRepository.register(provider: provider)
            await self.lyricsRepository.register(provider: neteaseLyrics)
            await self.lyricsRepository.register(provider: PublicSyncedLyricsProvider())
        }
    }
}
