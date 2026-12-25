// Sources/ProvidersUI/AccountCenter/MultiPlatformAccountWindowController.swift
// M.log macOS – Centralized Multi-Platform Account Center Window Controller
// Swift 6 strict concurrency – @MainActor

import AppKit
import Domain
import DesignSystem
import PlatformRuntime
import Providers
import Infrastructure

// MARK: - MultiPlatformAuthWindow

open class MultiPlatformAuthWindow: NSPanel {
    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        minSize = NSSize(width: 460, height: 520)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    open override var canBecomeKey: Bool { true }
    open override var canBecomeMain: Bool { true }

    open override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
                switch key {
                case "v":
                    if NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self) { return true }
                case "c":
                    if NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self) { return true }
                case "x":
                    if NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self) { return true }
                case "a":
                    if NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self) { return true }
                case "z":
                    if NSApp.sendAction(Selector(("undo:")), to: nil, from: self) { return true }
                default:
                    break
                }
            } else if flags == [.command, .shift],
                      event.charactersIgnoringModifiers?.lowercased() == "z" {
                if NSApp.sendAction(Selector(("redo:")), to: nil, from: self) { return true }
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

// MARK: - MultiPlatformAccountWindowController

@MainActor
open class MultiPlatformAccountWindowController: NSWindowController {

    private let accountCenterView = MultiPlatformAccountView()
    private let registry: ProviderSessionRegistry
    private let appleMusicSessionCoordinator: SessionCoordinator
    private let appleMusicWebLoginController: WebLoginController
    private let youtubeMusicSessionCoordinator: SessionCoordinator?
    private let youtubeMusicWebLoginController: YouTubeMusicWebLoginController?
    private let qqMusicSessionCoordinator: SessionCoordinator?
    private let qqMusicWebLoginController: QQMusicWebLoginController?
    private let neteaseMusicSessionCoordinator: SessionCoordinator?
    private let neteaseMusicWebLoginController: NetEaseMusicWebLoginController?
    private let spotifySessionCoordinator: SessionCoordinator?
    private let spotifyOAuthController: SpotifyOAuthController?

    private var appleSnapshotTask: Task<Void, Never>?
    private var youtubeSnapshotTask: Task<Void, Never>?
    private var qqMusicSnapshotTask: Task<Void, Never>?
    private var neteaseMusicSnapshotTask: Task<Void, Never>?
    private var spotifySnapshotTask: Task<Void, Never>?
    private var registrySnapshotTask: Task<Void, Never>?
    private var implementedPlatforms: Set<ProviderID> = [.appleMusic, .youtubeMusic, .qqMusic, .neteaseMusic, .spotify]
    private var latestSnapshots: [ProviderID: SessionSnapshot] = [:]
    private var appleCurrentSnapshot: SessionSnapshot = .initial
    private var youtubeCurrentSnapshot: SessionSnapshot = .initial
    private var qqMusicCurrentSnapshot: SessionSnapshot = .initial
    private var neteaseMusicCurrentSnapshot: SessionSnapshot = .initial
    private var spotifyCurrentSnapshot: SessionSnapshot = .initial
    private var loginHandlers: [ProviderID: () -> Void] = [:]

    public var onNetEaseQualityChanged: ((NetEaseAudioQuality) -> Void)?

    public init(
        registry: ProviderSessionRegistry,
        appleMusicSessionCoordinator: SessionCoordinator,
        appleMusicWebLoginController: WebLoginController,
        youtubeMusicSessionCoordinator: SessionCoordinator? = nil,
        youtubeMusicWebLoginController: YouTubeMusicWebLoginController? = nil,
        qqMusicSessionCoordinator: SessionCoordinator? = nil,
        qqMusicWebLoginController: QQMusicWebLoginController? = nil,
        neteaseMusicSessionCoordinator: SessionCoordinator? = nil,
        neteaseMusicWebLoginController: NetEaseMusicWebLoginController? = nil,
        spotifySessionCoordinator: SessionCoordinator? = nil,
        spotifyOAuthController: SpotifyOAuthController? = nil
    ) {
        self.registry = registry
        self.appleMusicSessionCoordinator = appleMusicSessionCoordinator
        self.appleMusicWebLoginController = appleMusicWebLoginController
        self.youtubeMusicSessionCoordinator = youtubeMusicSessionCoordinator
        self.youtubeMusicWebLoginController = youtubeMusicWebLoginController
        self.qqMusicSessionCoordinator = qqMusicSessionCoordinator
        self.qqMusicWebLoginController = qqMusicWebLoginController
        self.neteaseMusicSessionCoordinator = neteaseMusicSessionCoordinator
        self.neteaseMusicWebLoginController = neteaseMusicWebLoginController
        self.spotifySessionCoordinator = spotifySessionCoordinator
        self.spotifyOAuthController = spotifyOAuthController

        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1200, height: 800)
        let rect = NSRect(
            x: screenFrame.midX - 240,
            y: screenFrame.midY - 265,
            width: 480,
            height: 550
        )
        let window = MultiPlatformAuthWindow(contentRect: rect)
        super.init(window: window)

        window.contentView = accountCenterView

        loginHandlers[.appleMusic] = { [weak self] in
            self?.handleStartAppleMusicLogin()
        }
        if youtubeMusicWebLoginController != nil {
            loginHandlers[.youtubeMusic] = { [weak self] in
                self?.handleStartYouTubeMusicLogin()
            }
        }
        if qqMusicWebLoginController != nil {
            loginHandlers[.qqMusic] = { [weak self] in
                self?.handleStartQQMusicLogin()
            }
        }
        if neteaseMusicWebLoginController != nil {
            loginHandlers[.neteaseMusic] = { [weak self] in
                self?.handleStartNetEaseMusicLogin()
            }
        }
        if spotifyOAuthController != nil {
            loginHandlers[.spotify] = { [weak self] in
                self?.handleStartSpotifyLogin()
            }
        }

        wireCallbacks()
        listenToSessionChanges()
        syncAllTabStates()
        refreshAppleMusicView()
        refreshYouTubeMusicView()
        refreshQQMusicView()
        refreshNetEaseMusicView()
        refreshSpotifyView()
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        appleSnapshotTask?.cancel()
        youtubeSnapshotTask?.cancel()
        qqMusicSnapshotTask?.cancel()
        neteaseMusicSnapshotTask?.cancel()
        spotifySnapshotTask?.cancel()
        registrySnapshotTask?.cancel()
    }

    public func registerLoginHandler(for providerID: ProviderID, handler: @escaping () -> Void) {
        loginHandlers[providerID] = handler
    }

    private func wireCallbacks() {
        accountCenterView.onCloseClicked = { [weak self] in
            self?.window?.orderOut(nil)
        }

        accountCenterView.onSelectTab = { [weak self] providerID in
            guard let self else { return }
            AppLogger.shared.log(category: .userAction, level: .info, message: "账号中心切换标签页: \(providerID.displayName)")
            self.syncAllTabStates()
        }

        let amBody = accountCenterView.appleMusicBodyView
        amBody.onLoginClicked = { [weak self] in
            self?.handleStartAppleMusicLogin()
        }
        amBody.onSignOutClicked = { [weak self] in
            guard let self else { return }
            Task {
                await self.appleMusicSessionCoordinator.invalidate(reason: .userSignOut)
                self.refreshAppleMusicView()
            }
        }
        amBody.onSwitchAccountClicked = { [weak self] in
            guard let self else { return }
            Task {
                await self.appleMusicSessionCoordinator.invalidate(reason: .accountSwitch)
                self.handleStartAppleMusicLogin()
            }
        }
        amBody.onReverifyClicked = { [weak self] in
            guard let self else { return }
            Task {
                await self.appleMusicSessionCoordinator.restoreFromStorage()
                self.refreshAppleMusicView()
            }
        }
        amBody.onResetSessionClicked = { [weak self] in
            guard let self else { return }
            Task {
                await self.appleMusicSessionCoordinator.invalidate(reason: .userSignOut)
                await self.appleMusicWebLoginController.clearAllWebData()
                self.refreshAppleMusicView()
            }
        }
        amBody.onCancelWebLogin = { [weak self] in
            self?.appleMusicWebLoginController.cancelLogin()
            self?.accountCenterView.appleMusicBodyView.dismissWebLogin()
        }
        appleMusicWebLoginController.onUnsupportedFlow = { [weak self] message in
            self?.accountCenterView.appleMusicBodyView.showWebLoginWarning(message)
        }

        // YouTube Music callbacks
        let ytmBody = accountCenterView.youtubeMusicBodyView
        ytmBody.onLoginClicked = { [weak self] in
            self?.handleStartYouTubeMusicLogin()
        }
        ytmBody.onSignOutClicked = { [weak self] in
            guard let self, let coord = self.youtubeMusicSessionCoordinator else { return }
            Task {
                await coord.invalidate(reason: .userSignOut)
                self.refreshYouTubeMusicView()
            }
        }
        ytmBody.onSwitchAccountClicked = { [weak self] in
            guard let self, let coord = self.youtubeMusicSessionCoordinator else { return }
            Task {
                await coord.invalidate(reason: .accountSwitch)
                self.handleStartYouTubeMusicLogin()
            }
        }
        ytmBody.onReverifyClicked = { [weak self] in
            guard let self, let coord = self.youtubeMusicSessionCoordinator else { return }
            Task {
                await coord.restoreFromStorage()
                self.refreshYouTubeMusicView()
            }
        }
        ytmBody.onResetSessionClicked = { [weak self] in
            guard let self else { return }
            Task {
                if let coord = self.youtubeMusicSessionCoordinator {
                    await coord.invalidate(reason: .userSignOut)
                }
                await self.youtubeMusicWebLoginController?.clearAllWebData()
                self.refreshYouTubeMusicView()
            }
        }
        ytmBody.onCancelWebLogin = { [weak self] in
            self?.youtubeMusicWebLoginController?.cancelLogin()
            self?.accountCenterView.youtubeMusicBodyView.dismissWebLogin()
        }
        ytmBody.onImportCookieClicked = { [weak self] rawCookie in
            guard let self, let controller = self.youtubeMusicWebLoginController else { return }
            Task { @MainActor [weak self] in
                do {
                    try await controller.importCookieHeader(rawCookie)
                    self?.accountCenterView.youtubeMusicBodyView.setFallbackFeedback("导入并验证成功", isError: false)
                } catch {
                    self?.accountCenterView.youtubeMusicBodyView.setFallbackFeedback("校验失败：请确认 Cookie 包含有效的 SAPISID / __Secure-3PAPISID 且网络畅通", isError: true)
                }
            }
        }

        youtubeMusicWebLoginController?.onGoogleLoginBlocked = { [weak self] message in
            guard let self else { return }
            self.accountCenterView.youtubeMusicBodyView.dismissWebLogin()
            self.accountCenterView.youtubeMusicBodyView.setFallbackExpanded(true)
            self.accountCenterView.youtubeMusicBodyView.setFallbackFeedback(message, isError: true)
        }

        // QQ Music callbacks
        let qqBody = accountCenterView.qqMusicBodyView
        qqBody.onLoginClicked = { [weak self] in
            self?.handleStartQQMusicLogin()
        }
        qqBody.onSignOutClicked = { [weak self] in
            guard let self, let coord = self.qqMusicSessionCoordinator else { return }
            Task {
                await coord.invalidate(reason: .userSignOut)
                self.refreshQQMusicView()
            }
        }
        qqBody.onSwitchAccountClicked = { [weak self] in
            guard let self, let coord = self.qqMusicSessionCoordinator else { return }
            Task {
                await coord.invalidate(reason: .accountSwitch)
                self.handleStartQQMusicLogin()
            }
        }
        qqBody.onReverifyClicked = { [weak self] in
            guard let self, let coord = self.qqMusicSessionCoordinator else { return }
            Task {
                await coord.restoreFromStorage()
                self.refreshQQMusicView()
            }
        }
        qqBody.onResetSessionClicked = { [weak self] in
            guard let self else { return }
            Task {
                if let coord = self.qqMusicSessionCoordinator {
                    await coord.invalidate(reason: .userSignOut)
                }
                await self.qqMusicWebLoginController?.clearAllWebData()
                self.refreshQQMusicView()
            }
        }
        qqBody.onCancelWebLogin = { [weak self] in
            self?.qqMusicWebLoginController?.cancelLogin()
            self?.accountCenterView.qqMusicBodyView.dismissWebLogin()
        }
        qqBody.onImportCookieClicked = { [weak self] rawCookie in
            guard let self, let controller = self.qqMusicWebLoginController else { return }
            Task { @MainActor [weak self] in
                do {
                    try await controller.importCookieHeader(rawCookie)
                    self?.accountCenterView.qqMusicBodyView.setFallbackFeedback("导入并验证成功", isError: false)
                } catch {
                    self?.accountCenterView.qqMusicBodyView.setFallbackFeedback("校验失败：请确认 Cookie 包含有效的 uin / qqmusic_key 且网络畅通", isError: true)
                }
            }
        }

        // NetEase Cloud Music callbacks
        let neteaseBody = accountCenterView.neteaseMusicBodyView
        neteaseBody.onLoginClicked = { [weak self] in
            self?.handleStartNetEaseMusicLogin()
        }
        neteaseBody.onSignOutClicked = { [weak self] in
            guard let self, let coord = self.neteaseMusicSessionCoordinator else { return }
            Task {
                await coord.invalidate(reason: .userSignOut)
                self.refreshNetEaseMusicView()
            }
        }
        neteaseBody.onSwitchAccountClicked = { [weak self] in
            guard let self, let coord = self.neteaseMusicSessionCoordinator else { return }
            Task {
                await coord.invalidate(reason: .accountSwitch)
                self.handleStartNetEaseMusicLogin()
            }
        }
        neteaseBody.onReverifyClicked = { [weak self] in
            guard let self, let coord = self.neteaseMusicSessionCoordinator else { return }
            Task {
                await coord.restoreFromStorage()
                self.refreshNetEaseMusicView()
            }
        }
        neteaseBody.onResetSessionClicked = { [weak self] in
            guard let self else { return }
            Task {
                if let coord = self.neteaseMusicSessionCoordinator {
                    await coord.invalidate(reason: .userSignOut)
                }
                await self.neteaseMusicWebLoginController?.clearAllWebData()
                self.refreshNetEaseMusicView()
            }
        }
        neteaseBody.onCancelWebLogin = { [weak self] in
            self?.neteaseMusicWebLoginController?.cancelLogin()
            self?.accountCenterView.neteaseMusicBodyView.dismissWebLogin()
        }
        neteaseBody.onImportCookieClicked = { [weak self] rawCookie in
            guard let self, let controller = self.neteaseMusicWebLoginController else { return }
            Task { @MainActor [weak self] in
                do {
                    try await controller.importCookieHeader(rawCookie)
                    self?.accountCenterView.neteaseMusicBodyView.setFallbackFeedback("导入并验证成功", isError: false)
                } catch {
                    self?.accountCenterView.neteaseMusicBodyView.setFallbackFeedback("校验失败：请确认 Cookie 包含有效的 MUSIC_U 且网络畅通", isError: true)
                }
            }
        }
        neteaseBody.onQualityChanged = { [weak self] quality in
            self?.onNetEaseQualityChanged?(quality)
        }

        // Spotify callbacks
        let spotifyBody = accountCenterView.spotifyBodyView
        spotifyBody.onSaveClientIDClicked = { [weak self] clientID in
            self?.spotifyOAuthController?.saveClientID(clientID)
        }
        spotifyBody.onLoginClicked = { [weak self] in
            self?.handleStartSpotifyLogin()
        }
        spotifyBody.onSignOutClicked = { [weak self] in
            guard let self, let coord = self.spotifySessionCoordinator else { return }
            Task {
                await coord.invalidate(reason: .userSignOut)
                self.refreshSpotifyView()
            }
        }
        spotifyBody.onReverifyClicked = { [weak self] in
            guard let self, let coord = self.spotifySessionCoordinator else { return }
            Task {
                await coord.restoreFromStorage()
                self.refreshSpotifyView()
            }
        }
        spotifyBody.onResetSessionClicked = { [weak self] in
            guard let self else { return }
            Task {
                if let coord = self.spotifySessionCoordinator {
                    await coord.invalidate(reason: .userSignOut)
                }
                await self.spotifyOAuthController?.clearAllData()
                self.refreshSpotifyView()
            }
        }
        spotifyOAuthController?.onStatusMessage = { [weak self] msg, isError in
            self?.accountCenterView.spotifyBodyView.setFeedback(msg, isError: isError)
        }
    }

    private func handleStartAppleMusicLogin() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let wv = await self.appleMusicWebLoginController.startLogin()
            self.accountCenterView.appleMusicBodyView.presentWebLogin(with: wv)
        }
    }

    private func handleStartYouTubeMusicLogin() {
        guard let controller = youtubeMusicWebLoginController else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let wv = await controller.startLogin()
            self.accountCenterView.youtubeMusicBodyView.presentWebLogin(with: wv)
        }
    }

    private func handleStartQQMusicLogin() {
        guard let controller = qqMusicWebLoginController else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let wv = await controller.startLogin()
            self.accountCenterView.qqMusicBodyView.presentWebLogin(with: wv)
        }
    }

    private func handleStartNetEaseMusicLogin() {
        guard let controller = neteaseMusicWebLoginController else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let wv = await controller.startLogin()
            self.accountCenterView.neteaseMusicBodyView.presentWebLogin(with: wv)
        }
    }

    private func handleStartSpotifyLogin() {
        guard let controller = spotifyOAuthController else {
            self.accountCenterView.spotifyBodyView.setFeedback("Spotify 登录控制器未初始化，请重启应用", isError: true)
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await controller.startLogin()
            } catch {
                self.accountCenterView.spotifyBodyView.setFeedback(error.localizedDescription, isError: true)
                if controller.currentClientID().isEmpty {
                    self.accountCenterView.spotifyBodyView.focusClientIDField()
                }
            }
        }
    }

    private func listenToSessionChanges() {
        // Query registered production platforms & existing snapshots
        Task { @MainActor [weak self] in
            guard let self else { return }
            let descriptors = await self.registry.registeredDescriptors(includeNonProduction: false)
            self.implementedPlatforms = Set(descriptors.map(\.providerID))
            let all = await self.registry.allSessionSnapshots()
            for (pid, snap) in all {
                self.latestSnapshots[pid] = snap
            }
            if let amSnap = all[.appleMusic] {
                self.appleCurrentSnapshot = amSnap
                self.refreshAppleMusicView()
            }
            if let ytmSnap = all[.youtubeMusic] {
                self.youtubeCurrentSnapshot = ytmSnap
                self.refreshYouTubeMusicView()
            }
            if let qqSnap = all[.qqMusic] {
                self.qqMusicCurrentSnapshot = qqSnap
                self.refreshQQMusicView()
            }
            if let neteaseSnap = all[.neteaseMusic] {
                self.neteaseMusicCurrentSnapshot = neteaseSnap
                self.refreshNetEaseMusicView()
            }
            if let spotifySnap = all[.spotify] {
                self.spotifyCurrentSnapshot = spotifySnap
                self.refreshSpotifyView()
            }
            self.syncAllTabStates()
        }

        // Apple Music session stream
        appleSnapshotTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let stream = await self.appleMusicSessionCoordinator.snapshots()
            for await snap in stream {
                guard !Task.isCancelled else { break }
                self.appleCurrentSnapshot = snap
                self.latestSnapshots[.appleMusic] = snap
                self.refreshAppleMusicView()
                self.syncAllTabStates()

                if snap.sessionState == .authenticated && self.accountCenterView.appleMusicBodyView.isWebLoginPresented {
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(1.0))
                        self?.accountCenterView.appleMusicBodyView.dismissWebLogin()
                    }
                }
            }
        }

        // YouTube Music session stream
        if let ytmCoord = youtubeMusicSessionCoordinator {
            youtubeSnapshotTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let stream = await ytmCoord.snapshots()
                for await snap in stream {
                    guard !Task.isCancelled else { break }
                    self.youtubeCurrentSnapshot = snap
                    self.latestSnapshots[.youtubeMusic] = snap
                    self.refreshYouTubeMusicView()
                    self.syncAllTabStates()

                    if snap.sessionState == .authenticated && self.accountCenterView.youtubeMusicBodyView.isWebLoginPresented {
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(for: .seconds(1.0))
                            self?.accountCenterView.youtubeMusicBodyView.dismissWebLogin()
                        }
                    }
                }
            }
        }

        // QQ Music session stream
        if let qqCoord = qqMusicSessionCoordinator {
            qqMusicSnapshotTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let stream = await qqCoord.snapshots()
                for await snap in stream {
                    guard !Task.isCancelled else { break }
                    self.qqMusicCurrentSnapshot = snap
                    self.latestSnapshots[.qqMusic] = snap
                    self.refreshQQMusicView()
                    self.syncAllTabStates()

                    if snap.sessionState == .authenticated && self.accountCenterView.qqMusicBodyView.isWebLoginPresented {
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(for: .seconds(1.0))
                            self?.accountCenterView.qqMusicBodyView.dismissWebLogin()
                        }
                    }
                }
            }
        }

        // NetEase Cloud Music session stream
        if let neteaseCoord = neteaseMusicSessionCoordinator {
            neteaseMusicSnapshotTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let stream = await neteaseCoord.snapshots()
                for await snap in stream {
                    guard !Task.isCancelled else { break }
                    self.neteaseMusicCurrentSnapshot = snap
                    self.latestSnapshots[.neteaseMusic] = snap
                    self.refreshNetEaseMusicView()
                    self.syncAllTabStates()

                    if snap.sessionState == .authenticated && self.accountCenterView.neteaseMusicBodyView.isWebLoginPresented {
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(for: .seconds(1.0))
                            self?.accountCenterView.neteaseMusicBodyView.dismissWebLogin()
                        }
                    }
                }
            }
        }

        // Spotify session stream
        if let spotifyCoord = spotifySessionCoordinator {
            spotifySnapshotTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let stream = await spotifyCoord.snapshots()
                for await snap in stream {
                    guard !Task.isCancelled else { break }
                    self.spotifyCurrentSnapshot = snap
                    self.latestSnapshots[.spotify] = snap
                    self.refreshSpotifyView()
                    self.syncAllTabStates()
                }
            }
        }

        // Generic registry stream for any future implemented platforms
        registrySnapshotTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let stream = await self.registry.sessionSnapshots()
            for await (pid, snap) in stream {
                guard !Task.isCancelled else { break }
                self.latestSnapshots[pid] = snap
                if pid == .appleMusic {
                    self.appleCurrentSnapshot = snap
                    self.refreshAppleMusicView()
                } else if pid == .youtubeMusic {
                    self.youtubeCurrentSnapshot = snap
                    self.refreshYouTubeMusicView()
                } else if pid == .qqMusic {
                    self.qqMusicCurrentSnapshot = snap
                    self.refreshQQMusicView()
                } else if pid == .neteaseMusic {
                    self.neteaseMusicCurrentSnapshot = snap
                    self.refreshNetEaseMusicView()
                } else if pid == .spotify {
                    self.spotifyCurrentSnapshot = snap
                    self.refreshSpotifyView()
                }
                self.syncAllTabStates()
            }
        }
    }

    private func syncAllTabStates() {
        for pid in ProviderID.visibleMusicPlatforms {
            let isImpl = implementedPlatforms.contains(pid)
            let state = latestSnapshots[pid]?.sessionState ?? .signedOut
            accountCenterView.updateTabState(
                PlatformAccountTabState(providerID: pid, isImplemented: isImpl, sessionState: state)
            )
        }
    }

    public func refreshAppleMusicView() {
        let webState: AppleMusicWebSessionState = switch appleCurrentSnapshot.sessionState {
        case .signedOut, .invalidating:
            .loggedOut
        case .restoring, .verifying:
            .verifying(tokenSnippet: nil)
        case .authenticating:
            .loggingIn(progressMessage: "请在官方页面完成登录")
        case .authenticated:
            if let acc = appleCurrentSnapshot.account {
                .loggedIn(account: acc, storefront: appleCurrentSnapshot.context?.storefront)
            } else {
                .verifying(tokenSnippet: nil)
            }
        case .offlineUnverified:
            .unknown
        case .expired(let reason):
            .expired(reason: reason)
        case .failed(let msg):
            .error(.tokenVerificationFailed(statusCode: 0, message: msg))
        }

        accountCenterView.appleMusicBodyView.updateState(
            webState: webState,
            apiState: .developerCredentialsMissing(reason: "Web 官方会话模式"),
            account: appleCurrentSnapshot.account,
            storefront: appleCurrentSnapshot.context?.storefront
        )
    }

    public func refreshYouTubeMusicView() {
        accountCenterView.youtubeMusicBodyView.updateState(snapshot: youtubeCurrentSnapshot)
    }

    public func refreshQQMusicView() {
        accountCenterView.qqMusicBodyView.updateState(snapshot: qqMusicCurrentSnapshot)
    }

    public func refreshNetEaseMusicView() {
        accountCenterView.neteaseMusicBodyView.updateState(snapshot: neteaseMusicCurrentSnapshot)
        accountCenterView.neteaseMusicBodyView.setSelectedQuality(NetEaseAudioQuality.persisted)
    }

    public func refreshSpotifyView() {
        accountCenterView.spotifyBodyView.updateState(snapshot: spotifyCurrentSnapshot)
    }

    // MARK: - Public Presentation API

    public func presentAccountCenter(selecting providerID: ProviderID? = nil, autoStartLogin: Bool = false) {
        if let providerID {
            accountCenterView.selectTab(providerID)
        }
        syncAllTabStates()
        refreshAppleMusicView()
        refreshYouTubeMusicView()
        refreshQQMusicView()
        refreshNetEaseMusicView()
        refreshSpotifyView()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)

        if autoStartLogin, let target = providerID {
            let isImpl = implementedPlatforms.contains(target)
            let currentState = latestSnapshots[target]?.sessionState ?? .signedOut
            let shouldAutoStart: Bool = switch currentState {
            case .signedOut, .expired, .failed:
                true
            case .restoring, .verifying, .authenticating, .authenticated, .offlineUnverified, .invalidating:
                false
            }
            if isImpl && shouldAutoStart {
                loginHandlers[target]?()
            }
        }
    }

    public func toggleAccountCenter(selecting providerID: ProviderID? = nil) {
        if window?.isVisible == true {
            if let providerID, accountCenterView.selectedProviderID != providerID {
                presentAccountCenter(selecting: providerID, autoStartLogin: false)
            } else {
                window?.orderOut(nil)
            }
        } else {
            presentAccountCenter(selecting: providerID, autoStartLogin: false)
        }
    }
}
