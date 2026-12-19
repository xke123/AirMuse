import AppKit
import Domain
import DesignSystem

// MARK: - ChartCountryExpandView

/// Liquid Glass morphing expand panel for selecting Charts country/region,
/// replicating `LiquidFusionQueueDockView`'s native glass hierarchy and interruptible
/// morph animation, sized to half the height of the content display area.
@MainActor
public final class ChartCountryExpandView: NSView {

    // Non-flipped to match NSGlassEffectContainerView and LiquidFusionQueueDockView.
    public override var isFlipped: Bool { false }

    public var onSelectOption: ((BrowseFilterOption) -> Void)?
    public var onDismissed: (() -> Void)?

    public private(set) var isExpanded: Bool = false
    public private(set) var options: [BrowseFilterOption] = []

    // MARK: - Native Glass Hierarchy (mirrors LiquidFusionQueueDockView)

    private let glassContainer = NSGlassEffectContainerView(frame: .zero)
    private let morphGlassView = NSGlassEffectView(frame: .zero)
    private let glassContentView = NSView(frame: .zero)
    private let reduceTransparencyFallbackView = NSView(frame: .zero)
    private let expandedContentView = FlippedCountryContainerView(frame: .zero)
    private let scrollView = NSScrollView(frame: .zero)
    private let rowsStack = NSStackView()

    private var rowViews: [CountryOptionRowView] = []
    private var localKeyMonitor: Any?
    private var hoverTrackingArea: NSTrackingArea?
    private var hoveredRowIndex: Int?
    private var isAnimatingMorph: Bool = false
    private var lastAnchorInSelf: NSRect = .zero
    private var lastContentRectInSelf: NSRect = .zero
    private let motionOwnerID = "ChartCountryExpand-\(UUID().uuidString)"

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    isolated deinit {
        removeKeyMonitor()
        NotificationCenter.default.removeObserver(self)
        MotionCoordinator.shared.cancelAll(owner: motionOwnerID)
    }

    // MARK: - Hit Testing (mirrors LiquidFusionQueueDockView)

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, isExpanded else { return nil }
        let localPt = convert(point, from: superview)
        if morphGlassView.frame.contains(localPt) {
            return super.hitTest(point) ?? expandedContentView
        }
        return bounds.contains(localPt) ? self : nil
    }

    public override func mouseDown(with event: NSEvent) {
        if isExpanded {
            let pt = convert(event.locationInWindow, from: nil)
            if !morphGlassView.frame.contains(pt) {
                collapseFromOutside()
                return
            }
        }
        super.mouseDown(with: event)
    }

    public override func rightMouseDown(with event: NSEvent) {
        if isExpanded {
            let pt = convert(event.locationInWindow, from: nil)
            if !morphGlassView.frame.contains(pt) {
                collapseFromOutside()
                return
            }
        }
        super.rightMouseDown(with: event)
    }

    private func collapseFromOutside() {
        setExpanded(false, animated: true)
        onDismissed?()
    }

    // MARK: - Setup

    private func setupUI() {
        wantsLayer = true
        isHidden = true

        glassContainer.autoresizingMask = [.width, .height]
        addSubview(glassContainer)

        morphGlassView.style = .clear
        morphGlassView.cornerRadius = 11
        morphGlassView.isHidden = true
        glassContentView.wantsLayer = true
        morphGlassView.contentView = glassContentView
        glassContainer.addSubview(morphGlassView)

        reduceTransparencyFallbackView.wantsLayer = true
        reduceTransparencyFallbackView.layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.96).cgColor
        reduceTransparencyFallbackView.layer?.cornerRadius = 14
        reduceTransparencyFallbackView.layer?.borderWidth = 0.5
        reduceTransparencyFallbackView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.16).cgColor
        reduceTransparencyFallbackView.isHidden = true
        glassContentView.addSubview(reduceTransparencyFallbackView)

        expandedContentView.wantsLayer = true
        expandedContentView.isHidden = true
        expandedContentView.alphaValue = 0.0
        glassContentView.addSubview(expandedContentView)

        let clip = FlippedClipView()
        clip.drawsBackground = false
        clip.postsBoundsChangedNotifications = true
        scrollView.contentView = clip
        scrollView.drawsBackground = false
        scrollView.applySubtleOverlayScrollbar()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScrollBoundsChanged),
            name: NSView.boundsDidChangeNotification,
            object: clip
        )

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 2
        rowsStack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = rowsStack
        expandedContentView.addSubview(scrollView)

        NSLayoutConstraint.activate([
            rowsStack.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            rowsStack.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            rowsStack.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor)
        ])

        updateMaterialMode()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppearanceChange),
            name: GlassInteractionCoordinator.modeDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppearanceChange),
            name: MotionAccessibility.preferencesDidChangeNotification,
            object: nil
        )
    }

    @objc private func handleAppearanceChange() {
        updateMaterialMode()
    }

    private func updateMaterialMode() {
        let useGlass = GlassInteractionCoordinator.shared.isEnhancedMode && !MotionCoordinator.shared.isReduceTransparencyEnabled
        reduceTransparencyFallbackView.isHidden = useGlass
        if isExpanded {
            morphGlassView.style = useGlass ? .regular : .clear
        }
    }

    // MARK: - Configuration

    public func configure(options: [BrowseFilterOption]) {
        self.options = options
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rowViews.removeAll()

        for option in options {
            let row = CountryOptionRowView(option: option)
            row.translatesAutoresizingMaskIntoConstraints = false
            row.heightAnchor.constraint(equalToConstant: 28).isActive = true
            row.onClick = { [weak self] in
                guard let self else { return }
                self.setExpanded(false, animated: true)
                self.onSelectOption?(option)
            }
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor, constant: -12).isActive = true
            rowViews.append(row)
        }
        hoveredRowIndex = nil
        needsLayout = true
    }

    // MARK: - Geometry (height = 1/2 of content display area)

    public func preferredExpandedFrame(
        anchorInSelf: NSRect,
        contentDisplayRectInSelf: NSRect
    ) -> NSRect {
        let targetH = max(120, round(contentDisplayRectInSelf.height * 0.5))
        let maxW = max(120, contentDisplayRectInSelf.width - 12)
        let targetW = min(maxW, min(max(150, round(contentDisplayRectInSelf.width * 0.62)), 220))

        let margin: CGFloat = 8
        let rightEdge = anchorInSelf.maxX
        let x = min(max(margin, rightEdge - targetW), max(margin, bounds.width - targetW - margin))
        let topEdge = anchorInSelf.maxY
        let rawY = topEdge - targetH
        let y = max(margin, rawY)
        let finalH = max(80, min(targetH, topEdge - margin))
        return NSRect(x: x, y: y, width: targetW, height: finalH)
    }

    private func convertRectFromSuperview(_ rect: NSRect) -> NSRect {
        guard let superview else { return rect }
        if superview.isFlipped == isFlipped {
            return rect
        }
        return NSRect(
            x: rect.minX,
            y: superview.bounds.height - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    // MARK: - Expand / Collapse (Interruptible Liquid Fusion Morph)

    public func setExpanded(
        _ expanded: Bool,
        anchorInSuperview: NSRect,
        contentDisplayRectInSuperview: NSRect,
        animated: Bool = true
    ) {
        if let superview {
            frame = superview.bounds
            glassContainer.frame = bounds
        }
        lastAnchorInSelf = convertRectFromSuperview(anchorInSuperview)
        lastContentRectInSelf = convertRectFromSuperview(contentDisplayRectInSuperview)
        setExpanded(expanded, animated: animated)
    }

    public func setExpanded(_ expanded: Bool, animated: Bool = true) {
        let shouldShow = expanded && !options.isEmpty
        if isExpanded == shouldShow && !isAnimatingMorph {
            if !shouldShow { isHidden = true }
            return
        }
        isExpanded = shouldShow

        let collapsedFrame = lastAnchorInSelf.width > 0
            ? lastAnchorInSelf
            : NSRect(x: max(10, bounds.width - 90), y: max(10, bounds.height - 80), width: 72, height: 22)
        let expandedFrame = preferredExpandedFrame(anchorInSelf: collapsedFrame, contentDisplayRectInSelf: lastContentRectInSelf)
        let targetFrame = shouldShow ? expandedFrame : collapsedFrame
        let targetRadius: CGFloat = shouldShow ? 14 : max(8, collapsedFrame.height * 0.5)

        if shouldShow {
            installKeyMonitor()
            isHidden = false
            expandedContentView.isHidden = false
            morphGlassView.isHidden = false
            let useGlass = GlassInteractionCoordinator.shared.isEnhancedMode && !MotionCoordinator.shared.isReduceTransparencyEnabled
            morphGlassView.style = useGlass ? .regular : .clear
            reduceTransparencyFallbackView.isHidden = useGlass
            layoutMorphSubviews(in: NSRect(origin: .zero, size: expandedFrame.size))
            scrollSelectedRowIntoView()
        } else {
            removeKeyMonitor()
            clearHover()
            morphGlassView.style = .clear
        }

        let key = TransitionKey(owner: motionOwnerID, channel: "countryDock")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .stageGeometry)

        if !animated || MotionCoordinator.shared.isReduceMotionEnabled || window == nil {
            isAnimatingMorph = false
            morphGlassView.frame = targetFrame
            morphGlassView.cornerRadius = targetRadius
            expandedContentView.alphaValue = shouldShow ? 1.0 : 0.0
            expandedContentView.isHidden = !shouldShow
            morphGlassView.isHidden = !shouldShow
            isHidden = !shouldShow
            layoutMorphSubviews(in: morphGlassView.bounds)
            _ = MotionCoordinator.shared.complete(ticket)
            return
        }

        isAnimatingMorph = true
        if shouldShow && morphGlassView.frame.width < 1 {
            morphGlassView.frame = collapsedFrame
            morphGlassView.cornerRadius = max(8, collapsedFrame.height * 0.5)
            expandedContentView.alphaValue = 0.0
        } else if let presFrame = morphGlassView.layer?.presentation()?.frame, presFrame.width > 0 {
            morphGlassView.frame = presFrame
        }

        let duration = shouldShow ? 0.36 : 0.30
        MotionCoordinator.shared.animate(
            duration: duration,
            timingFunction: .easeInEaseOut,
            ticket: ticket,
            action: {
                self.morphGlassView.animator().frame = targetFrame
                self.morphGlassView.cornerRadius = targetRadius
                self.expandedContentView.animator().alphaValue = shouldShow ? 1.0 : 0.0
            },
            completion: { [weak self] committed in
                guard let self, committed else { return }
                self.isAnimatingMorph = false
                self.expandedContentView.isHidden = !self.isExpanded
                if !self.isExpanded {
                    self.morphGlassView.isHidden = true
                    self.isHidden = true
                } else {
                    self.layoutMorphSubviews(in: self.morphGlassView.bounds)
                }
            }
        )
    }

    public func refreshLayout(anchorInSuperview: NSRect?, contentDisplayRectInSuperview: NSRect) {
        guard let superview else { return }
        frame = superview.bounds
        glassContainer.frame = bounds
        if let anchorInSuperview {
            lastAnchorInSelf = convertRectFromSuperview(anchorInSuperview)
        }
        lastContentRectInSelf = convertRectFromSuperview(contentDisplayRectInSuperview)
        if isExpanded && !isAnimatingMorph {
            let expandedFrame = preferredExpandedFrame(anchorInSelf: lastAnchorInSelf, contentDisplayRectInSelf: lastContentRectInSelf)
            morphGlassView.frame = expandedFrame
            layoutMorphSubviews(in: morphGlassView.bounds)
        }
    }

    private func layoutMorphSubviews(in rect: NSRect) {
        reduceTransparencyFallbackView.frame = rect
        reduceTransparencyFallbackView.layer?.cornerRadius = isExpanded ? 14 : max(8, lastAnchorInSelf.height * 0.5)
        expandedContentView.frame = rect
        scrollView.frame = NSRect(x: 0, y: 0, width: max(20, rect.width), height: max(20, rect.height))
        updateHoverTrackingArea()
    }

    private func updateHoverTrackingArea() {
        if let existing = hoverTrackingArea {
            expandedContentView.removeTrackingArea(existing)
            hoverTrackingArea = nil
        }
        guard isExpanded else { return }
        let area = NSTrackingArea(
            rect: expandedContentView.bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        expandedContentView.addTrackingArea(area)
        hoverTrackingArea = area
    }

    @objc private func handleScrollBoundsChanged() {
        guard isExpanded else { return }
        updateHoverForCurrentMouseLocation()
    }

    public override func mouseMoved(with event: NSEvent) {
        guard isExpanded else { return }
        updateHoverForCurrentMouseLocation()
    }

    public override func mouseExited(with event: NSEvent) {
        clearHover()
    }

    private func clearHover() {
        if let prev = hoveredRowIndex, rowViews.indices.contains(prev) {
            rowViews[prev].isHovered = false
        }
        hoveredRowIndex = nil
    }

    private func updateHoverForCurrentMouseLocation() {
        guard isExpanded, let win = window else {
            clearHover()
            return
        }
        let mouseInWin = win.mouseLocationOutsideOfEventStream
        let ptInClip = scrollView.contentView.convert(mouseInWin, from: nil)
        guard scrollView.contentView.bounds.contains(ptInClip) else {
            clearHover()
            return
        }
        let ptInStack = rowsStack.convert(mouseInWin, from: nil)
        let newIndex = rowViews.firstIndex(where: { $0.frame.contains(ptInStack) })
        guard newIndex != hoveredRowIndex else { return }
        if let prev = hoveredRowIndex, rowViews.indices.contains(prev) {
            rowViews[prev].isHovered = false
        }
        hoveredRowIndex = newIndex
        if let next = newIndex, rowViews.indices.contains(next) {
            rowViews[next].isHovered = true
        }
    }

    private func scrollSelectedRowIntoView() {
        guard let selectedRow = rowViews.first(where: { $0.isSelectedOption }) else { return }
        rowsStack.layoutSubtreeIfNeeded()
        selectedRow.scrollToVisible(selectedRow.bounds.insetBy(dx: 0, dy: -8))
    }

    public override func viewDidHide() {
        super.viewDidHide()
        removeKeyMonitor()
        MotionCoordinator.shared.cancelAll(owner: motionOwnerID)
        if isExpanded {
            isExpanded = false
            isAnimatingMorph = false
            expandedContentView.isHidden = true
            expandedContentView.alphaValue = 0
            morphGlassView.style = .clear
            morphGlassView.isHidden = true
            isHidden = true
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.isExpanded, let win = self.window, event.window === win else {
                return event
            }
            if event.keyCode == 53 { // Esc
                self.collapseFromOutside()
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }
}

// MARK: - Helpers

@MainActor
private final class FlippedCountryContainerView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class CountryOptionRowView: NSView {
    override var isFlipped: Bool { true }

    let option: BrowseFilterOption
    var isSelectedOption: Bool { option.isSelected }
    var onClick: (() -> Void)?

    private let checkView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            needsDisplay = true
        }
    }

    init(option: BrowseFilterOption) {
        self.option = option
        super.init(frame: .zero)
        wantsLayer = true

        let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .bold)
        checkView.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "当前地区")?
            .withSymbolConfiguration(cfg)
        checkView.contentTintColor = NSColor(calibratedRed: 0.35, green: 0.65, blue: 1.0, alpha: 1.0)
        checkView.isHidden = !option.isSelected
        addSubview(checkView)

        titleLabel.stringValue = option.title
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: option.isSelected ? .semibold : .regular)
        titleLabel.textColor = option.isSelected ? .white : NSColor(white: 0.88, alpha: 1.0)
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        checkView.frame = NSRect(x: 8, y: floor((h - 12) * 0.5), width: 12, height: 12)
        titleLabel.frame = NSRect(x: 26, y: floor((h - 16) * 0.5), width: max(20, bounds.width - 34), height: 16)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7)
        if option.isSelected {
            NSColor(white: 1.0, alpha: isHovered ? 0.18 : 0.12).setFill()
            path.fill()
        } else if isHovered {
            NSColor(white: 1.0, alpha: 0.10).setFill()
            path.fill()
        }
    }
}
