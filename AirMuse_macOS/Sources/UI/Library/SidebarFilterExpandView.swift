import AppKit
import Domain
import DesignSystem

// MARK: - SidebarFilterExpandView

/// Compact Liquid Glass floating popover panel that expands to the right of a
/// sidebar filter button (e.g. 首字母 / 地区 / 类型 / 流派) with a multi-column pill grid.
@MainActor
public final class SidebarFilterExpandView: NSView {

    public override var isFlipped: Bool { false }

    public var onSelectOption: ((BrowseFilterOption) -> Void)?
    public var onDismissed: (() -> Void)?

    public private(set) var isExpanded: Bool = false
    public private(set) var title: String = ""
    public private(set) var options: [BrowseFilterOption] = []

    private let glassContainer = NSGlassEffectContainerView(frame: .zero)
    private let morphGlassView = NSGlassEffectView(frame: .zero)
    private let glassContentView = NSView(frame: .zero)
    private let reduceTransparencyFallbackView = NSView(frame: .zero)
    private let expandedContentView = FlippedFilterGridContainerView(frame: .zero)
    private let scrollView = NSScrollView(frame: .zero)
    private let gridCanvas = FlippedFilterGridContainerView(frame: .zero)

    private var cellViews: [FilterGridOptionCellView] = []
    private var localKeyMonitor: Any?
    private var isAnimatingMorph: Bool = false
    private var lastAnchorInSelf: NSRect = .zero
    private var lastContentRectInSelf: NSRect = .zero
    private var columnCount: Int = 3
    private let motionOwnerID = "SidebarFilterExpand-\(UUID().uuidString)"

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

    // MARK: - Hit Testing & Outside Dismiss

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
        scrollView.contentView = clip
        scrollView.drawsBackground = false
        scrollView.applySubtleOverlayScrollbar()
        scrollView.documentView = gridCanvas
        expandedContentView.addSubview(scrollView)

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

    public func configure(title: String, options: [BrowseFilterOption]) {
        self.title = title
        self.options = options
        cellViews.forEach { $0.removeFromSuperview() }
        cellViews.removeAll()

        let isCompactAlphabet = options.count >= 16 && options.allSatisfy { $0.title.count <= 2 }
        if isCompactAlphabet {
            columnCount = 6
        } else if options.count <= 4 {
            columnCount = 2
        } else {
            columnCount = 3
        }

        for option in options {
            let cell = FilterGridOptionCellView(option: option, isCompact: isCompactAlphabet)
            cell.onClick = { [weak self] in
                guard let self else { return }
                self.setExpanded(false, animated: true)
                self.onSelectOption?(option)
            }
            gridCanvas.addSubview(cell)
            cellViews.append(cell)
        }
        needsLayout = true
    }

    // MARK: - Geometry

    private func preferredExpandedFrame(
        anchorInSelf: NSRect,
        contentDisplayRectInSelf: NSRect
    ) -> NSRect {
        let padding: CGFloat = 8
        let gap: CGFloat = 4
        let rowH: CGFloat = 28
        let rows = max(1, Int(ceil(Double(options.count) / Double(max(1, columnCount)))))
        let idealH = padding * 2 + CGFloat(rows) * rowH + CGFloat(max(0, rows - 1)) * gap

        let idealW: CGFloat
        if columnCount >= 6 {
            idealW = 224
        } else if columnCount == 2 {
            idealW = 156
        } else {
            idealW = 228
        }

        let maxW = max(140, contentDisplayRectInSelf.width - 12)
        let targetW = min(maxW, idealW)
        let maxH = max(90, contentDisplayRectInSelf.height - 16)
        let targetH = min(maxH, idealH)

        let margin: CGFloat = 8
        let rawX = anchorInSelf.maxX + 8
        let x = min(max(margin, rawX), max(margin, bounds.width - targetW - margin))
        let topEdge = min(anchorInSelf.maxY + 4, bounds.height - margin)
        let rawY = topEdge - targetH
        let y = max(margin, min(rawY, bounds.height - targetH - margin))
        return NSRect(x: x, y: y, width: targetW, height: targetH)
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

    // MARK: - Expand / Collapse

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
            : NSRect(x: 12, y: max(10, bounds.height - 120), width: 110, height: 28)
        let expandedFrame = preferredExpandedFrame(anchorInSelf: collapsedFrame, contentDisplayRectInSelf: lastContentRectInSelf)
        let targetFrame = shouldShow ? expandedFrame : collapsedFrame
        let targetRadius: CGFloat = shouldShow ? 14 : 8

        if shouldShow {
            installKeyMonitor()
            isHidden = false
            expandedContentView.isHidden = false
            morphGlassView.isHidden = false
            let useGlass = GlassInteractionCoordinator.shared.isEnhancedMode && !MotionCoordinator.shared.isReduceTransparencyEnabled
            morphGlassView.style = useGlass ? .regular : .clear
            reduceTransparencyFallbackView.isHidden = useGlass
            layoutMorphSubviews(in: NSRect(origin: .zero, size: expandedFrame.size))
        } else {
            removeKeyMonitor()
            morphGlassView.style = .clear
        }

        let key = TransitionKey(owner: motionOwnerID, channel: "sidebarFilterDock")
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
            morphGlassView.cornerRadius = 8
            expandedContentView.alphaValue = 0.0
        } else if let presFrame = morphGlassView.layer?.presentation()?.frame, presFrame.width > 0 {
            morphGlassView.frame = presFrame
        }

        let duration = shouldShow ? 0.28 : 0.22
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
        reduceTransparencyFallbackView.layer?.cornerRadius = isExpanded ? 14 : 8
        expandedContentView.frame = rect
        scrollView.frame = NSRect(x: 0, y: 0, width: max(20, rect.width), height: max(20, rect.height))

        let padding: CGFloat = 8
        let gap: CGFloat = 4
        let cols = max(1, columnCount)
        let rowH: CGFloat = 28
        let usableW = max(20, rect.width - padding * 2)
        let cellW = floor((usableW - CGFloat(cols - 1) * gap) / CGFloat(cols))
        let rows = max(1, Int(ceil(Double(cellViews.count) / Double(cols))))
        let canvasH = padding * 2 + CGFloat(rows) * rowH + CGFloat(max(0, rows - 1)) * gap
        gridCanvas.frame = NSRect(x: 0, y: 0, width: rect.width, height: max(rect.height, canvasH))

        for (idx, cell) in cellViews.enumerated() {
            let r = idx / cols
            let c = idx % cols
            let x = padding + CGFloat(c) * (cellW + gap)
            let y = padding + CGFloat(r) * (rowH + gap)
            cell.frame = NSRect(x: x, y: y, width: cellW, height: rowH)
        }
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
private final class FlippedFilterGridContainerView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class FilterGridOptionCellView: NSView {
    override var isFlipped: Bool { true }

    let option: BrowseFilterOption
    let isCompact: Bool
    var onClick: (() -> Void)?

    private var trackingArea: NSTrackingArea?
    private var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            needsDisplay = true
        }
    }

    init(option: BrowseFilterOption, isCompact: Bool) {
        self.option = option
        self.isCompact = isCompact
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7)
        if option.isSelected {
            NSColor(calibratedRed: 0.30, green: 0.62, blue: 1.0, alpha: isHovered ? 0.34 : 0.26).setFill()
            path.fill()
            NSColor(calibratedRed: 0.45, green: 0.75, blue: 1.0, alpha: 0.55).setStroke()
            path.lineWidth = 0.75
            path.stroke()
        } else if isHovered {
            NSColor(white: 1.0, alpha: 0.11).setFill()
            path.fill()
        }

        let fontSize: CGFloat = isCompact ? 11.5 : 12.0
        let font = NSFont.systemFont(ofSize: fontSize, weight: option.isSelected ? .semibold : .regular)
        let textColor: NSColor = option.isSelected ? .white : NSColor(white: 0.88, alpha: 1.0)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail

        let textH = ceil(font.ascender - font.descender + 2)
        let textRect = NSRect(x: 3, y: (bounds.height - textH) * 0.5, width: max(8, bounds.width - 6), height: textH)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraph
        ]
        (option.title as NSString).draw(in: textRect, withAttributes: attrs)
    }
}
