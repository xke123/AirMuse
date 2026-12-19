import AppKit
import Domain
import Playback
import DesignSystem
import Infrastructure

// MARK: - Drag Pasteboard Type

private extension NSPasteboard.PasteboardType {
    static let mLogQueueEntryIDs = NSPasteboard.PasteboardType("com.mlog.queue.entryIDs")
}

// MARK: - QueueTableView

private final class QueueTableView: NSTableView {
    var onDeleteKey: (() -> Void)?
    var onEscapeKey: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { // Backspace or Forward Delete
            if selectedRowIndexes.count > 0 {
                onDeleteKey?()
                return
            }
        } else if event.keyCode == 53 { // Escape
            onEscapeKey?()
            return
        }
        super.keyDown(with: event)
    }
}

// MARK: - QueueEntryCellView

private final class QueueEntryCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("QueueEntryCellView")

    private let artView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let artistLabel = NSTextField(labelWithString: "")
    private var currentEntryID: UUID?
    private var artworkTask: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        artworkTask?.cancel()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        artworkTask?.cancel()
        artworkTask = nil
        currentEntryID = nil
        artView.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)
    }

    private func setupViews() {
        wantsLayer = true
        artView.wantsLayer = true
        artView.layer?.cornerRadius = 4
        artView.layer?.masksToBounds = true
        artView.imageScaling = .scaleProportionallyUpOrDown
        artView.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)
        addSubview(artView)

        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.cell?.truncatesLastVisibleLine = true
        addSubview(titleLabel)

        artistLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        artistLabel.textColor = .secondaryLabelColor
        artistLabel.lineBreakMode = .byTruncatingTail
        artistLabel.cell?.truncatesLastVisibleLine = true
        addSubview(artistLabel)
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let w = bounds.width
        let artSize: CGFloat = 28
        artView.frame = NSRect(x: 6, y: (h - artSize) * 0.5, width: artSize, height: artSize)
        let textX: CGFloat = 40
        let textW = max(20, w - textX - 8)
        titleLabel.frame = NSRect(x: textX, y: h * 0.5, width: textW, height: 15)
        artistLabel.frame = NSRect(x: textX, y: h * 0.5 - 14, width: textW, height: 13)
    }

    func configure(with entry: QueueEntry) {
        currentEntryID = entry.id
        titleLabel.stringValue = entry.track.title
        artistLabel.stringValue = entry.track.artistName
        toolTip = "\(entry.track.title) — \(entry.track.artistName)\n来源: \(entry.origin.displayTitle)"

        artworkTask?.cancel()
        if let url = entry.track.artworkURL {
            let expectedID = entry.id
            artworkTask = Task { [weak self] in
                if let img = await ImageCacheV2.shared.image(for: url, targetPixelSize: 64),
                   !Task.isCancelled,
                   self?.currentEntryID == expectedID {
                    self?.artView.image = img
                }
            }
        } else {
            artView.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: entry.track.title)
        }
    }
}

@MainActor
private final class FlippedDockContentView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - QueueAdditionVisualKind

/// Visual animation motif distinguishing what kind of media resource was added to the queue.
public enum QueueAdditionVisualKind: Sendable, Equatable {
    case song
    case multiSongs(count: Int)
    case album
    case playlist
    case station
}

// MARK: - DockInteractionMode

public enum DockInteractionMode: Sendable, Equatable {
    case collapsed
    case originOpen
    case queueOpen
}

// MARK: - LiquidFusionQueueDockView

/// Bottom-right Liquid Fusion Dock dual-glass control:
/// 1. Origin Capsule (`originGlassView` sibling inside `glassContainer`) + pure-navigation menu
/// 2. Adaptive Queue / Remote Station Capsule & expandable panel (`morphGlassView`)
@MainActor
public final class LiquidFusionQueueDockView: NSView, NSTableViewDataSource, NSTableViewDelegate {

    // MARK: - Public Callbacks & State

    public var onNavigateToOrigin: ((PlaybackOrigin) -> Void)?
    public var onOriginNavigateAction: ((MediaAction, QueueEntry) -> Void)?
    public var onResolveTrackRelationships: ((MusicTrack) async -> MusicTrack?)?
    public var currentDetailIdentityProvider: (() -> MediaDetailIdentity?)?
    public var onQueueMediaAction: ((MediaAction) -> Void)?
    public var queueContextBuilder: ((MediaResourceReference, [UUID]) -> MediaActionContext)?
    public var onReportError: ((String) -> Void)?
    public var onRetryPagination: (() -> Void)?
    public private(set) var interactionMode: DockInteractionMode = .collapsed
    public private(set) var isExpanded: Bool = false

    private let coordinator: PlaybackCoordinatorV2
    private var snapshot: QueueSnapshot = .empty
    private var displayedEntries: [QueueEntry] = []
    private var streamTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var transientFeedbackMessage: String?
    private var localClickMonitor: Any?
    private var mouseUpSwallowMonitor: Any?
    private let motionOwnerID = "QueueDock-\(UUID().uuidString)"
    private var isAnimatingMorph: Bool = false
    private var isCollapsedHovered: Bool = false
    private var isOriginHovered: Bool = false
    private var collapsedTrackingArea: NSTrackingArea?
    private var originTrackingArea: NSTrackingArea?
    private var lastObservedQueueCount: Int = 0
    private var hasObservedInitialSnapshot: Bool = false
    private var lastExplicitAnimationAt: CFTimeInterval = 0
    private var lastDisplayedOriginSignature: String?
    private var originAnimationGeneration: UInt64 = 0
    private var originPopoverController: MediaPlayMenuPopoverController?
    private var originResolveTask: Task<Void, Never>?
    private var resolvedTrackCache: [String: MusicTrack] = [:]
    private var activeOriginMenuEntryID: UUID?
    private var activeOriginMenuTrackKey: String?
    private var frozenOriginMenuEntry: QueueEntry?

    // MARK: - Native Glass Hierarchy

    private let glassContainer = NSGlassEffectContainerView(frame: .zero)
    private let originGlassView = NSGlassEffectView(frame: .zero)
    private let originOverlayView = NSView(frame: .zero)
    private let originFallbackView = NSView(frame: .zero)
    private let originIconView = NSImageView(frame: .zero)
    private let originLabel = NSTextField(labelWithString: "")
    private let originButton = NSButton(frame: .zero)

    private let morphGlassView = NSGlassEffectView(frame: .zero)
    private let glassContentView = NSView(frame: .zero)
    private let reduceTransparencyFallbackView = NSView(frame: .zero)

    // Floating Toast Pill (appears above the queue button)
    private let toastGlassView = NSGlassEffectView(frame: .zero)
    private let toastContentView = NSView(frame: .zero)
    private let toastFallbackView = NSView(frame: .zero)
    private let toastLabel = NSTextField(labelWithString: "")

    // Collapsed trigger (embedded cleanly on bottom glass bar at rest; glass activates on hover/expand)
    private let collapsedOverlayView = NSView(frame: .zero)
    private let toggleIconView = NSImageView(frame: .zero)
    private let countLabel = NSTextField(labelWithString: "")
    private let toggleButton = NSButton(frame: .zero)

    // Expanded content container (inside morphGlassView.contentView)
    private let expandedContentView = FlippedDockContentView(frame: .zero)
    private let toolbarView = NSView(frame: .zero)
    private let clearButton = NSButton(frame: .zero)
    private let undoButton = NSButton(frame: .zero)
    private let shuffleButton = NSButton(frame: .zero)
    private let repeatOneButton = NSButton(frame: .zero)
    private let repeatAllButton = NSButton(frame: .zero)
    private let statusLabel = NSTextField(labelWithString: "")
    private let retryButton = NSButton(frame: .zero)
    private let scrollView = NSScrollView(frame: .zero)
    private let tableView = QueueTableView(frame: .zero)
    private let emptyStateLabel = NSTextField(labelWithString: "待播队列为空")
    private let remoteStationTitleLabel = NSTextField(labelWithString: "")
    private let remoteStationTrackLabel = NSTextField(labelWithString: "")
    private let remoteStationArtistLabel = NSTextField(labelWithString: "")
    private let remotePlayPauseButton = NSButton(frame: .zero)
    private let remoteNextButton = NSButton(frame: .zero)

    // Metrics (PO_UI.md)
    private let buttonSize: CGFloat = 24
    private let originMaxWidth: CGFloat = 400
    private let capsuleSpacing: CGFloat = 4
    private let cornerMargin: CGFloat = 10
    public var bottomBarHeight: CGFloat = 30 {
        didSet {
            guard oldValue != bottomBarHeight else { return }
            applyCollapsedCapsuleTypography()
            needsLayout = true
        }
    }

    private var capsuleHeight: CGFloat {
        min(buttonSize, max(14, floor(bottomBarHeight - 1)))
    }

    private var collapsedY: CGFloat {
        max(0, (bottomBarHeight - capsuleHeight) * 0.5)
    }

    private var collapsedIconSize: CGFloat {
        min(14, max(10, floor(capsuleHeight - 4)))
    }

    private var originFontSize: CGFloat {
        min(11, max(9.5, round((capsuleHeight * 0.62) * 2) / 2))
    }

    private var countFontSize: CGFloat {
        min(10.5, max(9.0, round((capsuleHeight * 0.58) * 2) / 2))
    }

    internal var originCapsuleFrameForTesting: NSRect { originOverlayView.frame }
    internal var isOriginCapsuleHiddenForTesting: Bool { originOverlayView.isHidden }
    internal var originLabelFrameInDockForTesting: NSRect { originOverlayView.convert(originLabel.frame, to: self) }
    internal var originIconFrameInDockForTesting: NSRect { originOverlayView.convert(originIconView.frame, to: self) }
    internal var isOriginLabelHiddenForTesting: Bool { originLabel.isHidden }
    internal var queueCapsuleFrameForTesting: NSRect { collapsedOverlayView.frame }
    internal var queueIconFrameInDockForTesting: NSRect { collapsedOverlayView.convert(toggleIconView.frame, to: self) }
    internal var queueCountFrameInDockForTesting: NSRect { collapsedOverlayView.convert(countLabel.frame, to: self) }
    internal var isQueueCountHiddenForTesting: Bool { countLabel.isHidden }
    internal var originLabelIntrinsicWidthForTesting: CGFloat { ceil(originLabel.intrinsicContentSize.width) }
    internal var queueCountIntrinsicWidthForTesting: CGFloat { ceil(countLabel.intrinsicContentSize.width) }
    internal var toastGlassFrameForTesting: NSRect { toastGlassView.frame }
    internal var toastLabelFrameInToastForTesting: NSRect { toastLabel.frame }

    public init(coordinator: PlaybackCoordinatorV2) {
        self.coordinator = coordinator
        super.init(frame: .zero)
        setupUI()
        startObservingQueue()
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        streamTask?.cancel()
        feedbackTask?.cancel()
        if let monitor = localClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let upMonitor = mouseUpSwallowMonitor {
            NSEvent.removeMonitor(upMonitor)
        }
        if let tracking = originTrackingArea {
            originOverlayView.removeTrackingArea(tracking)
        }
        originResolveTask?.cancel()
        originPopoverController?.dismiss(returnFocus: false)
        MotionCoordinator.shared.cancelAll(owner: motionOwnerID)
    }

    // MARK: - Hit Testing

    /// Intercepts clicks on the origin or queue capsule independently when collapsed,
    /// and absorbs all clicks inside the panel when expanded so outside clicks only dismiss.
    public override func hitTest(_ point: NSPoint) -> NSView? {
        let localPt = convert(point, from: superview)
        if isExpanded {
            if morphGlassView.frame.contains(localPt) {
                return super.hitTest(point) ?? expandedContentView
            }
            return bounds.contains(localPt) ? self : nil
        } else {
            if !originOverlayView.isHidden && originOverlayView.frame.contains(localPt) {
                return originButton
            }
            guard collapsedOverlayView.frame.contains(localPt) else {
                return nil
            }
            return toggleButton
        }
    }

    public override func mouseDown(with event: NSEvent) {
        if isExpanded {
            let pt = convert(event.locationInWindow, from: nil)
            if !morphGlassView.frame.contains(pt) {
                setExpanded(false)
                return
            }
        }
        super.mouseDown(with: event)
    }

    public override func rightMouseDown(with event: NSEvent) {
        if isExpanded {
            let pt = convert(event.locationInWindow, from: nil)
            if !morphGlassView.frame.contains(pt) {
                setExpanded(false)
                return
            }
        }
        super.rightMouseDown(with: event)
    }

    // MARK: - Setup

    private func setupUI() {
        wantsLayer = true

        glassContainer.spacing = capsuleSpacing
        addSubview(glassContainer)

        // Sibling 1: Origin Capsule (`NSGlassEffectView` inside `NSGlassEffectContainerView`, visible on hover/open)
        originGlassView.style = .clear
        originGlassView.cornerRadius = buttonSize * 0.5
        originGlassView.isHidden = true
        originGlassView.contentView = originFallbackView
        glassContainer.addSubview(originGlassView)

        originFallbackView.wantsLayer = true
        originFallbackView.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.92).cgColor
        originFallbackView.layer?.cornerRadius = buttonSize * 0.5
        originFallbackView.layer?.borderWidth = 0.5
        originFallbackView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.16).cgColor
        originFallbackView.isHidden = true

        originOverlayView.wantsLayer = true
        originOverlayView.isHidden = true
        addSubview(originOverlayView)

        originIconView.imageScaling = .scaleProportionallyDown
        originIconView.contentTintColor = .secondaryLabelColor
        originOverlayView.addSubview(originIconView)

        originLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        originLabel.textColor = .labelColor
        originLabel.alignment = .left
        originLabel.lineBreakMode = .byTruncatingTail
        originLabel.maximumNumberOfLines = 1
        originLabel.cell?.usesSingleLineMode = true
        originLabel.cell?.truncatesLastVisibleLine = true
        originLabel.isBezeled = false
        originLabel.drawsBackground = false
        originLabel.isEditable = false
        originLabel.isSelectable = false
        originOverlayView.addSubview(originLabel)

        originButton.isBordered = false
        originButton.bezelStyle = .regularSquare
        originButton.focusRingType = .none
        originButton.title = ""
        originButton.image = nil
        originButton.setAccessibilityLabel("当前播放来源")
        originButton.target = self
        originButton.action = #selector(originCapsuleClicked)
        originOverlayView.addSubview(originButton)

        // Sibling 2: Morphing Queue / Radio Capsule (`NSGlassEffectView` inside `NSGlassEffectContainerView`)
        morphGlassView.style = .clear
        morphGlassView.cornerRadius = buttonSize * 0.5
        morphGlassView.isHidden = true
        glassContentView.wantsLayer = true
        morphGlassView.contentView = glassContentView
        glassContainer.addSubview(morphGlassView)

        reduceTransparencyFallbackView.wantsLayer = true
        reduceTransparencyFallbackView.layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.96).cgColor
        reduceTransparencyFallbackView.layer?.cornerRadius = buttonSize * 0.5
        reduceTransparencyFallbackView.layer?.borderWidth = 0.5
        reduceTransparencyFallbackView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.16).cgColor
        reduceTransparencyFallbackView.isHidden = true
        glassContentView.addSubview(reduceTransparencyFallbackView)

        // Collapsed trigger (`music.note.list` + queue count + full-capsule hit button) embedded on bottom glass bar
        collapsedOverlayView.wantsLayer = true
        addSubview(collapsedOverlayView)

        let symCfg = NSImage.SymbolConfiguration(pointSize: 12.0, weight: .semibold)
        toggleIconView.image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: "播放队列")?.withSymbolConfiguration(symCfg)
        toggleIconView.contentTintColor = .labelColor
        collapsedOverlayView.addSubview(toggleIconView)

        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        countLabel.textColor = .labelColor
        countLabel.alignment = .center
        countLabel.maximumNumberOfLines = 1
        countLabel.cell?.usesSingleLineMode = true
        countLabel.cell?.truncatesLastVisibleLine = true
        countLabel.isHidden = true
        countLabel.isBezeled = false
        countLabel.drawsBackground = false
        countLabel.isEditable = false
        countLabel.isSelectable = false
        collapsedOverlayView.addSubview(countLabel)

        toggleButton.isBordered = false
        toggleButton.bezelStyle = .regularSquare
        toggleButton.focusRingType = .none
        toggleButton.title = ""
        toggleButton.image = nil
        toggleButton.toolTip = "播放队列"
        toggleButton.setAccessibilityLabel("播放队列")
        toggleButton.target = self
        toggleButton.action = #selector(toggleExpanded)
        collapsedOverlayView.addSubview(toggleButton)

        applyCollapsedCapsuleTypography()

        // Floating Toast Pill
        toastGlassView.style = .regular
        toastGlassView.cornerRadius = 13
        toastGlassView.isHidden = true
        toastGlassView.alphaValue = 0
        addSubview(toastGlassView)

        toastContentView.wantsLayer = true
        toastGlassView.contentView = toastContentView

        toastFallbackView.wantsLayer = true
        toastFallbackView.layer?.backgroundColor = NSColor(srgbRed: 28 / 255.0, green: 30 / 255.0, blue: 34 / 255.0, alpha: 0.94).cgColor
        toastFallbackView.layer?.cornerRadius = 13
        toastFallbackView.layer?.borderWidth = 0.5
        toastFallbackView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.16).cgColor
        toastFallbackView.isHidden = true
        toastContentView.addSubview(toastFallbackView)

        toastLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        toastLabel.textColor = NSColor(white: 0.96, alpha: 1.0)
        toastLabel.lineBreakMode = .byTruncatingTail
        toastLabel.alignment = .center
        toastLabel.maximumNumberOfLines = 1
        toastLabel.cell?.usesSingleLineMode = true
        toastLabel.cell?.truncatesLastVisibleLine = true
        toastLabel.isBezeled = false
        toastLabel.drawsBackground = false
        toastLabel.isEditable = false
        toastLabel.isSelectable = false
        toastContentView.addSubview(toastLabel)

        // Expanded content
        expandedContentView.wantsLayer = true
        expandedContentView.isHidden = true
        expandedContentView.alphaValue = 0
        glassContentView.addSubview(expandedContentView)

        setupToolbar()
        setupTableView()
        applyAccessibilityAndTransparencyStyle()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(accessibilityDidChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
    }

    private func setupToolbar() {
        expandedContentView.addSubview(toolbarView)

        configureToolbarButton(clearButton, symbol: "trash", tooltip: "清空待播队列", action: #selector(clearClicked))
        configureToolbarButton(undoButton, symbol: "arrow.uturn.backward", tooltip: "撤销", action: #selector(undoClicked))
        undoButton.isHidden = true

        configureToolbarButton(shuffleButton, symbol: "shuffle", tooltip: "随机播放", action: #selector(shuffleClicked))
        configureToolbarButton(repeatOneButton, symbol: "repeat.1", tooltip: "单曲循环", action: #selector(repeatOneClicked))
        configureToolbarButton(repeatAllButton, symbol: "repeat", tooltip: "列表循环", action: #selector(repeatAllClicked))

        toolbarView.addSubview(clearButton)
        toolbarView.addSubview(undoButton)
        toolbarView.addSubview(shuffleButton)
        toolbarView.addSubview(repeatOneButton)
        toolbarView.addSubview(repeatAllButton)

        statusLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        expandedContentView.addSubview(statusLabel)

        retryButton.title = "重试"
        retryButton.bezelStyle = .inline
        retryButton.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        retryButton.target = self
        retryButton.action = #selector(retryClicked)
        retryButton.isHidden = true
        expandedContentView.addSubview(retryButton)
    }

    private func configureToolbarButton(_ btn: NSButton, symbol: String, tooltip: String, action: Selector) {
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 6
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
    }

    private func setupTableView() {
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("QueueColumn"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 38
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.allowsMultipleSelection = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.doubleAction = #selector(tableDoubleClicked)
        tableView.target = self
        tableView.registerForDraggedTypes([.mLogQueueEntryIDs])
        tableView.setDraggingSourceOperationMask(.move, forLocal: true)
        tableView.onDeleteKey = { [weak self] in self?.removeSelectedEntries() }
        tableView.onEscapeKey = { [weak self] in self?.setExpanded(false) }

        let menu = NSMenu()
        menu.delegate = self
        tableView.menu = menu

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = tableView
        expandedContentView.addSubview(scrollView)

        emptyStateLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        emptyStateLabel.textColor = .secondaryLabelColor
        emptyStateLabel.alignment = .center
        expandedContentView.addSubview(emptyStateLabel)

        // Remote station compact info & capability-gated transport controls
        remoteStationTitleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        remoteStationTitleLabel.textColor = .labelColor
        remoteStationTitleLabel.lineBreakMode = .byTruncatingTail
        remoteStationTitleLabel.isHidden = true
        expandedContentView.addSubview(remoteStationTitleLabel)

        remoteStationTrackLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        remoteStationTrackLabel.textColor = .labelColor
        remoteStationTrackLabel.lineBreakMode = .byTruncatingTail
        remoteStationTrackLabel.isHidden = true
        expandedContentView.addSubview(remoteStationTrackLabel)

        remoteStationArtistLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        remoteStationArtistLabel.textColor = .secondaryLabelColor
        remoteStationArtistLabel.lineBreakMode = .byTruncatingTail
        remoteStationArtistLabel.isHidden = true
        expandedContentView.addSubview(remoteStationArtistLabel)

        configureToolbarButton(remotePlayPauseButton, symbol: "playpause.fill", tooltip: "播放/暂停", action: #selector(remotePlayPauseClicked))
        remotePlayPauseButton.isHidden = true
        expandedContentView.addSubview(remotePlayPauseButton)

        configureToolbarButton(remoteNextButton, symbol: "forward.fill", tooltip: "下一首", action: #selector(remoteNextClicked))
        remoteNextButton.isHidden = true
        expandedContentView.addSubview(remoteNextButton)
    }

    // MARK: - Layout & Morph Geometry

    private func applyCollapsedCapsuleTypography() {
        originLabel.font = NSFont.systemFont(ofSize: originFontSize, weight: .medium)
        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: countFontSize, weight: .semibold)
        let symCfg = NSImage.SymbolConfiguration(pointSize: max(8.5, collapsedIconSize - 1.5), weight: .semibold)
        if let originImage = originIconView.image {
            originIconView.image = originImage.withSymbolConfiguration(symCfg)
        }
        if let toggleImage = toggleIconView.image {
            toggleIconView.image = toggleImage.withSymbolConfiguration(symCfg)
        }
    }

    public override func layout() {
        super.layout()
        glassContainer.frame = bounds
        let targetRect = targetMorphRect(expanded: isExpanded)
        if !isAnimatingMorph {
            morphGlassView.frame = targetRect
            morphGlassView.cornerRadius = isExpanded ? 14 : capsuleHeight * 0.5
        }
        layoutOriginCapsule(relativeTo: morphGlassView.frame)
        layoutMorphSubviews(in: morphGlassView.bounds)
    }

    private func measuredLabelWidth(for label: NSTextField, fallbackText: String, font: NSFont) -> CGFloat {
        let intrinsicW = label.stringValue == fallbackText ? ceil(label.intrinsicContentSize.width) : 0
        let attrW = ceil((fallbackText as NSString).size(withAttributes: [.font: font]).width) + 6
        return max(intrinsicW + 2, attrW)
    }

    private func collapsedWidth(for count: Int) -> CGFloat {
        let capH = capsuleHeight
        if snapshot.owner == .remoteEngine || count <= 0 {
            return capH
        }
        let iconSz = collapsedIconSize
        let font = countLabel.font ?? NSFont.monospacedDigitSystemFont(ofSize: countFontSize, weight: .semibold)
        let labelText = countLabel.stringValue.isEmpty ? "\(count)" : countLabel.stringValue
        let textW = measuredLabelWidth(for: countLabel, fallbackText: labelText, font: font)
        return max(capH, 6 + iconSz + 4 + textW + 6)
    }

    private func targetMorphRect(expanded: Bool) -> NSRect {
        let w = bounds.width
        let h = bounds.height
        let capH = capsuleHeight
        let colY = collapsedY
        if !expanded {
            let cw = collapsedWidth(for: displayedEntries.count)
            return NSRect(
                x: max(cornerMargin, w - cw - cornerMargin),
                y: colY,
                width: cw,
                height: capH
            )
        }
        let barH = max(capH + 2, bottomBarHeight)
        let maxAvailW = max(120, w - cornerMargin * 2)
        let maxAvailH = max(120, h - barH * 2 - 12)
        let targetW = min(max(240, w * 0.5), maxAvailW)
        let targetH: CGFloat
        if snapshot.owner == .remoteEngine {
            targetH = min(max(180, h * 0.36), maxAvailH)
        } else {
            targetH = min(max(220, h * 0.70), maxAvailH)
        }
        return NSRect(
            x: max(cornerMargin, w - targetW - cornerMargin),
            y: max(2, colY),
            width: targetW,
            height: targetH
        )
    }

    private func layoutOriginCapsule(relativeTo morphRect: NSRect) {
        guard !isExpanded, !isAnimatingMorph, let confirmed = snapshot.confirmedCurrent else {
            originOverlayView.isHidden = true
            originGlassView.isHidden = true
            return
        }
        let capH = capsuleHeight
        let colY = collapsedY
        let iconSz = collapsedIconSize
        let maxRight = morphRect.minX - capsuleSpacing
        let availW = max(0, maxRight - cornerMargin)
        if availW < capH {
            originOverlayView.isHidden = true
            originGlassView.isHidden = true
            return
        }
        originOverlayView.isHidden = false
        let font = originLabel.font ?? NSFont.systemFont(ofSize: originFontSize, weight: .medium)
        let textW = measuredLabelWidth(for: originLabel, fallbackText: originLabel.stringValue, font: font)
        let idealW = 6 + iconSz + 4 + textW + 6
        let finalW = min(availW, max(capH, idealW))
        let iconOnly = finalW < (iconSz + 36)
        let pillFrame = NSRect(x: max(cornerMargin, maxRight - finalW), y: colY, width: finalW, height: capH)
        originOverlayView.frame = pillFrame
        originGlassView.frame = pillFrame
        originGlassView.cornerRadius = capH * 0.5
        originFallbackView.frame = originGlassView.bounds
        originFallbackView.layer?.cornerRadius = capH * 0.5
        originButton.frame = originOverlayView.bounds

        if iconOnly {
            originIconView.frame = NSRect(x: (finalW - iconSz) * 0.5, y: floor((capH - iconSz) * 0.5), width: iconSz, height: iconSz)
            originLabel.isHidden = true
        } else {
            originIconView.frame = NSRect(x: 6, y: floor((capH - iconSz) * 0.5), width: iconSz, height: iconSz)
            let labelH = min(capH, ceil(originLabel.intrinsicContentSize.height))
            let labelX = 6 + iconSz + 4
            originLabel.frame = NSRect(
                x: labelX,
                y: floor((capH - labelH) * 0.5),
                width: max(8, finalW - labelX - 6),
                height: labelH
            )
            originLabel.isHidden = false
        }
        _ = confirmed
        updateOriginTrackingArea()
        updateOriginGlassVisibility()
    }

    private func layoutMorphSubviews(in rect: NSRect) {
        let capH = capsuleHeight
        let iconSz = collapsedIconSize
        reduceTransparencyFallbackView.frame = rect
        reduceTransparencyFallbackView.layer?.cornerRadius = isExpanded ? 14 : capH * 0.5

        let collapsedRect = targetMorphRect(expanded: false)
        collapsedOverlayView.frame = collapsedRect
        toggleButton.frame = NSRect(x: 0, y: 0, width: collapsedRect.width, height: capH)
        if snapshot.owner == .remoteEngine || displayedEntries.isEmpty {
            toggleIconView.frame = NSRect(
                x: max(0, (collapsedRect.width - iconSz) * 0.5),
                y: floor((capH - iconSz) * 0.5),
                width: iconSz,
                height: iconSz
            )
            countLabel.isHidden = true
        } else {
            let countX = 6 + iconSz + 4
            let countW = max(10, collapsedRect.width - countX - 6)
            if !isExpanded {
                toggleIconView.frame = NSRect(x: 6, y: floor((capH - iconSz) * 0.5), width: iconSz, height: iconSz)
                let labelH = min(capH, ceil(countLabel.intrinsicContentSize.height))
                countLabel.frame = NSRect(
                    x: countX,
                    y: floor((capH - labelH) * 0.5),
                    width: countW,
                    height: labelH
                )
                countLabel.isHidden = false
            } else {
                countLabel.isHidden = true
            }
        }
        updateCollapsedTrackingArea()
        updateCollapsedGlassVisibility()
        layoutToast()

        expandedContentView.frame = rect
        let w = rect.width
        let h = rect.height
        let pad: CGFloat = 10
        let toolbarH: CGFloat = 28

        toolbarView.frame = NSRect(x: pad, y: h - toolbarH - 8, width: max(40, w - pad * 2), height: toolbarH)
        clearButton.frame = NSRect(x: 0, y: 2, width: 24, height: 24)
        undoButton.frame = NSRect(x: 28, y: 2, width: 24, height: 24)

        let tw = toolbarView.bounds.width
        repeatAllButton.frame = NSRect(x: tw - 24, y: 2, width: 24, height: 24)
        repeatOneButton.frame = NSRect(x: tw - 52, y: 2, width: 24, height: 24)
        shuffleButton.frame = NSRect(x: tw - 80, y: 2, width: 24, height: 24)

        let statusY = toolbarView.frame.minY - 20
        retryButton.frame = NSRect(x: w - pad - 44, y: statusY - 1, width: 44, height: 18)
        let statusW = retryButton.isHidden ? max(20, w - pad * 2) : max(20, w - pad * 2 - 48)
        statusLabel.frame = NSRect(x: pad, y: statusY, width: statusW, height: 16)

        if snapshot.owner == .remoteEngine {
            remoteStationTitleLabel.frame = NSRect(x: 0, y: 4, width: max(40, tw - 60), height: 20)
            remoteNextButton.frame = NSRect(x: tw - 24, y: 2, width: 24, height: 24)
            remotePlayPauseButton.frame = NSRect(x: tw - 52, y: 2, width: 24, height: 24)
            let infoTop = statusY - 14
            remoteStationTrackLabel.frame = NSRect(x: pad, y: max(40, infoTop - 18), width: max(40, w - pad * 2), height: 18)
            remoteStationArtistLabel.frame = NSRect(x: pad, y: max(22, infoTop - 36), width: max(40, w - pad * 2), height: 16)
            emptyStateLabel.frame = NSRect(x: pad, y: 14, width: max(40, w - pad * 2), height: 20)
        } else {
            let listH = max(20, statusY - 8)
            scrollView.frame = NSRect(x: 4, y: 6, width: max(40, w - 8), height: listH)
            if let col = tableView.tableColumns.first {
                col.width = max(40, scrollView.bounds.width - 4)
            }
            emptyStateLabel.frame = NSRect(x: pad, y: 6 + (listH - 20) * 0.5, width: max(40, w - pad * 2), height: 20)
        }
    }

    // MARK: - Expand / Collapse (Interruptible Liquid Fusion Morph)

    @objc public func toggleExpanded() {
        setExpanded(!isExpanded)
    }

    public func setExpanded(_ expanded: Bool) {
        guard isExpanded != expanded else { return }
        if expanded {
            originResolveTask?.cancel()
            originPopoverController?.dismiss(returnFocus: false)
        }
        interactionMode = expanded ? .queueOpen : .collapsed
        isExpanded = expanded
        AppLogger.shared.log(
            category: .userAction,
            level: .info,
            message: "用户\(expanded ? "展开" : "收起") Liquid Fusion 播放队列浮层 (待播 \(displayedEntries.count) 首)"
        )

        if expanded {
            installOutsideClickMonitor()
            expandedContentView.isHidden = false
            collapsedOverlayView.isHidden = true
            originOverlayView.isHidden = true
            originGlassView.isHidden = true
            isOriginHovered = false
            toastGlassView.isHidden = true
            morphGlassView.isHidden = false
            morphGlassView.style = .regular
        } else {
            removeOutsideClickMonitor()
            collapsedOverlayView.isHidden = false
            countLabel.isHidden = displayedEntries.isEmpty
            morphGlassView.style = .clear
            if let win = window, win.firstResponder === tableView || win.firstResponder === toggleButton {
                win.makeFirstResponder(nil)
            }
        }

        let targetFrame = targetMorphRect(expanded: expanded)
        let targetRadius: CGFloat = expanded ? 14 : capsuleHeight * 0.5
        let key = TransitionKey(owner: motionOwnerID, channel: "queueDock")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .stageGeometry)

        if MotionCoordinator.shared.isReduceMotionEnabled || window == nil || isHidden {
            isAnimatingMorph = false
            morphGlassView.frame = targetFrame
            morphGlassView.cornerRadius = targetRadius
            expandedContentView.alphaValue = expanded ? 1.0 : 0.0
            expandedContentView.isHidden = !expanded
            layoutOriginCapsule(relativeTo: targetFrame)
            layoutMorphSubviews(in: morphGlassView.bounds)
            _ = MotionCoordinator.shared.complete(ticket)
            return
        }

        isAnimatingMorph = true
        // Capture live presentation frame for seamless mid-flight reversal
        if let presFrame = morphGlassView.layer?.presentation()?.frame, presFrame.width > 0 {
            morphGlassView.frame = presFrame
        }

        let duration = expanded ? 0.36 : 0.30
        MotionCoordinator.shared.animate(
            duration: duration,
            timingFunction: .easeInEaseOut,
            ticket: ticket,
            action: {
                self.morphGlassView.animator().frame = targetFrame
                self.morphGlassView.cornerRadius = targetRadius
                self.expandedContentView.animator().alphaValue = expanded ? 1.0 : 0.0
            },
            completion: { [weak self] committed in
                guard let self, committed else { return }
                self.isAnimatingMorph = false
                self.expandedContentView.isHidden = !self.isExpanded
                self.layoutOriginCapsule(relativeTo: self.morphGlassView.frame)
                self.layoutMorphSubviews(in: self.morphGlassView.bounds)
            }
        )
    }

    public override func viewDidHide() {
        super.viewDidHide()
        removeOutsideClickMonitor()
        originResolveTask?.cancel()
        originPopoverController?.dismiss(returnFocus: false)
        MotionCoordinator.shared.cancelAll(owner: motionOwnerID)
        interactionMode = .collapsed
        isOriginHovered = false
        originGlassView.isHidden = true
        if isExpanded {
            isExpanded = false
            isCollapsedHovered = false
            expandedContentView.isHidden = true
            expandedContentView.alphaValue = 0
            collapsedOverlayView.isHidden = false
            countLabel.isHidden = (snapshot.owner == .remoteEngine) || displayedEntries.isEmpty
            morphGlassView.style = .clear
            morphGlassView.isHidden = true
            needsLayout = true
        }
    }

    private func updateOriginTrackingArea() {
        if let existing = originTrackingArea {
            originOverlayView.removeTrackingArea(existing)
            originTrackingArea = nil
        }
        guard !originOverlayView.isHidden else { return }
        let area = NSTrackingArea(
            rect: originOverlayView.bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: ["capsule": "origin"]
        )
        originOverlayView.addTrackingArea(area)
        originTrackingArea = area
    }

    private func updateCollapsedTrackingArea() {
        if let existing = collapsedTrackingArea {
            collapsedOverlayView.removeTrackingArea(existing)
            collapsedTrackingArea = nil
        }
        let area = NSTrackingArea(
            rect: collapsedOverlayView.bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: ["capsule": "queue"]
        )
        collapsedOverlayView.addTrackingArea(area)
        collapsedTrackingArea = area
    }

    public override func mouseEntered(with event: NSEvent) {
        if let capsule = event.trackingArea?.userInfo?["capsule"] as? String, capsule == "origin" {
            isOriginHovered = true
            updateOriginGlassVisibility()
            return
        }
        guard !isExpanded else { return }
        isCollapsedHovered = true
        updateCollapsedGlassVisibility()
    }

    public override func mouseExited(with event: NSEvent) {
        if let capsule = event.trackingArea?.userInfo?["capsule"] as? String, capsule == "origin" {
            isOriginHovered = false
            updateOriginGlassVisibility()
            return
        }
        guard isCollapsedHovered else { return }
        isCollapsedHovered = false
        updateCollapsedGlassVisibility()
    }

    private func updateOriginGlassVisibility() {
        let shouldShow = !isExpanded && !isAnimatingMorph && (snapshot.confirmedCurrent != nil) && !originOverlayView.isHidden && (isOriginHovered || interactionMode == .originOpen)
        originGlassView.isHidden = !shouldShow
    }

    private func updateCollapsedGlassVisibility() {
        let shouldShowGlass = isExpanded || isAnimatingMorph || isCollapsedHovered
        morphGlassView.isHidden = !shouldShowGlass
    }

    // MARK: - Outside Click & Accessibility

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.isExpanded, let win = self.window, event.window === win else {
                return event
            }
            let ptInSelf = self.convert(event.locationInWindow, from: nil)
            if !self.morphGlassView.frame.contains(ptInSelf) {
                self.installOneShotMouseUpSwallow(for: win)
                self.setExpanded(false)
                return nil
            }
            return event
        }
    }

    private func installOneShotMouseUpSwallow(for targetWindow: NSWindow) {
        if let existing = mouseUpSwallowMonitor {
            NSEvent.removeMonitor(existing)
            mouseUpSwallowMonitor = nil
        }
        mouseUpSwallowMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { [weak self] upEvent in
            guard let self else { return upEvent }
            if let monitor = self.mouseUpSwallowMonitor {
                NSEvent.removeMonitor(monitor)
                self.mouseUpSwallowMonitor = nil
            }
            if upEvent.window === targetWindow {
                return nil
            }
            return upEvent
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = localClickMonitor {
            NSEvent.removeMonitor(monitor)
            localClickMonitor = nil
        }
    }

    @objc private func accessibilityDidChange() {
        applyAccessibilityAndTransparencyStyle()
    }

    private func applyAccessibilityAndTransparencyStyle() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        reduceTransparencyFallbackView.isHidden = !reduceTransparency
        originFallbackView.isHidden = !reduceTransparency
    }

    // MARK: - Snapshot Observation & Diffing

    private func startObservingQueue() {
        streamTask?.cancel()
        streamTask = Task { [weak self, coordinator] in
            let stream = await coordinator.queueStream()
            for await snap in stream {
                guard !Task.isCancelled, let self else { break }
                self.applySnapshot(snap)
            }
        }
    }

    private func applySnapshot(_ newSnapshot: QueueSnapshot) {
        let oldIDs = displayedEntries.map(\.id)
        let newIDs = newSnapshot.upcomingEntries.map(\.id)
        self.snapshot = newSnapshot
        self.displayedEntries = newSnapshot.upcomingEntries

        if oldIDs != newIDs {
            let selectedIDs = Set(tableView.selectedRowIndexes.compactMap { row -> UUID? in
                oldIDs.indices.contains(row) ? oldIDs[row] : nil
            })
            let scrollOrigin = scrollView.contentView.bounds.origin
            let diff = newIDs.difference(from: oldIDs)
            if diff.removals.count + diff.insertions.count <= 64 {
                tableView.beginUpdates()
                var removeIndices = IndexSet()
                for change in diff.removals {
                    if case .remove(let offset, _, _) = change { removeIndices.insert(offset) }
                }
                if !removeIndices.isEmpty {
                    tableView.removeRows(at: removeIndices, withAnimation: [])
                }
                var insertIndices = IndexSet()
                for change in diff.insertions {
                    if case .insert(let offset, _, _) = change { insertIndices.insert(offset) }
                }
                if !insertIndices.isEmpty {
                    tableView.insertRows(at: insertIndices, withAnimation: [])
                }
                tableView.endUpdates()
            } else {
                tableView.reloadData()
            }
            if !selectedIDs.isEmpty {
                var newSelection = IndexSet()
                for (idx, entry) in displayedEntries.enumerated() where selectedIDs.contains(entry.id) {
                    newSelection.insert(idx)
                }
                tableView.selectRowIndexes(newSelection, byExtendingSelection: false)
            }
            scrollView.contentView.scroll(to: scrollOrigin)
        }

        updateQueueCountBadge(previousCount: oldIDs.count, newCount: newIDs.count)
        updateOriginCapsule(from: newSnapshot)
        updateToolbarAndStatus()
    }

    private func updateOriginCapsule(from newSnapshot: QueueSnapshot) {
        // Cancel open origin popover if confirmedCurrent changed (P33)
        if let openID = activeOriginMenuEntryID {
            let curID = newSnapshot.confirmedCurrent?.id
            let curKey = newSnapshot.confirmedCurrent?.track.trackKey
            if curID != openID || curKey != activeOriginMenuTrackKey {
                AppLogger.shared.log(category: .userAction, level: .info, message: "当前播放曲目已变化，自动关闭过期来源菜单")
                originResolveTask?.cancel()
                originPopoverController?.dismiss(returnFocus: false)
            }
        }

        guard let confirmed = newSnapshot.confirmedCurrent else {
            lastDisplayedOriginSignature = nil
            originOverlayView.isHidden = true
            originGlassView.isHidden = true
            originButton.isEnabled = false
            needsLayout = true
            return
        }

        let effectiveEntry = mergedCachedTrackEntry(for: confirmed)
        let origin = effectiveEntry.origin
        let signature = "\(origin.providerID)|\(origin.scope.scopeKeyComponent)|\(origin.kind.rawValue)|\(origin.sourceID ?? "")|\(origin.displayTitle)|\(newSnapshot.owner.rawValue)|\(confirmed.track.id)"
        let originChanged = (lastDisplayedOriginSignature != nil && lastDisplayedOriginSignature != signature)
        lastDisplayedOriginSignature = signature
        originAnimationGeneration &+= 1
        let expectedAnimGen = originAnimationGeneration

        let symName: String
        switch origin.kind {
        case .album: symName = "square.stack"
        case .playlist: symName = "music.note.list"
        case .artist: symName = "music.mic"
        case .station: symName = "dot.radiowaves.left.and.right"
        case .search: symName = "magnifyingglass"
        case .library: symName = "books.vertical"
        case .chart: symName = "chart.bar"
        case .forYou, .browse: symName = "sparkles"
        case .song: symName = "music.note"
        case .unknown: symName = "questionmark.circle"
        }

        let descriptor = MediaActionResolver.resolveOriginMenu(
            for: effectiveEntry,
            owner: newSnapshot.owner,
            currentDetail: currentDetailIdentityProvider?()
        )
        let needsRelationshipLookup = (effectiveEntry.track.albumID == nil || effectiveEntry.track.artists.isEmpty) && onResolveTrackRelationships != nil
        let hasActions = descriptor.sections.contains { !$0.actions.isEmpty }
        originButton.isEnabled = hasActions || needsRelationshipLookup
        originButton.toolTip = origin.displayTitle
        originButton.setAccessibilityLabel("播放来源")
        originButton.setAccessibilityValue(origin.displayTitle)

        let displayTitle = origin.displayTitle
        if originChanged && !MotionCoordinator.shared.isReduceMotionEnabled && window != nil && !isHidden {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.19
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                originIconView.animator().alphaValue = 0.35
                originLabel.animator().alphaValue = 0.35
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.originAnimationGeneration == expectedAnimGen else { return }
                    let symCfg = NSImage.SymbolConfiguration(pointSize: max(8.5, self.collapsedIconSize - 1.5), weight: .semibold)
                    self.originIconView.image = NSImage(systemSymbolName: symName, accessibilityDescription: displayTitle)?.withSymbolConfiguration(symCfg)
                    self.originLabel.stringValue = displayTitle
                    self.needsLayout = true
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.19
                        self.originIconView.animator().alphaValue = 1.0
                        self.originLabel.animator().alphaValue = 1.0
                    }
                }
            }
        } else {
            let symCfg = NSImage.SymbolConfiguration(pointSize: max(8.5, collapsedIconSize - 1.5), weight: .semibold)
            self.originIconView.image = NSImage(systemSymbolName: symName, accessibilityDescription: displayTitle)?.withSymbolConfiguration(symCfg)
            self.originLabel.stringValue = displayTitle
            self.needsLayout = true
        }
    }

    private func mergedCachedTrackEntry(for entry: QueueEntry) -> QueueEntry {
        guard let cached = resolvedTrackCache[entry.track.trackKey] else { return entry }
        let t = entry.track
        let merged = MusicTrack(
            id: t.id,
            title: t.title,
            artistName: t.artistName,
            albumTitle: t.albumTitle.isEmpty ? cached.albumTitle : t.albumTitle,
            durationMs: t.durationMs > 0 ? t.durationMs : cached.durationMs,
            artworkURL: t.artworkURL ?? cached.artworkURL,
            providerID: t.providerID,
            providerTrackID: t.providerTrackID,
            albumID: t.albumID ?? cached.albumID,
            artists: t.artists.isEmpty ? cached.artists : t.artists,
            isLibrary: t.isLibrary,
            catalogID: t.catalogID ?? cached.catalogID,
            libraryID: t.libraryID ?? cached.libraryID
        )
        return QueueEntry(id: entry.id, track: merged, origin: entry.origin, batchID: entry.batchID, addedAt: entry.addedAt)
    }

    @objc public func originCapsuleClicked() {
        if interactionMode == .originOpen {
            originResolveTask?.cancel()
            originPopoverController?.dismiss(returnFocus: true)
            interactionMode = .collapsed
            return
        }
        guard let confirmed = snapshot.confirmedCurrent else { return }
        if isExpanded {
            setExpanded(false)
        }

        let effectiveEntry = mergedCachedTrackEntry(for: confirmed)
        let descriptor = MediaActionResolver.resolveOriginMenu(
            for: effectiveEntry,
            owner: snapshot.owner,
            currentDetail: currentDetailIdentityProvider?()
        )
        let needsRelationshipLookup = (effectiveEntry.track.albumID == nil || effectiveEntry.track.artists.isEmpty) && onResolveTrackRelationships != nil
        guard !descriptor.isEmpty || needsRelationshipLookup else { return }

        let initialDescriptor = descriptor.isEmpty
            ? MediaActionMenuDescriptor(sections: [MediaActionMenuSection(actions: [.originStatusPlaceholder(title: "正在解析来源与专辑信息…")])])
            : descriptor

        interactionMode = .originOpen
        frozenOriginMenuEntry = effectiveEntry
        activeOriginMenuEntryID = effectiveEntry.id
        activeOriginMenuTrackKey = effectiveEntry.track.trackKey
        AppLogger.shared.log(
            category: .userAction,
            level: .info,
            message: "用户展开播放来源菜单: 「\(effectiveEntry.origin.displayTitle)」(kind=\(effectiveEntry.origin.kind.rawValue), owner=\(snapshot.owner.rawValue), 曲目=\(effectiveEntry.track.title))"
        )

        let controller = MediaPlayMenuPopoverController(
            descriptor: initialDescriptor,
            anchorView: originOverlayView,
            preferAboveAnchor: true,
            onSelect: { [weak self] action in
                guard let self, let entry = self.frozenOriginMenuEntry else { return }
                AppLogger.shared.log(
                    category: .userAction,
                    level: .info,
                    message: "用户在来源菜单选择纯内部导航: \(action.title) (来源=\(entry.origin.displayTitle), 曲目=\(entry.track.title))"
                )
                if let onOriginNavigateAction = self.onOriginNavigateAction {
                    onOriginNavigateAction(action, entry)
                } else if case .navigateToOrigin(let origin) = action {
                    self.onNavigateToOrigin?(origin)
                } else if case .navigateToOriginConcise(let origin) = action {
                    self.onNavigateToOrigin?(origin)
                }
            },
            onDismissed: { [weak self] in
                guard let self else { return }
                self.originResolveTask?.cancel()
                self.originPopoverController = nil
                self.activeOriginMenuEntryID = nil
                self.activeOriginMenuTrackKey = nil
                if self.interactionMode == .originOpen {
                    self.interactionMode = .collapsed
                }
                self.updateOriginGlassVisibility()
            }
        )
        originPopoverController = controller
        updateOriginGlassVisibility()
        controller.present()

        if needsRelationshipLookup, let resolver = onResolveTrackRelationships {
            let expectedEntryID = effectiveEntry.id
            let expectedTrackKey = effectiveEntry.track.trackKey
            let targetTrack = effectiveEntry.track
            originResolveTask?.cancel()
            originResolveTask = Task { @MainActor [weak self] in
                guard let resolved = await resolver(targetTrack),
                      let self,
                      !Task.isCancelled,
                      self.activeOriginMenuEntryID == expectedEntryID,
                      self.activeOriginMenuTrackKey == expectedTrackKey,
                      let popover = self.originPopoverController else { return }

                if self.resolvedTrackCache.count >= 128, let firstKey = self.resolvedTrackCache.keys.first {
                    self.resolvedTrackCache.removeValue(forKey: firstKey)
                }
                self.resolvedTrackCache[expectedTrackKey] = resolved

                guard let currentFrozen = self.frozenOriginMenuEntry else { return }
                let updatedEntry = self.mergedCachedTrackEntry(for: currentFrozen)
                self.frozenOriginMenuEntry = updatedEntry
                let updatedDescriptor = MediaActionResolver.resolveOriginMenu(
                    for: updatedEntry,
                    owner: self.snapshot.owner,
                    currentDetail: self.currentDetailIdentityProvider?()
                )
                if !updatedDescriptor.isEmpty {
                    AppLogger.shared.log(
                        category: .render,
                        level: .info,
                        message: "来源菜单关系补全完成: albumID=\(updatedEntry.track.albumID ?? "-"), artists=\(updatedEntry.track.artists.count)"
                    )
                    popover.updateDescriptor(updatedDescriptor)
                }
            }
        }
    }

    private func updateQueueCountBadge(previousCount: Int, newCount: Int) {
        let isRemote = (snapshot.owner == .remoteEngine)
        let symName = isRemote ? "dot.radiowaves.left.and.right" : "music.note.list"
        let symCfg = NSImage.SymbolConfiguration(pointSize: max(8.5, collapsedIconSize - 1.5), weight: .semibold)
        toggleIconView.image = NSImage(systemSymbolName: symName, accessibilityDescription: isRemote ? "电台会话" : "播放队列")?.withSymbolConfiguration(symCfg)

        if isRemote {
            countLabel.stringValue = ""
            countLabel.isHidden = true
            toggleButton.toolTip = "电台会话"
            toggleButton.setAccessibilityLabel("电台会话")
            toggleButton.setAccessibilityValue(snapshot.activeTarget?.title ?? "电台")
        } else {
            countLabel.stringValue = newCount > 0 ? "\(newCount)" : ""
            countLabel.isHidden = isExpanded || newCount == 0
            toggleButton.toolTip = newCount > 0 ? "播放队列（\(newCount) 首待播）" : "播放队列"
            toggleButton.setAccessibilityLabel("播放队列")
            toggleButton.setAccessibilityValue(newCount > 0 ? "\(newCount) 首待播" : "空")
        }

        if !isExpanded && !isAnimatingMorph {
            morphGlassView.frame = targetMorphRect(expanded: false)
            layoutMorphSubviews(in: morphGlassView.bounds)
            layoutOriginCapsule(relativeTo: morphGlassView.frame)
        }

        let added = newCount - previousCount
        let now = CACurrentMediaTime()
        if hasObservedInitialSnapshot && added > 0 && (now - lastExplicitAnimationAt) > 0.45 {
            let inferredKind: QueueAdditionVisualKind = added > 1 ? .multiSongs(count: added) : .song
            animateQueueAddedPulse(kind: inferredKind)
        }
        hasObservedInitialSnapshot = true
        lastObservedQueueCount = newCount
    }

    /// Triggers a distinct, resource-aware queue-addition animation + optional toast feedback.
    public func playQueueAdditionAnimation(kind: QueueAdditionVisualKind, message: String? = nil) {
        let now = CACurrentMediaTime()
        let withinCoalesceWindow = (now - lastExplicitAnimationAt) < 0.18
        lastExplicitAnimationAt = now
        if let message, !message.isEmpty {
            showFeedback(message)
        }
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return }
        guard !MotionCoordinator.shared.isReduceMotionEnabled else { return }
        animateQueueAddedPulse(kind: kind)
        if !withinCoalesceWindow {
            spawnAdditionMotif(kind: kind)
        }
    }

    private func animateQueueAddedPulse(kind: QueueAdditionVisualKind) {
        guard !MotionCoordinator.shared.isReduceMotionEnabled else { return }
        let targetView = isExpanded ? morphGlassView : collapsedOverlayView
        guard let layer = targetView.layer else { return }
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(
            x: targetView.frame.midX,
            y: targetView.frame.midY
        )

        let anim = CAKeyframeAnimation(keyPath: "transform.scale")
        switch kind {
        case .song:
            anim.values = [1.0, 1.14, 0.97, 1.0]
            anim.duration = 0.28
        case .multiSongs:
            anim.values = [1.0, 1.22, 0.94, 1.08, 1.0]
            anim.duration = 0.44
        case .album:
            anim.values = [1.0, 1.18, 0.95, 1.0]
            anim.duration = 0.36
        case .playlist:
            anim.values = [1.0, 1.18, 0.96, 1.05, 1.0]
            anim.duration = 0.40
        case .station:
            anim.values = [1.0, 1.20, 0.96, 1.0]
            anim.duration = 0.38
        }
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        anim.isRemovedOnCompletion = true
        layer.add(anim, forKey: "queueAddPulse")
    }

    private func spawnAdditionMotif(kind: QueueAdditionVisualKind) {
        guard let hostLayer = self.layer else { return }
        let anchorView = isExpanded ? morphGlassView : collapsedOverlayView
        let anchorCenter = CGPoint(x: anchorView.frame.midX, y: anchorView.frame.maxY + 2)

        switch kind {
        case .song:
            emitFloatingSymbolLayer(
                in: hostLayer,
                symbolName: "music.note",
                tint: NSColor.systemPink,
                center: anchorCenter,
                offsetY: 22,
                rotationRadians: 0,
                duration: 0.48,
                delay: 0
            )

        case .multiSongs(let count):
            let noteCount = min(4, max(2, count))
            for idx in 0..<noteCount {
                let xOffset = CGFloat(idx - noteCount / 2) * 8.0
                emitFloatingSymbolLayer(
                    in: hostLayer,
                    symbolName: idx % 2 == 0 ? "music.note" : "music.quarternote.3",
                    tint: idx % 2 == 0 ? NSColor.systemPink : NSColor.systemOrange,
                    center: CGPoint(x: anchorCenter.x + xOffset, y: anchorCenter.y),
                    offsetY: 26 + CGFloat(idx) * 3,
                    rotationRadians: CGFloat(idx % 2 == 0 ? -0.15 : 0.15),
                    duration: 0.50,
                    delay: Double(idx) * 0.055
                )
            }

        case .album:
            emitExpandingRing(in: hostLayer, center: CGPoint(x: anchorView.frame.midX, y: anchorView.frame.midY), color: NSColor.systemOrange, duration: 0.45)
            emitFloatingSymbolLayer(
                in: hostLayer,
                symbolName: "opticaldisc.fill",
                tint: NSColor.systemOrange,
                center: anchorCenter,
                offsetY: 24,
                rotationRadians: .pi,
                duration: 0.52,
                delay: 0
            )

        case .playlist:
            emitExpandingRing(in: hostLayer, center: CGPoint(x: anchorView.frame.midX, y: anchorView.frame.midY), color: NSColor.systemIndigo, duration: 0.45)
            for idx in 0..<2 {
                emitFloatingSymbolLayer(
                    in: hostLayer,
                    symbolName: idx == 0 ? "music.note.list" : "square.stack.fill",
                    tint: idx == 0 ? NSColor.systemTeal : NSColor.systemIndigo,
                    center: CGPoint(x: anchorCenter.x + CGFloat(idx * 6 - 3), y: anchorCenter.y),
                    offsetY: 22 + CGFloat(idx * 5),
                    rotationRadians: 0,
                    duration: 0.48,
                    delay: Double(idx) * 0.07
                )
            }

        case .station:
            let center = CGPoint(x: anchorView.frame.midX, y: anchorView.frame.midY)
            emitExpandingRing(in: hostLayer, center: center, color: NSColor.systemPink, duration: 0.55)
            emitExpandingRing(in: hostLayer, center: center, color: NSColor.systemPurple, duration: 0.65, delay: 0.10)
            emitFloatingSymbolLayer(
                in: hostLayer,
                symbolName: "dot.radiowaves.left.and.right",
                tint: NSColor.systemPink,
                center: anchorCenter,
                offsetY: 24,
                rotationRadians: 0,
                duration: 0.54,
                delay: 0
            )
        }
    }

    private func emitFloatingSymbolLayer(
        in hostLayer: CALayer,
        symbolName: String,
        tint: NSColor,
        center: CGPoint,
        offsetY: CGFloat,
        rotationRadians: CGFloat,
        duration: CFTimeInterval,
        delay: CFTimeInterval
    ) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        guard let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else {
            return
        }
        let tinted = NSImage(size: img.size, flipped: false) { rect in
            img.draw(in: rect)
            tint.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        guard let cgImg = tinted.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }

        let badgeLayer = CALayer()
        badgeLayer.contents = cgImg
        badgeLayer.bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
        badgeLayer.position = center
        badgeLayer.opacity = 0
        hostLayer.addSublayer(badgeLayer)

        let posAnim = CABasicAnimation(keyPath: "position.y")
        posAnim.fromValue = center.y
        posAnim.toValue = center.y + offsetY

        let scaleAnim = CAKeyframeAnimation(keyPath: "transform.scale")
        scaleAnim.values = [0.6, 1.18, 0.85]
        scaleAnim.keyTimes = [0.0, 0.45, 1.0]

        let rotAnim = CABasicAnimation(keyPath: "transform.rotation.z")
        rotAnim.fromValue = 0
        rotAnim.toValue = rotationRadians

        let opacityAnim = CAKeyframeAnimation(keyPath: "opacity")
        opacityAnim.values = [0.0, 1.0, 1.0, 0.0]
        opacityAnim.keyTimes = [0.0, 0.2, 0.65, 1.0]

        let group = CAAnimationGroup()
        group.animations = [posAnim, scaleAnim, rotAnim, opacityAnim]
        group.duration = duration
        group.beginTime = CACurrentMediaTime() + delay
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.isRemovedOnCompletion = true

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak badgeLayer] in
            badgeLayer?.removeFromSuperlayer()
        }
        badgeLayer.add(group, forKey: "motifFloat")
        CATransaction.commit()
    }

    private func emitExpandingRing(
        in hostLayer: CALayer,
        center: CGPoint,
        color: NSColor,
        duration: CFTimeInterval,
        delay: CFTimeInterval = 0
    ) {
        let ring = CAShapeLayer()
        let baseRect = CGRect(x: -12, y: -12, width: 24, height: 24)
        ring.path = CGPath(ellipseIn: baseRect, transform: nil)
        ring.position = center
        ring.fillColor = NSColor.clear.cgColor
        ring.strokeColor = color.withAlphaComponent(0.85).cgColor
        ring.lineWidth = 1.75
        ring.opacity = 0
        hostLayer.addSublayer(ring)

        let scaleAnim = CABasicAnimation(keyPath: "transform.scale")
        scaleAnim.fromValue = 0.85
        scaleAnim.toValue = 2.1

        let opacityAnim = CAKeyframeAnimation(keyPath: "opacity")
        opacityAnim.values = [0.0, 0.9, 0.0]
        opacityAnim.keyTimes = [0.0, 0.25, 1.0]

        let group = CAAnimationGroup()
        group.animations = [scaleAnim, opacityAnim]
        group.duration = duration
        group.beginTime = CACurrentMediaTime() + delay
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.isRemovedOnCompletion = true

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak ring] in
            ring?.removeFromSuperlayer()
        }
        ring.add(group, forKey: "ringRipple")
        CATransaction.commit()
    }

    private func layoutToast() {
        guard !toastGlassView.isHidden else { return }
        let maxW = max(120, bounds.width - cornerMargin * 2)
        let font = toastLabel.font ?? NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let textW = measuredLabelWidth(for: toastLabel, fallbackText: toastLabel.stringValue, font: font) + 20
        let toastW = min(maxW, max(96, textW))
        let toastH: CGFloat = 26
        let barH = max(capsuleHeight + 2, bottomBarHeight)
        let toastY = max(barH + 6, morphGlassView.frame.maxY + 6)
        let toastX = max(cornerMargin, bounds.width - toastW - cornerMargin)
        toastGlassView.frame = NSRect(x: toastX, y: toastY, width: toastW, height: toastH)
        toastContentView.frame = toastGlassView.bounds
        toastFallbackView.frame = toastContentView.bounds
        let labelH = min(toastH, ceil(toastLabel.intrinsicContentSize.height))
        let padX: CGFloat = 10
        toastLabel.frame = NSRect(
            x: padX,
            y: floor((toastH - labelH) * 0.5),
            width: max(20, toastW - padX * 2),
            height: labelH
        )
    }

    private func updateToolbarAndStatus() {
        let caps = snapshot.capabilities
        let isRemote = (snapshot.owner == .remoteEngine)

        clearButton.isHidden = isRemote
        undoButton.isHidden = isRemote || !snapshot.canUndo
        shuffleButton.isHidden = isRemote
        repeatOneButton.isHidden = isRemote
        repeatAllButton.isHidden = isRemote
        scrollView.isHidden = isRemote

        remoteStationTitleLabel.isHidden = !isRemote
        remoteStationTrackLabel.isHidden = !isRemote
        remoteStationArtistLabel.isHidden = !isRemote
        remotePlayPauseButton.isHidden = !isRemote
        remoteNextButton.isHidden = !isRemote

        if !isRemote {
            clearButton.isEnabled = caps.canClear && snapshot.canClearUpcoming
            clearButton.toolTip = caps.canClear ? "清空待播队列" : "当前播放模式不支持清空"

            undoButton.toolTip = snapshot.undoDescription ?? "撤销"

            shuffleButton.isEnabled = caps.canToggleShuffle
            styleModeButton(shuffleButton, active: snapshot.shuffleEnabled, label: "随机播放")
            shuffleButton.toolTip = caps.canToggleShuffle ? "随机播放" : "当前播放模式不支持随机"

            repeatOneButton.isEnabled = caps.canRepeatOne
            styleModeButton(repeatOneButton, active: snapshot.repeatMode == .one, label: "单曲循环")
            repeatOneButton.toolTip = caps.canRepeatOne ? "单曲循环" : "当前播放模式不支持单曲循环"

            repeatAllButton.isEnabled = caps.canRepeatAll
            styleModeButton(repeatAllButton, active: snapshot.repeatMode == .all, label: "列表循环")
            repeatAllButton.toolTip = caps.canRepeatAll ? "列表循环" : "当前播放模式不支持列表循环"
        }

        retryButton.isHidden = true
        if let transientFeedbackMessage {
            statusLabel.stringValue = transientFeedbackMessage
        } else if isRemote {
            let stationName = snapshot.activeTarget?.title ?? snapshot.confirmedCurrent?.origin.displayTitle ?? "电台"
            remoteStationTitleLabel.stringValue = stationName

            let currentTrack = snapshot.confirmedCurrent?.track
            if let currentTrack, !currentTrack.title.isEmpty {
                remoteStationTrackLabel.stringValue = currentTrack.title
                remoteStationArtistLabel.stringValue = currentTrack.artistName.isEmpty ? "未知艺人" : currentTrack.artistName
            } else {
                remoteStationTrackLabel.stringValue = snapshot.isPendingTargetFailed ? "电台连接失败" : "正在连接电台..."
                remoteStationArtistLabel.stringValue = ""
            }

            remotePlayPauseButton.isEnabled = caps.canPause
            remotePlayPauseButton.image = NSImage(
                systemSymbolName: snapshot.playbackPhase == .playing ? "pause.fill" : "play.fill",
                accessibilityDescription: snapshot.playbackPhase == .playing ? "暂停" : "播放"
            )
            remoteNextButton.isEnabled = caps.canSkipNext
            remoteNextButton.toolTip = caps.canSkipNext ? "下一首" : "当前电台不支持跳过"

            // Priority: failure > connecting/preparing > paused > exhausted > playing
            if snapshot.isPendingTargetFailed || snapshot.playbackPhase == .failed {
                statusLabel.stringValue = "电台连接失败"
                retryButton.isHidden = false
            } else if snapshot.playbackPhase == .preparing {
                statusLabel.stringValue = "正在连接电台..."
            } else if snapshot.playbackPhase == .paused {
                statusLabel.stringValue = "电台已暂停"
            } else if snapshot.playbackPhase == .exhausted || snapshot.playbackPhase == .stoppedByUser {
                statusLabel.stringValue = "电台已停止"
            } else {
                statusLabel.stringValue = "电台自动续播中"
            }
            emptyStateLabel.stringValue = "后续内容由电台决定，待播列表不可读取"
            emptyStateLabel.isHidden = false
        } else if snapshot.isPendingTargetFailed {
            statusLabel.stringValue = "当前曲目播放失败"
            retryButton.isHidden = false
            emptyStateLabel.isHidden = !displayedEntries.isEmpty
        } else if snapshot.playbackPhase == .waitingForPage {
            statusLabel.stringValue = "等待下一页加载..."
            emptyStateLabel.isHidden = !displayedEntries.isEmpty
        } else {
            switch snapshot.loadingState {
            case .idle, .complete:
                if snapshot.requestedShuffle && !snapshot.effectiveShuffle {
                    statusLabel.stringValue = "正在准备随机..."
                } else {
                    statusLabel.stringValue = displayedEntries.isEmpty ? "待播队列" : "接下来播放 · \(displayedEntries.count) 首"
                }
            case .loading(let loaded, let total):
                let shuffleNote = snapshot.requestedShuffle ? " · 正在准备随机" : ""
                if let total {
                    statusLabel.stringValue = "正在加载 \(loaded)/\(total) 首...\(shuffleNote)"
                } else {
                    statusLabel.stringValue = "已加载 \(loaded) 首...\(shuffleNote)"
                }
            case .partial(let loaded, let total):
                statusLabel.stringValue = total.map { "已加载 \(loaded)/\($0) 首" } ?? "已加载 \(loaded) 首"
            case .failed(let loaded, _, _, let retryable):
                statusLabel.stringValue = "部分加载失败 (已加载 \(loaded) 首)"
                retryButton.isHidden = !retryable
            }
            emptyStateLabel.stringValue = "待播队列为空"
            emptyStateLabel.isHidden = !displayedEntries.isEmpty
        }
        needsLayout = true
    }

    private func styleModeButton(_ button: NSButton, active: Bool, label: String) {
        button.contentTintColor = active ? .controlAccentColor : .secondaryLabelColor
        button.layer?.backgroundColor = active ? NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor : nil
        button.layer?.borderWidth = active ? 0.75 : 0
        button.layer?.borderColor = active ? NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor : nil
        button.setAccessibilityValue(active ? "已开启" : "未开启")
        button.setAccessibilityLabel(label)
    }

    // MARK: - Actions

    @objc private func clearClicked() {
        AppLogger.shared.log(category: .userAction, level: .info, message: "用户在队列浮层点击 [清空待播队列]")
        let qid = snapshot.queueID
        Task {
            do {
                try await coordinator.clearUpcoming(expectedQueueID: qid)
            } catch {
                onReportError?(error.localizedDescription)
            }
        }
    }

    @objc private func undoClicked() {
        let qid = snapshot.queueID
        Task {
            do {
                try await coordinator.undoLastQueueEdit(expectedQueueID: qid)
            } catch {
                onReportError?(error.localizedDescription)
            }
        }
    }

    @objc private func shuffleClicked() {
        let next = !snapshot.shuffleEnabled
        Task {
            await coordinator.setShuffleEnabled(next)
        }
    }

    @objc private func repeatOneClicked() {
        let next: PlaybackState.RepeatMode = (snapshot.repeatMode == .one) ? .off : .one
        Task {
            await coordinator.setRepeatMode(next)
        }
    }

    @objc private func repeatAllClicked() {
        let next: PlaybackState.RepeatMode = (snapshot.repeatMode == .all) ? .off : .all
        Task {
            await coordinator.setRepeatMode(next)
        }
    }

    public func showFeedback(_ message: String, durationSeconds: Double = 3.5) {
        feedbackTask?.cancel()
        transientFeedbackMessage = message
        updateToolbarAndStatus()
        NSAccessibility.post(
            element: self,
            notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue]
        )

        guard !isExpanded else {
            feedbackTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(durationSeconds))
                guard !Task.isCancelled, let self else { return }
                self.transientFeedbackMessage = nil
                self.updateToolbarAndStatus()
            }
            return
        }

        toastLabel.stringValue = message
        let useFallback = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || !GlassInteractionCoordinator.shared.isEnhancedMode
        toastFallbackView.isHidden = !useFallback
        toastGlassView.isHidden = false
        layoutToast()

        if MotionCoordinator.shared.isReduceMotionEnabled {
            toastGlassView.alphaValue = 1
        } else {
            toastGlassView.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                toastGlassView.animator().alphaValue = 1
            }
        }

        feedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(durationSeconds))
            guard !Task.isCancelled, let self else { return }
            self.transientFeedbackMessage = nil
            self.updateToolbarAndStatus()
            if MotionCoordinator.shared.isReduceMotionEnabled {
                self.toastGlassView.alphaValue = 0
                self.toastGlassView.isHidden = true
            } else {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    self.toastGlassView.animator().alphaValue = 0
                } completionHandler: { [weak self] in
                    Task { @MainActor in
                        guard let self, self.transientFeedbackMessage == nil else { return }
                        self.toastGlassView.isHidden = true
                    }
                }
            }
        }
    }

    @objc private func remotePlayPauseClicked() {
        AppLogger.shared.log(category: .userAction, level: .info, message: "用户在电台面板点击 [播放/暂停]")
        Task {
            do {
                try await coordinator.playPause()
            } catch {
                onReportError?(error.localizedDescription)
            }
        }
    }

    @objc private func remoteNextClicked() {
        AppLogger.shared.log(category: .userAction, level: .info, message: "用户在电台面板点击 [下一首]")
        Task {
            do {
                try await coordinator.skipToNext()
            } catch {
                onReportError?(error.localizedDescription)
            }
        }
    }

    @objc private func retryClicked() {
        if snapshot.owner == .remoteEngine || snapshot.isPendingTargetFailed {
            Task {
                try? await coordinator.retryPendingOrCurrent()
            }
            return
        }
        if case .failed(_, _, _, let retryable) = snapshot.loadingState, retryable {
            onRetryPagination?()
        } else {
            Task {
                try? await coordinator.retryPendingOrCurrent()
            }
        }
    }

    @objc private func tableDoubleClicked() {
        let row = tableView.clickedRow
        guard displayedEntries.indices.contains(row) else { return }
        let entry = displayedEntries[row]
        let qid = snapshot.queueID
        Task {
            do {
                try await coordinator.playEntry(id: entry.id, expectedQueueID: qid)
            } catch {
                onReportError?(error.localizedDescription)
            }
        }
    }

    private func removeSelectedEntries() {
        let ids = tableView.selectedRowIndexes.compactMap { row -> UUID? in
            displayedEntries.indices.contains(row) ? displayedEntries[row].id : nil
        }
        guard !ids.isEmpty else { return }
        let qid = snapshot.queueID
        Task {
            do {
                try await coordinator.removeEntries(ids: ids, expectedQueueID: qid)
            } catch {
                onReportError?(error.localizedDescription)
            }
        }
    }

    // MARK: - NSTableViewDataSource & Delegate (Drag & Drop)

    public func numberOfRows(in tableView: NSTableView) -> Int {
        displayedEntries.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard displayedEntries.indices.contains(row) else { return nil }
        let entry = displayedEntries[row]
        let cell = (tableView.makeView(withIdentifier: QueueEntryCellView.identifier, owner: self) as? QueueEntryCellView)
            ?? QueueEntryCellView(frame: .zero)
        cell.identifier = QueueEntryCellView.identifier
        cell.configure(with: entry)
        return cell
    }

    public func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard snapshot.capabilities.canReorder, displayedEntries.indices.contains(row) else { return nil }
        let pbItem = NSPasteboardItem()
        let selected = tableView.selectedRowIndexes.contains(row)
            ? tableView.selectedRowIndexes.compactMap { displayedEntries.indices.contains($0) ? displayedEntries[$0].id.uuidString : nil }
            : [displayedEntries[row].id.uuidString]
        pbItem.setString(selected.joined(separator: ","), forType: .mLogQueueEntryIDs)
        return pbItem
    }

    public func tableView(
        _ tableView: NSTableView,
        validateDrop info: any NSDraggingInfo,
        proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        guard snapshot.capabilities.canReorder, dropOperation == .above else {
            return []
        }
        return .move
    }

    public func tableView(
        _ tableView: NSTableView,
        acceptDrop info: any NSDraggingInfo,
        row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        guard snapshot.capabilities.canReorder,
              let raw = info.draggingPasteboard.string(forType: .mLogQueueEntryIDs) else {
            return false
        }
        let ids = raw.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
        guard !ids.isEmpty else { return false }

        let targetID: UUID? = displayedEntries.indices.contains(row) ? displayedEntries[row].id : nil
        let qid = snapshot.queueID
        Task {
            do {
                try await coordinator.moveEntries(ids: ids, before: targetID, expectedQueueID: qid)
            } catch {
                onReportError?(error.localizedDescription)
            }
        }
        return true
    }
}

// MARK: - NSMenuDelegate (Context Menu)

extension LiquidFusionQueueDockView: NSMenuDelegate {
    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let clicked = tableView.clickedRow
        guard displayedEntries.indices.contains(clicked) else { return }

        let selectedIDs: [UUID]
        if tableView.selectedRowIndexes.contains(clicked) {
            selectedIDs = tableView.selectedRowIndexes.compactMap { displayedEntries.indices.contains($0) ? displayedEntries[$0].id : nil }
        } else {
            selectedIDs = [displayedEntries[clicked].id]
        }
        let primaryEntry = displayedEntries[clicked]
        let qid = snapshot.queueID

        let resource = MediaResourceReference(
            kind: .queueEntry,
            providerID: primaryEntry.track.providerID,
            canonicalID: primaryEntry.track.providerTrackID.isEmpty ? primaryEntry.track.id : primaryEntry.track.providerTrackID,
            catalogID: primaryEntry.track.providerTrackID.isEmpty ? nil : primaryEntry.track.providerTrackID,
            libraryID: primaryEntry.track.id,
            title: primaryEntry.track.title,
            subtitle: primaryEntry.track.artistName,
            artworkURL: primaryEntry.track.artworkURL,
            isLibrary: primaryEntry.track.isLibrary || primaryEntry.origin.isLibrary,
            albumID: primaryEntry.track.albumID,
            albumTitle: primaryEntry.track.albumTitle.isEmpty ? nil : primaryEntry.track.albumTitle,
            artists: primaryEntry.track.artists,
            queueEntryID: primaryEntry.id,
            origin: primaryEntry.origin
        )

        let ctx: MediaActionContext
        if let built = queueContextBuilder?(resource, selectedIDs) {
            ctx = built
        } else {
            let caps = MediaActionCapabilities(
                isAuthenticated: false,
                canPlay: true,
                canReorderQueue: snapshot.capabilities.canReorder,
                canRemoveFromQueue: snapshot.capabilities.canRemove
            )
            ctx = MediaActionContext(
                resource: resource,
                location: .queueRow,
                state: .unknown,
                capabilities: caps,
                selectedCount: selectedIDs.count,
                selectedQueueEntryIDs: selectedIDs
            )
        }

        let descriptor = MediaActionResolver.resolveContextMenu(for: ctx)
        guard let builtMenu = MediaContextMenuBuilder.buildMenu(from: descriptor, onAction: { [weak self] action in
            self?.handleQueueMenuAction(action, expectedQueueID: qid)
        }) else {
            return
        }
        for item in builtMenu.items {
            builtMenu.removeItem(item)
            menu.addItem(item)
        }
    }

    private func handleQueueMenuAction(_ action: MediaAction, expectedQueueID qid: UUID) {
        switch action {
        case .playQueueEntry(let id):
            Task { [weak self] in
                do {
                    try await self?.coordinator.playEntry(id: id, expectedQueueID: qid)
                } catch {
                    self?.showFeedback("队列操作已过期或失败: \(error.localizedDescription)")
                }
            }
        case .moveQueueEntryToNext(let ids):
            let firstID = displayedEntries.first(where: { !ids.contains($0.id) })?.id
            Task { [weak self] in
                do {
                    try await self?.coordinator.moveEntries(ids: ids, before: firstID, expectedQueueID: qid)
                } catch {
                    self?.showFeedback("队列移动失败: \(error.localizedDescription)")
                }
            }
        case .moveQueueEntryToEnd(let ids):
            Task { [weak self] in
                do {
                    try await self?.coordinator.moveEntries(ids: ids, before: nil, expectedQueueID: qid)
                } catch {
                    self?.showFeedback("队列移动失败: \(error.localizedDescription)")
                }
            }
        case .removeQueueEntries(let ids):
            Task { [weak self] in
                do {
                    try await self?.coordinator.removeEntries(ids: ids, expectedQueueID: qid)
                } catch {
                    self?.showFeedback("队列移除失败: \(error.localizedDescription)")
                }
            }
        case .navigateToOrigin(let origin):
            setExpanded(false)
            onNavigateToOrigin?(origin)
        default:
            setExpanded(false)
            onQueueMediaAction?(action)
        }
    }
}
