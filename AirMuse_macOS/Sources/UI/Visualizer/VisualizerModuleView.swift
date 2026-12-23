import AppKit
import QuartzCore
import DesignSystem

// MARK: - VisualizerHoverTrackerView

@MainActor
private final class VisualizerHoverTrackerView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}

// MARK: - VisualizerModuleView

/// 4th Panel (330×142 @ 1×): Seamless continuous album artwork window with Liquid Glass dynamic effects.
/// Designed to sit directly beneath the Main Player (`330×106`), forming a `330×248` optical stage
/// above the compact `330×142` Lyrics panel.
@MainActor
open class VisualizerModuleView: NSView {

    private let panel = GlassPanel()
    private let canvasView = LiquidGlassVisualizerCanvasView(frame: .zero)
    private let hoverTracker = VisualizerHoverTrackerView()
    private let auroraFogView = AuroraGlassFogView()
    private let modeCycleButton = GlassButton(sprite: nil, size: CGSize(width: 13, height: 13), buttonStyle: .glassBar)
    private let closeButton = GlassButton(sprite: nil, size: CGSize(width: 13, height: 13), buttonStyle: .glassBar)

    private var isHovering: Bool = false
    private var isDockedBelowPlayer: Bool = true
    private var dockedPlayerHeight: CGFloat = OriginalDesignTokens.BaseMetrics.mainPlayerHeight * OriginalDesignTokens.Scale.macDefault

    public var onClose: (() -> Void)?

    public var contentContainerView: NSView { panel.contentView }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupContent()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupContent()
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public func preferredSize(for scale: CGFloat) -> NSSize {
        NSSize(
            width: round(OriginalDesignTokens.BaseMetrics.visualizerWindowWidth * scale),
            height: round(OriginalDesignTokens.BaseMetrics.visualizerWindowHeight * scale)
        )
    }

    private func setupContent() {
        wantsLayer = true
        layer?.masksToBounds = false

        panel.alwaysShowGlassBars = true
        panel.frame = bounds
        panel.autoresizingMask = [.width, .height]
        addSubview(panel)

        canvasView.autoresizingMask = [.width, .height]
        panel.contentView.addSubview(canvasView)

        hoverTracker.autoresizingMask = [.width, .height]
        hoverTracker.onHoverChanged = { [weak self] hovering in
            self?.setHovering(hovering)
        }
        panel.addSubview(hoverTracker)

        auroraFogView.seamEdge = .bottom
        auroraFogView.alphaValue = 0.0
        panel.addSubview(auroraFogView)

        modeCycleButton.enableDarkHalo = false
        modeCycleButton.toolTip = "切换 Liquid Glass 动效模式"
        modeCycleButton.onClick = { [weak self] in
            self?.cycleEffectMode()
        }
        auroraFogView.addSubview(modeCycleButton)

        closeButton.enableDarkHalo = false
        closeButton.toolTip = "隐藏声景动效面板"
        closeButton.onClick = { [weak self] in
            self?.onClose?()
        }
        auroraFogView.addSubview(closeButton)

        panel.onLayout = { [weak self] contentBounds in
            guard let self else { return }
            self.canvasView.frame = contentBounds
            self.hoverTracker.frame = self.panel.bounds
            self.layoutTopBarButtons()
        }

        reloadSprites()
        applyCoverBleedSettings()
        updateButtonVisibility(animated: false)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSkinOrVisualizerConfigChange),
            name: GlassInteractionCoordinator.modeDidChangeNotification,
            object: nil
        )
    }

    open override func layout() {
        super.layout()
        panel.frame = bounds
        layoutTopBarButtons()
    }

    open override func viewDidHide() {
        super.viewDidHide()
        isHovering = false
        MotionCoordinator.shared.cancel(key: TransitionKey(owner: "VisualizerModule-\(ObjectIdentifier(self).hashValue)", channel: "hover"))
        auroraFogView.alphaValue = 0.0
        canvasView.refreshAppearanceAndDriver()
    }

    open override func viewDidUnhide() {
        super.viewDidUnhide()
        canvasView.refreshAppearanceAndDriver()
    }

    // MARK: - Artwork & Playback Sync

    public func updateAmbientArtwork(_ cgImage: CGImage?, cacheKey: String, ambientColor: NSColor?) {
        panel.artworkCacheKey = cacheKey
        panel.ambientArtwork = cgImage
        panel.composer.updateAmbientColor(ambientColor, animated: true)
        canvasView.updateAmbientTintColor(ambientColor)
        applyCoverBleedSettings()
    }

    public func updatePlaybackState(isPlaying: Bool) {
        canvasView.setPlaying(isPlaying)
    }

    /// Updates whether the 4th panel is flush below Main Player so the continuous square album cover
    /// seamlessly aligns (`artworkYOffset = playerHeight`) or fades out cleanly when detached.
    public func updateContinuousCoverContext(isDockedBelowPlayer: Bool, playerHeight: CGFloat) {
        let changed = (self.isDockedBelowPlayer != isDockedBelowPlayer)
            || abs(self.dockedPlayerHeight - playerHeight) > 0.5
        self.isDockedBelowPlayer = isDockedBelowPlayer
        self.dockedPlayerHeight = playerHeight
        if changed {
            applyCoverBleedSettings()
        }
    }

    private func applyCoverBleedSettings() {
        let coord = GlassInteractionCoordinator.shared
        let shouldBleed = coord.visualizerCoverBleedEnabled && isDockedBelowPlayer
        panel.ambientArtworkYOffset = dockedPlayerHeight
        panel.ambientArtworkAlpha = shouldBleed ? coord.visualizerCoverOpacity : 0.0
    }

    // MARK: - Mode Cycling & Hover UI

    private func cycleEffectMode() {
        let all = VisualizerEffectMode.allCases
        let coord = GlassInteractionCoordinator.shared
        if let idx = all.firstIndex(of: coord.visualizerEffectMode) {
            coord.visualizerEffectMode = all[(idx + 1) % all.count]
        } else {
            coord.visualizerEffectMode = .opticalVU
        }
    }

    public func setHovering(_ hovering: Bool, immediate: Bool = false) {
        guard isHovering != hovering else { return }
        isHovering = hovering
        updateButtonVisibility(animated: !immediate)
    }

    private func updateButtonVisibility(animated: Bool) {
        let targetAlpha: CGFloat = isHovering ? 1.0 : 0.0
        let key = TransitionKey(owner: "VisualizerModule-\(ObjectIdentifier(self).hashValue)", channel: "hover")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .controlInteraction)
        if !animated || MotionCoordinator.shared.isReduceMotionEnabled {
            auroraFogView.alphaValue = targetAlpha
            _ = MotionCoordinator.shared.complete(ticket)
        } else {
            MotionCoordinator.shared.animate(
                duration: MotionTokens.Duration.hoverFade,
                timingFunction: .easeInEaseOut,
                ticket: ticket,
                action: {
                    self.auroraFogView.animator().alphaValue = targetAlpha
                }
            )
        }
    }

    @objc private func handleSkinOrVisualizerConfigChange() {
        reloadSprites()
        layoutTopBarButtons()
        applyCoverBleedSettings()
        panel.refreshGlassSurface()
        canvasView.refreshAppearanceAndDriver()
    }

    private func reloadSprites() {
        let s = GlassInteractionCoordinator.shared.uiScale
        closeButton.setSymbol(name: "xmark", pointSize: 8.5 * s, weight: .bold)
        let modeIcon: String
        switch GlassInteractionCoordinator.shared.visualizerEffectMode {
        case .opticalVU: modeIcon = "gauge.with.needle"
        case .mercurySpectrum: modeIcon = "waveform"
        case .triBandDroplets: modeIcon = "drop.fill"
        case .lomlRobot: modeIcon = "cpu"
        case .staticCover: modeIcon = "photo"
        }
        modeCycleButton.setSymbol(name: modeIcon, pointSize: 8.5 * s, weight: .semibold)
    }

    private func layoutTopBarButtons() {
        let s = GlassInteractionCoordinator.shared.uiScale
        let wb = 13.0 * s
        let capH = OriginalDesignTokens.BaseMetrics.glassCapHeight * s
        let btnY = (capH - wb) * 0.5
        auroraFogView.frame = NSRect(x: 0, y: panel.bounds.height - capH, width: panel.bounds.width, height: capH)
        auroraFogView.isFogEnabled = true
        closeButton.frame = NSRect(x: panel.bounds.width - 16.0 * s - wb, y: btnY, width: wb, height: wb)
        modeCycleButton.frame = NSRect(x: closeButton.frame.minX - 5.0 * s - wb, y: btnY, width: wb, height: wb)
        auroraFogView.setPlume(
            for: [modeCycleButton, closeButton],
            alignment: .right,
            anchorSpread: 10.0 * s,
            tailLength: 64.0 * s,
            peakAlpha: 1.0
        )
    }

    // MARK: - Glass Scroll Presentation

    public var isScrollPresentationActive: Bool {
        panel.isScrollPresentationActive
    }

    public func refreshGlass() {
        panel.refreshGlassSurface()
    }

    public func applyScrollPresentation(
        topBarFrame: NSRect,
        bottomBarFrame: NSRect,
        barAlpha: CGFloat = 1.0,
        outerClipRect: NSRect? = nil
    ) {
        panel.applyScrollPresentation(
            topBarFrame: topBarFrame,
            bottomBarFrame: bottomBarFrame,
            barAlpha: barAlpha,
            outerClipRect: outerClipRect
        )
    }

    public func clearScrollPresentation() {
        panel.clearScrollPresentation()
    }
}
