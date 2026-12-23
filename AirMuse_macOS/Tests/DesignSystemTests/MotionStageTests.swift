import Testing
import AppKit
import QuartzCore
@testable import DesignSystem
@testable import UI
@testable import Domain
@testable import Playback
@testable import Providers

extension MotionV2TestCoordinatorSuite {

@Suite("Motion V2 Stage & Window Tests (M01, M02, M07, M08, M11, M13, M14, M25)", .serialized)
@MainActor
struct MotionStageTests {

    private struct StubEngine: PlaybackEngineProtocol {
        var engineInstanceID: UUID { UUID(uuidString: "11111111-1111-1111-1111-111111111111")! }
        func events() async -> AsyncStream<EngineEvent> { AsyncStream { $0.finish() } }
        func prepare(sessionContext: SessionContext, deadlineSeconds: TimeInterval) async throws {}
        func execute(_ command: EngineCommand, context: PlaybackOperationContext) async throws {}
        func isolateAndReset() async {}
    }

    private func makeStage() -> (UnifiedStageController, PlayerWindowController, LyricsModuleView, LibraryWindowController, WebRuntime) {
        let store = PlaybackStore()
        let coord = PlaybackCoordinatorV2(store: store, engine: StubEngine())
        let playerCtrl = PlayerWindowController(coordinator: coord, store: store)
        let lyricsView = LyricsModuleView(frame: .zero)
        let libCtrl = LibraryWindowController(coordinator: coord, registry: nil)
        let webRuntime = WebRuntime()
        webRuntime.attach(to: playerCtrl.playerSlotView)
        let stage = UnifiedStageController(playerCtrl: playerCtrl, lyricsView: lyricsView, libraryCtrl: libCtrl)
        return (stage, playerCtrl, lyricsView, libCtrl, webRuntime)
    }

    @Test("M01: Startup scroll-unroll is non-blocking and cancels immediately on first mouseDown")
    func testScrollIntroNonBlockingAndCancelsOnClick() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        defer { MotionAccessibility.shared.reduceMotionOverride = savedRM }
        MotionAccessibility.shared.reduceMotionOverride = false

        let player = PlayerView(frame: NSRect(x: 0, y: 0, width: 495, height: 159))
        player.layoutSubtreeIfNeeded()
        player.playScrollIntro()
        #expect(player.isScrollIntroActive == true)

        // Advance partially
        MotionCoordinator.shared.displayDriver.stepManually(dt: 0.15)
        #expect(player.isScrollIntroActive == true)

        // First click cancels decorative intro immediately without blocking
        if let clickEvent = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 100, y: 80),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1.0
        ) {
            player.mouseDown(with: clickEvent)
        }
        #expect(player.isScrollIntroActive == false)
        #expect(player.layer?.mask == nil)
        #expect(MotionCoordinator.shared.displayDriver.activeSubscriberCount == 0)
    }

    @Test("M02: 10 rapid Normal/Mini reversals settle cleanly with identical WebRuntime instance")
    func testRapidMiniModeReversalsAndWebKitPreservation() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        let savedMode = GlassInteractionCoordinator.shared.renderMode
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            GlassInteractionCoordinator.shared.renderMode = savedMode
            MotionCoordinator.shared.displayDriver.stopAll()
        }

        for mode in [MLogRenderMode.original, MLogRenderMode.enhanced] {
            MotionAccessibility.shared.reduceMotionOverride = false
            GlassInteractionCoordinator.shared.renderMode = mode

            let (stage, playerCtrl, _, _, webRuntime) = makeStage()
            let initialWebView = webRuntime.webView
            let initialEngineID = webRuntime.engineInstanceID
            #expect(initialWebView != nil)

            // 10 rapid toggles mid-flight
            for step in 0..<10 {
                playerCtrl.toggleMiniMode()
                #expect(playerCtrl.isMiniMode == (step % 2 == 0))
                MotionCoordinator.shared.displayDriver.stepManually(dt: 0.08)
            }

            // Step to completion
            for _ in 0..<30 {
                MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
            }

            #expect(!stage.isStageTransitioning)
            #expect(playerCtrl.isMiniMode == false)
            #expect(playerCtrl.playerView.isHidden == false)
            #expect(playerCtrl.miniPlayerView.isHidden == true)
            #expect(abs(playerCtrl.playerSlotView.frame.height - playerCtrl.preferredPlayerSize(for: GlassInteractionCoordinator.shared.uiScale).height) < 0.5)
            #expect(webRuntime.webView === initialWebView)
            #expect(webRuntime.engineInstanceID == initialEngineID)
        }
    }

    @Test("M07: Focus crossfade leaves zero residual highlight when unfocused")
    func testFocusCrossfadeAndZeroResidualHighlight() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        defer { MotionAccessibility.shared.reduceMotionOverride = savedRM }
        MotionAccessibility.shared.reduceMotionOverride = true

        let surface = GlassSurface(frame: NSRect(x: 0, y: 0, width: 330, height: 106))
        surface.alwaysShowGlassBars = false
        let savedFrosted = GlassInteractionCoordinator.shared.useFrostedBarsInNormalMode
        let savedMode = GlassInteractionCoordinator.shared.renderMode
        defer {
            GlassInteractionCoordinator.shared.useFrostedBarsInNormalMode = savedFrosted
            GlassInteractionCoordinator.shared.renderMode = savedMode
        }
        GlassInteractionCoordinator.shared.renderMode = .original
        GlassInteractionCoordinator.shared.useFrostedBarsInNormalMode = false

        surface.isFocusedSurface = true
        surface.refreshGlassSurface(animateFocus: false)
        #expect(surface.composer.focusedOverlayLayer.opacity == 1.0)

        surface.isFocusedSurface = false
        surface.refreshGlassSurface(animateFocus: true)
        #expect(surface.composer.focusedOverlayLayer.opacity == 0.0)
    }

    @Test("M08: Specular sweep caps active layers at max 2 and respects cooldown")
    func testSpecularSweepBoundedLayersAndCooldown() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        let clock = ManualMotionClock(initial: 10.0)
        let savedClock = MotionCoordinator.shared.clock
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            MotionCoordinator.shared.clock = savedClock
        }
        MotionAccessibility.shared.reduceMotionOverride = false
        MotionCoordinator.shared.clock = clock

        let composer = PlayerLayerComposer()
        let host = CALayer()
        composer.attach(to: host)
        let size = CGSize(width: 495, height: 159)

        // First trigger succeeds
        #expect(composer.triggerSweep(from: 0.5, to: 1.0, size: size, uiScale: 1.5, backingScale: 2.0) == true)
        #expect(composer.activeSweepCount == 1)

        // Immediate trigger within 180ms cooldown is suppressed
        clock.advance(by: 0.05)
        #expect(composer.triggerSweep(from: 0.5, to: 0.0, size: size, uiScale: 1.5, backingScale: 2.0) == false)
        #expect(composer.activeSweepCount == 1)

        // After cooldown, 2nd and 3rd triggers keep active layers <= 2
        clock.advance(by: 0.20)
        #expect(composer.triggerSweep(from: 0.0, to: 1.0, size: size, uiScale: 1.5, backingScale: 2.0) == true)
        #expect(composer.activeSweepCount == 2)

        clock.advance(by: 0.20)
        #expect(composer.triggerSweep(from: 1.0, to: 0.0, size: size, uiScale: 1.5, backingScale: 2.0) == true)
        #expect(composer.activeSweepCount <= 2)

        composer.cancelSweeps()
        #expect(composer.activeSweepCount == 0)
    }

    @Test("M11: Interactive controls reject window-background drag")
    func testInteractiveControlsDoNotDragWindow() {
        let btn = GlassButton(image: nil, size: CGSize(width: 24, height: 24))
        #expect(btn.mouseDownCanMoveWindow == false)
    }

    @Test("M13 & M14: Rapid library and lyrics toggle reversals settle cleanly with zero active clocks")
    func testLibraryAndLyricsRevealReversals() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            MotionCoordinator.shared.displayDriver.stopAll()
        }
        MotionAccessibility.shared.reduceMotionOverride = false

        let (stage, _, lyricsView, libCtrl, _) = makeStage()

        // Reverse Library mid-collapse
        stage.setLibraryVisible(false)
        MotionCoordinator.shared.displayDriver.stepManually(dt: 0.10)
        stage.setLibraryVisible(true)
        for _ in 0..<30 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(stage.isLibraryVisible == true)
        #expect(libCtrl.moduleView.isHidden == false)
        #expect(libCtrl.moduleView.layer?.mask == nil)
        #expect(libCtrl.contentContainerView.alphaValue == 1.0)

        // Reverse Lyrics mid-collapse and toggle mini-lyrics mode
        stage.setLyricsVisible(false)
        MotionCoordinator.shared.displayDriver.stepManually(dt: 0.10)
        stage.setLyricsVisible(true)
        for _ in 0..<30 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(stage.isLyricsVisible == true)
        #expect(lyricsView.isHidden == false)
        #expect(lyricsView.layer?.mask == nil)

        lyricsView.toggleMiniLyricsMode()
        for _ in 0..<30 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(lyricsView.isMiniLyricsMode == true)
        #expect(!stage.isStageTransitioning)

        // Hiding the mini lyrics module must stop any overflowing placeholder marquee clock cleanly (zero hidden clocks)
        stage.setLyricsVisible(false)
        for _ in 0..<30 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(lyricsView.isHidden == true)
        #expect(MotionCoordinator.shared.displayDriver.activeSubscriberCount == 0, "Residual drivers: \(MotionCoordinator.shared.displayDriver.activeSubscriberLabels)")
    }

    @Test("M25: Scale change updates stage layout cleanly")
    func testScaleSwitchUpdatesStage() {
        let savedScale = GlassInteractionCoordinator.shared.uiScale
        defer { GlassInteractionCoordinator.shared.uiScale = savedScale }

        #expect(abs(OriginalDesignTokens.Scale.macDefault - 1.2) < 0.01)

        let (stage, playerCtrl, _, _, _) = makeStage()
        GlassInteractionCoordinator.shared.uiScale = 1.0
        let s1 = playerCtrl.playerSlotView.frame.size
        #expect(abs(s1.width - 330.0) < 0.5)
        #expect(abs(s1.height - 106.0) < 0.5)

        GlassInteractionCoordinator.shared.uiScale = 1.2
        let s12 = playerCtrl.playerSlotView.frame.size
        #expect(abs(s12.width - 396.0) < 0.5)
        #expect(abs(s12.height - 127.2) < 0.5)

        GlassInteractionCoordinator.shared.uiScale = 1.5
        let s15 = playerCtrl.playerSlotView.frame.size
        #expect(abs(s15.width - 495.0) < 0.5)
        #expect(abs(s15.height - 159.0) < 0.5)
        _ = stage
    }

    @Test("V01(P1-2): M13/M14 hide-to-show reversal resumes seamlessly from live reveal progress")
    func testHideToShowReversalResumesFromLiveProgress() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            MotionCoordinator.shared.displayDriver.stopAll()
        }
        MotionAccessibility.shared.reduceMotionOverride = false

        let (stage, _, _, _, _) = makeStage()
        stage.setLibraryVisible(false)
        MotionCoordinator.shared.displayDriver.stepManually(dt: 0.12)
        let midHideRect = stage.currentStageLayoutSnapshot().libraryFrame
        #expect(midHideRect.width > 20.0)

        stage.setLibraryVisible(true)
        let resumedRect = stage.currentStageLayoutSnapshot().libraryFrame
        #expect(abs(resumedRect.width - midHideRect.width) < 1.5)

        for _ in 0..<30 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(stage.isLibraryVisible == true)
        #expect(!stage.isStageTransitioning)
    }

    @Test("V01(P1-2): M02 continuous height morph preserves Frame-0 alpha and smooth reversal")
    func testMorphContinuousHeightAlphaAndFrame0() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            MotionCoordinator.shared.displayDriver.stopAll()
        }
        MotionAccessibility.shared.reduceMotionOverride = false

        let (stage, playerCtrl, _, _, _) = makeStage()
        #expect(playerCtrl.isMiniMode == false)

        playerCtrl.toggleMiniMode()
        // Frame 0 immediately starts at full height with full player alpha and 0 mini alpha (no flash)
        #expect(playerCtrl.playerView.alphaValue > 0.95)
        #expect(playerCtrl.miniPlayerView.alphaValue < 0.05)

        MotionCoordinator.shared.displayDriver.stepManually(dt: 0.14)
        let midAlphaPlayer = playerCtrl.playerView.alphaValue
        let midAlphaMini = playerCtrl.miniPlayerView.alphaValue

        // Mid-flight reverse back to Normal preserves alpha continuity instead of snapping to 0/1
        playerCtrl.toggleMiniMode()
        #expect(abs(playerCtrl.playerView.alphaValue - midAlphaPlayer) < 0.05)
        #expect(abs(playerCtrl.miniPlayerView.alphaValue - midAlphaMini) < 0.05)

        for _ in 0..<30 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(playerCtrl.isMiniMode == false)
        #expect(!stage.isStageTransitioning)
    }

    @Test("V01(P1-6 & P1-7): Focus crossfade survives layout() and sweep keys rotate without self-cancel")
    func testFocusCrossfadeSurvivesLayoutAndRotatingSweeps() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        let savedFrosted = GlassInteractionCoordinator.shared.useFrostedBarsInNormalMode
        let savedMode = GlassInteractionCoordinator.shared.renderMode
        let savedClock = MotionCoordinator.shared.clock
        let clock = ManualMotionClock(initial: 10.0)
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            GlassInteractionCoordinator.shared.useFrostedBarsInNormalMode = savedFrosted
            GlassInteractionCoordinator.shared.renderMode = savedMode
            MotionCoordinator.shared.clock = savedClock
        }
        MotionAccessibility.shared.reduceMotionOverride = false
        GlassInteractionCoordinator.shared.renderMode = .original
        GlassInteractionCoordinator.shared.useFrostedBarsInNormalMode = false
        MotionCoordinator.shared.clock = clock

        let composer = PlayerLayerComposer()
        let host = CALayer()
        host.bounds = CGRect(x: 0, y: 0, width: 330, height: 106)
        composer.attach(to: host)

        composer.updateBackground(size: host.bounds.size, uiScale: 1.0, backingScale: 2.0, resolution: .original1x, focusRatio: 0.0, hasMainGloss: true, artworkKey: "none", artworkImage: nil, animateFocus: false)
        composer.updateBackground(size: host.bounds.size, uiScale: 1.0, backingScale: 2.0, resolution: .original1x, focusRatio: 1.0, hasMainGloss: true, artworkKey: "none", artworkImage: nil, animateFocus: true)
        #expect(composer.focusedOverlayLayer.animation(forKey: "focusCrossFade") != nil)
        // Subsequent non-animated layout pass with identical focusRatio must not kill active focus animation
        composer.updateBackground(size: host.bounds.size, uiScale: 1.0, backingScale: 2.0, resolution: .original1x, focusRatio: 1.0, hasMainGloss: true, artworkKey: "none", artworkImage: nil, animateFocus: false)
        #expect(composer.focusedOverlayLayer.opacity == 1.0)
        #expect(composer.focusedOverlayLayer.animation(forKey: "focusCrossFade") != nil)

        #expect(composer.triggerSweep(from: 0.5, to: 1.0, size: host.bounds.size, uiScale: 1.0, backingScale: 2.0) == true)
        clock.advance(by: 0.25)
        #expect(composer.triggerSweep(from: 0.5, to: 0.0, size: host.bounds.size, uiScale: 1.0, backingScale: 2.0) == true)
        #expect(composer.activeSweepCount == 2)
        composer.cancelSweeps()
    }

    @Test("Glass-bar launch choreography: Main opens two bars -> scroll unroll, then Lyrics & Library emerge in 2 phases")
    func testChoreographedLaunchSequenceAndMainCollapse() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        let savedIntro = GlassInteractionCoordinator.shared.launchIntroStyle
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            GlassInteractionCoordinator.shared.launchIntroStyle = savedIntro
            MotionCoordinator.shared.displayDriver.stopAll()
        }
        MotionAccessibility.shared.reduceMotionOverride = false

        let (stage, playerCtrl, lyricsView, libCtrl, _) = makeStage()
        stage.playLaunchIntroIfNeeded()

        // Stage 1 active: Main player morphing LOML -> Music.Log -> Main bars, Lyrics & Library waiting hidden behind Main
        #expect(playerCtrl.playerView.isScrollIntroActive == true)
        #expect(playerCtrl.playerView.isScrollPresentationActive == true)
        #expect(lyricsView.isHidden == true)
        #expect(libCtrl.moduleView.isHidden == true)

        // Advance past Stage 1 (Main morph launch intro completes by 1.35s) -> triggers Stage 2 dock emerge
        for _ in 0..<80 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(playerCtrl.playerView.isScrollIntroActive == false)
        #expect(playerCtrl.playerView.isScrollPresentationActive == false)
        #expect(stage.isStageTransitioning == true)
        #expect(lyricsView.isHidden == false)
        #expect(libCtrl.moduleView.isHidden == false)
        #expect(lyricsView.isScrollPresentationActive == true)
        #expect(libCtrl.moduleView.isScrollPresentationActive == true)

        // Advance Stage 2 to completion (~0.40s) -> all panels open, zero active drivers
        for _ in 0..<25 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(!stage.isStageTransitioning)
        #expect(lyricsView.isScrollPresentationActive == false)
        #expect(libCtrl.moduleView.isScrollPresentationActive == false)
        #expect(lyricsView.contentContainerView.alphaValue == 1.0)
        #expect(libCtrl.contentContainerView.alphaValue == 1.0)

        // Main reverse glass-bar collapse completes cleanly
        var collapseCommitted = false
        playerCtrl.playScrollCollapseIfEligible { committed in
            collapseCommitted = committed
        }
        #expect(playerCtrl.playerView.isScrollIntroActive == true)
        for _ in 0..<20 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(collapseCommitted == true)
        #expect(playerCtrl.playerView.alphaValue == 0.0)
        #expect(playerCtrl.playerView.isScrollPresentationActive == false)
        #expect(MotionCoordinator.shared.displayDriver.activeSubscriberCount == 0)
    }

    @Test("Choreographed Mini Mode: Library collapse -> Main mini -> Lyrics mini, symmetric expand & mid-flight reversal")
    func testChoreographedThreeStepMiniSequenceAndReversal() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        let savedModeDur = GlassInteractionCoordinator.shared.modeSequenceTotalDuration
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            GlassInteractionCoordinator.shared.modeSequenceTotalDuration = savedModeDur
            MotionCoordinator.shared.displayDriver.stopAll()
        }
        MotionAccessibility.shared.reduceMotionOverride = false
        GlassInteractionCoordinator.shared.modeSequenceTotalDuration = 1.2

        let (stage, playerCtrl, lyricsView, libCtrl, webRuntime) = makeStage()
        let initialWebView = webRuntime.webView

        // Trigger via double-click (identical to Mini mode button)
        stage.hostWindow.onDoubleClicked?()

        // Step 1 active: Library collapsing; Main is still Normal & Lyrics is still Full
        #expect(stage.isStageTransitioning == true)
        #expect(playerCtrl.isMiniMode == false)
        #expect(lyricsView.isMiniLyricsMode == false)

        // Complete Step 1 (0.40s) -> Step 2 (Main morph) starts
        for _ in 0..<22 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(stage.isLibraryVisible == false)
        #expect(libCtrl.moduleView.isHidden == true)
        #expect(playerCtrl.isMiniMode == true)
        #expect(lyricsView.isMiniLyricsMode == false)

        // Complete Step 2 (0.40s) -> Step 3 (Lyrics shrink to Mini) starts
        for _ in 0..<22 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(lyricsView.isMiniLyricsMode == true)

        // Complete Step 3 (0.40s) -> All settled cleanly
        for _ in 0..<22 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(!stage.isStageTransitioning)
        #expect(playerCtrl.isMiniMode == true)
        #expect(lyricsView.isMiniLyricsMode == true)
        #expect(stage.isLibraryVisible == false)
        #expect(webRuntime.webView === initialWebView)

        // Expand back to Normal using startup order: Main Normal -> Lyrics Full -> Library Open
        playerCtrl.onChoreographedMiniToggleRequested?()
        #expect(stage.isStageTransitioning == true)
        #expect(playerCtrl.isMiniMode == false)
        #expect(lyricsView.isMiniLyricsMode == true)
        #expect(stage.isLibraryVisible == false)

        // Complete Step 1 (0.40s) -> Step 2 (Lyrics Full) starts
        for _ in 0..<22 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(lyricsView.isMiniLyricsMode == false)
        #expect(stage.isLibraryVisible == false)

        // Complete Step 2 (0.40s) -> Step 3 (Library Open) starts
        for _ in 0..<22 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(stage.isLibraryVisible == true)

        // Complete Step 3 (0.40s) -> All settled cleanly
        for _ in 0..<22 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(!stage.isStageTransitioning)
        #expect(playerCtrl.isMiniMode == false)
        #expect(lyricsView.isMiniLyricsMode == false)
        #expect(stage.isLibraryVisible == true)

        // Mid-flight interruption: start Mini entry, then immediately reverse mid-Step-1
        stage.enterMiniModeChoreographed()
        MotionCoordinator.shared.displayDriver.stepManually(dt: 0.08)
        stage.exitMiniModeChoreographed()
        for _ in 0..<75 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(!stage.isStageTransitioning)
        #expect(playerCtrl.isMiniMode == false)
        #expect(lyricsView.isMiniLyricsMode == false)
        #expect(stage.isLibraryVisible == true)

        // Hide lyrics before defer to stop any placeholder marquee
        stage.setLyricsVisible(false)
        for _ in 0..<25 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(MotionCoordinator.shared.displayDriver.activeSubscriberCount == 0)
    }

    @Test("Mini mode records original origin and restores it on expand even after moving mini bar")
    func testMiniModeRestoresPreMiniOrigin() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        defer { MotionAccessibility.shared.reduceMotionOverride = savedRM }
        MotionAccessibility.shared.reduceMotionOverride = true

        let (stage, playerCtrl, _, _, _) = makeStage()
        let originalOrigin = stage.playerScreenOrigin
        #expect(playerCtrl.isMiniMode == false)

        stage.enterMiniModeChoreographed()
        #expect(playerCtrl.isMiniMode == true)

        // Simulate user dragging the mini bar to a completely different position
        stage.hostWindow.setFrameOrigin(NSPoint(x: originalOrigin.x + 120, y: originalOrigin.y - 80))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: stage.hostWindow)
        #expect(abs(stage.playerScreenOrigin.x - originalOrigin.x) > 50)

        // Expanding back restores the exact pre-mini origin
        stage.exitMiniModeChoreographed()
        #expect(playerCtrl.isMiniMode == false)
        #expect(abs(stage.playerScreenOrigin.x - originalOrigin.x) < 1.0)
        #expect(abs(stage.playerScreenOrigin.y - originalOrigin.y) < 1.0)
    }

    @Test("Main-window screen authority prevents auxiliary panels from snapping onto another screen")
    func testMainScreenAuthorityBlocksCrossScreenPanelSnap() {
        let mainScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let playerRect = CGRect(x: 1100, y: 500, width: 330, height: 106)
        let librarySize = CGSize(width: 400, height: 500)
        // Dragged near right edge of main screen (where right-side snap would push into x=1430..1830 on a second screen)
        let snap = StageLayoutEngine.computeSnap(
            movedSize: librarySize,
            droppedOrigin: CGPoint(x: 1425, y: 106),
            playerScreenRect: playerRect,
            otherModuleScreenRect: nil,
            uiScale: 1.0,
            wasAlreadySnapped: false,
            visibleFrames: [mainScreen]
        )
        if snap.didSnap, let rect = snap.targetScreenRect {
            #expect(rect.maxX <= mainScreen.maxX + 1.0)
            #expect(rect.minX >= mainScreen.minX - 1.0)
        }
    }

    @Test("LyricsRelativeAnchor preserves opposite-edge flush alignment without overlap when player widens")
    func testLyricsRelativeAnchorOppositeEdgeNoOverlap() {
        let miniPlayer = CGRect(x: 345, y: 416, width: 200, height: 30)
        let normalPlayer = CGRect(x: 280, y: 340, width: 330, height: 106)

        // Right side-by-side
        let rightMiniLyrics = CGRect(x: 545, y: 416, width: 200, height: 30)
        let rightAnchor = LyricsRelativeAnchor.capture(lyricsRect: rightMiniLyrics, relativeTo: miniPlayer)
        #expect(rightAnchor.horizontal == .trailingOfPlayer)
        let resolvedRight = rightAnchor.resolveRect(size: CGSize(width: 200, height: 30), relativeTo: normalPlayer)
        #expect(abs(resolvedRight.minX - normalPlayer.maxX) < 0.5)
        #expect(!resolvedRight.insetBy(dx: 1, dy: 1).intersects(normalPlayer))

        // Left side-by-side
        let leftMiniLyrics = CGRect(x: 145, y: 416, width: 200, height: 30)
        let leftAnchor = LyricsRelativeAnchor.capture(lyricsRect: leftMiniLyrics, relativeTo: miniPlayer)
        #expect(leftAnchor.horizontal == .leadingOfPlayer)
        let resolvedLeft = leftAnchor.resolveRect(size: CGSize(width: 200, height: 30), relativeTo: normalPlayer)
        #expect(abs(resolvedLeft.maxX - normalPlayer.minX) < 0.5)
        #expect(!resolvedLeft.insetBy(dx: 1, dy: 1).intersects(normalPlayer))
    }

    @Test("LyricsRelativeAnchor 1x scaling and hiding lyrics preserves customMiniLyricsAnchor1x")
    func testLyricsAnchorScalingAndVisibilityPreservation() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            MotionCoordinator.shared.displayDriver.stopAll()
        }
        MotionAccessibility.shared.reduceMotionOverride = true

        let (stage, _, _, _, _) = makeStage()
        let savedMiniAnchor = stage.customMiniLyricsAnchor1x
        defer { stage.customMiniLyricsAnchor1x = savedMiniAnchor }

        let anchor1x = LyricsRelativeAnchor(horizontal: .leadingOfPlayer, vertical: .bottom, dx: -10, dy: 0)
        let scaled15 = anchor1x.scaled(by: 1.5)
        #expect(abs(scaled15.dx - (-15)) < 0.01)

        stage.customMiniLyricsAnchor1x = anchor1x
        stage.setLyricsVisible(false)
        #expect(stage.customMiniLyricsAnchor1x == anchor1x)
    }

    @Test("Two-phase lyrics collapse uses dual-bar scroll upward toward player, then 30pt mini strip; default expand has zero dead freeze")
    func testTwoPhaseLyricsCollapseAndNoDeadFreezeExpand() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        let savedScale = GlassInteractionCoordinator.shared.uiScale
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            GlassInteractionCoordinator.shared.uiScale = savedScale
            MotionCoordinator.shared.displayDriver.stopAll()
        }
        MotionAccessibility.shared.reduceMotionOverride = false
        GlassInteractionCoordinator.shared.uiScale = 1.0

        let (stage, _, lyricsView, _, _) = makeStage()
        let savedAnchor = stage.customMiniLyricsAnchor1x
        let savedMiniW = lyricsView.customMiniLyricsWidth1x
        defer {
            stage.customMiniLyricsAnchor1x = savedAnchor
            lyricsView.customMiniLyricsWidth1x = savedMiniW
        }

        // Case 1: Mini lyrics positioned above-left (.bottom) with custom width 220
        stage.customMiniLyricsAnchor1x = LyricsRelativeAnchor(horizontal: .left, vertical: .bottom, dx: -80, dy: 0)
        lyricsView.customMiniLyricsWidth1x = 220
        let fullSnap = stage.currentStageLayoutSnapshot()
        let fullMaxY = fullSnap.hostFrame.minY + fullSnap.lyricsFrame.maxY

        lyricsView.toggleMiniLyricsMode()
        // Phase 1 (<= 0.55 * 0.34s = 0.187s): GPU scroll-overlay active, top edge pinned at fullMaxY (folding upward toward player!)
        MotionCoordinator.shared.displayDriver.stepManually(dt: 0.08)
        #expect(stage.activeLyricsTransitionPhase == .scrollFull)
        let midPhase1 = stage.currentStageLayoutSnapshot()
        let midPhase1MaxY = midPhase1.hostFrame.minY + midPhase1.lyricsFrame.maxY
        #expect(abs(midPhase1MaxY - fullMaxY) < 1.0)
        #expect(abs(midPhase1.lyricsFrame.width - 330.0) < 1.0)

        // Phase 2 (> 0.187s): GPU 30pt mini strip active translating & resizing
        MotionCoordinator.shared.displayDriver.stepManually(dt: 0.16)
        #expect(stage.activeLyricsTransitionPhase == .miniStrip)
        let midPhase2 = stage.currentStageLayoutSnapshot()
        #expect(abs(midPhase2.lyricsFrame.height - 30.0) < 1.0)
        #expect(midPhase2.lyricsFrame.width < 329.0)

        for _ in 0..<15 { MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02) }
        #expect(!stage.isStageTransitioning)
        #expect(stage.activeLyricsTransitionPhase == .none)
        #expect(lyricsView.isHidden == false)

        // Case 2: Default bottom layout (no custom anchor, width == 330) -> expand starts immediately without 150ms dead freeze
        stage.customMiniLyricsAnchor1x = nil
        lyricsView.customMiniLyricsWidth1x = OriginalDesignTokens.BaseMetrics.lyricsWindowWidth
        stage.relayoutStage()
        lyricsView.toggleMiniLyricsMode() // back to Full
        MotionCoordinator.shared.displayDriver.stepManually(dt: 0.05)
        let immediateExpand = stage.currentStageLayoutSnapshot()
        #expect(immediateExpand.lyricsFrame.height > 35.0)
        for _ in 0..<25 { MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02) }
    }

    @Test("Choreographed Enter Mini keeps Full Lyrics stationary in Step 2; interrupted Exit Mini preserves restore flags")
    func testEnterMiniKeepsLyricsStationaryAndInterruptedExitPreservesRestore() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        let savedModeDur = GlassInteractionCoordinator.shared.modeSequenceTotalDuration
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            GlassInteractionCoordinator.shared.modeSequenceTotalDuration = savedModeDur
            MotionCoordinator.shared.displayDriver.stopAll()
        }
        MotionAccessibility.shared.reduceMotionOverride = false
        GlassInteractionCoordinator.shared.modeSequenceTotalDuration = 0.9 // 0.3s per step

        let (stage, playerCtrl, lyricsView, _, _) = makeStage()
        let initialLyricsSnap = stage.currentStageLayoutSnapshot()
        let initialLyricsScreen = initialLyricsSnap.lyricsFrame.offsetBy(dx: initialLyricsSnap.hostFrame.minX, dy: initialLyricsSnap.hostFrame.minY)

        stage.enterMiniModeChoreographed()
        // Complete Step 1 (0.3s) and advance halfway into Step 2 (0.15s)
        for _ in 0..<23 { MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02) }
        #expect(playerCtrl.isMiniMode == true)
        #expect(lyricsView.isMiniLyricsMode == false)
        let step2Snap = stage.currentStageLayoutSnapshot()
        let step2LyricsScreen = step2Snap.lyricsFrame.offsetBy(dx: step2Snap.hostFrame.minX, dy: step2Snap.hostFrame.minY)
        #expect(abs(step2LyricsScreen.minX - initialLyricsScreen.minX) < 1.0)
        #expect(abs(step2LyricsScreen.minY - initialLyricsScreen.minY) < 1.0)

        // Finish Step 3
        for _ in 0..<30 { MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02) }
        #expect(!stage.isStageTransitioning)
        #expect(lyricsView.isMiniLyricsMode == true)
        #expect(stage.isLibraryVisible == false)

        // Start exiting Mini, then immediately interrupt mid-Step-1 back to Mini
        stage.exitMiniModeChoreographed()
        MotionCoordinator.shared.displayDriver.stepManually(dt: 0.08)
        stage.enterMiniModeChoreographed()
        for _ in 0..<50 { MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02) }
        #expect(playerCtrl.isMiniMode == true)

        // Now exit Mini again -> restore flags must still be intact so Full Lyrics & Library both restore
        stage.exitMiniModeChoreographed()
        for _ in 0..<60 { MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02) }
        #expect(!stage.isStageTransitioning)
        #expect(playerCtrl.isMiniMode == false)
        #expect(lyricsView.isMiniLyricsMode == false)
        #expect(stage.isLibraryVisible == true)
    }

    @Test("applyMorphFrame maintains combined opacity >= 0.7 across full height morph range")
    func testApplyMorphFrameNoOpacityDip() {
        let store = PlaybackStore()
        let coord = PlaybackCoordinatorV2(store: store, engine: StubEngine())
        let playerCtrl = PlayerWindowController(coordinator: coord, store: store)
        let normalSize = playerCtrl.preferredPlayerSize(for: 1.0, mini: false)
        let miniSize = playerCtrl.preferredPlayerSize(for: 1.0, mini: true)

        for i in 0...20 {
            let f = CGFloat(i) / 20.0
            let w = miniSize.width + (normalSize.width - miniSize.width) * f
            let h = miniSize.height + (normalSize.height - miniSize.height) * f
            playerCtrl.applyMorphFrame(slotFrame: NSRect(x: 0, y: 0, width: w, height: h), targetMini: true, progress: 1.0 - f, scale: 1.0)
            let combined = playerCtrl.playerView.alphaValue + playerCtrl.miniPlayerView.alphaValue
            #expect(combined >= 0.70, "Combined alpha dipped to \(combined) at fraction \(f)")
        }
    }

    @Test("LaunchLogoMorph: both revealControlsThenIdle and directCrossfadeToIdle variants & cancel cleanup")
    func testLaunchLogoMorphBothVariantsAndCancel() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        let savedIntro = GlassInteractionCoordinator.shared.launchIntroStyle
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            GlassInteractionCoordinator.shared.launchIntroStyle = savedIntro
            MotionCoordinator.shared.displayDriver.stopAll()
        }
        MotionAccessibility.shared.reduceMotionOverride = false

        let player = PlayerView(frame: NSRect(x: 0, y: 0, width: 396, height: 127))
        player.layoutSubtreeIfNeeded()

        // Variant 1: revealControlsThenIdle briefly showcases controls in Stage 4 (~1.08s .. 1.35s) then settles to idle
        GlassInteractionCoordinator.shared.launchIntroStyle = .revealControlsThenIdle
        var revealCommitted = false
        player.playScrollIntro { committed in
            revealCommitted = committed
        }
        #expect(player.isScrollIntroActive == true)

        // Advance into Stage 4 showcase (~1.12s = 56 * 0.02s, p ≈ 0.83)
        for _ in 0..<56 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(player.isScrollIntroActive == true)
        // Complete full 1.35s duration
        for _ in 0..<20 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(revealCommitted == true)
        #expect(player.isScrollIntroActive == false)
        #expect(player.isScrollPresentationActive == false)
        #expect(MotionCoordinator.shared.displayDriver.activeSubscriberCount == 0)

        // Variant 2: directCrossfadeToIdle finishes by 1.05s with zero active drivers
        GlassInteractionCoordinator.shared.launchIntroStyle = .directCrossfadeToIdle
        var directCommitted = false
        player.playScrollIntro { committed in
            directCommitted = committed
        }
        #expect(player.isScrollIntroActive == true)
        for _ in 0..<60 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(directCommitted == true)
        #expect(player.isScrollIntroActive == false)
        #expect(player.isScrollPresentationActive == false)
        #expect(MotionCoordinator.shared.displayDriver.activeSubscriberCount == 0)

        // Mid-flight cancel cleans up cleanly
        var cancelResult: Bool?
        player.playScrollIntro { committed in
            cancelResult = committed
        }
        MotionCoordinator.shared.displayDriver.stepManually(dt: 0.08)
        player.cancelScrollIntro()
        #expect(cancelResult == false)
        #expect(player.isScrollIntroActive == false)
        #expect(player.isScrollPresentationActive == false)
        #expect(MotionCoordinator.shared.displayDriver.activeSubscriberCount == 0)
    }

    @Test("Idle PlayerView uses app logo placeholder and restores artwork visibility after collapse")
    func testIdleAppLogoPlaceholderAndPostCollapseArtworkVisibility() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            MotionCoordinator.shared.displayDriver.stopAll()
        }
        MotionAccessibility.shared.reduceMotionOverride = false

        let (_, playerCtrl, _, _, _) = makeStage()
        let player = playerCtrl.playerView
        player.frame = NSRect(x: 0, y: 0, width: 495, height: 159)
        player.layoutSubtreeIfNeeded()

        #expect(player.artworkImageAccessibilityDescriptionForTesting == BrandLogoRenderer.localizedAppName())
        #expect(player.artworkContainerAlphaForTesting == 1.0)

        var collapsedCommitted = false
        playerCtrl.playScrollCollapseIfEligible { committed in
            collapsedCommitted = committed
        }
        for _ in 0..<40 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }
        #expect(collapsedCommitted == true)
        #expect(player.alphaValue == 0.0)
        // Content subviews must not remain trapped at alpha 0 after collapse teardown
        #expect(player.artworkContainerAlphaForTesting == 1.0)

        playerCtrl.finalizeMorphState(isMini: false, slotFrame: NSRect(x: 0, y: 0, width: 495, height: 159))
        #expect(player.alphaValue == 1.0)
        #expect(player.artworkContainerAlphaForTesting == 1.0)
    }

    @Test("showAndFocus(playLaunchAnimation: true) replays choreographed launch intro and settles cleanly")
    func testShowAndFocusReplaysLaunchAnimation() {
        let savedRM = MotionAccessibility.shared.reduceMotionOverride
        defer {
            MotionAccessibility.shared.reduceMotionOverride = savedRM
            MotionCoordinator.shared.displayDriver.stopAll()
        }
        MotionAccessibility.shared.reduceMotionOverride = false

        let (stage, playerCtrl, lyricsView, libCtrl, _) = makeStage()
        stage.relayoutStage()

        stage.showAndFocus(playLaunchAnimation: true)
        #expect(playerCtrl.playerView.isScrollIntroActive == true)
        #expect(lyricsView.isHidden == true)
        #expect(libCtrl.moduleView.isHidden == true)

        // Step Stage 1 (Main launch morph) and Stage 2 (Lyrics & Library reveal) to completion
        for _ in 0..<180 {
            MotionCoordinator.shared.displayDriver.stepManually(dt: 0.02)
        }

        #expect(playerCtrl.playerView.isScrollIntroActive == false)
        #expect(playerCtrl.playerView.alphaValue == 1.0)
        #expect(playerCtrl.playerView.artworkContainerAlphaForTesting == 1.0)
        #expect(lyricsView.isHidden == false)
        #expect(libCtrl.moduleView.isHidden == false)
        #expect(MotionCoordinator.shared.displayDriver.activeSubscriberCount == 0)
    }

    @Test("Main PlayerView removes stop button (4 controls) and favorite button fires when enabled")
    func testMainPlayerFourControlsAndFavoriteClick() {
        let player = PlayerView(frame: NSRect(x: 0, y: 0, width: 495, height: 159))
        player.layoutSubtreeIfNeeded()
        #expect(player.playbackControlCountForTesting == 4)

        var favoriteTapped = 0
        player.onToggleFavorite = { favoriteTapped += 1 }
        player.setFavoriteState(isFavorited: false, isPending: false, isEnabled: true)
        #expect(player.isFavoriteButtonEnabledForTesting == true)
        player.triggerFavoriteButtonForTesting()
        #expect(favoriteTapped == 1)

        // Favorited state highlights the filled star without leaving a persistent circular backdrop
        player.setFavoriteState(isFavorited: true, isPending: false, isEnabled: true)
        #expect(player.isFavoriteBackdropVisibleForTesting == false)

        player.setFavoriteState(isFavorited: nil, isPending: false, isEnabled: false)
        #expect(player.isFavoriteButtonEnabledForTesting == false)
    }

    @Test("AppWindowStateSnapshot reflects stage state and resolves adaptive show action")
    func testAppWindowStateSnapshotAndShowAction() {
        let minSnap = AppWindowStateSnapshot(
            formMode: .normal,
            isTopMost: true,
            visibility: .minimized,
            isLyricsVisible: true,
            isLibraryVisible: false
        )
        #expect(AppWindowStateSnapshot.resolveShowAction(for: minSnap) == .restoreWithLaunchAnimation)

        let hiddenSnap = AppWindowStateSnapshot(
            formMode: .mini,
            isTopMost: false,
            visibility: .hidden,
            isLyricsVisible: false,
            isLibraryVisible: false
        )
        #expect(AppWindowStateSnapshot.resolveShowAction(for: hiddenSnap) == .restoreWithLaunchAnimation)

        let occludedSnap = AppWindowStateSnapshot(
            formMode: .normal,
            isTopMost: false,
            visibility: .occluded,
            isLyricsVisible: true,
            isLibraryVisible: true
        )
        #expect(AppWindowStateSnapshot.resolveShowAction(for: occludedSnap) == .bringToFront)

        let activeSnap = AppWindowStateSnapshot(
            formMode: .mini,
            isTopMost: true,
            visibility: .activeVisible,
            isLyricsVisible: false,
            isLibraryVisible: false
        )
        #expect(AppWindowStateSnapshot.resolveShowAction(for: activeSnap) == .bringToFront)

        let (stage, playerCtrl, _, _, _) = makeStage()
        stage.relayoutStage()

        let initial = stage.windowStateSnapshot
        #expect(initial.formMode == .normal)
        #expect(initial.isTopMost == playerCtrl.isTopMost)
        #expect(initial.isLyricsVisible == stage.isLyricsVisible)
        #expect(initial.isLibraryVisible == stage.isLibraryVisible)

        playerCtrl.setMiniModeStateForChoreography(true)
        #expect(stage.windowStateSnapshot.formMode == .mini)

        playerCtrl.toggleTopMost()
        #expect(stage.windowStateSnapshot.isTopMost == !initial.isTopMost)
    }
}
}
