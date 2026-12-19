import AppKit
import Domain
import DesignSystem

// MARK: - BrowseSubTagExpandView

/// Liquid Glass expandable floating panel positioned directly below the top navigation bar
/// presenting ONLY the secondary browse chips (plus a compact bottom-right `恢复全部` button).
/// Uses non-flipped coordinates matching `NSGlassEffectContainerView` so expand/collapse
/// animations cleanly unfurl downward from and retract upward into the active tab pill.
@MainActor
public final class BrowseSubTagExpandView: NSView {

    // Must be non-flipped to match NSGlassEffectContainerView's coordinate system.
    public override var isFlipped: Bool { false }

    public var onSelectChip: ((BrowseChipModel) -> Void)?
    public var onSelectAll: (() -> Void)?
    public var onDismissed: (() -> Void)?
    /// Returns an anchor rect in window coordinates where clicks should NOT auto-dismiss
    /// (so clicking the active tab caret toggles cleanly instead of dismiss+reopen).
    public var excludedWindowRectProvider: (() -> NSRect?)?

    public private(set) var isExpanded: Bool = false
    public private(set) var chips: [BrowseChipModel] = []
    public private(set) var selectedChipID: String? = nil

    // MARK: - Native Liquid Glass Hierarchy

    private let glassContainer = NSGlassEffectContainerView(frame: .zero)
    private let morphGlassView = NSGlassEffectView(frame: .zero)
    private let fallbackView = NSView(frame: .zero)
    private let contentContainer = FlippedClipContainerView(frame: .zero)
    private let scrollView = NSScrollView()
    private let flowContainer = FlowChipsContainerView()

    private var eventMonitor: Any?
    private let motionID = "BrowseSubTagExpand-\(UUID().uuidString)"
    private var lastAnchorRect: NSRect = .zero
    private var lastPanelTopY: CGFloat = 46

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    isolated deinit {
        removeEventMonitor()
        NotificationCenter.default.removeObserver(self)
        MotionCoordinator.shared.cancelAll(owner: motionID)
    }

    private func setup() {
        wantsLayer = true
        isHidden = true

        glassContainer.autoresizingMask = [.width, .height]
        addSubview(glassContainer)

        morphGlassView.style = .regular
        morphGlassView.cornerRadius = 15
        morphGlassView.wantsLayer = true
        morphGlassView.alphaValue = 0.0
        glassContainer.addSubview(morphGlassView)

        fallbackView.wantsLayer = true
        fallbackView.layer?.backgroundColor = NSColor(srgbRed: 24/255.0, green: 26/255.0, blue: 30/255.0, alpha: 0.94).cgColor
        fallbackView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.20).cgColor
        fallbackView.layer?.borderWidth = 0.75
        fallbackView.layer?.cornerRadius = 15
        fallbackView.layer?.masksToBounds = true
        fallbackView.isHidden = true
        morphGlassView.contentView = contentContainer
        addSubview(fallbackView, positioned: .below, relativeTo: glassContainer)

        let clip = FlippedClipView()
        clip.drawsBackground = false
        scrollView.contentView = clip
        scrollView.drawsBackground = false
        scrollView.applySubtleOverlayScrollbar()
        scrollView.documentView = flowContainer
        contentContainer.addSubview(scrollView)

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
        morphGlassView.style = useGlass ? .regular : .clear
        fallbackView.isHidden = useGlass
    }

    // MARK: - Data Configuration

    public func configure(tabTitle: String, chips: [BrowseChipModel], selectedChipID: String?) {
        self.chips = chips
        self.selectedChipID = selectedChipID

        var pillViews: [SubTagPillButton] = []
        for chip in chips {
            let isSelected = (chip.id == selectedChipID)
            let pill = SubTagPillButton(title: chip.title, isSelected: isSelected, style: .tag)
            pill.onClick = { [weak self] in
                self?.onSelectChip?(chip)
            }
            pillViews.append(pill)
        }

        let resetPill = SubTagPillButton(title: "恢复全部", isSelected: false, style: .reset)
        resetPill.onClick = { [weak self] in
            self?.onSelectAll?()
        }

        flowContainer.setPills(pillViews, trailingActionPill: resetPill)
        needsLayout = true
    }

    // MARK: - Target Geometry (Non-Flipped Coordinates: y=0 at bottom, maxY at top)

    /// Computes the panel frame in `self`'s non-flipped coordinate system so the panel's
    /// **top edge** sits exactly `topY` points below the top of `containerBounds` (directly under `topBar`).
    public func preferredPanelFrame(in containerBounds: NSRect, topY: CGFloat) -> NSRect {
        let sideMargin: CGFloat = 10
        let padX: CGFloat = 12
        let padY: CGFloat = 12
        let panelW = max(180, containerBounds.width - sideMargin * 2)
        let innerW = max(140, panelW - padX * 2)
        let flowH = flowContainer.requiredHeight(forWidth: innerW)
        let clampedFlowH = min(220, max(24, flowH))
        let totalH = clampedFlowH + padY * 2
        let maxAllowedH = max(48, containerBounds.height - topY - 12)
        let finalH = min(totalH, maxAllowedH)
        let y = max(8, containerBounds.height - topY - finalH)
        return NSRect(x: sideMargin, y: y, width: panelW, height: finalH)
    }

    private func collapsedAnchorFrame(anchorRect: NSRect, targetPanelFrame: NSRect) -> NSRect {
        let collapsedW = min(targetPanelFrame.width, max(92, anchorRect.width))
        let minX = targetPanelFrame.minX
        let maxX = max(minX, targetPanelFrame.maxX - collapsedW)
        let centeredX = anchorRect.midX - collapsedW * 0.5
        let clampedX = min(maxX, max(minX, centeredX))
        let collapsedH: CGFloat = 18
        // Anchor at the TOP edge of targetPanelFrame so appear expands downward and disappear retracts upward
        return NSRect(x: clampedX, y: targetPanelFrame.maxY - collapsedH, width: collapsedW, height: collapsedH)
    }

    // MARK: - Liquid Glass Appear / Disappear Animation

    public func setExpanded(
        _ expanded: Bool,
        anchorRect: NSRect,
        topY: CGFloat? = nil,
        animated: Bool = true
    ) {
        if let topY { lastPanelTopY = topY }
        lastAnchorRect = anchorRect

        let shouldShow = expanded && !chips.isEmpty
        if isExpanded == shouldShow && !isHidden == shouldShow {
            return
        }
        isExpanded = shouldShow

        guard let superBounds = superview?.bounds, superBounds.width > 20 else {
            isHidden = !shouldShow
            return
        }

        let targetPanel = preferredPanelFrame(in: superBounds, topY: lastPanelTopY)
        let collapsedPanel = collapsedAnchorFrame(anchorRect: anchorRect, targetPanelFrame: targetPanel)

        if shouldShow {
            frame = superBounds
            glassContainer.frame = bounds
            installEventMonitor()
            isHidden = false
            updateMaterialMode()
        } else {
            removeEventMonitor()
        }

        let key = TransitionKey(owner: motionID, channel: "expand")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .controlInteraction)

        if !animated || MotionCoordinator.shared.isReduceMotionEnabled || window == nil {
            let finalRect = shouldShow ? targetPanel : collapsedPanel
            morphGlassView.frame = finalRect
            morphGlassView.cornerRadius = shouldShow ? 15 : 9
            morphGlassView.alphaValue = shouldShow ? 1.0 : 0.0
            fallbackView.frame = finalRect
            fallbackView.alphaValue = shouldShow ? 1.0 : 0.0
            contentContainer.alphaValue = shouldShow ? 1.0 : 0.0
            layoutContent(in: finalRect.size)
            isHidden = !shouldShow
            _ = MotionCoordinator.shared.complete(ticket)
            return
        }

        if shouldShow {
            // Start collapsed right below the active tab pill
            morphGlassView.frame = collapsedPanel
            morphGlassView.cornerRadius = 9
            morphGlassView.alphaValue = 0.0
            fallbackView.frame = collapsedPanel
            fallbackView.alphaValue = 0.0
            contentContainer.alphaValue = 0.0
            layoutContent(in: targetPanel.size)

            MotionCoordinator.shared.animate(
                duration: 0.28,
                timingFunction: .easeOut,
                ticket: ticket,
                action: {
                    self.morphGlassView.animator().frame = targetPanel
                    self.morphGlassView.animator().alphaValue = 1.0
                    self.morphGlassView.cornerRadius = 15
                    self.fallbackView.animator().frame = targetPanel
                    self.fallbackView.animator().alphaValue = 1.0
                    self.contentContainer.animator().alphaValue = 1.0
                },
                completion: { [weak self] committed in
                    guard committed, let self, self.isExpanded else { return }
                    self.layoutContent(in: self.morphGlassView.bounds.size)
                }
            )
        } else {
            // Capture live presentation frame for seamless mid-flight reversal
            if let pres = morphGlassView.layer?.presentation()?.frame, pres.width > 0 {
                morphGlassView.frame = pres
                fallbackView.frame = pres
            }

            MotionCoordinator.shared.animate(
                duration: 0.22,
                timingFunction: .easeInEaseOut,
                ticket: ticket,
                action: {
                    self.contentContainer.animator().alphaValue = 0.0
                    self.morphGlassView.animator().frame = collapsedPanel
                    self.morphGlassView.animator().alphaValue = 0.0
                    self.morphGlassView.cornerRadius = 9
                    self.fallbackView.animator().frame = collapsedPanel
                    self.fallbackView.animator().alphaValue = 0.0
                },
                completion: { [weak self] committed in
                    guard committed, let self else { return }
                    if !self.isExpanded {
                        self.isHidden = true
                    }
                }
            )
        }
    }

    public func refreshLayout(topY: CGFloat? = nil) {
        guard let superBounds = superview?.bounds, superBounds.width > 20 else { return }
        if let topY { lastPanelTopY = topY }
        frame = superBounds
        glassContainer.frame = bounds
        if isExpanded {
            let targetPanel = preferredPanelFrame(in: superBounds, topY: lastPanelTopY)
            morphGlassView.frame = targetPanel
            fallbackView.frame = targetPanel
            layoutContent(in: targetPanel.size)
        }
    }

    private func layoutContent(in size: NSSize) {
        let w = size.width
        let h = size.height
        let padX: CGFloat = 12
        let padY: CGFloat = 12
        contentContainer.frame = NSRect(origin: .zero, size: size)

        let scrollW = max(40, w - padX * 2)
        let scrollH = max(24, h - padY * 2)
        scrollView.frame = NSRect(x: padX, y: padY, width: scrollW, height: scrollH)
        let flowH = flowContainer.requiredHeight(forWidth: scrollW)
        flowContainer.frame = NSRect(x: 0, y: 0, width: scrollW, height: max(scrollH, flowH))
        flowContainer.layoutPills(inWidth: scrollW)
    }

    public override func layout() {
        super.layout()
        glassContainer.frame = bounds
        if isExpanded && morphGlassView.frame.width > 10 {
            layoutContent(in: morphGlassView.bounds.size)
        }
    }

    public override func viewDidHide() {
        super.viewDidHide()
        removeEventMonitor()
    }

    // MARK: - Event Monitoring (Outside Click + Esc)

    private func installEventMonitor() {
        removeEventMonitor()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, self.isExpanded, let win = self.window, event.window === win else {
                return event
            }
            if event.type == .keyDown && event.keyCode == 53 { // Esc
                self.setExpanded(false, anchorRect: self.lastAnchorRect)
                self.onDismissed?()
                return nil
            }
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                let ptInSelf = self.convert(event.locationInWindow, from: nil)
                if self.morphGlassView.frame.contains(ptInSelf) {
                    return event
                }
                if let excluded = self.excludedWindowRectProvider?(), excluded.contains(event.locationInWindow) {
                    return event
                }
                self.setExpanded(false, anchorRect: self.lastAnchorRect)
                self.onDismissed?()
            }
            return event
        }
    }

    private func removeEventMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    // MARK: - Z-Axis Hit Test Protection

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, isExpanded else { return nil }
        let local = convert(point, from: superview)
        guard morphGlassView.frame.contains(local) else { return nil }
        return super.hitTest(point) ?? morphGlassView
    }
}

// MARK: - Helpers

@MainActor
private final class FlippedClipContainerView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class FlowChipsContainerView: NSView {
    override var isFlipped: Bool { true }

    private var pills: [SubTagPillButton] = []
    private var trailingActionPill: SubTagPillButton?
    private let hSpacing: CGFloat = 6
    private let vSpacing: CGFloat = 6
    private let pillHeight: CGFloat = 24

    func setPills(_ newPills: [SubTagPillButton], trailingActionPill: SubTagPillButton?) {
        pills.forEach { $0.removeFromSuperview() }
        self.trailingActionPill?.removeFromSuperview()
        pills = newPills
        self.trailingActionPill = trailingActionPill
        pills.forEach { addSubview($0) }
        if let trailingActionPill { addSubview(trailingActionPill) }
    }

    func requiredHeight(forWidth width: CGFloat) -> CGFloat {
        guard (!pills.isEmpty || trailingActionPill != nil), width > 20 else { return 0 }
        var x: CGFloat = 0
        var y: CGFloat = 0
        for pill in pills {
            let pw = min(width, pill.idealWidth)
            if x > 0 && x + pw > width {
                x = 0
                y += pillHeight + vSpacing
            }
            x += pw + hSpacing
        }
        if let action = trailingActionPill {
            let aw = min(width, action.idealWidth)
            let remaining = width - x
            if x > 0 && remaining < aw + 8 {
                y += pillHeight + vSpacing
            }
        }
        return y + pillHeight
    }

    func layoutPills(inWidth width: CGFloat) {
        var x: CGFloat = 0
        var y: CGFloat = 0
        for pill in pills {
            let pw = min(width, pill.idealWidth)
            if x > 0 && x + pw > width {
                x = 0
                y += pillHeight + vSpacing
            }
            pill.frame = NSRect(x: x, y: y, width: pw, height: pillHeight)
            x += pw + hSpacing
        }
        if let action = trailingActionPill {
            let aw = min(width, action.idealWidth)
            let remaining = width - x
            if x > 0 && remaining < aw + 8 {
                y += pillHeight + vSpacing
            }
            action.frame = NSRect(x: max(0, width - aw), y: y, width: aw, height: pillHeight)
        }
    }
}

@MainActor
private final class SubTagPillButton: NSView {
    override var isFlipped: Bool { true }

    enum Style {
        case tag
        case reset
    }

    let title: String
    private let isSelected: Bool
    private let style: Style
    var onClick: (() -> Void)?

    private let font = NSFont.systemFont(ofSize: 12.0, weight: .medium)
    private var trackingArea: NSTrackingArea?
    private var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            needsDisplay = true
        }
    }

    var idealWidth: CGFloat {
        let textW = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        let checkBonus: CGFloat = isSelected ? 14 : 0
        let extraPad: CGFloat = (style == .reset) ? 24 : 20
        return textW + checkBonus + extraPad
    }

    init(title: String, isSelected: Bool, style: Style = .tag) {
        self.title = title
        self.isSelected = isSelected
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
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
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height * 0.5, yRadius: bounds.height * 0.5)
        switch style {
        case .tag:
            if isSelected {
                NSColor(calibratedRed: 0.04, green: 0.45, blue: 1.0, alpha: 0.95).setFill()
                path.fill()
                NSColor(white: 1.0, alpha: 0.30).setStroke()
                path.lineWidth = 0.75
                path.stroke()
            } else if isHovered {
                NSColor(white: 1.0, alpha: 0.16).setFill()
                path.fill()
                NSColor(white: 1.0, alpha: 0.18).setStroke()
                path.lineWidth = 0.5
                path.stroke()
            } else {
                NSColor(white: 1.0, alpha: 0.08).setFill()
                path.fill()
                NSColor(white: 1.0, alpha: 0.10).setStroke()
                path.lineWidth = 0.5
                path.stroke()
            }
        case .reset:
            NSColor(white: 1.0, alpha: isHovered ? 0.18 : 0.09).setFill()
            path.fill()
            NSColor(white: 1.0, alpha: isHovered ? 0.55 : 0.34).setStroke()
            path.lineWidth = 1.0
            path.stroke()
        }

        let display = isSelected ? "✓ \(title)" : title
        let textColor: NSColor
        switch style {
        case .tag:
            textColor = isSelected ? NSColor.white : NSColor(white: isHovered ? 0.98 : 0.86, alpha: 1.0)
        case .reset:
            textColor = NSColor(white: isHovered ? 1.0 : 0.92, alpha: 1.0)
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor
        ]
        let str = NSAttributedString(string: display, attributes: attrs)
        let size = str.size()
        let drawRect = NSRect(
            x: max(6, (bounds.width - size.width) * 0.5),
            y: (bounds.height - size.height) * 0.5,
            width: min(bounds.width - 12, size.width),
            height: size.height
        )
        str.draw(in: drawRect)
    }
}
