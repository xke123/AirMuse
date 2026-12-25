import AppKit
import MediaPlayer
import Domain
import Playback
import PlatformRuntime
import Application
import Lyrics
import Providers
import DesignSystem
import UI
import ProvidersUI
import Infrastructure

// MARK: - AppLifecycleCoordinator

/// Centralized Core V2 application lifecycle orchestrator for M.log macOS.
/// - Stage 0 (0ms): Builds UI controllers from CompositionRoot and presents the interactive stage immediately
///   without blocking on network, full cache reads, WebKit readiness, or a forced 2-second splash delay.
/// - Stage 1 (Parallel Warmup): Off-MainActor skin pre-decoding, SessionCoordinator restore + WebRuntime attach,
///   core service activation, MPRemoteCommandCenter, and Lyrics/NowPlaying observers.
/// - Stage 2 (Shutdown): Cancels tasks, removes observers, clears remote commands, closes DBs, and isolates WebEngine.
@MainActor
public final class AppLifecycleCoordinator {

    private let root: CompositionRoot
    private var store: PlaybackStore { root.playbackStore }
    private var coordinator: PlaybackCoordinatorV2 { root.playbackCoordinatorV2 }
    private var sessionCoordinator: SessionCoordinator { root.sessionCoordinator }
    private var lyricsRepository: LyricsRepositoryV2 { root.lyricsRepository }
    private var appleMusicProvider: AppleMusicProvider { root.appleMusicProvider }

    // UI Controllers
    private var playerWindowController: PlayerWindowController?
    private var libraryWindowController: LibraryWindowController?
    private var visualizerModuleView: VisualizerModuleView?
    private var lyricsModuleView: LyricsModuleView?
    private var stageController: UnifiedStageController?
    private var logWindowController: LogWindowController?
    private var multiPlatformAccountController: MultiPlatformAccountWindowController?
    private var implementedPlatforms: Set<ProviderID> = Set(ProviderID.visibleMusicPlatforms)

    // Tasks & Observers
    private var launchSequenceTask: Task<Void, Never>?
    private var sessionRestoreTask: Task<Void, Never>?
    private var sessionSyncTask: Task<Void, Never>?
    private var youtubeSessionSyncTask: Task<Void, Never>?
    private var qqMusicSessionSyncTask: Task<Void, Never>?
    private var neteaseSessionSyncTask: Task<Void, Never>?
    private var spotifySessionSyncTask: Task<Void, Never>?
    private var lyricsStreamTask: Task<Void, Never>?
    private var lyricsSyncTask: Task<Void, Never>?
    private var nowPlayingSyncTask: Task<Void, Never>?
    private var remoteCommandTargets: [Any] = []
    private var authObserverToken: NSObjectProtocol?
    private var neteaseTrialObserverToken: NSObjectProtocol?

    public init(root: CompositionRoot = CompositionRoot()) {
        self.root = root
    }

    // MARK: - Launch

    public func launch() {
        let launchT0 = ProcessInfo.processInfo.systemUptime
        let startupInterval = AppSignpost.shared.beginInterval("StartupToInteractive")
        AppLogger.shared.log(
            category: .lifecycle,
            level: .info,
            message: "[启动计时 +0ms] M.log Core V2 启动中（渐进式无阻塞调度）...",
            details: "Bundle: \(Bundle.main.bundlePath)"
        )

        // Build UI controllers & present native stage immediately (0ms interactive)
        let playerCtrl = PlayerWindowController(coordinator: coordinator, store: store)
        let libCtrl = LibraryWindowController(
            coordinator: coordinator,
            registry: root.providerRegistry
        )
        let logCtrl = LogWindowController(
            activeProbe: { [provider = self.appleMusicProvider] in
                let tracks = try await provider.fetchTopCharts()
                return "apple_music_top_charts=\(tracks.count)"
            }
        )
        Task { [root = self.root] in
            await DiagnosticSnapshotCoordinator.shared.register(root.providerRegistry)
            await DiagnosticSnapshotCoordinator.shared.register(root.engineRouter)
            await DiagnosticSnapshotCoordinator.shared.register(root.playbackCoordinatorV2)
            await DiagnosticSnapshotCoordinator.shared.register(root.httpClient)
        }
        let accountCtrl = MultiPlatformAccountWindowController(
            registry: root.providerRegistry,
            appleMusicSessionCoordinator: sessionCoordinator,
            appleMusicWebLoginController: root.webLoginController,
            youtubeMusicSessionCoordinator: root.youtubeMusicSessionCoordinator,
            youtubeMusicWebLoginController: root.youtubeMusicWebLoginController,
            qqMusicSessionCoordinator: root.qqMusicSessionCoordinator,
            qqMusicWebLoginController: root.qqMusicWebLoginController,
            neteaseMusicSessionCoordinator: root.neteaseMusicSessionCoordinator,
            neteaseMusicWebLoginController: root.neteaseMusicWebLoginController,
            spotifySessionCoordinator: root.spotifySessionCoordinator,
            spotifyOAuthController: root.spotifyOAuthController
        )
        let visualizerView = VisualizerModuleView(frame: .zero)
        let lyricsView = LyricsModuleView(frame: .zero)
        let stage = UnifiedStageController(
            playerCtrl: playerCtrl,
            lyricsView: lyricsView,
            libraryCtrl: libCtrl,
            visualizerView: visualizerView
        )

        self.playerWindowController = playerCtrl
        self.libraryWindowController = libCtrl
        self.visualizerModuleView = visualizerView
        self.lyricsModuleView = lyricsView
        self.stageController = stage
        self.logWindowController = logCtrl
        self.multiPlatformAccountController = accountCtrl

        // Initialize main player bottom glass bar with registered production platforms
        playerCtrl.updatePlatformStates(implemented: implementedPlatforms, selected: .appleMusic)
        Task { @MainActor [weak self, weak playerCtrl] in
            guard let self, let playerCtrl else { return }
            let descriptors = await self.root.providerRegistry.registeredDescriptors(includeNonProduction: false)
            let visibleSet = Set(ProviderID.visibleMusicPlatforms)
            let implSet = Set(descriptors.map(\.providerID)).intersection(visibleSet)
            if !implSet.isEmpty {
                self.implementedPlatforms = implSet
                let browsing = await self.root.providerRegistry.browsingProviderID ?? .appleMusic
                let selected = implSet.contains(browsing) ? browsing : .appleMusic
                playerCtrl.updatePlatformStates(implemented: implSet, selected: selected)
            }
        }

        wireCallbacks(
            playerCtrl: playerCtrl,
            libCtrl: libCtrl,
            lyricsView: lyricsView,
            stage: stage,
            logCtrl: logCtrl,
            accountCtrl: accountCtrl
        )

        // Show main interactive stage immediately without a blocking 2-second splash
        stage.showAndFocus()
        stage.playLaunchIntroIfNeeded()
        AppSignpost.shared.endInterval("StartupToInteractive", startupInterval)
        AppLogger.shared.log(
            category: .lifecycle,
            level: .info,
            message: "[启动计时 +\(Int((ProcessInfo.processInfo.systemUptime - launchT0) * 1000))ms] 主界面已可交互"
        )

        // Attach WebKit keep-alive views without blocking main UI (YTM, QQ Music & Spotify allocate lazily on first play)
        root.webRuntime.attach(to: playerCtrl.playerSlotView)
        root.youtubeMusicWebRuntime.attach(to: playerCtrl.playerSlotView)
        root.qqMusicWebRuntime.attach(to: playerCtrl.playerSlotView)
        root.spotifyWebRuntime.attach(to: playerCtrl.playerSlotView)

        // Parallel background warmup: skin decoding (off-MainActor), session restore, core services
        sessionRestoreTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let sp = AppSignpost.shared.beginInterval("SessionRestore")
            async let amRestore: Void = self.sessionCoordinator.restoreFromStorage()
            async let ytmRestore: Void = self.root.youtubeMusicSessionCoordinator.restoreFromStorage()
            async let qqRestore: Void = self.root.qqMusicSessionCoordinator.restoreFromStorage()
            async let neteaseRestore: Void = self.root.neteaseMusicSessionCoordinator.restoreFromStorage()
            async let spotifyRestore: Void = self.root.spotifySessionCoordinator.restoreFromStorage()
            _ = await (amRestore, ytmRestore, qqRestore, neteaseRestore, spotifyRestore)
            AppSignpost.shared.endInterval("SessionRestore", sp)
        }

        launchSequenceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let skinTask = Task.detached(priority: .userInitiated) {
                await MainActor.run {
                    SkinAssetLoader.shared.preloadCoreAssets(resolution: .retina4x)
                }
            }
            self.setupRemoteCommandCenter()
            self.startSessionSyncObserver()
            self.startLyricsAndNowPlayingObservers(lyricsView: lyricsView)
            await self.initializeCoreServices(launchT0: launchT0)
            await skinTask.value
        }
    }

    public var windowStateSnapshot: AppWindowStateSnapshot? {
        stageController?.windowStateSnapshot
    }

    /// Restores or raises the main stage window adaptively based on its current visibility state.
    public func restoreStage() {
        NSApp.activate(ignoringOtherApps: true)
        _ = stageController?.showForCurrentState()
    }

    /// Toggles between Normal and Mini mode from the status bar menu, ensuring the stage is visible.
    public func toggleMiniModeFromStatusBar() {
        stageController?.showAndFocus(playLaunchAnimation: false)
        stageController?.toggleChoreographedMiniMode()
    }

    /// Brings the stage forward and replays the launch intro animation.
    public func replayLaunchIntro() {
        NSApp.activate(ignoringOtherApps: true)
        stageController?.showAndFocus(playLaunchAnimation: true)
    }

    /// Shows or hides the 4th Liquid Glass visualizer panel (Lyrics automatically adjusts between 142pt and 284pt).
    public func setVisualizerVisible(_ visible: Bool) {
        stageController?.setVisualizerVisible(visible)
    }

    public func toggleVisualizer() {
        stageController?.toggleVisualizer()
    }

    // MARK: - Shutdown

    public func shutdown() {
        launchSequenceTask?.cancel()
        sessionRestoreTask?.cancel()
        sessionSyncTask?.cancel()
        youtubeSessionSyncTask?.cancel()
        qqMusicSessionSyncTask?.cancel()
        neteaseSessionSyncTask?.cancel()
        spotifySessionSyncTask?.cancel()
        lyricsStreamTask?.cancel()
        lyricsSyncTask?.cancel()
        nowPlayingSyncTask?.cancel()

        if let token = authObserverToken {
            NotificationCenter.default.removeObserver(token)
            authObserverToken = nil
        }
        if let token = neteaseTrialObserverToken {
            NotificationCenter.default.removeObserver(token)
            neteaseTrialObserverToken = nil
        }
        teardownRemoteCommandCenter()

        let coord = coordinator
        let engine = root.webEngine
        let ytmEngine = root.youtubeMusicWebEngine
        let qqEngine = root.qqMusicWebEngine
        let neteaseEngine = root.neteaseMusicEngine
        let spotifyEngine = root.spotifyWebEngine
        let cacheStore = root.sqlCacheStore
        let lyricsRepo = lyricsRepository
        Task {
            await coord.shutdown()
            await engine.isolateAndReset()
            await ytmEngine.isolateAndReset()
            await qqEngine.isolateAndReset()
            await neteaseEngine.isolateAndReset()
            await spotifyEngine.isolateAndReset()
            await cacheStore.close()
            await lyricsRepo.close()
        }
        AppLogger.shared.log(category: .lifecycle, level: .info, message: "M.log macOS Core V2 生命周期已收口退出")
    }

    // MARK: - Private Setup

    private func initializeCoreServices(launchT0: TimeInterval) async {
        let sp = AppSignpost.shared.beginInterval("CoreServicesInit")
        try? await root.sqlCacheStore.open()
        try? await lyricsRepository.open()
        await lyricsRepository.register(provider: appleMusicProvider)
        await coordinator.start(session: await sessionCoordinator.snapshot.context)
        AppSignpost.shared.endInterval("CoreServicesInit", sp)
        let now = ProcessInfo.processInfo.systemUptime
        AppLogger.shared.log(
            category: .lifecycle,
            level: .info,
            message: "[启动计时 +\(Int((now - launchT0) * 1000))ms] Core V2 服务初始化就绪"
        )
    }

    private func startSessionSyncObserver() {
        youtubeSessionSyncTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.root.youtubeMusicSessionCoordinator.snapshots()
            for await snap in stream {
                guard !Task.isCancelled else { break }
                await self.coordinator.updateProviderSession(snap.context, for: .youtubeMusic)
                await self.root.providerRegistry.publishSessionSnapshot(snap, for: .youtubeMusic)
            }
        }
        qqMusicSessionSyncTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.root.qqMusicSessionCoordinator.snapshots()
            for await snap in stream {
                guard !Task.isCancelled else { break }
                await self.coordinator.updateProviderSession(snap.context, for: .qqMusic)
                await self.root.providerRegistry.publishSessionSnapshot(snap, for: .qqMusic)
            }
        }
        neteaseSessionSyncTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.root.neteaseMusicSessionCoordinator.snapshots()
            for await snap in stream {
                guard !Task.isCancelled else { break }
                await self.coordinator.updateProviderSession(snap.context, for: .neteaseMusic)
                await self.root.providerRegistry.publishSessionSnapshot(snap, for: .neteaseMusic)
            }
        }
        spotifySessionSyncTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.root.spotifySessionCoordinator.snapshots()
            for await snap in stream {
                guard !Task.isCancelled else { break }
                await self.coordinator.updateProviderSession(snap.context, for: .spotify)
                await self.root.providerRegistry.publishSessionSnapshot(snap, for: .spotify)
            }
        }
        sessionSyncTask = Task { [weak self] in
            guard let self else { return }
            if !(await AppleMusicAmpClient.shared.hasDeveloperToken()),
               let clientRec = try? await self.root.credentialVault.load(providerID: "apple_music", accountID: nil, kind: .client) {
                await AppleMusicAmpClient.shared.setDeveloperToken(clientRec.value)
            }
            let stream = await self.sessionCoordinator.snapshots()
            for await snap in stream {
                guard !Task.isCancelled else { break }
                if snap.clientCredentialState == .available,
                   !(await AppleMusicAmpClient.shared.hasDeveloperToken()),
                   let clientRec = try? await self.root.credentialVault.load(providerID: "apple_music", accountID: nil, kind: .client) {
                    await AppleMusicAmpClient.shared.setDeveloperToken(clientRec.value)
                }
                await self.coordinator.updateProviderSession(snap.context, for: .appleMusic)
                await self.root.providerRegistry.publishSessionSnapshot(snap, for: .appleMusic)
                if let ctx = snap.context {
                    await AppleMusicAmpClient.shared.setStorefront(ctx.storefront)
                    await AppleMusicAmpClient.shared.setActiveGeneration(Int(ctx.generation))
                    if let rec = try? await self.root.credentialVault.load(providerID: ctx.providerID, accountID: ctx.accountID, kind: .user) {
                        await AppleMusicAmpClient.shared.setUserToken(rec.value)
                    }
                    if snap.sessionState == .authenticated {
                        await self.coordinator.restoreSnapshotIfNeeded(providerID: ctx.providerID, accountID: ctx.accountID)
                        try? await self.root.engineRouter.prepare(sessionContext: ctx, deadlineSeconds: 30.0)
                        await self.coordinator.markActiveEngineProvider(.appleMusic)
                    }
                } else {
                    await AppleMusicAmpClient.shared.setUserToken(nil)
                }
            }
        }
    }

    private func wireCallbacks(
        playerCtrl: PlayerWindowController,
        libCtrl: LibraryWindowController,
        lyricsView: LyricsModuleView,
        stage: UnifiedStageController,
        logCtrl: LogWindowController,
        accountCtrl: MultiPlatformAccountWindowController
    ) {
        authObserverToken = NotificationCenter.default.addObserver(
            forName: .appleMusicRequiresAuthentication,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let account = self.multiPlatformAccountController else { return }
                account.presentAccountCenter(selecting: .appleMusic, autoStartLogin: true)
            }
        }

        lyricsView.lyricsView.onAdjustOffset = { [weak lyrics = self.lyricsRepository, weak store = self.store] delta in
            Task {
                guard let lyrics, let store else { return }
                let state = await store.state
                if let key = state.currentTrack?.trackKey {
                    await lyrics.adjustOffset(trackKey: key, deltaMs: delta)
                }
            }
        }

        lyricsView.lyricsView.onRequestSearchCandidates = { [weak lyrics = self.lyricsRepository, weak store = self.store, weak lyricsView] query, forceRefresh in
            Task {
                guard let lyrics, let store else { return }
                let state = await store.state
                guard let track = state.currentTrack else {
                    await MainActor.run {
                        lyricsView?.lyricsView.updateSearchResults(.empty())
                    }
                    return
                }
                let requestedKey = track.trackKey
                await MainActor.run {
                    lyricsView?.lyricsView.updateTrackMetadata(title: track.title, artist: track.artistName)
                    lyricsView?.lyricsView.setSearchLoading(true)
                }
                let result = await lyrics.searchPublicLyrics(for: track, customQuery: query, forceRefresh: forceRefresh)
                let latestKey = await store.state.currentTrack?.trackKey
                guard latestKey == requestedKey else { return }
                await MainActor.run {
                    lyricsView?.lyricsView.updateSearchResults(result)
                }
            }
        }

        lyricsView.lyricsView.onSelectSearchCandidate = { [weak lyrics = self.lyricsRepository, weak store = self.store, weak lyricsView] candidate in
            Task {
                guard let lyrics, let store else { return }
                let state = await store.state
                guard let track = state.currentTrack else {
                    await MainActor.run {
                        lyricsView?.lyricsView.finishApplyingCandidate(success: false, errorMessage: "当前无播放曲目")
                    }
                    return
                }
                let ok = await lyrics.applyPublicCandidate(candidate, for: track)
                await MainActor.run {
                    lyricsView?.lyricsView.finishApplyingCandidate(
                        success: ok,
                        errorMessage: ok ? nil : "该候选暂无可用歌词"
                    )
                }
            }
        }

        playerCtrl.onAmbientArtworkDidChange = { [weak visualizer = self.visualizerModuleView] image, key, color in
            visualizer?.updateAmbientArtwork(image, cacheKey: key, ambientColor: color)
        }
        playerCtrl.onPlaybackStateDidChange = { [weak visualizer = self.visualizerModuleView] state in
            visualizer?.updatePlaybackState(isPlaying: state.status == .playing)
        }
        playerCtrl.onToggleLyrics = { [weak stage] in
            stage?.toggleLyrics()
        }
        playerCtrl.onToggleLibrary = { [weak stage] in
            stage?.toggleLibrary()
        }
        playerCtrl.onToggleFavorite = { [weak libCtrl, weak store = self.store] in
            Task { @MainActor in
                guard let libCtrl, let store else { return }
                let state = await store.state
                if let track = state.currentTrack {
                    libCtrl.toggleFavoriteForTrack(track)
                }
            }
        }
        libCtrl.onObservedResourceStateChanged = { [weak playerCtrl, weak store = self.store] normalizedKey, resState in
            Task { @MainActor in
                guard let playerCtrl, let store else { return }
                let pbState = await store.state
                guard let track = pbState.currentTrack else { return }
                let ref = MediaResourceReference.from(track: track)
                if ref.normalizedKey == normalizedKey {
                    playerCtrl.updateFavoriteState(
                        isFavorited: resState.favorite.confirmedBool,
                        isPending: resState.favorite.isPending,
                        isEnabled: true
                    )
                }
            }
        }
        libCtrl.onCapabilitiesChanged = { [weak playerCtrl, weak libCtrl, weak store = self.store] in
            Task { @MainActor in
                guard let playerCtrl, let libCtrl, let store else { return }
                let pbState = await store.state
                if let track = pbState.currentTrack {
                    let status = libCtrl.currentFavoriteStatus(for: track)
                    playerCtrl.updateFavoriteState(
                        isFavorited: status.isFavorited,
                        isPending: status.isPending,
                        isEnabled: status.isEnabled
                    )
                } else {
                    playerCtrl.updateFavoriteState(isFavorited: nil, isPending: false, isEnabled: false)
                }
            }
        }
        playerCtrl.onToggleLog = { [weak logCtrl] in
            guard let wnd = logCtrl?.window else { return }
            if wnd.isVisible {
                wnd.orderOut(nil)
            } else {
                wnd.makeKeyAndOrderFront(nil)
            }
        }
        libCtrl.onToggleLog = { [weak logCtrl] in
            guard let wnd = logCtrl?.window else { return }
            if wnd.isVisible {
                wnd.orderOut(nil)
            } else {
                wnd.makeKeyAndOrderFront(nil)
            }
        }
        playerCtrl.onSelectPlatform = { [weak self, weak playerCtrl, weak libCtrl, weak stage] providerID in
            guard let self, let playerCtrl, let libCtrl, let stage else { return }
            guard self.implementedPlatforms.contains(providerID) else { return }
            if !stage.isLibraryVisible {
                stage.setLibraryVisible(true)
            }
            playerCtrl.updatePlatformStates(implemented: self.implementedPlatforms, selected: providerID)
            libCtrl.switchBrowsingPlatform(to: providerID)
        }
        libCtrl.onToggleAccount = { [weak accountCtrl, weak libCtrl] in
            guard let accountCtrl, let libCtrl else { return }
            accountCtrl.toggleAccountCenter(selecting: libCtrl.currentBrowsingProviderID)
        }
        libCtrl.onRequestLogin = { [weak accountCtrl] providerID in
            guard let accountCtrl else { return }
            accountCtrl.presentAccountCenter(selecting: providerID, autoStartLogin: true)
        }
        accountCtrl.onNetEaseQualityChanged = { [weak self, weak libCtrl] quality in
            guard let self else { return }
            Task {
                await self.root.neteaseMusicEngine.setPreferredQuality(quality)
                await MainActor.run {
                    libCtrl?.showPlaybackFeedback("网易云音质已切换为「\(quality.displayTitle)」，下一首生效")
                }
            }
        }
        neteaseTrialObserverToken = NotificationCenter.default.addObserver(
            forName: .neteasePlaybackTrialNotice,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let startSec = (note.userInfo?["startSec"] as? Int) ?? 0
            let endSec = (note.userInfo?["endSec"] as? Int) ?? 30
            let clipLen = (note.userInfo?["clipLen"] as? Int) ?? max(1, endSec - startSec)
            MainActor.assumeIsolated {
                self?.libraryWindowController?.showPlaybackFeedback("黑胶 VIP 试听片段（\(clipLen)秒，\(startSec)s–\(endSec)s）")
            }
        }
        let neteaseEngine = root.neteaseMusicEngine
        let coord = coordinator
        Task { @MainActor [weak self] in
            await coord.configureCallbacks(
                onPrefetchNextTrack: { track in
                    guard track.providerID == ProviderID.neteaseMusic.rawValue else { return }
                    let songID = track.providerTrackID.isEmpty ? track.id : track.providerTrackID
                    await neteaseEngine.prefetchTrack(songID: songID)
                },
                onPlaybackNotice: { @MainActor [weak self] notice in
                    self?.libraryWindowController?.showPlaybackFeedback(notice)
                }
            )
        }
    }

    private func startLyricsAndNowPlayingObservers(lyricsView: LyricsModuleView) {
        lyricsStreamTask = Task { [weak lyricsView, weak store = self.store] in
            guard let store else { return }
            let stream = await store.lyricsStream()
            for await doc in stream {
                guard !Task.isCancelled else { break }
                await MainActor.run {
                    lyricsView?.lyricsView.updateLyrics(doc)
                }
            }
        }

        let neteaseEngine = root.neteaseMusicEngine
        lyricsSyncTask = Task { [weak lyricsView, weak store = self.store] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let lyricsView, let store else { break }
                let state = await store.state
                if state.isPlaying || state.estimatedPositionMs > 0 {
                    var est = state.estimatedPositionMs
                    if let track = state.currentTrack,
                       track.providerID == ProviderID.neteaseMusic.rawValue {
                        let songID = track.providerTrackID.isEmpty ? track.id : track.providerTrackID
                        let trialOffset = await neteaseEngine.currentTrialOffsetMs(forSongID: songID)
                        est += trialOffset
                    }
                    await MainActor.run {
                        lyricsView.lyricsView.updatePlaybackPosition(ms: est)
                    }
                }
            }
        }

        nowPlayingSyncTask = Task { [weak store = self.store, weak lyrics = self.lyricsRepository, weak playerCtrl = self.playerWindowController, weak libCtrl = self.libraryWindowController, weak lyricsView = self.lyricsModuleView] in
            guard let store else { return }
            var lastTrackKey: String?
            let stream = await store.playbackStream()
            for await state in stream {
                guard !Task.isCancelled else { break }
                if let track = state.currentTrack, track.trackKey != lastTrackKey {
                    lastTrackKey = track.trackKey
                    let trackTitle = track.title
                    let trackArtist = track.artistName
                    if let lyrics {
                        Task { await lyrics.requestLyrics(for: track) }
                    }
                    await MainActor.run {
                        lyricsView?.lyricsView.updateTrackMetadata(title: trackTitle, artist: trackArtist)
                        if let libCtrl, let playerCtrl {
                            let status = libCtrl.currentFavoriteStatus(for: track)
                            playerCtrl.updateFavoriteState(
                                isFavorited: status.isFavorited,
                                isPending: status.isPending,
                                isEnabled: status.isEnabled
                            )
                        }
                    }
                } else if state.currentTrack == nil {
                    lastTrackKey = nil
                    await MainActor.run {
                        playerCtrl?.updateFavoriteState(isFavorited: nil, isPending: false, isEnabled: false)
                    }
                }
                await MainActor.run {
                    Self.updateNowPlayingInfo(state)
                }
            }
        }
    }

    // MARK: - macOS MPRemoteCommandCenter & MPNowPlayingInfoCenter

    private func setupRemoteCommandCenter() {
        let center = MPRemoteCommandCenter.shared()
        let coord = coordinator

        let playTarget = center.playCommand.addTarget { _ in
            Task { try? await coord.play() }
            return .success
        }
        let pauseTarget = center.pauseCommand.addTarget { _ in
            Task { try? await coord.pause() }
            return .success
        }
        let toggleTarget = center.togglePlayPauseCommand.addTarget { _ in
            Task { try? await coord.playPause() }
            return .success
        }
        let nextTarget = center.nextTrackCommand.addTarget { _ in
            Task { try? await coord.skipToNext() }
            return .success
        }
        let prevTarget = center.previousTrackCommand.addTarget { _ in
            Task { try? await coord.skipToPrevious() }
            return .success
        }
        let seekTarget = center.changePlaybackPositionCommand.addTarget { event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let ms = Int64(posEvent.positionTime * 1000.0)
            Task { try? await coord.seek(toMs: ms) }
            return .success
        }

        remoteCommandTargets = [playTarget, pauseTarget, toggleTarget, nextTarget, prevTarget, seekTarget]
    }

    private func teardownRemoteCommandCenter() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.removeTarget(nil)
        remoteCommandTargets.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private static func updateNowPlayingInfo(_ state: PlaybackState) {
        let infoCenter = MPNowPlayingInfoCenter.default()
        guard let track = state.currentTrack else {
            infoCenter.nowPlayingInfo = nil
            infoCenter.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artistName,
            MPMediaItemPropertyAlbumTitle: track.albumTitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(state.estimatedPositionMs) / 1000.0,
            MPNowPlayingInfoPropertyPlaybackRate: state.isPlaying ? 1.0 : 0.0
        ]
        if state.durationMs > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = Double(state.durationMs) / 1000.0
        }
        infoCenter.nowPlayingInfo = info
        infoCenter.playbackState = state.isPlaying ? .playing : .paused
    }
}
