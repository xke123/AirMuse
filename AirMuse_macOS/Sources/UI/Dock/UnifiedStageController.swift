import AppKit
import QuartzCore
import Domain
import DesignSystem

// MARK: - AppWindowStateSnapshot

public enum AppWindowShowAction: Sendable, Equatable {
    case restoreWithLaunchAnimation
    case bringToFront
}

public struct AppWindowStateSnapshot: Sendable, Equatable {
    public enum FormMode: String, Sendable, Equatable {
        case normal
        case mini
    }

    public enum VisibilityState: String, Sendable, Equatable {
        case minimized
        case hidden
        case occluded
        case activeVisible
    }

    public let formMode: FormMode
    public let isTopMost: Bool
    public let visibility: VisibilityState
    public let isLyricsVisible: Bool
    public let isLibraryVisible: Bool
    public let isVisualizerVisible: Bool

    public init(
        formMode: FormMode,
        isTopMost: Bool,
        visibility: VisibilityState,
        isLyricsVisible: Bool,
        isLibraryVisible: Bool,
        isVisualizerVisible: Bool = false
    ) {
        self.formMode = formMode
        self.isTopMost = isTopMost
        self.visibility = visibility
        self.isLyricsVisible = isLyricsVisible
        self.isLibraryVisible = isLibraryVisible
        self.isVisualizerVisible = isVisualizerVisible
    }

    public static func resolveShowAction(for snapshot: AppWindowStateSnapshot) -> AppWindowShowAction {
        switch snapshot.visibility {
        case .minimized, .hidden:
            return .restoreWithLaunchAnimation
        case .occluded, .activeVisible:
            return .bringToFront
        }
    }
}

// MARK: - StageRootView

/// Transparent host root view that passes clicks through empty space between separated panels
/// and excludes collapsed/hidden regions during transitions.
@MainActor
private final class StageRootView: NSView {
    var interactiveHitFrames: [NSRect] = []

    override func hitTest(_ point: NSPoint) -> NSView? {
        if !interactiveHitFrames.isEmpty {
            let insideActive = interactiveHitFrames.contains { $0.contains(point) }
            if !insideActive {
                return nil
            }
        }
        for subview in subviews.reversed() where !subview.isHidden && subview.alphaValue > 0.01 {
            if let hit = subview.hitTest(point) {
                return hit
            }
        }
        return nil
    }
}

// MARK: - ModuleTopBarDragHandle

/// Transparent drag handle placed over a module's top glass bar (`capH`).
/// Lets buttons underneath (`GlassButton` / `NSControl`) still receive clicks,
/// while dragging empty glass bar space moves only that single module.
@MainActor
private final class ModuleTopBarDragHandle: NSView {

    var onDragBegan: (() -> Void)?
    var onDragChanged: ((NSPoint) -> Void)?
    var onDragEnded: (() -> Void)?
    var onDragCancelled: (() -> Void)?
    var onDoubleClicked: (() -> Void)?

    private var dragStartMouse: NSPoint = .zero
    private var isDragging = false
    private var didDrag = false
    private var lastDoubleClickTime: TimeInterval = 0

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPt = convert(point, from: superview)
        guard bounds.contains(localPt), let host = superview else { return nil }
        let hostPt = convert(localPt, to: host)
        if containsInteractiveControl(in: host, at: hostPt) {
            return nil
        }
        return self
    }

    private func containsInteractiveControl(in view: NSView, at point: NSPoint) -> Bool {
        for sub in view.subviews where !sub.isHidden && sub !== self {
            let subPt = sub.convert(point, from: view)
            guard sub.bounds.contains(subPt) else { continue }
            if let textField = sub as? NSTextField, !textField.isEditable, !textField.isSelectable {
                continue
            }
            if sub is NSControl || sub is GlassButton {
                return true
            }
            if containsInteractiveControl(in: sub, at: subPt) {
                return true
            }
        }
        return false
    }

    override func mouseDown(with event: NSEvent) {
        dragStartMouse = NSEvent.mouseLocation
        isDragging = true
        didDrag = false
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let cur = NSEvent.mouseLocation
        let delta = NSPoint(x: cur.x - dragStartMouse.x, y: cur.y - dragStartMouse.y)
        if hypot(delta.x, delta.y) >= 2.0 {
            didDrag = true
        }
        if didDrag {
            onDragChanged?(delta)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        if didDrag {
            onDragEnded?()
            return
        }
        onDragCancelled?()
        if event.clickCount == 2, let onDoubleClicked {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastDoubleClickTime >= MotionTokens.Thresholds.doubleClickDebounce {
                lastDoubleClickTime = now
                onDoubleClicked()
            }
        }
    }
}

// MARK: - HorizontalWidthResizeHandle

/// Transparent 6pt left/right edge handle for horizontal resizing
/// down to `OriginalDesignTokens.BaseMetrics.minMainPlayerWidth`.
@MainActor
private final class HorizontalWidthResizeHandle: NSView {
    var onResizeBegan: (() -> Void)?
    var onResizeChanged: ((CGFloat) -> Void)?
    var onResizeEnded: (() -> Void)?

    private var dragStartMouseX: CGFloat = 0
    private var isDragging = false

    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        dragStartMouseX = NSEvent.mouseLocation.x
        isDragging = true
        onResizeBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let deltaX = NSEvent.mouseLocation.x - dragStartMouseX
        onResizeChanged?(deltaX)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        onResizeEnded?()
    }
}

// MARK: - LyricsTransitionOverlayView

/// Lightweight pure-GPU CALayer overlay used during Full ↔ Mini lyrics transitions so zero AppKit
/// view hierarchy layouts, `NSGlassEffectView` recalculations, or CPU text blurs run per frame.
@MainActor
private final class LyricsTransitionOverlayView: NSView {
    private let containerLayer = CALayer()
    private let topCapLayer = CAGradientLayer()
    private let bottomCapLayer = CAGradientLayer()
    private let stripFrostLayer = CAGradientLayer()
    private let stripTextLayer = CATextLayer()

    private var lastText: String?
    private var lastFontSize: CGFloat = 0
    private var lastBackingScale: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        isHidden = true
        layer?.masksToBounds = false

        containerLayer.masksToBounds = true
        containerLayer.borderWidth = 0.75
        containerLayer.borderColor = NSColor(white: 1.0, alpha: 0.24).cgColor
        layer?.addSublayer(containerLayer)

        let frostColors: [CGColor] = [
            NSColor(white: 0.90, alpha: 0.34).cgColor,
            NSColor(white: 0.72, alpha: 0.24).cgColor,
            NSColor(white: 0.56, alpha: 0.18).cgColor
        ]
        for cap in [topCapLayer, bottomCapLayer, stripFrostLayer] {
            cap.colors = frostColors
            cap.startPoint = CGPoint(x: 0.5, y: 1.0)
            cap.endPoint = CGPoint(x: 0.5, y: 0.0)
            cap.borderWidth = 0.75
            cap.borderColor = NSColor(white: 1.0, alpha: 0.28).cgColor
            containerLayer.addSublayer(cap)
        }

        stripTextLayer.alignmentMode = .center
        stripTextLayer.truncationMode = .end
        stripTextLayer.isWrapped = false
        stripTextLayer.foregroundColor = OriginalDesignTokens.Colors.glassBarForeground.cgColor
        containerLayer.addSublayer(stripTextLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func showScrollFrame(_ frame: CGRect, capHeight: CGFloat, cornerRadius: CGFloat) {
        if isHidden { isHidden = false }
        let r = min(cornerRadius, min(frame.width, frame.height) * 0.5)
        let barH = min(capHeight, frame.height * 0.5)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        containerLayer.frame = frame
        containerLayer.cornerRadius = r
        containerLayer.backgroundColor = NSColor(srgbRed: 18/255.0, green: 21/255.0, blue: 27/255.0, alpha: 0.90).cgColor

        topCapLayer.isHidden = false
        bottomCapLayer.isHidden = false
        stripFrostLayer.isHidden = true
        stripTextLayer.isHidden = true

        topCapLayer.frame = CGRect(x: 0, y: frame.height - barH, width: frame.width, height: barH)
        bottomCapLayer.frame = CGRect(x: 0, y: 0, width: frame.width, height: barH)
        CATransaction.commit()
    }

    func showMiniStripFrame(_ frame: CGRect, cornerRadius: CGFloat, text: String, uiScale: CGFloat, backingScale: CGFloat) {
        if isHidden { isHidden = false }
        let r = min(cornerRadius, min(frame.width, frame.height) * 0.5)
        let fontSize = 12.5 * uiScale

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        containerLayer.frame = frame
        containerLayer.cornerRadius = r
        containerLayer.backgroundColor = NSColor(srgbRed: 26/255.0, green: 30/255.0, blue: 38/255.0, alpha: 0.45).cgColor

        topCapLayer.isHidden = true
        bottomCapLayer.isHidden = true
        stripFrostLayer.isHidden = false
        stripTextLayer.isHidden = false

        stripFrostLayer.frame = CGRect(origin: .zero, size: frame.size)
        if lastText != text {
            lastText = text
            stripTextLayer.string = text
        }
        if abs(lastFontSize - fontSize) > 0.05 {
            lastFontSize = fontSize
            stripTextLayer.font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
            stripTextLayer.fontSize = fontSize
        }
        if abs(lastBackingScale - backingScale) > 0.05 {
            lastBackingScale = backingScale
            stripTextLayer.contentsScale = backingScale
        }
        let pad = min(48.0 * uiScale, frame.width * 0.2)
        let textH = ceil(16.0 * uiScale)
        stripTextLayer.frame = CGRect(
            x: pad,
            y: (frame.height - textH) * 0.5,
            width: max(20.0, frame.width - pad * 2.0),
            height: textH
        )
        CATransaction.commit()
    }

    func hideOverlay() {
        if !isHidden {
            isHidden = true
        }
    }
}

// MARK: - UnifiedStageController

/// Single-host stage coordinator for Main/Mini Player, Lyrics, and Library modules inside `PlayerWindow`.
/// Owns all stage geometry transitions (`M01`, `M02`, `M11`, `M12`, `M13`, `M14`, `M25`, `M26`) via
/// `StageLayoutEngine` + `MotionCoordinator`, preserving latest-intent-wins and WebKit instance continuity.
@MainActor
public final class UnifiedStageController {

    public typealias Placement = StagePlacement

    private enum ModuleKind {
        case visualizer
        case lyrics
        case library
    }

    private enum Keys {
        static let hasAnchor = "MLog_UnifiedAnchorSaved"
        static let anchorX = "MLog_UnifiedAnchorX"
        static let anchorY = "MLog_UnifiedAnchorY"
        static let hasLyricsAnchor = "MLog_LyricsAnchorSaved"
        static let lyricsAnchorH = "MLog_LyricsAnchorH"
        static let lyricsAnchorV = "MLog_LyricsAnchorV"
        static let lyricsAnchorDX = "MLog_LyricsAnchorDX"
        static let lyricsAnchorDY = "MLog_LyricsAnchorDY"
        static let lyricsAnchorNormalized1x = "MLog_LyricsAnchorNormalized1x"
    }

    public let hostWindow: PlayerWindow
    private let stageRootView = StageRootView()
    private let lyricsTransitionOverlay = LyricsTransitionOverlayView(frame: .zero)

    internal enum LyricsTransitionPhase: Equatable {
        case none
        case scrollFull
        case miniStrip
    }
    internal private(set) var activeLyricsTransitionPhase: LyricsTransitionPhase = .none

    private let playerCtrl: PlayerWindowController
    private let visualizerView: VisualizerModuleView
    private let lyricsView: LyricsModuleView
    private let libraryCtrl: LibraryWindowController

    private let visualizerDragHandle = ModuleTopBarDragHandle()
    private let lyricsDragHandle = ModuleTopBarDragHandle()
    private let libraryDragHandle = ModuleTopBarDragHandle()
    private let leftWidthResizeHandle = HorizontalWidthResizeHandle()
    private let rightWidthResizeHandle = HorizontalWidthResizeHandle()
    private let leftLyricsResizeHandle = HorizontalWidthResizeHandle()
    private let rightLyricsResizeHandle = HorizontalWidthResizeHandle()
    private var resizeStartWidth1x: CGFloat = OriginalDesignTokens.BaseMetrics.mainPlayerWidth
    private var resizeStartRightEdgeX: CGFloat = 0
    private var lyricsResizeStartWidth1x: CGFloat = OriginalDesignTokens.BaseMetrics.lyricsWindowWidth
    private var lyricsResizeStartRightEdgeX: CGFloat = 0
    private var lyricsResizeStartOriginY: CGFloat = 0

    public private(set) var isVisualizerVisible: Bool
    public private(set) var isLyricsVisible: Bool = true
    public private(set) var isLibraryVisible: Bool = true

    public var visualizerPlacement: Placement = .bottom
    public var lyricsPlacement: Placement = .bottom
    public var libraryPlacement: Placement = .right

    /// Screen-space origin of the player anchor slot; remains fixed when lyrics/library move/expand.
    public private(set) var playerScreenOrigin: NSPoint

    /// Edge-anchored relative positions at 1× logical scale for Full Lyrics vs Mini Lyrics (nil = default docked placement).
    internal var customFullLyricsAnchor1x: LyricsRelativeAnchor?
    internal var customMiniLyricsAnchor1x: LyricsRelativeAnchor?
    private var activeLyricsAnchor1x: LyricsRelativeAnchor? {
        get { lyricsView.isMiniLyricsMode ? customMiniLyricsAnchor1x : customFullLyricsAnchor1x }
        set {
            if lyricsView.isMiniLyricsMode {
                customMiniLyricsAnchor1x = newValue
            } else {
                customFullLyricsAnchor1x = newValue
            }
        }
    }
    private var customVisualizerOffset: NSPoint?
    private var customLibraryOffset: NSPoint?
    private var lyricsResizeStartOriginX: CGFloat = 0

    /// Transient drag vs M12 snap state for single-panel positioning.
    private var activeDragModule: ModuleKind?
    private var dragStartOrigin: NSPoint = .zero
    private var liveDragScreenOrigin: NSPoint = .zero
    private var dragStartedSnapped: Bool = false
    private var activeSnapResult: StageSnapResult?
    private var activeSnapModule: ModuleKind?
    private var liveSnapScreenOrigin: NSPoint = .zero

    private var isAdjustingFrame = false
    private var lastPlayerHeight: CGFloat = 0
    private var hasPlayedLaunchIntro = false
    private var isLaunchSequencePendingDockAppear = false
    private var isCollapsingForAction = false

    // Choreographed 3-step Mini Mode sequence state & generation guard
    private var modeSequenceGeneration: UInt64 = 0
    private var targetMiniSequenceState: Bool = false
    private var isRunningMiniSequence: Bool = false
    private var restoreLibraryOnExpand: Bool = false
    private var restoreLyricsFullOnExpand: Bool = false
    private var restoreVisualizerOnExpand: Bool = false
    private var preMiniPlayerScreenOrigin: NSPoint?
    private var suppressNextDeminiaturizeOpen: Bool = false

    // Active stage animation tracking (M02 / M12 / M13 / M14)
    private let stageOwnerID = "UnifiedStage-\(UUID().uuidString)"
    private var stageDriverSubID: UUID?
    private var stageTicket: MotionTicket?
    private var snapDriverSubID: UUID?
    private var snapTicket: MotionTicket?

    // Live presentation state in screen coordinates during active stage transitions
    private var livePlayerScreenRect: CGRect = .zero
    private var liveVisualizerScreenRect: CGRect = .zero
    private var liveLyricsScreenRect: CGRect = .zero
    private var liveLibraryScreenRect: CGRect = .zero
    private var liveVisualizerRevealProgress: CGFloat = 1.0
    private var liveLyricsRevealProgress: CGFloat = 1.0
    private var liveLibraryRevealProgress: CGFloat = 1.0
    private var liveModeProgress: CGFloat = 1.0

    public var isStageTransitioning: Bool {
        stageTicket != nil || snapTicket != nil
    }

    public var isSnapPreviewVisible: Bool {
        false
    }

    public init(
        playerCtrl: PlayerWindowController,
        lyricsView: LyricsModuleView,
        libraryCtrl: LibraryWindowController,
        visualizerView: VisualizerModuleView? = nil
    ) {
        self.playerCtrl = playerCtrl
        self.visualizerView = visualizerView ?? VisualizerModuleView(frame: .zero)
        self.lyricsView = lyricsView
        self.libraryCtrl = libraryCtrl
        self.isVisualizerVisible = GlassInteractionCoordinator.shared.isVisualizerPanelVisible
        self.lyricsView.isCompactHeightMode = self.isVisualizerVisible

        let s = GlassInteractionCoordinator.shared.uiScale
        let initialPlayerSize = playerCtrl.preferredPlayerSize(for: s)
        var initialOrigin = NSPoint(
            x: 200,
            y: (NSScreen.main?.visibleFrame.maxY ?? 800) - initialPlayerSize.height - 50
        )
        if UserDefaults.standard.bool(forKey: Keys.hasAnchor) {
            initialOrigin = NSPoint(
                x: UserDefaults.standard.double(forKey: Keys.anchorX),
                y: UserDefaults.standard.double(forKey: Keys.anchorY)
            )
        }
        self.playerScreenOrigin = StageLayoutEngine.clampOrigin(
            initialOrigin,
            size: initialPlayerSize,
            visibleFrames: Self.screenVisibleFrames()
        )
        if UserDefaults.standard.bool(forKey: Keys.hasLyricsAnchor),
           let h = HorizontalAnchor(rawValue: UserDefaults.standard.string(forKey: Keys.lyricsAnchorH) ?? ""),
           let v = VerticalAnchor(rawValue: UserDefaults.standard.string(forKey: Keys.lyricsAnchorV) ?? "") {
            let loaded = LyricsRelativeAnchor(
                horizontal: h,
                vertical: v,
                dx: UserDefaults.standard.double(forKey: Keys.lyricsAnchorDX),
                dy: UserDefaults.standard.double(forKey: Keys.lyricsAnchorDY)
            )
            if UserDefaults.standard.bool(forKey: Keys.lyricsAnchorNormalized1x) {
                self.customMiniLyricsAnchor1x = loaded
            } else {
                self.customMiniLyricsAnchor1x = loaded.scaled(by: 1.0 / max(0.5, s))
                UserDefaults.standard.set(true, forKey: Keys.lyricsAnchorNormalized1x)
                UserDefaults.standard.set(Double(self.customMiniLyricsAnchor1x?.dx ?? 0), forKey: Keys.lyricsAnchorDX)
                UserDefaults.standard.set(Double(self.customMiniLyricsAnchor1x?.dy ?? 0), forKey: Keys.lyricsAnchorDY)
            }
        }
        self.lastPlayerHeight = initialPlayerSize.height

        let window = PlayerWindow(contentRect: NSRect(origin: self.playerScreenOrigin, size: initialPlayerSize))
        window.hasShadow = false
        self.hostWindow = window

        setupStage()
        wireEvents()
        relayoutStage()
    }

    isolated deinit {
        cancelAllStageAnimations()
        NotificationCenter.default.removeObserver(self)
    }

    public var contentContainerView: NSView {
        stageRootView
    }

    private func setupStage() {
        stageRootView.wantsLayer = true
        stageRootView.layer?.masksToBounds = false
        stageRootView.menu = hostWindow.contentView?.menu
        hostWindow.contentView = stageRootView

        stageRootView.addSubview(lyricsView)
        stageRootView.addSubview(lyricsTransitionOverlay, positioned: .above, relativeTo: lyricsView)
        stageRootView.addSubview(visualizerView)
        stageRootView.addSubview(libraryCtrl.moduleView)
        // Main player sits above dock modules so Visualizer/Lyrics/Library cleanly emerge from behind Main's edges
        stageRootView.addSubview(playerCtrl.playerSlotView)

        visualizerView.addSubview(visualizerDragHandle, positioned: .above, relativeTo: nil)
        lyricsView.addSubview(lyricsDragHandle, positioned: .above, relativeTo: nil)
        lyricsView.addSubview(leftLyricsResizeHandle, positioned: .above, relativeTo: lyricsDragHandle)
        lyricsView.addSubview(rightLyricsResizeHandle, positioned: .above, relativeTo: lyricsDragHandle)
        libraryCtrl.moduleView.addSubview(libraryDragHandle, positioned: .above, relativeTo: nil)
        playerCtrl.playerSlotView.addSubview(leftWidthResizeHandle, positioned: .above, relativeTo: nil)
        playerCtrl.playerSlotView.addSubview(rightWidthResizeHandle, positioned: .above, relativeTo: nil)

        MotionCoordinator.shared.displayDriver.attach(to: stageRootView)
    }

    private func wireEvents() {
        hostWindow.onDoubleClicked = { [weak self] in
            self?.toggleChoreographedMiniMode()
        }
        hostWindow.onToggleLog = { [weak self] in
            self?.playerCtrl.onToggleLog?()
        }
        hostWindow.doubleClickHitFilter = { [weak self] pt in
            self?.playerCtrl.playerSlotView.frame.contains(pt) ?? false
        }
        hostWindow.onToggleTopMost = { [weak self] in
            self?.playerCtrl.toggleTopMost()
        }

        playerCtrl.onTopMostDidChange = { [weak self] in
            self?.applyTopMostLevel()
        }

        playerCtrl.onChoreographedMiniToggleRequested = { [weak self] in
            self?.toggleChoreographedMiniMode()
        }

        playerCtrl.onModeTransitionRequested = { [weak self] nextMini in
            self?.performModeMorphTransition(toMini: nextMini)
        }

        playerCtrl.onModeDidTransition = { [weak self] in
            guard let self else { return }
            self.performModeMorphTransition(toMini: self.playerCtrl.isMiniMode)
        }

        lyricsView.onMiniModeTransitionRequested = { [weak self] _ in
            self?.performLyricsResizeTransition()
        }
        lyricsView.onMiniModeDidChange = { [weak self] in
            self?.performLyricsResizeTransition()
        }
        visualizerView.onClose = { [weak self] in
            self?.setVisualizerVisible(false)
        }
        lyricsView.onClose = { [weak self] in
            self?.setLyricsVisible(false)
        }
        libraryCtrl.onClose = { [weak self] in
            self?.setLibraryVisible(false)
        }
        playerCtrl.onMinimizeRequested = { [weak self] in
            self?.collapseStageAndMiniaturize()
        }
        playerCtrl.onQuitRequested = { [weak self] in
            self?.collapseStageAndTerminate()
        }

        wireDragHandle(visualizerDragHandle, for: .visualizer)
        wireDragHandle(lyricsDragHandle, for: .lyrics)
        wireDragHandle(libraryDragHandle, for: .library)
        wireWidthResizeHandles()
        lyricsDragHandle.onDoubleClicked = { [weak self] in
            self?.lyricsView.toggleMiniLyricsMode()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowDidMove),
            name: NSWindow.didMoveNotification,
            object: hostWindow
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowDidDeminiaturize),
            name: NSWindow.didDeminiaturizeNotification,
            object: hostWindow
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScaleOrModeChange),
            name: GlassInteractionCoordinator.modeDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAccessibilityChanged),
            name: MotionAccessibility.preferencesDidChangeNotification,
            object: nil
        )
    }

    private static func clampedWidth1x(_ raw: CGFloat) -> CGFloat {
        min(
            OriginalDesignTokens.BaseMetrics.maxMainPlayerWidth,
            max(OriginalDesignTokens.BaseMetrics.minMainPlayerWidth, raw)
        )
    }

    private func wireWidthResizeHandles() {
        leftWidthResizeHandle.onResizeBegan = { [weak self] in
            guard let self, self.playerCtrl.isMiniMode else { return }
            self.cancelAllStageAnimations()
            let s = GlassInteractionCoordinator.shared.uiScale
            let w = self.playerCtrl.preferredPlayerSize(for: s).width
            self.resizeStartWidth1x = self.playerCtrl.customMiniPlayerWidth1x
            self.resizeStartRightEdgeX = self.playerScreenOrigin.x + w
        }
        leftWidthResizeHandle.onResizeChanged = { [weak self] deltaX in
            guard let self, self.playerCtrl.isMiniMode else { return }
            let s = max(0.5, GlassInteractionCoordinator.shared.uiScale)
            self.playerCtrl.customMiniPlayerWidth1x = Self.clampedWidth1x(self.resizeStartWidth1x - (deltaX / s))
            let newW = self.playerCtrl.preferredPlayerSize(for: s).width
            self.playerScreenOrigin.x = self.resizeStartRightEdgeX - newW
            self.relayoutStage()
        }
        leftWidthResizeHandle.onResizeEnded = { [weak self] in
            guard let self, self.playerCtrl.isMiniMode else { return }
            self.saveAnchorOrigin()
        }

        rightWidthResizeHandle.onResizeBegan = { [weak self] in
            guard let self, self.playerCtrl.isMiniMode else { return }
            self.cancelAllStageAnimations()
            self.resizeStartWidth1x = self.playerCtrl.customMiniPlayerWidth1x
        }
        rightWidthResizeHandle.onResizeChanged = { [weak self] deltaX in
            guard let self, self.playerCtrl.isMiniMode else { return }
            let s = max(0.5, GlassInteractionCoordinator.shared.uiScale)
            self.playerCtrl.customMiniPlayerWidth1x = Self.clampedWidth1x(self.resizeStartWidth1x + (deltaX / s))
            self.relayoutStage()
        }
        rightWidthResizeHandle.onResizeEnded = { [weak self] in
            guard let self, self.playerCtrl.isMiniMode else { return }
            self.saveAnchorOrigin()
        }

        leftLyricsResizeHandle.onResizeBegan = { [weak self] in
            guard let self, self.lyricsView.isMiniLyricsMode else { return }
            self.cancelAllStageAnimations()
            let rect = self.screenRect(for: .lyrics)
            self.lyricsResizeStartWidth1x = self.lyricsView.customMiniLyricsWidth1x
            self.lyricsResizeStartRightEdgeX = rect.maxX
            self.lyricsResizeStartOriginY = rect.minY
        }
        leftLyricsResizeHandle.onResizeChanged = { [weak self] deltaX in
            guard let self, self.lyricsView.isMiniLyricsMode else { return }
            let s = max(0.5, GlassInteractionCoordinator.shared.uiScale)
            self.lyricsView.customMiniLyricsWidth1x = Self.clampedWidth1x(self.lyricsResizeStartWidth1x - (deltaX / s))
            let newSize = self.lyricsView.preferredSize(for: s)
            let newX = self.lyricsResizeStartRightEdgeX - newSize.width
            let newRect = NSRect(x: newX, y: self.lyricsResizeStartOriginY, width: newSize.width, height: newSize.height)
            let playerRect = NSRect(origin: self.playerScreenOrigin, size: self.playerCtrl.preferredPlayerSize(for: s))
            self.customMiniLyricsAnchor1x = LyricsRelativeAnchor.capture(lyricsRect: newRect, relativeTo: playerRect).scaled(by: 1.0 / s)
            self.relayoutStage()
        }
        leftLyricsResizeHandle.onResizeEnded = { [weak self] in
            self?.saveLyricsRelativeOffset()
        }

        rightLyricsResizeHandle.onResizeBegan = { [weak self] in
            guard let self, self.lyricsView.isMiniLyricsMode else { return }
            self.cancelAllStageAnimations()
            let rect = self.screenRect(for: .lyrics)
            self.lyricsResizeStartWidth1x = self.lyricsView.customMiniLyricsWidth1x
            self.lyricsResizeStartOriginX = rect.minX
            self.lyricsResizeStartOriginY = rect.minY
        }
        rightLyricsResizeHandle.onResizeChanged = { [weak self] deltaX in
            guard let self, self.lyricsView.isMiniLyricsMode else { return }
            let s = max(0.5, GlassInteractionCoordinator.shared.uiScale)
            self.lyricsView.customMiniLyricsWidth1x = Self.clampedWidth1x(self.lyricsResizeStartWidth1x + (deltaX / s))
            let newSize = self.lyricsView.preferredSize(for: s)
            let newRect = NSRect(x: self.lyricsResizeStartOriginX, y: self.lyricsResizeStartOriginY, width: newSize.width, height: newSize.height)
            let playerRect = NSRect(origin: self.playerScreenOrigin, size: self.playerCtrl.preferredPlayerSize(for: s))
            self.customMiniLyricsAnchor1x = LyricsRelativeAnchor.capture(lyricsRect: newRect, relativeTo: playerRect).scaled(by: 1.0 / s)
            self.relayoutStage()
        }
        rightLyricsResizeHandle.onResizeEnded = { [weak self] in
            self?.saveLyricsRelativeOffset()
        }
    }

    private func wireDragHandle(_ handle: ModuleTopBarDragHandle, for kind: ModuleKind) {
        handle.onDragBegan = { [weak self] in
            guard let self else { return }
            self.cancelAllStageAnimations()
            self.activeDragModule = kind
            let currentRect = self.screenRect(for: kind)
            self.dragStartOrigin = currentRect.origin
            self.liveDragScreenOrigin = currentRect.origin
            switch kind {
            case .visualizer:
                self.dragStartedSnapped = (self.customVisualizerOffset != nil)
            case .lyrics:
                self.dragStartedSnapped = (self.activeLyricsAnchor1x != nil)
            case .library:
                self.dragStartedSnapped = (self.customLibraryOffset != nil)
            }
            self.activeSnapResult = nil
        }
        handle.onDragChanged = { [weak self] delta in
            guard let self, self.activeDragModule == kind else { return }
            let rawOrigin = NSPoint(
                x: self.dragStartOrigin.x + delta.x,
                y: self.dragStartOrigin.y + delta.y
            )
            let s = GlassInteractionCoordinator.shared.uiScale
            let (playerSize, lyricsSize, librarySize) = self.currentModuleSizes(scale: s)
            let movedSize: NSSize
            switch kind {
            case .visualizer:
                movedSize = self.visualizerView.preferredSize(for: s)
            case .lyrics:
                movedSize = lyricsSize
            case .library:
                movedSize = librarySize
            }
            let playerScreenRect = CGRect(origin: self.playerScreenOrigin, size: playerSize)
            let allVisible = Self.screenVisibleFrames()
            let mainScreenFrames = StageLayoutEngine.primaryScreenVisibleFrame(for: playerScreenRect, visibleFrames: allVisible).map { [$0] } ?? allVisible
            let clampedOrigin = StageLayoutEngine.clampOrigin(rawOrigin, size: movedSize, visibleFrames: mainScreenFrames)
            self.liveDragScreenOrigin = clampedOrigin

            let otherRect: CGRect? = {
                switch kind {
                case .visualizer:
                    if self.isLyricsVisible { return self.screenRect(for: .lyrics) }
                    if self.isLibraryVisible { return self.screenRect(for: .library) }
                    return nil
                case .lyrics:
                    if self.isLibraryVisible { return self.screenRect(for: .library) }
                    if self.isVisualizerVisible && !self.playerCtrl.isMiniMode { return self.screenRect(for: .visualizer) }
                    return nil
                case .library:
                    if self.isLyricsVisible { return self.screenRect(for: .lyrics) }
                    if self.isVisualizerVisible && !self.playerCtrl.isMiniMode { return self.screenRect(for: .visualizer) }
                    return nil
                }
            }()

            let snap = StageLayoutEngine.computeSnap(
                movedSize: movedSize,
                droppedOrigin: clampedOrigin,
                playerScreenRect: playerScreenRect,
                otherModuleScreenRect: otherRect,
                uiScale: s,
                wasAlreadySnapped: self.dragStartedSnapped,
                visibleFrames: mainScreenFrames
            )
            self.activeSnapResult = snap
            self.relayoutStage()
        }
        handle.onDragEnded = { [weak self] in
            guard let self, self.activeDragModule == kind else { return }
            let droppedOrigin = self.liveDragScreenOrigin
            let snap = self.activeSnapResult
            self.activeDragModule = nil
            self.activeSnapResult = nil
            self.snapDroppedModule(kind, droppedOrigin: droppedOrigin, precomputedSnap: snap)
        }
        handle.onDragCancelled = { [weak self] in
            guard let self, self.activeDragModule == kind else { return }
            self.activeDragModule = nil
            self.activeSnapResult = nil
        }
    }

    public var windowStateSnapshot: AppWindowStateSnapshot {
        let isMini = isRunningMiniSequence ? targetMiniSequenceState : playerCtrl.isMiniMode
        let isTopMost = playerCtrl.isTopMost
        let visibility: AppWindowStateSnapshot.VisibilityState
        if hostWindow.isMiniaturized {
            visibility = .minimized
        } else if !hostWindow.isVisible || NSApp.isHidden {
            visibility = .hidden
        } else if !hostWindow.occlusionState.contains(.visible) || (!isTopMost && !hostWindow.isKeyWindow) {
            visibility = .occluded
        } else {
            visibility = .activeVisible
        }
        return AppWindowStateSnapshot(
            formMode: isMini ? .mini : .normal,
            isTopMost: isTopMost,
            visibility: visibility,
            isLyricsVisible: isLyricsVisible,
            isLibraryVisible: isLibraryVisible,
            isVisualizerVisible: isVisualizerVisible && !isMini
        )
    }

    public func showAndFocus(playLaunchAnimation: Bool = false) {
        if NSApp.isHidden {
            NSApp.unhide(nil)
        }
        if hostWindow.isMiniaturized {
            suppressNextDeminiaturizeOpen = true
            hostWindow.deminiaturize(nil)
        }
        relayoutStage()
        hostWindow.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if playLaunchAnimation {
            playChoreographedStageOpen()
        }
    }

    @discardableResult
    public func showForCurrentState() -> AppWindowShowAction {
        let snapshot = windowStateSnapshot
        let action = AppWindowStateSnapshot.resolveShowAction(for: snapshot)
        if NSApp.isHidden {
            NSApp.unhide(nil)
        }
        switch action {
        case .restoreWithLaunchAnimation:
            showAndFocus(playLaunchAnimation: true)
        case .bringToFront:
            relayoutStage()
            hostWindow.orderFrontRegardless()
            hostWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        return action
    }

    /// Triggers M01 non-blocking glass-bar scroll intro on Main Player, followed automatically
    /// by the two-phase glass-bar emerge & unroll of Lyrics (below Main) and Library (left-to-right from Main).
    public func playLaunchIntroIfNeeded() {
        guard !hasPlayedLaunchIntro else { return }
        hasPlayedLaunchIntro = true
        playChoreographedStageOpen()
    }

    private func playChoreographedStageOpen() {
        let s = GlassInteractionCoordinator.shared.uiScale
        let targetLayout = computeTargetLayout(scale: s)
        if MotionCoordinator.shared.isReduceMotionEnabled || playerCtrl.isMiniMode {
            commitFinalLayout(targetLayout, targetMini: playerCtrl.isMiniMode)
            return
        }

        if isVisualizerVisible {
            visualizerView.isHidden = true
            visualizerView.clearScrollPresentation()
            liveVisualizerRevealProgress = 0.0
            liveVisualizerScreenRect = .zero
        }
        if isLyricsVisible {
            lyricsView.isHidden = true
            lyricsView.clearScrollPresentation()
            liveLyricsRevealProgress = 0.0
            liveLyricsScreenRect = .zero
        }
        if isLibraryVisible {
            libraryCtrl.moduleView.isHidden = true
            libraryCtrl.moduleView.clearScrollPresentation()
            liveLibraryRevealProgress = 0.0
            liveLibraryScreenRect = .zero
        }
        stageRootView.interactiveHitFrames = [targetLayout.playerFrame]
        isLaunchSequencePendingDockAppear = true

        playerCtrl.playScrollIntroIfEligible { [weak self] committed in
            guard let self else { return }
            let pending = self.isLaunchSequencePendingDockAppear
            self.isLaunchSequencePendingDockAppear = false
            if committed {
                self.playPostMainDockAppear()
            } else if pending {
                // Interrupted by user input directly on Main during Stage 1 open
                self.cancelStageGeometryAnimation()
                self.relayoutStage()
            }
        }
    }

    /// Stage 2 of launch (after Main finishes expanding):
    /// - Visualizer / Lyrics: two glass bars slide down out of Main's bottom edge, then bottom bar unrolls downward.
    /// - Library: collapsed two glass bars slide left-to-right out of Main's right edge, then bottom bar unrolls downward.
    private func playPostMainDockAppear() {
        let showVisualizer = isVisualizerVisible && !playerCtrl.isMiniMode
        let showLyrics = isLyricsVisible
        let showLibrary = isLibraryVisible
        let s = GlassInteractionCoordinator.shared.uiScale
        let targetLayout = computeTargetLayout(scale: s)

        guard showVisualizer || showLyrics || showLibrary else {
            commitFinalLayout(targetLayout, targetMini: playerCtrl.isMiniMode)
            return
        }
        guard !MotionCoordinator.shared.isReduceMotionEnabled else {
            commitFinalLayout(targetLayout, targetMini: playerCtrl.isMiniMode)
            return
        }

        cancelAllStageAnimations()
        let key = TransitionKey(owner: stageOwnerID, channel: "geometry")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .stageGeometry) { [weak self] in
            self?.stopStageDriver()
        }
        stageTicket = ticket

        let host = targetLayout.hostFrame
        isAdjustingFrame = true
        if hostWindow.frame != host {
            hostWindow.setFrame(host, display: false, animate: false)
        }
        stageRootView.frame = NSRect(origin: .zero, size: host.size)
        isAdjustingFrame = false

        let playerLocal = targetLayout.playerFrame
        playerCtrl.finalizeMorphState(isMini: playerCtrl.isMiniMode, slotFrame: playerLocal)
        livePlayerScreenRect = playerLocal.offsetBy(dx: host.minX, dy: host.minY)

        let capH = OriginalDesignTokens.BaseMetrics.glassCapHeight * s
        if showVisualizer {
            visualizerView.isHidden = false
            visualizerView.frame = targetLayout.visualizerFrame
            visualizerView.layoutSubtreeIfNeeded()
            visualizerView.refreshGlass()
            visualizerDragHandle.frame = NSRect(x: 0, y: targetLayout.visualizerFrame.height - capH, width: targetLayout.visualizerFrame.width, height: capH)
        }
        if showLyrics {
            lyricsView.isHidden = false
            lyricsView.frame = targetLayout.lyricsFrame
            lyricsView.layoutSubtreeIfNeeded()
            lyricsView.refreshGlass()
            lyricsDragHandle.frame = lyricsDragHandleFrame(for: targetLayout.lyricsFrame.size, capHeight: capH)
        }
        if showLibrary {
            libraryCtrl.moduleView.isHidden = false
            libraryCtrl.moduleView.frame = targetLayout.libraryFrame
            libraryCtrl.moduleView.layoutSubtreeIfNeeded()
            libraryCtrl.moduleView.refreshGlassSurface()
            libraryDragHandle.frame = NSRect(x: 0, y: targetLayout.libraryFrame.height - capH, width: targetLayout.libraryFrame.width, height: capH)
        }

        let visualizerDur = MotionTokens.Duration.lyricsResize
        let lyricsStagger: TimeInterval = showVisualizer ? 0.03 : 0.0
        let lyricsDur = MotionTokens.Duration.lyricsResize
        let libraryStagger: TimeInterval = (showVisualizer || showLyrics) ? 0.04 : 0.0
        let libraryDur = MotionTokens.Duration.libraryReveal
        let totalDur = max(
            showVisualizer ? visualizerDur : 0.0,
            max(showLyrics ? (lyricsStagger + lyricsDur) : 0.0, showLibrary ? (libraryStagger + libraryDur) : 0.0)
        )

        let applyStep: (TimeInterval) -> Void = { [weak self] elapsed in
            guard let self else { return }
            var hits: [NSRect] = [playerLocal]

            if showVisualizer {
                let pVis = CGFloat(min(1.0, max(0.0, elapsed / max(0.01, visualizerDur))))
                self.liveVisualizerRevealProgress = pVis
                let exposed = Self.applyScrollRevealStep(
                    kind: .visualizer,
                    moduleView: self.visualizerView,
                    contentAlphaView: self.visualizerView.contentContainerView,
                    dragHandle: self.visualizerDragHandle,
                    applyScroll: { top, bot, alpha, outer in
                        self.visualizerView.applyScrollPresentation(topBarFrame: top, bottomBarFrame: bot, barAlpha: alpha, outerClipRect: outer)
                    },
                    localFullFrame: targetLayout.visualizerFrame,
                    localPlayerFrame: playerLocal,
                    placement: self.visualizerPlacement,
                    progress: pVis,
                    uiScale: s
                )
                self.liveVisualizerScreenRect = exposed.offsetBy(dx: host.minX, dy: host.minY)
                if pVis > 0.02 { hits.append(exposed) }
            }

            if showLyrics {
                let lyrElapsed = max(0.0, elapsed - lyricsStagger)
                let pLyr = CGFloat(min(1.0, max(0.0, lyrElapsed / max(0.01, lyricsDur))))
                self.liveLyricsRevealProgress = pLyr
                let exposed = Self.applyScrollRevealStep(
                    kind: .lyrics,
                    moduleView: self.lyricsView,
                    contentAlphaView: self.lyricsView.contentContainerView,
                    dragHandle: self.lyricsDragHandle,
                    applyScroll: { top, bot, alpha, outer in
                        self.lyricsView.applyScrollPresentation(topBarFrame: top, bottomBarFrame: bot, barAlpha: alpha, outerClipRect: outer)
                    },
                    localFullFrame: targetLayout.lyricsFrame,
                    localPlayerFrame: showVisualizer ? targetLayout.visualizerFrame : playerLocal,
                    placement: self.lyricsPlacement,
                    progress: pLyr,
                    uiScale: s
                )
                self.liveLyricsScreenRect = exposed.offsetBy(dx: host.minX, dy: host.minY)
                if pLyr > 0.02 { hits.append(exposed) }
            }

            if showLibrary {
                let libElapsed = max(0.0, elapsed - libraryStagger)
                let pLib = CGFloat(min(1.0, max(0.0, libElapsed / max(0.01, libraryDur))))
                self.liveLibraryRevealProgress = pLib
                let exposed = Self.applyScrollRevealStep(
                    kind: .library,
                    moduleView: self.libraryCtrl.moduleView,
                    contentAlphaView: self.libraryCtrl.contentContainerView,
                    dragHandle: self.libraryDragHandle,
                    applyScroll: { top, bot, alpha, outer in
                        self.libraryCtrl.moduleView.applyScrollPresentation(topBarFrame: top, bottomBarFrame: bot, barAlpha: alpha, outerClipRect: outer)
                    },
                    localFullFrame: targetLayout.libraryFrame,
                    localPlayerFrame: playerLocal,
                    placement: self.libraryPlacement,
                    progress: pLib,
                    uiScale: s
                )
                self.liveLibraryScreenRect = exposed.offsetBy(dx: host.minX, dy: host.minY)
                if pLib > 0.02 { hits.append(exposed) }
            }

            self.stageRootView.interactiveHitFrames = hits
        }

        applyStep(0.0)

        var elapsed: TimeInterval = 0
        stageDriverSubID = MotionCoordinator.shared.displayDriver.start { [weak self] dt, _ in
            guard let self, MotionCoordinator.shared.isCurrent(ticket) else { return false }
            elapsed += dt
            applyStep(elapsed)

            if elapsed >= totalDur {
                if MotionCoordinator.shared.complete(ticket) {
                    self.stageTicket = nil
                    self.stageDriverSubID = nil
                    self.visualizerView.clearScrollPresentation()
                    self.lyricsView.clearScrollPresentation()
                    self.libraryCtrl.moduleView.clearScrollPresentation()
                    self.commitFinalLayout(targetLayout, targetMini: self.playerCtrl.isMiniMode)
                }
                return false
            }
            return true
        }
    }

    private func collapseStageAndMiniaturize() {
        collapseVisibleModulesThenPlayer { [weak self] in
            self?.suppressNextDeminiaturizeOpen = false
            self?.hostWindow.miniaturize(nil)
        }
    }

    private func collapseStageAndTerminate() {
        if isCollapsingForAction {
            NSApp.terminate(nil)
            return
        }
        collapseVisibleModulesThenPlayer {
            NSApp.terminate(nil)
        }
    }

    private func collapseVisibleModulesThenPlayer(completion: @escaping @MainActor () -> Void) {
        if isCollapsingForAction || MotionCoordinator.shared.isReduceMotionEnabled || playerCtrl.isMiniMode {
            completion()
            return
        }
        isCollapsingForAction = true
        playerCtrl.playerView.cancelScrollIntro()

        let hadVisualizer = isVisualizerVisible && !playerCtrl.isMiniMode
        let hadLyrics = isLyricsVisible
        let hadLibrary = isLibraryVisible
        guard hadVisualizer || hadLyrics || hadLibrary else {
            playerCtrl.playScrollCollapseIfEligible { [weak self] _ in
                self?.isCollapsingForAction = false
                completion()
            }
            return
        }

        let s = GlassInteractionCoordinator.shared.uiScale
        let fullLayout = computeTargetLayout(scale: s)
        let host = fullLayout.hostFrame
        let playerLocal = fullLayout.playerFrame

        cancelAllStageAnimations()
        let key = TransitionKey(owner: stageOwnerID, channel: "geometry")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .stageGeometry) { [weak self] in
            self?.stopStageDriver()
        }
        stageTicket = ticket

        let dur: TimeInterval = 0.24
        var elapsed: TimeInterval = 0
        stageDriverSubID = MotionCoordinator.shared.displayDriver.start { [weak self] dt, _ in
            guard let self, MotionCoordinator.shared.isCurrent(ticket) else { return false }
            elapsed += dt
            let raw = min(1.0, elapsed / dur)
            let p = CGFloat(1.0 - raw)
            if hadVisualizer {
                _ = Self.applyScrollRevealStep(
                    kind: .visualizer,
                    moduleView: self.visualizerView,
                    contentAlphaView: self.visualizerView.contentContainerView,
                    dragHandle: self.visualizerDragHandle,
                    applyScroll: { top, bot, alpha, outer in
                        self.visualizerView.applyScrollPresentation(topBarFrame: top, bottomBarFrame: bot, barAlpha: alpha, outerClipRect: outer)
                    },
                    localFullFrame: fullLayout.visualizerFrame,
                    localPlayerFrame: playerLocal,
                    placement: self.visualizerPlacement,
                    progress: p,
                    uiScale: s
                )
            }
            if hadLyrics {
                _ = Self.applyScrollRevealStep(
                    kind: .lyrics,
                    moduleView: self.lyricsView,
                    contentAlphaView: self.lyricsView.contentContainerView,
                    dragHandle: self.lyricsDragHandle,
                    applyScroll: { top, bot, alpha, outer in
                        self.lyricsView.applyScrollPresentation(topBarFrame: top, bottomBarFrame: bot, barAlpha: alpha, outerClipRect: outer)
                    },
                    localFullFrame: fullLayout.lyricsFrame,
                    localPlayerFrame: hadVisualizer ? fullLayout.visualizerFrame : playerLocal,
                    placement: self.lyricsPlacement,
                    progress: p,
                    uiScale: s
                )
            }
            if hadLibrary {
                _ = Self.applyScrollRevealStep(
                    kind: .library,
                    moduleView: self.libraryCtrl.moduleView,
                    contentAlphaView: self.libraryCtrl.contentContainerView,
                    dragHandle: self.libraryDragHandle,
                    applyScroll: { top, bot, alpha, outer in
                        self.libraryCtrl.moduleView.applyScrollPresentation(topBarFrame: top, bottomBarFrame: bot, barAlpha: alpha, outerClipRect: outer)
                    },
                    localFullFrame: fullLayout.libraryFrame,
                    localPlayerFrame: playerLocal,
                    placement: self.libraryPlacement,
                    progress: p,
                    uiScale: s
                )
            }
            _ = host
            if raw >= 1.0 {
                if MotionCoordinator.shared.complete(ticket) {
                    self.stageTicket = nil
                    self.stageDriverSubID = nil
                    self.visualizerView.isHidden = true
                    self.visualizerView.clearScrollPresentation()
                    self.lyricsView.isHidden = true
                    self.lyricsView.clearScrollPresentation()
                    self.libraryCtrl.moduleView.isHidden = true
                    self.libraryCtrl.moduleView.clearScrollPresentation()
                    self.playerCtrl.playScrollCollapseIfEligible { [weak self] _ in
                        self?.isCollapsingForAction = false
                        completion()
                    }
                }
                return false
            }
            return true
        }
    }

    // MARK: - Choreographed 3-Step Mini Mode Sequence

    /// Toggles Normal <-> Mini using the 3-step choreographed sequence:
    /// - Entering Mini: (1) Collapse Library -> (2) Miniaturize Main -> (3) Shrink Lyrics to Mini.
    /// - Exiting Mini: (1) Expand Main -> (2) Expand Lyrics to Full -> (3) Expand Library.
    public func toggleChoreographedMiniMode() {
        let nextMini = isRunningMiniSequence ? !targetMiniSequenceState : !playerCtrl.isMiniMode
        if nextMini {
            enterMiniModeChoreographed()
        } else {
            exitMiniModeChoreographed()
        }
    }

    public func enterMiniModeChoreographed() {
        if preMiniPlayerScreenOrigin == nil && !playerCtrl.isMiniMode {
            preMiniPlayerScreenOrigin = playerScreenOrigin
        }
        modeSequenceGeneration &+= 1
        let expectedGen = modeSequenceGeneration
        isLaunchSequencePendingDockAppear = false
        playerCtrl.playerView.cancelScrollIntro()
        targetMiniSequenceState = true
        isRunningMiniSequence = true

        let shouldHideLib = isLibraryVisible
        let shouldHideVis = isVisualizerVisible
        let shouldShrinkLyrics = isLyricsVisible && !lyricsView.isMiniLyricsMode
        if shouldHideLib { restoreLibraryOnExpand = true }
        if shouldHideVis { restoreVisualizerOnExpand = true }
        if shouldShrinkLyrics { restoreLyricsFullOnExpand = true }

        if MotionCoordinator.shared.isReduceMotionEnabled {
            cancelAllStageAnimations()
            if shouldHideLib {
                isLibraryVisible = false
                customLibraryOffset = nil
            }
            if shouldHideVis {
                isVisualizerVisible = false
                lyricsView.isCompactHeightMode = false
            }
            playerCtrl.setMiniModeStateForChoreography(true)
            if shouldShrinkLyrics {
                lyricsView.setMiniLyricsModeState(true)
            }
            isRunningMiniSequence = false
            relayoutStage()
            return
        }

        let stepDur = GlassInteractionCoordinator.shared.modeSequenceTotalDuration / 3.0

        let step3ShrinkLyrics: @MainActor () -> Void = { [weak self] in
            guard let self, self.modeSequenceGeneration == expectedGen else { return }
            if self.isLyricsVisible && !self.lyricsView.isMiniLyricsMode {
                self.lyricsView.setMiniLyricsModeState(true)
                self.performLyricsResizeTransition(duration: stepDur) { [weak self] committed in
                    guard let self, self.modeSequenceGeneration == expectedGen, committed else { return }
                    self.isRunningMiniSequence = false
                }
            } else {
                self.isRunningMiniSequence = false
            }
        }

        let step2MorphMain: @MainActor () -> Void = { [weak self] in
            guard let self, self.modeSequenceGeneration == expectedGen else { return }
            if shouldHideVis {
                self.isVisualizerVisible = false
                self.visualizerView.isHidden = true
                self.lyricsView.isCompactHeightMode = false
            }
            if !self.playerCtrl.isMiniMode {
                let keepLyrics = self.isLyricsVisible && !self.lyricsView.isMiniLyricsMode
                self.playerCtrl.setMiniModeStateForChoreography(true)
                self.performModeMorphTransition(toMini: true, duration: stepDur, keepLyricsStationary: keepLyrics) { [weak self] committed in
                    guard let self, self.modeSequenceGeneration == expectedGen, committed else { return }
                    step3ShrinkLyrics()
                }
            } else {
                step3ShrinkLyrics()
            }
        }

        if shouldHideLib {
            setLibraryVisibleInternal(false, duration: stepDur, invalidateSequence: false) { [weak self] committed in
                guard let self, self.modeSequenceGeneration == expectedGen, committed else { return }
                step2MorphMain()
            }
        } else {
            step2MorphMain()
        }
    }

    public func exitMiniModeChoreographed() {
        modeSequenceGeneration &+= 1
        let expectedGen = modeSequenceGeneration
        isLaunchSequencePendingDockAppear = false
        playerCtrl.playerView.cancelScrollIntro()
        targetMiniSequenceState = false
        isRunningMiniSequence = true

        let shouldExpandLyrics = isLyricsVisible && restoreLyricsFullOnExpand && lyricsView.isMiniLyricsMode
        let shouldShowLib = restoreLibraryOnExpand && !isLibraryVisible
        let shouldShowVis = restoreVisualizerOnExpand && GlassInteractionCoordinator.shared.isVisualizerPanelVisible

        if MotionCoordinator.shared.isReduceMotionEnabled {
            cancelAllStageAnimations()
            restoreLyricsFullOnExpand = false
            restoreLibraryOnExpand = false
            restoreVisualizerOnExpand = false
            if shouldShowVis {
                isVisualizerVisible = true
                lyricsView.isCompactHeightMode = true
            }
            if shouldExpandLyrics {
                lyricsView.setMiniLyricsModeState(false)
            }
            playerCtrl.setMiniModeStateForChoreography(false)
            let s = GlassInteractionCoordinator.shared.uiScale
            let expandedSize = playerCtrl.preferredPlayerSize(for: s, mini: false)
            if let savedOrigin = preMiniPlayerScreenOrigin {
                playerScreenOrigin = StageLayoutEngine.clampOrigin(savedOrigin, size: expandedSize, visibleFrames: Self.screenVisibleFrames())
                preMiniPlayerScreenOrigin = nil
                saveAnchorOrigin()
            }
            lastPlayerHeight = expandedSize.height
            if shouldShowLib {
                isLibraryVisible = true
                libraryPlacement = .right
            }
            isRunningMiniSequence = false
            relayoutStage()
            return
        }

        let stepDur = GlassInteractionCoordinator.shared.modeSequenceTotalDuration / 3.0

        let step3ExpandLibrary: @MainActor () -> Void = { [weak self] in
            guard let self, self.modeSequenceGeneration == expectedGen else { return }
            if shouldShowLib && !self.isLibraryVisible {
                self.setLibraryVisibleInternal(true, duration: stepDur, invalidateSequence: false) { [weak self] committed in
                    guard let self, self.modeSequenceGeneration == expectedGen, committed else { return }
                    self.restoreLibraryOnExpand = false
                    self.isRunningMiniSequence = false
                }
            } else {
                self.restoreLibraryOnExpand = false
                self.isRunningMiniSequence = false
            }
        }

        let step2ExpandLyrics: @MainActor () -> Void = { [weak self] in
            guard let self, self.modeSequenceGeneration == expectedGen else { return }
            if shouldShowVis {
                self.isVisualizerVisible = true
                self.lyricsView.isCompactHeightMode = true
                self.restoreVisualizerOnExpand = false
            }
            if shouldExpandLyrics {
                self.lyricsView.setMiniLyricsModeState(false)
                self.performLyricsResizeTransition(duration: stepDur) { [weak self] committed in
                    guard let self, self.modeSequenceGeneration == expectedGen, committed else { return }
                    self.restoreLyricsFullOnExpand = false
                    step3ExpandLibrary()
                }
            } else {
                self.restoreLyricsFullOnExpand = false
                if shouldShowVis { self.relayoutStage() }
                step3ExpandLibrary()
            }
        }

        if playerCtrl.isMiniMode {
            playerCtrl.setMiniModeStateForChoreography(false)
            performModeMorphTransition(toMini: false, duration: stepDur) { [weak self] committed in
                guard let self, self.modeSequenceGeneration == expectedGen, committed else { return }
                step2ExpandLyrics()
            }
        } else {
            step2ExpandLyrics()
        }
    }

    public func toggleVisualizer() {
        setVisualizerVisible(!isVisualizerVisible)
    }

    public func setVisualizerVisible(_ visible: Bool) {
        modeSequenceGeneration &+= 1
        isRunningMiniSequence = false
        restoreVisualizerOnExpand = false
        isLaunchSequencePendingDockAppear = false
        playerCtrl.playerView.cancelScrollIntro()

        if GlassInteractionCoordinator.shared.isVisualizerPanelVisible != visible {
            GlassInteractionCoordinator.shared.isVisualizerPanelVisible = visible
        }
        guard isVisualizerVisible != visible || lyricsView.isCompactHeightMode != (visible && !playerCtrl.isMiniMode) else {
            return
        }
        cancelAllStageAnimations()
        isVisualizerVisible = visible
        if !visible {
            customVisualizerOffset = nil
        }
        lyricsView.isCompactHeightMode = visible && !playerCtrl.isMiniMode
        relayoutStage()
    }

    public func toggleLyrics() {
        setLyricsVisible(!isLyricsVisible)
    }

    public func setLyricsVisible(_ visible: Bool) {
        modeSequenceGeneration &+= 1
        isRunningMiniSequence = false
        guard isLyricsVisible != visible else { return }
        isLaunchSequencePendingDockAppear = false
        playerCtrl.playerView.cancelScrollIntro()
        let s = GlassInteractionCoordinator.shared.uiScale
        let startLayout = currentPresentationLayout(scale: s)
        let unmaskedPreviousLayout = computeTargetLayout(scale: s)
        let wasVisible = isLyricsVisible

        isLyricsVisible = visible
        if !visible {
            if !lyricsView.isMiniLyricsMode {
                customFullLyricsAnchor1x = nil
            }
        }
        let targetLayout = computeTargetLayout(scale: s)
        runModuleRevealTransition(
            kind: .lyrics,
            showing: visible,
            wasVisible: wasVisible,
            startLayout: startLayout,
            unmaskedStartLayout: unmaskedPreviousLayout,
            targetLayout: targetLayout,
            duration: MotionTokens.Duration.lyricsResize
        )
    }

    public func toggleLibrary() {
        setLibraryVisible(!isLibraryVisible)
    }

    public func setLibraryVisible(_ visible: Bool) {
        setLibraryVisibleInternal(visible, duration: MotionTokens.Duration.libraryReveal, invalidateSequence: true)
    }

    private func setLibraryVisibleInternal(
        _ visible: Bool,
        duration: TimeInterval,
        invalidateSequence: Bool,
        completion: (@MainActor (Bool) -> Void)? = nil
    ) {
        if invalidateSequence {
            modeSequenceGeneration &+= 1
            isRunningMiniSequence = false
            restoreLibraryOnExpand = false
        }
        guard isLibraryVisible != visible else {
            completion?(true)
            return
        }
        isLaunchSequencePendingDockAppear = false
        playerCtrl.playerView.cancelScrollIntro()
        let s = GlassInteractionCoordinator.shared.uiScale
        let startLayout = currentPresentationLayout(scale: s)
        let unmaskedPreviousLayout = computeTargetLayout(scale: s)
        let wasVisible = isLibraryVisible

        isLibraryVisible = visible
        if !visible { customLibraryOffset = nil }
        if visible && playerCtrl.isMiniMode {
            chooseAdaptiveLibraryPlacementForMiniMode()
        } else if visible && !playerCtrl.isMiniMode && customLibraryOffset == nil {
            libraryPlacement = .right
        }
        let targetLayout = computeTargetLayout(scale: s)
        runModuleRevealTransition(
            kind: .library,
            showing: visible,
            wasVisible: wasVisible,
            startLayout: startLayout,
            unmaskedStartLayout: unmaskedPreviousLayout,
            targetLayout: targetLayout,
            duration: duration,
            completion: completion
        )
    }

    private func applyTopMostLevel() {
        hostWindow.level = playerCtrl.isTopMost ? .floating : .normal
        hostWindow.refreshMenuStates()
    }

    private func screenRect(for kind: ModuleKind) -> NSRect {
        if stageTicket != nil {
            switch kind {
            case .visualizer: return liveVisualizerScreenRect
            case .lyrics: return liveLyricsScreenRect
            case .library: return liveLibraryScreenRect
            }
        }
        let view: NSView
        switch kind {
        case .visualizer: view = visualizerView
        case .lyrics: view = lyricsView
        case .library: view = libraryCtrl.moduleView
        }
        let f = view.frame
        return NSRect(
            x: hostWindow.frame.minX + f.minX,
            y: hostWindow.frame.minY + f.minY,
            width: f.width,
            height: f.height
        )
    }

    // MARK: - M02 Normal ↔ Mini Continuous Morph

    private func performModeMorphTransition(
        toMini targetMini: Bool,
        duration: TimeInterval = MotionTokens.Duration.miniToggle,
        keepLyricsStationary: Bool = false,
        completion: (@MainActor (Bool) -> Void)? = nil
    ) {
        isLaunchSequencePendingDockAppear = false
        playerCtrl.playerView.cancelScrollIntro()
        let s = GlassInteractionCoordinator.shared.uiScale
        let startLayout = currentPresentationLayout(scale: s)
        let oldSize = startLayout.playerFrame.size
        let newSize = playerCtrl.preferredPlayerSize(for: s, mini: targetMini)

        if targetMini {
            if preMiniPlayerScreenOrigin == nil {
                preMiniPlayerScreenOrigin = playerScreenOrigin
            }
            playerScreenOrigin = StageLayoutEngine.anchoredOriginForHeightChange(
                currentOrigin: livePlayerScreenRect != .zero && stageTicket != nil
                    ? livePlayerScreenRect.origin
                    : playerScreenOrigin,
                oldSize: oldSize,
                newSize: newSize,
                visibleFrames: Self.screenVisibleFrames()
            )
        } else if let savedOrigin = preMiniPlayerScreenOrigin {
            playerScreenOrigin = StageLayoutEngine.clampOrigin(
                savedOrigin,
                size: newSize,
                visibleFrames: Self.screenVisibleFrames()
            )
            preMiniPlayerScreenOrigin = nil
            saveAnchorOrigin()
        } else {
            playerScreenOrigin = StageLayoutEngine.anchoredOriginForHeightChange(
                currentOrigin: livePlayerScreenRect != .zero && stageTicket != nil
                    ? livePlayerScreenRect.origin
                    : playerScreenOrigin,
                oldSize: oldSize,
                newSize: newSize,
                visibleFrames: Self.screenVisibleFrames()
            )
        }
        lastPlayerHeight = newSize.height
        customLibraryOffset = nil

        if targetMini && isLibraryVisible {
            chooseAdaptiveLibraryPlacementForMiniMode()
        } else if !targetMini {
            libraryPlacement = .right
        }

        let targetLayout = computeTargetLayout(scale: s)
        hostWindow.refreshMenuStates()

        if MotionCoordinator.shared.isReduceMotionEnabled {
            cancelAllStageAnimations()
            commitFinalLayout(targetLayout, targetMini: targetMini)
            completion?(true)
            return
        }

        cancelAllStageAnimations()
        let key = TransitionKey(owner: stageOwnerID, channel: "geometry")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .stageGeometry) { [weak self] in
            self?.stopStageDriver()
            completion?(false)
        }
        stageTicket = ticket

        let startHost = startLayout.hostFrame
        let targetHost = targetLayout.hostFrame
        let startPlayerScreen = startLayout.playerFrame.offsetBy(dx: startHost.minX, dy: startHost.minY)
        let targetPlayerScreen = targetLayout.playerFrame.offsetBy(dx: targetHost.minX, dy: targetHost.minY)
        let showVisualizerInTarget = isVisualizerVisible && !targetMini
        let startVisualizerScreen = startLayout.visualizerFrame.offsetBy(dx: startHost.minX, dy: startHost.minY)
        let targetVisualizerScreen = targetLayout.visualizerFrame.offsetBy(dx: targetHost.minX, dy: targetHost.minY)
        let startLyricsScreen = startLayout.lyricsFrame.offsetBy(dx: startHost.minX, dy: startHost.minY)
        let targetLyricsScreen = (keepLyricsStationary && isLyricsVisible)
            ? startLyricsScreen
            : targetLayout.lyricsFrame.offsetBy(dx: targetHost.minX, dy: targetHost.minY)
        let startLibraryScreen = startLayout.libraryFrame.offsetBy(dx: startHost.minX, dy: startHost.minY)
        let targetLibraryScreen = targetLayout.libraryFrame.offsetBy(dx: targetHost.minX, dy: targetHost.minY)

        var envelope = startHost.union(targetHost)
        if keepLyricsStationary && isLyricsVisible && startLyricsScreen != .zero {
            envelope = envelope.union(startLyricsScreen)
        }
        isAdjustingFrame = true
        if hostWindow.frame != envelope {
            hostWindow.setFrame(envelope, display: false, animate: false)
        }
        stageRootView.frame = NSRect(origin: .zero, size: envelope.size)
        isAdjustingFrame = false
        if !showVisualizerInTarget {
            visualizerView.isHidden = true
        }

        let applyMorphStep: (CGFloat) -> Void = { [weak self] t in
            guard let self else { return }
            let curPlayer = Self.lerpRect(startPlayerScreen, targetPlayerScreen, t: t)
            let curVis = showVisualizerInTarget ? Self.lerpRect(startVisualizerScreen, targetVisualizerScreen, t: t) : .zero
            let curLyrics = self.isLyricsVisible ? Self.lerpRect(startLyricsScreen, targetLyricsScreen, t: t) : .zero
            let curLibrary = self.isLibraryVisible ? Self.lerpRect(startLibraryScreen, targetLibraryScreen, t: t) : .zero

            self.livePlayerScreenRect = curPlayer
            self.liveVisualizerScreenRect = curVis
            self.liveLyricsScreenRect = curLyrics
            self.liveLibraryScreenRect = curLibrary
            self.liveModeProgress = t

            let localPlayer = curPlayer.offsetBy(dx: -envelope.minX, dy: -envelope.minY)
            self.playerCtrl.applyMorphFrame(slotFrame: localPlayer, targetMini: targetMini, progress: t, scale: s)
            let pCorner = min(localPlayer.height * 0.5, OriginalDesignTokens.BaseMetrics.glassCornerRadius * s)
            Self.applyModuleShadow(to: self.playerCtrl.playerSlotView, bounds: NSRect(origin: .zero, size: localPlayer.size), cornerRadius: pCorner)

            var hitFrames: [NSRect] = [localPlayer]
            if showVisualizerInTarget {
                let localVis = curVis.offsetBy(dx: -envelope.minX, dy: -envelope.minY)
                self.visualizerView.isHidden = false
                let sizeChanged = self.visualizerView.frame.size != localVis.size
                self.visualizerView.frame = localVis
                if sizeChanged { self.visualizerView.needsLayout = true }
                let capH = OriginalDesignTokens.BaseMetrics.glassCapHeight * s
                self.visualizerDragHandle.frame = NSRect(x: 0, y: localVis.height - capH, width: localVis.width, height: capH)
                hitFrames.append(localVis)
            }
            if self.isLyricsVisible {
                let localLyrics = curLyrics.offsetBy(dx: -envelope.minX, dy: -envelope.minY)
                self.lyricsView.isHidden = false
                let sizeChanged = self.lyricsView.frame.size != localLyrics.size
                self.lyricsView.frame = localLyrics
                if sizeChanged { self.lyricsView.needsLayout = true }
                let capH = OriginalDesignTokens.BaseMetrics.glassCapHeight * s
                self.lyricsDragHandle.frame = self.lyricsDragHandleFrame(for: localLyrics.size, capHeight: capH)
                hitFrames.append(localLyrics)
            }
            if self.isLibraryVisible {
                let localLib = curLibrary.offsetBy(dx: -envelope.minX, dy: -envelope.minY)
                self.libraryCtrl.moduleView.isHidden = false
                let sizeChanged = self.libraryCtrl.moduleView.frame.size != localLib.size
                self.libraryCtrl.moduleView.frame = localLib
                if sizeChanged { self.libraryCtrl.moduleView.needsLayout = true }
                let capH = OriginalDesignTokens.BaseMetrics.glassCapHeight * s
                self.libraryDragHandle.frame = NSRect(x: 0, y: localLib.height - capH, width: localLib.width, height: capH)
                hitFrames.append(localLib)
            }
            self.stageRootView.interactiveHitFrames = hitFrames
        }

        // Apply Frame 0 immediately to eliminate single-frame flash after hostWindow resize
        applyMorphStep(0.0)

        var elapsed: TimeInterval = 0
        let total = duration
        stageDriverSubID = MotionCoordinator.shared.displayDriver.start { [weak self] dt, _ in
            guard let self, MotionCoordinator.shared.isCurrent(ticket) else { return false }
            elapsed += dt
            let raw = min(1.0, elapsed / max(0.01, total))
            // Smooth ease-out curve for crisp, zero-overshoot crystal morph
            let t = CGFloat(1.0 - pow(1.0 - raw, 3.0))
            applyMorphStep(t)

            if raw >= 1.0 {
                if MotionCoordinator.shared.complete(ticket) {
                    self.stageTicket = nil
                    self.stageDriverSubID = nil
                    self.commitFinalLayout(
                        targetLayout,
                        targetMini: targetMini,
                        overrideLyricsScreenRect: (keepLyricsStationary && self.isLyricsVisible) ? startLyricsScreen : nil
                    )
                    completion?(true)
                }
                return false
            }
            return true
        }
    }

    // MARK: - M13 / M14 Module Reveal & Lyrics Resize

    private func runModuleRevealTransition(
        kind: ModuleKind,
        showing: Bool,
        wasVisible: Bool,
        startLayout: StageLayoutOutput,
        unmaskedStartLayout: StageLayoutOutput,
        targetLayout: StageLayoutOutput,
        duration: TimeInterval,
        completion: (@MainActor (Bool) -> Void)? = nil
    ) {
        let s = GlassInteractionCoordinator.shared.uiScale

        if MotionCoordinator.shared.isReduceMotionEnabled {
            cancelAllStageAnimations()
            commitFinalLayout(targetLayout, targetMini: playerCtrl.isMiniMode)
            completion?(true)
            return
        }

        cancelAllStageAnimations()
        let key = TransitionKey(owner: stageOwnerID, channel: "geometry")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .stageGeometry) { [weak self] in
            self?.stopStageDriver()
            completion?(false)
        }
        stageTicket = ticket

        let targetHost = targetLayout.hostFrame
        let startHost = unmaskedStartLayout.hostFrame
        let envelope = startHost.union(targetHost).union(startLayout.hostFrame)

        isAdjustingFrame = true
        if hostWindow.frame != envelope {
            hostWindow.setFrame(envelope, display: false, animate: false)
        }
        stageRootView.frame = NSRect(origin: .zero, size: envelope.size)
        isAdjustingFrame = false

        let targetModuleScreen = (kind == .lyrics ? targetLayout.lyricsFrame : targetLayout.libraryFrame)
            .offsetBy(dx: targetHost.minX, dy: targetHost.minY)
        let startModuleScreen = (kind == .lyrics ? unmaskedStartLayout.lyricsFrame : unmaskedStartLayout.libraryFrame)
            .offsetBy(dx: startHost.minX, dy: startHost.minY)

        let fullScreenRect = showing ? targetModuleScreen : startModuleScreen
        let revealSide: Placement = (kind == .lyrics) ? lyricsPlacement : libraryPlacement
        let startProgress: CGFloat = (kind == .lyrics) ? liveLyricsRevealProgress : liveLibraryRevealProgress
        let endProgress: CGFloat = showing ? 1.0 : 0.0

        let moduleView: NSView = (kind == .lyrics) ? lyricsView : libraryCtrl.moduleView
        let contentAlphaView: NSView = (kind == .lyrics) ? lyricsView.contentContainerView : libraryCtrl.contentContainerView

        // Keep moduleView at full target size during reveal so 150 library cards never re-layout per frame
        let localFullFrame = fullScreenRect.offsetBy(dx: -envelope.minX, dy: -envelope.minY)
        moduleView.isHidden = false
        moduleView.frame = localFullFrame
        moduleView.needsLayout = true
        let capH = OriginalDesignTokens.BaseMetrics.glassCapHeight * s
        if kind == .lyrics {
            lyricsView.isHidden = false
            lyricsView.frame = localFullFrame
            lyricsView.layoutSubtreeIfNeeded()
            lyricsView.refreshGlass()
            lyricsDragHandle.frame = lyricsDragHandleFrame(for: localFullFrame.size, capHeight: capH)
        } else {
            libraryCtrl.moduleView.isHidden = false
            libraryCtrl.moduleView.frame = localFullFrame
            libraryCtrl.moduleView.layoutSubtreeIfNeeded()
            libraryCtrl.moduleView.refreshGlassSurface()
            libraryDragHandle.frame = NSRect(x: 0, y: localFullFrame.height - capH, width: localFullFrame.width, height: capH)
        }

        // Position & settle player + other static module cleanly inside envelope (clears any interrupted M02 morph)
        let targetPlayerLocal = targetLayout.playerFrame.offsetBy(dx: targetHost.minX - envelope.minX, dy: targetHost.minY - envelope.minY)
        playerCtrl.finalizeMorphState(isMini: playerCtrl.isMiniMode, slotFrame: targetPlayerLocal)
        livePlayerScreenRect = targetLayout.playerFrame.offsetBy(dx: targetHost.minX, dy: targetHost.minY)

        if kind != .visualizer && isVisualizerVisible && !playerCtrl.isMiniMode {
            let visLocal = targetLayout.visualizerFrame.offsetBy(dx: targetHost.minX - envelope.minX, dy: targetHost.minY - envelope.minY)
            visualizerView.isHidden = false
            visualizerView.clearScrollPresentation()
            visualizerView.contentContainerView.alphaValue = 1.0
            visualizerView.frame = visLocal
            visualizerDragHandle.frame = NSRect(x: 0, y: visLocal.height - capH, width: visLocal.width, height: capH)
            liveVisualizerScreenRect = targetLayout.visualizerFrame.offsetBy(dx: targetHost.minX, dy: targetHost.minY)
            liveVisualizerRevealProgress = 1.0
        }

        if kind == .library && isLyricsVisible {
            let lyrLocal = targetLayout.lyricsFrame.offsetBy(dx: targetHost.minX - envelope.minX, dy: targetHost.minY - envelope.minY)
            lyricsView.isHidden = false
            lyricsView.clearScrollPresentation()
            lyricsView.contentContainerView.alphaValue = 1.0
            lyricsView.frame = lyrLocal
            lyricsDragHandle.frame = lyricsDragHandleFrame(for: lyrLocal.size, capHeight: capH)
            liveLyricsScreenRect = targetLayout.lyricsFrame.offsetBy(dx: targetHost.minX, dy: targetHost.minY)
            liveLyricsRevealProgress = 1.0
        } else if kind == .lyrics && isLibraryVisible {
            let libLocal = targetLayout.libraryFrame.offsetBy(dx: targetHost.minX - envelope.minX, dy: targetHost.minY - envelope.minY)
            libraryCtrl.moduleView.isHidden = false
            libraryCtrl.moduleView.clearScrollPresentation()
            libraryCtrl.contentContainerView.alphaValue = 1.0
            libraryCtrl.moduleView.frame = libLocal
            libraryDragHandle.frame = NSRect(x: 0, y: libLocal.height - capH, width: libLocal.width, height: capH)
            liveLibraryScreenRect = targetLayout.libraryFrame.offsetBy(dx: targetHost.minX, dy: targetHost.minY)
            liveLibraryRevealProgress = 1.0
        }

        let applyRevealStep: (CGFloat) -> Void = { [weak self] p in
            guard let self else { return }
            if kind == .lyrics {
                self.liveLyricsRevealProgress = p
            } else {
                self.liveLibraryRevealProgress = p
            }

            let exposedLocal = Self.applyScrollRevealStep(
                kind: kind,
                moduleView: moduleView,
                contentAlphaView: contentAlphaView,
                dragHandle: (kind == .lyrics) ? self.lyricsDragHandle : self.libraryDragHandle,
                applyScroll: { top, bot, alpha, outer in
                    if kind == .lyrics {
                        self.lyricsView.applyScrollPresentation(topBarFrame: top, bottomBarFrame: bot, barAlpha: alpha, outerClipRect: outer)
                    } else {
                        self.libraryCtrl.moduleView.applyScrollPresentation(topBarFrame: top, bottomBarFrame: bot, barAlpha: alpha, outerClipRect: outer)
                    }
                },
                localFullFrame: localFullFrame,
                localPlayerFrame: targetPlayerLocal,
                placement: revealSide,
                progress: p,
                uiScale: s
            )

            let revealedScreen = exposedLocal.offsetBy(dx: envelope.minX, dy: envelope.minY)
            if kind == .lyrics {
                self.liveLyricsScreenRect = revealedScreen
            } else {
                self.liveLibraryScreenRect = revealedScreen
            }

            var hits: [NSRect] = [targetPlayerLocal]
            if kind == .lyrics {
                if p > 0.02 { hits.append(exposedLocal) }
                if self.isLibraryVisible {
                    hits.append(targetLayout.libraryFrame.offsetBy(dx: targetHost.minX - envelope.minX, dy: targetHost.minY - envelope.minY))
                }
            } else {
                if p > 0.02 { hits.append(exposedLocal) }
                if self.isLyricsVisible {
                    hits.append(targetLayout.lyricsFrame.offsetBy(dx: targetHost.minX - envelope.minX, dy: targetHost.minY - envelope.minY))
                }
            }
            self.stageRootView.interactiveHitFrames = hits
        }

        applyRevealStep(startProgress)

        var elapsed: TimeInterval = 0
        stageDriverSubID = MotionCoordinator.shared.displayDriver.start { [weak self] dt, _ in
            guard let self, MotionCoordinator.shared.isCurrent(ticket) else { return false }
            elapsed += dt
            let raw = min(1.0, elapsed / max(0.01, duration))
            let p = startProgress + (endProgress - startProgress) * CGFloat(raw)
            applyRevealStep(p)

            if raw >= 1.0 {
                if MotionCoordinator.shared.complete(ticket) {
                    self.stageTicket = nil
                    self.stageDriverSubID = nil
                    self.lyricsView.clearScrollPresentation()
                    self.libraryCtrl.moduleView.clearScrollPresentation()
                    contentAlphaView.alphaValue = 1.0
                    self.commitFinalLayout(targetLayout, targetMini: self.playerCtrl.isMiniMode)
                    completion?(true)
                }
                return false
            }
            return true
        }
    }

    private func performLyricsResizeTransition(
        duration: TimeInterval = MotionTokens.Duration.lyricsResize,
        completion: (@MainActor (Bool) -> Void)? = nil
    ) {
        let s = max(0.5, GlassInteractionCoordinator.shared.uiScale)
        let startLayout = currentPresentationLayout(scale: s)
        let targetLayout = computeTargetLayout(scale: s)

        if MotionCoordinator.shared.isReduceMotionEnabled || !isLyricsVisible {
            cancelAllStageAnimations()
            relayoutStage()
            if customLibraryOffset != nil { resnapModuleIfNeeded(.library) }
            completion?(true)
            return
        }

        cancelAllStageAnimations()
        let key = TransitionKey(owner: stageOwnerID, channel: "geometry")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .stageGeometry) { [weak self] in
            self?.stopStageDriver()
            completion?(false)
        }
        stageTicket = ticket

        let startHost = startLayout.hostFrame
        let targetHost = targetLayout.hostFrame
        let startLyricsScreen = startLayout.lyricsFrame.offsetBy(dx: startHost.minX, dy: startHost.minY)
        let targetLyricsScreen = targetLayout.lyricsFrame.offsetBy(dx: targetHost.minX, dy: targetHost.minY)
        let playerScreenRect = targetLayout.playerFrame.offsetBy(dx: targetHost.minX, dy: targetHost.minY)
        let envelope = startHost.union(targetHost)

        isAdjustingFrame = true
        if hostWindow.frame != envelope {
            hostWindow.setFrame(envelope, display: false, animate: false)
        }
        stageRootView.frame = NSRect(origin: .zero, size: envelope.size)
        isAdjustingFrame = false

        let playerLocal = targetLayout.playerFrame.offsetBy(dx: targetHost.minX - envelope.minX, dy: targetHost.minY - envelope.minY)
        playerCtrl.finalizeMorphState(isMini: playerCtrl.isMiniMode, slotFrame: playerLocal)
        livePlayerScreenRect = playerScreenRect
        let capH = OriginalDesignTokens.BaseMetrics.glassCapHeight * s
        let cornerR = OriginalDesignTokens.BaseMetrics.glassCornerRadius * s

        var baseHits: [NSRect] = [playerLocal]
        if isVisualizerVisible && !playerCtrl.isMiniMode {
            let visLocal = targetLayout.visualizerFrame.offsetBy(dx: targetHost.minX - envelope.minX, dy: targetHost.minY - envelope.minY)
            visualizerView.isHidden = false
            visualizerView.frame = visLocal
            visualizerDragHandle.frame = NSRect(x: 0, y: visLocal.height - capH, width: visLocal.width, height: capH)
            baseHits.append(visLocal)
        }
        if isLibraryVisible {
            let libLocal = targetLayout.libraryFrame.offsetBy(dx: targetHost.minX - envelope.minX, dy: targetHost.minY - envelope.minY)
            libraryCtrl.moduleView.frame = libLocal
            libraryDragHandle.frame = NSRect(x: 0, y: libLocal.height - capH, width: libLocal.width, height: capH)
            baseHits.append(libLocal)
        }

        // Two-phase choreographed morph driven solely via pure GPU CALayer overlay (zero per-frame AppKit layout):
        // - Collapse (Full -> Mini): fold height vertically via dual-bar scroll (0..split), then translate+resize 30pt mini strip (split..1.0).
        // - Expand (Mini -> Full): translate+resize 30pt mini strip (0..split), then unfold height vertically via dual-bar scroll (split..1.0).
        let isCollapsing = targetLyricsScreen.height < startLyricsScreen.height - 0.5
        let isExpanding = targetLyricsScreen.height > startLyricsScreen.height + 0.5
        let fullLyricsScreen = isCollapsing ? startLyricsScreen : targetLyricsScreen
        let fullIsAbovePlayer = fullLyricsScreen.midY >= playerScreenRect.midY
        let stripH = isCollapsing ? targetLyricsScreen.height : startLyricsScreen.height
        let foldedBarScreen = NSRect(
            x: fullLyricsScreen.minX,
            y: fullIsAbovePlayer ? fullLyricsScreen.minY : (fullLyricsScreen.maxY - stripH),
            width: fullLyricsScreen.width,
            height: stripH
        )
        let stripStart = isCollapsing ? foldedBarScreen : startLyricsScreen
        let stripEnd = isCollapsing ? targetLyricsScreen : foldedBarScreen
        let barDelta = max(
            abs(stripStart.minX - stripEnd.minX),
            max(abs(stripStart.minY - stripEnd.minY), abs(stripStart.width - stripEnd.width))
        )
        let needsStripPhase = barDelta > 1.0
        let split: CGFloat = isCollapsing ? (needsStripPhase ? 0.55 : 1.0) : (needsStripPhase ? 0.45 : 0.0)

        let easeOut: (CGFloat) -> CGFloat = { x in
            let c = min(1.0, max(0.0, x))
            return 1.0 - pow(1.0 - c, 3.0)
        }

        let lyricText = lyricsView.currentMiniLyricText
        let backingScale = hostWindow.backingScaleFactor
        lyricsTransitionOverlay.frame = stageRootView.bounds
        lyricsView.clearScrollPresentation()
        lyricsView.layer?.mask = nil
        lyricsView.setTransitionPresentationMode(mini: nil, pauseMarquee: true)
        lyricsView.isHidden = true

        let applyResizeStep: (CGFloat) -> Void = { [weak self] raw in
            guard let self else { return }
            let curLyrics: NSRect

            if isCollapsing {
                if raw <= split || !needsStripPhase {
                    let pV = easeOut(raw / max(0.001, split))
                    let curH = startLyricsScreen.height + (targetLyricsScreen.height - startLyricsScreen.height) * pV
                    curLyrics = NSRect(
                        x: fullLyricsScreen.minX,
                        y: fullIsAbovePlayer ? fullLyricsScreen.minY : (fullLyricsScreen.maxY - curH),
                        width: fullLyricsScreen.width,
                        height: curH
                    )
                    let localRect = curLyrics.offsetBy(dx: -envelope.minX, dy: -envelope.minY)
                    self.activeLyricsTransitionPhase = .scrollFull
                    self.lyricsTransitionOverlay.showScrollFrame(localRect, capHeight: capH, cornerRadius: cornerR)
                } else {
                    let pH = easeOut((raw - split) / max(0.001, 1.0 - split))
                    curLyrics = Self.lerpRect(stripStart, stripEnd, t: pH)
                    let localRect = curLyrics.offsetBy(dx: -envelope.minX, dy: -envelope.minY)
                    self.activeLyricsTransitionPhase = .miniStrip
                    self.lyricsTransitionOverlay.showMiniStripFrame(localRect, cornerRadius: cornerR, text: lyricText, uiScale: s, backingScale: backingScale)
                }
            } else if isExpanding {
                if needsStripPhase && raw <= split {
                    let pH = easeOut(raw / max(0.001, split))
                    curLyrics = Self.lerpRect(stripStart, stripEnd, t: pH)
                    let localRect = curLyrics.offsetBy(dx: -envelope.minX, dy: -envelope.minY)
                    self.activeLyricsTransitionPhase = .miniStrip
                    self.lyricsTransitionOverlay.showMiniStripFrame(localRect, cornerRadius: cornerR, text: lyricText, uiScale: s, backingScale: backingScale)
                } else {
                    let pV = easeOut((raw - split) / max(0.001, 1.0 - split))
                    let curH = startLyricsScreen.height + (targetLyricsScreen.height - startLyricsScreen.height) * pV
                    curLyrics = NSRect(
                        x: fullLyricsScreen.minX,
                        y: fullIsAbovePlayer ? fullLyricsScreen.minY : (fullLyricsScreen.maxY - curH),
                        width: fullLyricsScreen.width,
                        height: curH
                    )
                    let localRect = curLyrics.offsetBy(dx: -envelope.minX, dy: -envelope.minY)
                    self.activeLyricsTransitionPhase = .scrollFull
                    self.lyricsTransitionOverlay.showScrollFrame(localRect, capHeight: capH, cornerRadius: cornerR)
                }
            } else {
                let t = easeOut(raw)
                curLyrics = Self.lerpRect(startLyricsScreen, targetLyricsScreen, t: t)
                let localRect = curLyrics.offsetBy(dx: -envelope.minX, dy: -envelope.minY)
                if self.lyricsView.isMiniLyricsMode {
                    self.activeLyricsTransitionPhase = .miniStrip
                    self.lyricsTransitionOverlay.showMiniStripFrame(localRect, cornerRadius: cornerR, text: lyricText, uiScale: s, backingScale: backingScale)
                } else {
                    self.activeLyricsTransitionPhase = .scrollFull
                    self.lyricsTransitionOverlay.showScrollFrame(localRect, capHeight: capH, cornerRadius: cornerR)
                }
            }

            self.liveLyricsScreenRect = curLyrics
            let localHit = curLyrics.offsetBy(dx: -envelope.minX, dy: -envelope.minY)
            self.stageRootView.interactiveHitFrames = baseHits + [localHit]
        }

        applyResizeStep(0.0)

        var elapsed: TimeInterval = 0
        let total = duration
        stageDriverSubID = MotionCoordinator.shared.displayDriver.start { [weak self] dt, _ in
            guard let self, MotionCoordinator.shared.isCurrent(ticket) else { return false }
            elapsed += dt
            let raw = min(1.0, elapsed / max(0.01, total))
            applyResizeStep(raw)

            if raw >= 1.0 {
                if MotionCoordinator.shared.complete(ticket) {
                    self.stageTicket = nil
                    self.stageDriverSubID = nil
                    self.lyricsTransitionOverlay.hideOverlay()
                    self.activeLyricsTransitionPhase = .none
                    self.lyricsView.clearScrollPresentation()
                    self.lyricsView.setTransitionPresentationMode(mini: nil, pauseMarquee: false)
                    self.commitFinalLayout(targetLayout, targetMini: self.playerCtrl.isMiniMode)
                    if self.customLibraryOffset != nil { self.resnapModuleIfNeeded(.library) }
                    completion?(true)
                }
                return false
            }
            return true
        }
    }

    // MARK: - M12 Magnetic Snap with Hysteresis & Haptic

    /// Snaps the dragged module to the nearest valid edge of the remaining visible modules (gap = 0, no overlap).
    private func snapDroppedModule(_ kind: ModuleKind, droppedOrigin: NSPoint, precomputedSnap: StageSnapResult? = nil) {
        let s = GlassInteractionCoordinator.shared.uiScale
        let (playerSize, lyricsSize, librarySize) = currentModuleSizes(scale: s)
        let movedSize: NSSize
        switch kind {
        case .visualizer: movedSize = visualizerView.preferredSize(for: s)
        case .lyrics: movedSize = lyricsSize
        case .library: movedSize = librarySize
        }
        let playerScreenRect = NSRect(origin: playerScreenOrigin, size: playerSize)
        let otherRect: CGRect? = {
            switch kind {
            case .visualizer:
                if isLyricsVisible { return screenRect(for: .lyrics) }
                if isLibraryVisible { return screenRect(for: .library) }
                return nil
            case .lyrics:
                if isLibraryVisible { return screenRect(for: .library) }
                if isVisualizerVisible && !playerCtrl.isMiniMode { return screenRect(for: .visualizer) }
                return nil
            case .library:
                if isLyricsVisible { return screenRect(for: .lyrics) }
                if isVisualizerVisible && !playerCtrl.isMiniMode { return screenRect(for: .visualizer) }
                return nil
            }
        }()

        let allVisible = Self.screenVisibleFrames()
        let mainScreenFrames = StageLayoutEngine.primaryScreenVisibleFrame(for: playerScreenRect, visibleFrames: allVisible).map { [$0] } ?? allVisible
        let snap = precomputedSnap ?? StageLayoutEngine.computeSnap(
            movedSize: movedSize,
            droppedOrigin: droppedOrigin,
            playerScreenRect: playerScreenRect,
            otherModuleScreenRect: otherRect,
            uiScale: s,
            wasAlreadySnapped: false,
            visibleFrames: mainScreenFrames
        )

        if snap.didSnap, let offset = snap.snappedOffset {
            switch kind {
            case .visualizer:
                customVisualizerOffset = offset
            case .lyrics:
                let snappedRect = snap.targetScreenRect ?? NSRect(
                    x: playerScreenRect.minX + offset.x,
                    y: playerScreenRect.minY + offset.y,
                    width: movedSize.width,
                    height: movedSize.height
                )
                activeLyricsAnchor1x = LyricsRelativeAnchor.capture(lyricsRect: snappedRect, relativeTo: playerScreenRect)
                    .scaled(by: 1.0 / max(0.5, s))
                saveLyricsRelativeOffset()
            case .library:
                customLibraryOffset = offset
            }
            // M12: Trigger alignment haptic at most once per completed snap
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }

        let targetLayout = computeTargetLayout(scale: s)
        let targetLocalFrame: CGRect
        switch kind {
        case .visualizer: targetLocalFrame = targetLayout.visualizerFrame
        case .lyrics: targetLocalFrame = targetLayout.lyricsFrame
        case .library: targetLocalFrame = targetLayout.libraryFrame
        }
        let targetScreenOrigin = CGPoint(
            x: targetLayout.hostFrame.minX + targetLocalFrame.minX,
            y: targetLayout.hostFrame.minY + targetLocalFrame.minY
        )

        if MotionCoordinator.shared.isReduceMotionEnabled || hypot(targetScreenOrigin.x - droppedOrigin.x, targetScreenOrigin.y - droppedOrigin.y) < 1.0 {
            relayoutStage()
            return
        }

        // M12: 180–240ms spring settle from dropped origin to snapped position
        cancelSnapAnimation()
        let key = TransitionKey(owner: stageOwnerID, channel: "snap")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .stageGeometry) { [weak self] in
            self?.stopSnapDriver()
        }
        snapTicket = ticket

        var elapsed: TimeInterval = 0
        let total = MotionTokens.Duration.dockSnap
        let startOrigin = droppedOrigin
        snapDriverSubID = MotionCoordinator.shared.displayDriver.start { [weak self] dt, _ in
            guard let self, MotionCoordinator.shared.isCurrent(ticket) else { return false }
            elapsed += dt
            let raw = min(1.0, elapsed / max(0.01, total))
            let t = CGFloat(1.0 - pow(1.0 - raw, 3.0))

            let curOrigin = CGPoint(
                x: startOrigin.x + (targetScreenOrigin.x - startOrigin.x) * t,
                y: startOrigin.y + (targetScreenOrigin.y - startOrigin.y) * t
            )
            self.activeSnapModule = kind
            self.liveSnapScreenOrigin = curOrigin
            self.relayoutStage()

            if raw >= 1.0 {
                self.activeSnapModule = nil
                if MotionCoordinator.shared.complete(ticket) {
                    self.snapTicket = nil
                    self.snapDriverSubID = nil
                    self.relayoutStage()
                }
                return false
            }
            return true
        }
    }

    private func resnapModuleIfNeeded(_ kind: ModuleKind) {
        let cur = screenRect(for: kind)
        snapDroppedModule(kind, droppedOrigin: cur.origin)
    }

    private func chooseAdaptiveLibraryPlacementForMiniMode() {
        let s = GlassInteractionCoordinator.shared.uiScale
        let (playerSize, _, libSize) = currentModuleSizes(scale: s)
        let vf = (hostWindow.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pRect = NSRect(origin: playerScreenOrigin, size: playerSize)
        libraryPlacement = StageLayoutEngine.adaptiveLibraryPlacementForMiniMode(
            playerRect: pRect,
            librarySize: libSize,
            visibleFrame: vf
        )
    }

    private func currentModuleSizes(scale s: CGFloat) -> (player: NSSize, lyrics: NSSize, library: NSSize) {
        let playerSize = playerCtrl.preferredPlayerSize(for: s)
        let lyricsSize = lyricsView.preferredSize(for: s)
        var librarySize = libraryCtrl.preferredSize(for: s)
        librarySize.width = playerSize.width
        return (playerSize, lyricsSize, librarySize)
    }

    private func computeTargetLayout(scale s: CGFloat) -> StageLayoutOutput {
        let showVisualizer = isVisualizerVisible && !playerCtrl.isMiniMode
        lyricsView.isCompactHeightMode = showVisualizer
        let (playerSize, lyricsSize, librarySize) = currentModuleSizes(scale: s)
        let visualizerSize = visualizerView.preferredSize(for: s)
        let dragVisualizerOrigin = (activeDragModule == .visualizer)
            ? liveDragScreenOrigin
            : (activeSnapModule == .visualizer ? liveSnapScreenOrigin : nil)
        let dragLyricsOrigin = (activeDragModule == .lyrics)
            ? liveDragScreenOrigin
            : (activeSnapModule == .lyrics ? liveSnapScreenOrigin : nil)
        let dragLibraryOrigin = (activeDragModule == .library)
            ? liveDragScreenOrigin
            : (activeSnapModule == .library ? liveSnapScreenOrigin : nil)
        let input = StageLayoutInput(
            uiScale: s,
            playerScreenOrigin: playerScreenOrigin,
            playerSize: playerSize,
            lyricsSize: lyricsSize,
            librarySize: librarySize,
            isMiniMode: playerCtrl.isMiniMode,
            isLyricsVisible: isLyricsVisible,
            isLibraryVisible: isLibraryVisible,
            lyricsPlacement: lyricsPlacement,
            libraryPlacement: libraryPlacement,
            customLyricsAnchor: activeLyricsAnchor1x?.scaled(by: s),
            customLibraryOffset: customLibraryOffset,
            activeDragLyricsOrigin: dragLyricsOrigin,
            activeDragLibraryOrigin: dragLibraryOrigin,
            visualizerSize: visualizerSize,
            isVisualizerVisible: showVisualizer,
            visualizerPlacement: visualizerPlacement,
            customVisualizerOffset: customVisualizerOffset,
            activeDragVisualizerOrigin: dragVisualizerOrigin
        )
        return StageLayoutEngine.solve(input)
    }

    private func currentPresentationLayout(scale s: CGFloat) -> StageLayoutOutput {
        if stageTicket != nil {
            let includeVisualizer = ((isVisualizerVisible && !playerCtrl.isMiniMode) || liveVisualizerRevealProgress > 0.005) && liveVisualizerScreenRect != .zero
            let includeLyrics = (isLyricsVisible || liveLyricsRevealProgress > 0.005) && liveLyricsScreenRect != .zero
            let includeLibrary = (isLibraryVisible || liveLibraryRevealProgress > 0.005) && liveLibraryScreenRect != .zero
            let host = livePlayerScreenRect
                .union(includeVisualizer ? liveVisualizerScreenRect : livePlayerScreenRect)
                .union(includeLyrics ? liveLyricsScreenRect : livePlayerScreenRect)
                .union(includeLibrary ? liveLibraryScreenRect : livePlayerScreenRect)
            let pLocal = livePlayerScreenRect.offsetBy(dx: -host.minX, dy: -host.minY)
            let vLocal = includeVisualizer ? liveVisualizerScreenRect.offsetBy(dx: -host.minX, dy: -host.minY) : .zero
            let lLocal = includeLyrics ? liveLyricsScreenRect.offsetBy(dx: -host.minX, dy: -host.minY) : .zero
            let libLocal = includeLibrary ? liveLibraryScreenRect.offsetBy(dx: -host.minX, dy: -host.minY) : .zero
            var hits: [CGRect] = [pLocal]
            if vLocal != .zero { hits.append(vLocal) }
            if lLocal != .zero { hits.append(lLocal) }
            if libLocal != .zero { hits.append(libLocal) }
            return StageLayoutOutput(
                hostFrame: host,
                playerFrame: pLocal,
                lyricsFrame: lLocal,
                libraryFrame: libLocal,
                interactiveHitFrames: hits,
                visualizerFrame: vLocal
            )
        }
        let pLocal = playerCtrl.playerSlotView.frame
        if pLocal.width > 1.0 && pLocal.height > 1.0 {
            let host = hostWindow.frame
            let vLocal = (isVisualizerVisible && !playerCtrl.isMiniMode && !visualizerView.isHidden && visualizerView.frame.width > 1.0) ? visualizerView.frame : .zero
            let lLocal = (isLyricsVisible && !lyricsView.isHidden && lyricsView.frame.width > 1.0) ? lyricsView.frame : .zero
            let libLocal = (isLibraryVisible && !libraryCtrl.moduleView.isHidden && libraryCtrl.moduleView.frame.width > 1.0) ? libraryCtrl.moduleView.frame : .zero
            var hits: [CGRect] = [pLocal]
            if vLocal != .zero { hits.append(vLocal) }
            if lLocal != .zero { hits.append(lLocal) }
            if libLocal != .zero { hits.append(libLocal) }
            return StageLayoutOutput(
                hostFrame: host,
                playerFrame: pLocal,
                lyricsFrame: lLocal,
                libraryFrame: libLocal,
                interactiveHitFrames: hits,
                visualizerFrame: vLocal
            )
        }
        return computeTargetLayout(scale: s)
    }

    public func currentStageLayoutSnapshot() -> StageLayoutOutput {
        let s = GlassInteractionCoordinator.shared.uiScale
        return currentPresentationLayout(scale: s)
    }

    /// Recomputes module frames relative to `playerScreenOrigin` and resizes `hostWindow`
    /// while keeping the player module pinned at `playerScreenOrigin`.
    public func relayoutStage() {
        let s = GlassInteractionCoordinator.shared.uiScale
        let output = computeTargetLayout(scale: s)
        commitFinalLayout(output, targetMini: playerCtrl.isMiniMode)
    }

    private func commitFinalLayout(
        _ output: StageLayoutOutput,
        targetMini: Bool,
        overrideLyricsScreenRect: CGRect? = nil
    ) {
        let s = GlassInteractionCoordinator.shared.uiScale
        let capH = OriginalDesignTokens.BaseMetrics.glassCapHeight * s
        let showVisualizer = isVisualizerVisible && !targetMini
        lyricsView.isCompactHeightMode = showVisualizer

        let resolvedOutput: StageLayoutOutput
        if let overrideRect = overrideLyricsScreenRect, isLyricsVisible {
            let finalHost = output.hostFrame.union(overrideRect)
            let dx = output.hostFrame.minX - finalHost.minX
            let dy = output.hostFrame.minY - finalHost.minY
            let pFrame = output.playerFrame.offsetBy(dx: dx, dy: dy)
            let vFrame = showVisualizer ? output.visualizerFrame.offsetBy(dx: dx, dy: dy) : .zero
            let lFrame = overrideRect.offsetBy(dx: -finalHost.minX, dy: -finalHost.minY)
            let libFrame = isLibraryVisible ? output.libraryFrame.offsetBy(dx: dx, dy: dy) : .zero
            var hits: [CGRect] = [pFrame, lFrame]
            if showVisualizer { hits.append(vFrame) }
            if isLibraryVisible { hits.append(libFrame) }
            resolvedOutput = StageLayoutOutput(
                hostFrame: finalHost,
                playerFrame: pFrame,
                lyricsFrame: lFrame,
                libraryFrame: libFrame,
                interactiveHitFrames: hits,
                visualizerFrame: vFrame
            )
        } else {
            resolvedOutput = output
        }

        isAdjustingFrame = true
        let prevHostSize = hostWindow.frame.size
        if hostWindow.frame != resolvedOutput.hostFrame {
            hostWindow.setFrame(resolvedOutput.hostFrame, display: false, animate: false)
        }
        stageRootView.frame = NSRect(origin: .zero, size: resolvedOutput.hostFrame.size)
        stageRootView.interactiveHitFrames = resolvedOutput.interactiveHitFrames

        playerCtrl.finalizeMorphState(isMini: targetMini, slotFrame: resolvedOutput.playerFrame)
        let edgeW: CGFloat = 6.0
        leftWidthResizeHandle.isHidden = !targetMini
        rightWidthResizeHandle.isHidden = !targetMini
        leftWidthResizeHandle.frame = NSRect(x: 0, y: 0, width: edgeW, height: resolvedOutput.playerFrame.height)
        rightWidthResizeHandle.frame = NSRect(x: max(0, resolvedOutput.playerFrame.width - edgeW), y: 0, width: edgeW, height: resolvedOutput.playerFrame.height)

        let wasVisualizerHidden = visualizerView.isHidden
        visualizerView.isHidden = !showVisualizer
        visualizerView.layer?.mask = nil
        visualizerView.contentContainerView.alphaValue = 1.0
        if showVisualizer {
            let sizeChanged = visualizerView.frame.size != resolvedOutput.visualizerFrame.size
            visualizerView.frame = resolvedOutput.visualizerFrame
            if sizeChanged || wasVisualizerHidden {
                visualizerView.needsLayout = true
            }
            Self.applyModuleShadow(to: visualizerView, bounds: NSRect(origin: .zero, size: resolvedOutput.visualizerFrame.size), cornerRadius: OriginalDesignTokens.BaseMetrics.glassCornerRadius * s)
            visualizerDragHandle.frame = NSRect(x: 0, y: resolvedOutput.visualizerFrame.height - capH, width: resolvedOutput.visualizerFrame.width, height: capH)
            let isDockedBelowPlayer = abs(resolvedOutput.visualizerFrame.minX - resolvedOutput.playerFrame.minX) <= 2.0
                && abs(resolvedOutput.visualizerFrame.maxY - resolvedOutput.playerFrame.minY) <= 2.0
            visualizerView.updateContinuousCoverContext(
                isDockedBelowPlayer: isDockedBelowPlayer,
                playerHeight: resolvedOutput.playerFrame.height
            )
        }

        let wasLyricsHidden = lyricsView.isHidden
        lyricsView.isHidden = !isLyricsVisible
        lyricsView.layer?.mask = nil
        lyricsView.setTransitionPresentationMode(mini: nil, pauseMarquee: false)
        lyricsView.contentContainerView.alphaValue = 1.0
        if isLyricsVisible {
            let sizeChanged = lyricsView.frame.size != resolvedOutput.lyricsFrame.size
            lyricsView.frame = resolvedOutput.lyricsFrame
            if sizeChanged || wasLyricsHidden {
                lyricsView.needsLayout = true
            }
            Self.applyModuleShadow(to: lyricsView, bounds: NSRect(origin: .zero, size: resolvedOutput.lyricsFrame.size), cornerRadius: OriginalDesignTokens.BaseMetrics.glassCornerRadius * s)
            lyricsDragHandle.frame = lyricsDragHandleFrame(for: resolvedOutput.lyricsFrame.size, capHeight: capH)
            let showLyricsResize = lyricsView.isMiniLyricsMode
            leftLyricsResizeHandle.isHidden = !showLyricsResize
            rightLyricsResizeHandle.isHidden = !showLyricsResize
            leftLyricsResizeHandle.frame = NSRect(x: 0, y: 0, width: edgeW, height: resolvedOutput.lyricsFrame.height)
            rightLyricsResizeHandle.frame = NSRect(x: max(0, resolvedOutput.lyricsFrame.width - edgeW), y: 0, width: edgeW, height: resolvedOutput.lyricsFrame.height)
        }

        let wasLibraryHidden = libraryCtrl.moduleView.isHidden
        libraryCtrl.moduleView.isHidden = !isLibraryVisible
        libraryCtrl.moduleView.layer?.mask = nil
        libraryCtrl.contentContainerView.alphaValue = 1.0
        if isLibraryVisible {
            let sizeChanged = libraryCtrl.moduleView.frame.size != resolvedOutput.libraryFrame.size
            libraryCtrl.moduleView.frame = resolvedOutput.libraryFrame
            if sizeChanged || wasLibraryHidden {
                libraryCtrl.moduleView.needsLayout = true
            }
            Self.applyModuleShadow(to: libraryCtrl.moduleView, bounds: NSRect(origin: .zero, size: resolvedOutput.libraryFrame.size), cornerRadius: OriginalDesignTokens.BaseMetrics.glassCornerRadius * s)
            libraryDragHandle.frame = NSRect(x: 0, y: resolvedOutput.libraryFrame.height - capH, width: resolvedOutput.libraryFrame.width, height: capH)
        }

        let pCorner = targetMini
            ? min(OriginalDesignTokens.BaseMetrics.miniBarStandardHeight * s * 0.5, OriginalDesignTokens.BaseMetrics.glassCornerRadius * s)
            : OriginalDesignTokens.BaseMetrics.glassCornerRadius * s
        Self.applyModuleShadow(to: playerCtrl.playerSlotView, bounds: NSRect(origin: .zero, size: resolvedOutput.playerFrame.size), cornerRadius: pCorner)

        livePlayerScreenRect = resolvedOutput.playerFrame.offsetBy(dx: resolvedOutput.hostFrame.minX, dy: resolvedOutput.hostFrame.minY)
        liveVisualizerScreenRect = showVisualizer ? resolvedOutput.visualizerFrame.offsetBy(dx: resolvedOutput.hostFrame.minX, dy: resolvedOutput.hostFrame.minY) : .zero
        liveLyricsScreenRect = isLyricsVisible ? resolvedOutput.lyricsFrame.offsetBy(dx: resolvedOutput.hostFrame.minX, dy: resolvedOutput.hostFrame.minY) : .zero
        liveLibraryScreenRect = isLibraryVisible ? resolvedOutput.libraryFrame.offsetBy(dx: resolvedOutput.hostFrame.minX, dy: resolvedOutput.hostFrame.minY) : .zero
        liveVisualizerRevealProgress = showVisualizer ? 1.0 : 0.0
        liveLyricsRevealProgress = isLyricsVisible ? 1.0 : 0.0
        liveLibraryRevealProgress = isLibraryVisible ? 1.0 : 0.0
        liveModeProgress = 1.0

        _ = prevHostSize
        hostWindow.refreshMenuStates()
        isAdjustingFrame = false
    }

    private func lyricsDragHandleFrame(for lyricsSize: NSSize, capHeight: CGFloat) -> NSRect {
        let h = lyricsView.isMiniLyricsMode ? lyricsSize.height : capHeight
        return NSRect(x: 0, y: lyricsSize.height - h, width: lyricsSize.width, height: h)
    }

    private static func applyModuleShadow(to view: NSView, bounds: CGRect, cornerRadius: CGFloat) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.28
        layer.shadowRadius = 9.0
        layer.shadowOffset = CGSize(width: 0, height: -3.0)
        layer.shadowPath = CGPath(roundedRect: bounds, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        CATransaction.commit()
    }

    // MARK: - Cancellation & Cleanup

    private func cancelStageGeometryAnimation() {
        MotionCoordinator.shared.cancel(key: TransitionKey(owner: stageOwnerID, channel: "geometry"))
        stopStageDriver()
        lyricsTransitionOverlay.hideOverlay()
        activeLyricsTransitionPhase = .none
        visualizerView.layer?.mask = nil
        visualizerView.clearScrollPresentation()
        lyricsView.layer?.mask = nil
        lyricsView.clearScrollPresentation()
        lyricsView.setTransitionPresentationMode(mini: nil, pauseMarquee: false)
        libraryCtrl.moduleView.clearScrollPresentation()
        visualizerView.contentContainerView.alphaValue = 1.0
        lyricsView.contentContainerView.alphaValue = 1.0
        libraryCtrl.contentContainerView.alphaValue = 1.0
    }

    private func stopStageDriver() {
        if let subID = stageDriverSubID {
            MotionCoordinator.shared.displayDriver.stop(id: subID)
            stageDriverSubID = nil
        }
        stageTicket = nil
    }

    private func cancelSnapAnimation() {
        MotionCoordinator.shared.cancel(key: TransitionKey(owner: stageOwnerID, channel: "snap"))
        stopSnapDriver()
        activeSnapModule = nil
    }

    private func stopSnapDriver() {
        if let subID = snapDriverSubID {
            MotionCoordinator.shared.displayDriver.stop(id: subID)
            snapDriverSubID = nil
        }
        snapTicket = nil
    }

    private func cancelAllStageAnimations() {
        cancelStageGeometryAnimation()
        cancelSnapAnimation()
    }

    // MARK: - Notifications

    private func saveAnchorOrigin() {
        UserDefaults.standard.set(true, forKey: Keys.hasAnchor)
        UserDefaults.standard.set(Double(playerScreenOrigin.x), forKey: Keys.anchorX)
        UserDefaults.standard.set(Double(playerScreenOrigin.y), forKey: Keys.anchorY)
    }

    private func saveLyricsRelativeOffset() {
        if let anchor = customMiniLyricsAnchor1x {
            UserDefaults.standard.set(true, forKey: Keys.hasLyricsAnchor)
            UserDefaults.standard.set(true, forKey: Keys.lyricsAnchorNormalized1x)
            UserDefaults.standard.set(anchor.horizontal.rawValue, forKey: Keys.lyricsAnchorH)
            UserDefaults.standard.set(anchor.vertical.rawValue, forKey: Keys.lyricsAnchorV)
            UserDefaults.standard.set(Double(anchor.dx), forKey: Keys.lyricsAnchorDX)
            UserDefaults.standard.set(Double(anchor.dy), forKey: Keys.lyricsAnchorDY)
        } else {
            UserDefaults.standard.set(false, forKey: Keys.hasLyricsAnchor)
        }
    }

    @objc private func handleWindowDidMove() {
        guard !isAdjustingFrame else { return }
        let slotOrigin = playerCtrl.playerSlotView.frame.origin
        playerScreenOrigin = NSPoint(
            x: hostWindow.frame.minX + slotOrigin.x,
            y: hostWindow.frame.minY + slotOrigin.y
        )
        saveAnchorOrigin()
    }

    @objc private func handleWindowDidDeminiaturize() {
        if suppressNextDeminiaturizeOpen {
            suppressNextDeminiaturizeOpen = false
            return
        }
        relayoutStage()
        playChoreographedStageOpen()
    }

    @objc private func handleScaleOrModeChange() {
        cancelAllStageAnimations()
        if !playerCtrl.isMiniMode {
            isVisualizerVisible = GlassInteractionCoordinator.shared.isVisualizerPanelVisible
            lyricsView.isCompactHeightMode = isVisualizerVisible
        }
        let s = GlassInteractionCoordinator.shared.uiScale
        let newSize = playerCtrl.preferredPlayerSize(for: s)
        playerScreenOrigin = StageLayoutEngine.anchoredOriginForHeightChange(
            currentOrigin: playerScreenOrigin,
            oldSize: NSSize(width: newSize.width, height: lastPlayerHeight),
            newSize: newSize,
            visibleFrames: Self.screenVisibleFrames()
        )
        lastPlayerHeight = newSize.height
        customVisualizerOffset = nil
        customLibraryOffset = nil
        relayoutStage()
        hostWindow.refreshMenuStates()
    }

    @objc private func handleScreenParametersChanged() {
        cancelAllStageAnimations()
        let s = GlassInteractionCoordinator.shared.uiScale
        let visibleFrames = Self.screenVisibleFrames()
        let playerSize = playerCtrl.preferredPlayerSize(for: s)
        // Anchor screen clamping to the main player window so auxiliary panels never pull it to another screen
        playerScreenOrigin = StageLayoutEngine.clampOrigin(
            playerScreenOrigin,
            size: playerSize,
            visibleFrames: visibleFrames
        )
        RenderCache.shared.invalidateAll()
        relayoutStage()
    }

    @objc private func handleAccessibilityChanged() {
        if MotionCoordinator.shared.isReduceMotionEnabled && isStageTransitioning {
            cancelAllStageAnimations()
            relayoutStage()
        }
    }

    // MARK: - Geometry Helpers

    private static func screenVisibleFrames() -> [CGRect] {
        let screens = NSScreen.screens.map(\.visibleFrame)
        if !screens.isEmpty { return screens }
        return [NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)]
    }

    private static func lerpRect(_ a: CGRect, _ b: CGRect, t: CGFloat) -> CGRect {
        CGRect(
            x: a.minX + (b.minX - a.minX) * t,
            y: a.minY + (b.minY - a.minY) * t,
            width: a.width + (b.width - a.width) * t,
            height: a.height + (b.height - a.height) * t
        )
    }

    /// Shared 2-phase glass-bar scroll geometry for Lyrics & Library panels.
    /// - Lyrics (`.bottom`): Phase 1 slides the 2 joined glass bars down from Main's bottom edge; Phase 2 moves the bottom bar down to unroll the panel.
    /// - Library (`.right`): Phase 1 slides the 2 joined glass bars left-to-right out of Main's right edge; Phase 2 moves the bottom bar down to unroll the panel.
    /// Collapse is the exact reverse (`progress: 1 -> 0`).
    /// Returns the currently exposed screen-aligned frame in host coordinates.
    private static func applyScrollRevealStep(
        kind: ModuleKind,
        moduleView: NSView,
        contentAlphaView: NSView,
        dragHandle: NSView,
        applyScroll: (NSRect, NSRect, CGFloat, NSRect) -> Void,
        localFullFrame: NSRect,
        localPlayerFrame: NSRect,
        placement: Placement,
        progress rawP: CGFloat,
        uiScale s: CGFloat
    ) -> NSRect {
        let p = min(max(rawP, 0.0), 1.0)
        let w = localFullFrame.width
        let h = localFullFrame.height
        let capH = OriginalDesignTokens.BaseMetrics.glassCapHeight * s
        let collapsedH = min(h, capH * 2.0)
        let split: CGFloat = 0.36

        let easeInOut: (CGFloat) -> CGFloat = { t in
            let c = min(max(t, 0.0), 1.0)
            return c < 0.5 ? (4.0 * c * c * c) : (1.0 - pow(-2.0 * c + 2.0, 3.0) * 0.5)
        }

        if p <= split {
            let q1 = easeInOut(p / split)
            contentAlphaView.alphaValue = 0.0
            moduleView.isHidden = (p <= 0.002)

            switch (kind, placement) {
            case (.library, .right):
                // Phase 1: collapsed 2-bar header slides left-to-right out from behind Main Player
                let offsetX = w * (1.0 - q1)
                let curX = (localPlayerFrame.maxX - w) + (localFullFrame.minX - (localPlayerFrame.maxX - w)) * q1
                moduleView.frame = NSRect(x: curX, y: localFullFrame.minY, width: w, height: h)
                let topBar = NSRect(x: 0, y: h - capH, width: w, height: capH)
                let botBar = NSRect(x: 0, y: h - collapsedH, width: w, height: capH)
                let visibleW = max(1.0, w - offsetX)
                let outerClip = NSRect(x: offsetX, y: h - collapsedH, width: visibleW, height: collapsedH)
                applyScroll(topBar, botBar, max(0.05, q1), outerClip)
                dragHandle.frame = topBar
                return outerClip.offsetBy(dx: moduleView.frame.minX, dy: moduleView.frame.minY)

            case (.library, .left):
                // Mirror for left placement: slide right-to-left out of Main's left edge
                let curX = localPlayerFrame.minX - w * q1
                moduleView.frame = NSRect(x: curX, y: localFullFrame.minY, width: w, height: h)
                let topBar = NSRect(x: 0, y: h - capH, width: w, height: capH)
                let botBar = NSRect(x: 0, y: h - collapsedH, width: w, height: capH)
                let visibleW = max(1.0, w * q1)
                let outerClip = NSRect(x: 0, y: h - collapsedH, width: visibleW, height: collapsedH)
                applyScroll(topBar, botBar, max(0.05, q1), outerClip)
                dragHandle.frame = topBar
                return outerClip.offsetBy(dx: moduleView.frame.minX, dy: moduleView.frame.minY)

            case (_, .top):
                // Emerge upward out of Main's top edge
                let offsetY = collapsedH * (1.0 - q1)
                moduleView.frame = NSRect(x: localFullFrame.minX, y: localFullFrame.minY - offsetY, width: w, height: h)
                let topBar = NSRect(x: 0, y: collapsedH - capH, width: w, height: capH)
                let botBar = NSRect(x: 0, y: 0, width: w, height: capH)
                let visibleH = max(1.0, collapsedH * q1)
                let outerClip = NSRect(x: 0, y: offsetY, width: w, height: visibleH)
                applyScroll(topBar, botBar, max(0.05, q1), outerClip)
                dragHandle.frame = topBar
                return outerClip.offsetBy(dx: moduleView.frame.minX, dy: moduleView.frame.minY)

            default:
                // Canonical Lyrics `.bottom` (or fallback): two glass bars slide top-to-bottom out of Main's bottom edge
                let offsetY = collapsedH * (1.0 - q1)
                moduleView.frame = NSRect(x: localFullFrame.minX, y: localFullFrame.minY + offsetY, width: w, height: h)
                let topBar = NSRect(x: 0, y: h - capH, width: w, height: capH)
                let botBar = NSRect(x: 0, y: h - collapsedH, width: w, height: capH)
                let visibleH = max(1.0, collapsedH * q1)
                let outerClip = NSRect(x: 0, y: h - collapsedH, width: w, height: visibleH)
                applyScroll(topBar, botBar, max(0.05, q1), outerClip)
                dragHandle.frame = topBar
                return outerClip.offsetBy(dx: moduleView.frame.minX, dy: moduleView.frame.minY)
            }
        } else {
            // Phase 2 (0.36 .. 1.00): Top bar is anchored, bottom bar sweeps downward from top to bottom (mirror for `.top`)
            let q2 = easeInOut((p - split) / (1.0 - split))
            moduleView.isHidden = false
            moduleView.frame = localFullFrame

            if placement == .top {
                let botBar = NSRect(x: 0, y: 0, width: w, height: capH)
                let topY = (collapsedH - capH) + ((h - capH) - (collapsedH - capH)) * q2
                let topBar = NSRect(x: 0, y: topY, width: w, height: capH)
                let outerClip = NSRect(x: 0, y: 0, width: w, height: topY + capH)
                applyScroll(topBar, botBar, 1.0, outerClip)
                dragHandle.frame = topBar
                contentAlphaView.alphaValue = q2 <= 0.20 ? 0.0 : min(1.0, (q2 - 0.20) / 0.72)
                return outerClip.offsetBy(dx: localFullFrame.minX, dy: localFullFrame.minY)
            } else {
                let topBar = NSRect(x: 0, y: h - capH, width: w, height: capH)
                let botY = (h - collapsedH) * (1.0 - q2)
                let botBar = NSRect(x: 0, y: botY, width: w, height: capH)
                let outerClip = NSRect(x: 0, y: botY, width: w, height: h - botY)
                applyScroll(topBar, botBar, 1.0, outerClip)
                dragHandle.frame = topBar
                contentAlphaView.alphaValue = q2 <= 0.20 ? 0.0 : min(1.0, (q2 - 0.20) / 0.72)
                return outerClip.offsetBy(dx: localFullFrame.minX, dy: localFullFrame.minY)
            }
        }
    }
}
