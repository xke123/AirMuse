import AppKit
import DesignSystem

// MARK: - MorphingTabSegmentView

/// Custom Liquid Glass capsule tab bar replacing `NSSegmentedControl`.
/// Supports:
/// - Smooth sliding vibrant blue active highlight pill across primary tabs
/// - Active tab downward chevron (`▾`) when the active tab has secondary tags
/// - Rightward morph expansion embedding a rounded inner capsule button displaying the selected secondary tag + `▾`
/// - Clicking the inner capsule toggles the expand panel; clicking the left primary label resets the filter
@MainActor
public final class MorphingTabSegmentView: NSView {

    public override var isFlipped: Bool { true }

    public var onSelectTab: ((Int) -> Void)?
    public var onToggleSubTagExpand: (() -> Void)?
    public var onClearSubTag: (() -> Void)?

    public private(set) var titles: [String] = []
    public private(set) var selectedIndex: Int = 0
    public private(set) var hasSubTags: Bool = false
    public private(set) var selectedSubTagTitle: String? = nil
    public private(set) var isSubTagExpanded: Bool = false

    private let trackView = NSView()
    private let activeHighlightView = NSView()
    private let activeHighlightBorderLayer = CAGradientLayer()
    private var tabButtons: [TabSlotView] = []
    private let caretView = ChevronIndicatorView()
    private let innerChipButton = NSView()
    private let innerChipLabel = NSTextField(labelWithString: "")
    private let innerChipCaret = ChevronIndicatorView()
    private var innerChipTracking: NSTrackingArea?
    private var isInnerChipHovered: Bool = false {
        didSet {
            guard oldValue != isInnerChipHovered else { return }
            updateInnerChipAppearance()
        }
    }

    private let motionID = "MorphingTabSegment-\(UUID().uuidString)"
    private var cachedTabRects: [NSRect] = []
    private var cachedInnerChipRect: NSRect = .zero
    private var cachedActivePrimaryRect: NSRect = .zero

    private let baseFont = NSFont.systemFont(ofSize: 12.0, weight: .medium)
    private let activeFont = NSFont.systemFont(ofSize: 12.0, weight: .semibold)
    private let innerChipFont = NSFont.systemFont(ofSize: 11.0, weight: .medium)

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    isolated deinit {
        MotionCoordinator.shared.cancelAll(owner: motionID)
    }

    private func setup() {
        wantsLayer = true

        // Translucent dark track
        trackView.wantsLayer = true
        trackView.layer?.backgroundColor = NSColor(calibratedRed: 14/255.0, green: 15/255.0, blue: 18/255.0, alpha: 0.42).cgColor
        trackView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        trackView.layer?.borderWidth = 0.5
        trackView.layer?.masksToBounds = true
        addSubview(trackView)

        // Sliding vibrant blue active highlight pill
        activeHighlightView.wantsLayer = true
        activeHighlightView.layer?.masksToBounds = true
        activeHighlightBorderLayer.colors = [
            NSColor(calibratedRed: 0.19, green: 0.59, blue: 1.0, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.04, green: 0.45, blue: 1.0, alpha: 1.0).cgColor
        ]
        activeHighlightBorderLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        activeHighlightBorderLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        activeHighlightView.layer?.insertSublayer(activeHighlightBorderLayer, at: 0)
        activeHighlightView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.28).cgColor
        activeHighlightView.layer?.borderWidth = 0.5
        activeHighlightView.layer?.shadowColor = NSColor(calibratedRed: 0.04, green: 0.45, blue: 1.0, alpha: 0.45).cgColor
        activeHighlightView.layer?.shadowOpacity = 1.0
        activeHighlightView.layer?.shadowRadius = 6
        activeHighlightView.layer?.shadowOffset = CGSize(width: 0, height: -1)
        trackView.addSubview(activeHighlightView)

        // Downward chevron used when active tab has sub-tags and none is selected
        caretView.lineWidth = 1.9
        caretView.strokeColor = NSColor(white: 1.0, alpha: 0.96)
        caretView.isHidden = true
        trackView.addSubview(caretView)

        // Nested rounded pill button used when a secondary tag is selected
        innerChipButton.wantsLayer = true
        innerChipButton.layer?.masksToBounds = true
        innerChipButton.layer?.borderWidth = 0.5
        innerChipButton.isHidden = true
        innerChipButton.alphaValue = 0.0
        trackView.addSubview(innerChipButton)

        innerChipLabel.font = innerChipFont
        innerChipLabel.textColor = NSColor(white: 0.98, alpha: 1.0)
        innerChipLabel.usesSingleLineMode = true
        innerChipLabel.lineBreakMode = .byClipping
        innerChipLabel.alignment = .left
        innerChipButton.addSubview(innerChipLabel)

        innerChipCaret.lineWidth = 1.75
        innerChipCaret.strokeColor = NSColor(white: 1.0, alpha: 0.95)
        innerChipButton.addSubview(innerChipCaret)

        updateInnerChipAppearance()
    }

    private func updateInnerChipAppearance() {
        let alpha: CGFloat = isInnerChipHovered ? 0.52 : 0.36
        innerChipButton.layer?.backgroundColor = NSColor(calibratedRed: 0.03, green: 0.09, blue: 0.20, alpha: alpha).cgColor
        innerChipButton.layer?.borderColor = NSColor(white: 1.0, alpha: isInnerChipHovered ? 0.36 : 0.24).cgColor
    }

    // MARK: - Public API

    public var activeTabFrame: NSRect {
        guard cachedTabRects.indices.contains(selectedIndex) else { return bounds }
        return convert(cachedTabRects[selectedIndex], from: trackView)
    }

    public func setTabs(_ newTitles: [String], selectedIndex: Int = 0) {
        guard !newTitles.isEmpty else { return }
        self.titles = newTitles
        self.selectedIndex = min(max(0, selectedIndex), newTitles.count - 1)

        tabButtons.forEach { $0.removeFromSuperview() }
        tabButtons.removeAll()

        for title in newTitles {
            let slot = TabSlotView(title: title, baseFont: baseFont, activeFont: activeFont)
            trackView.addSubview(slot, positioned: .above, relativeTo: activeHighlightView)
            tabButtons.append(slot)
        }
        trackView.addSubview(caretView, positioned: .above, relativeTo: nil)
        trackView.addSubview(innerChipButton, positioned: .above, relativeTo: nil)

        relayoutGeometry(animated: false)
    }

    public func selectTab(_ index: Int, animated: Bool = false) {
        guard index >= 0 && index < titles.count else { return }
        selectedIndex = index
        relayoutGeometry(animated: animated)
    }

    public func setSubTagState(
        hasSubTags: Bool,
        selectedTitle: String?,
        isExpanded: Bool,
        animated: Bool = true
    ) {
        let normalizedTitle = selectedTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = (normalizedTitle?.isEmpty == false) ? normalizedTitle : nil

        let changed = (self.hasSubTags != hasSubTags)
            || (self.selectedSubTagTitle != resolvedTitle)
            || (self.isSubTagExpanded != isExpanded)

        self.hasSubTags = hasSubTags
        self.selectedSubTagTitle = resolvedTitle
        self.isSubTagExpanded = isExpanded

        if let resolvedTitle {
            innerChipLabel.stringValue = resolvedTitle
        }

        if changed {
            // Update parent layout first if needed so bounds.width matches the new preferred width
            if let superview {
                superview.needsLayout = true
                superview.layoutSubtreeIfNeeded()
            }
            relayoutGeometry(animated: animated)
        }
    }

    /// Computes ideal width needed to display all tabs comfortably at the given maxWidth.
    public func preferredWidth(maxWidth: CGFloat) -> CGFloat {
        guard !titles.isEmpty else { return 80 }
        let total = computeMetrics(maxWidth: maxWidth).totalWidth
        return min(maxWidth, max(80, total))
    }

    // MARK: - Geometry Computation

    private struct LayoutMetrics {
        let tabRects: [NSRect]
        let primaryLabelRects: [NSRect]
        let caretRect: NSRect
        let innerChipRect: NSRect
        let totalWidth: CGFloat
    }

    private func textWidth(_ string: String, font: NSFont) -> CGFloat {
        ceil((string as NSString).size(withAttributes: [.font: font]).width)
    }

    private func computeMetrics(maxWidth: CGFloat) -> LayoutMetrics {
        let h = max(22, bounds.height)
        let pad: CGFloat = 2
        let slotH = max(18, h - pad * 2)
        let showInnerChip = hasSubTags && (selectedSubTagTitle != nil)
        let showStandaloneCaret = hasSubTags && (selectedSubTagTitle == nil)

        let activePadL: CGFloat = 11
        let activePadR: CGFloat = showInnerChip ? 4 : 10
        let inactivePadX: CGFloat = showInnerChip ? 8 : (titles.count >= 5 ? 8 : 11)

        let caretW: CGFloat = 12
        let caretGap: CGFloat = 4

        var widths: [CGFloat] = []
        var labelWidths: [CGFloat] = []
        var innerChipW: CGFloat = 0

        if showInnerChip, let subTitle = selectedSubTagTitle {
            innerChipLabel.stringValue = subTitle
            let labelW = ceil(innerChipLabel.intrinsicContentSize.width) + 4
            let innerCaretW: CGFloat = 11
            innerChipW = labelW + 7 + 3 + innerCaretW + 6 // 7pt left + label + 3pt gap + caret + 6pt right
        }

        for (i, title) in titles.enumerated() {
            let isActive = (i == selectedIndex)
            let font = isActive ? activeFont : baseFont
            let tw = textWidth(title, font: font)
            labelWidths.append(tw)

            if isActive {
                var w = activePadL + tw + activePadR
                if showStandaloneCaret {
                    w += caretGap + caretW
                } else if showInnerChip {
                    w += 5 + innerChipW
                }
                widths.append(w)
            } else {
                widths.append(inactivePadX + tw + inactivePadX)
            }
        }

        var sumW = widths.reduce(0, +) + pad * 2
        let availableW = max(80, maxWidth)

        // If tight on narrow widths, tighten inactive tabs first so the selected sub-tag stays untruncated
        if sumW > availableW {
            var overflow = sumW - availableW
            let inactiveIndices = titles.indices.filter { $0 != selectedIndex }
            let perCut = overflow / CGFloat(max(1, inactiveIndices.count))
            for idx in inactiveIndices {
                let minTabW = labelWidths[idx] + 12 // 6pt padding each side
                let cut = min(perCut, max(0, widths[idx] - minTabW))
                widths[idx] -= cut
                overflow -= cut
            }
            if overflow > 0 {
                let perHardCut = overflow / CGFloat(max(1, inactiveIndices.count))
                for idx in inactiveIndices {
                    let minTabW = max(24, labelWidths[idx] * 0.7 + 6)
                    let cut = min(perHardCut, max(0, widths[idx] - minTabW))
                    widths[idx] -= cut
                    overflow -= cut
                }
            }
            if overflow > 0 && showInnerChip {
                let minChipW: CGFloat = 46
                let reducible = max(0, innerChipW - minChipW)
                let cut = min(reducible, overflow)
                innerChipW -= cut
                widths[selectedIndex] -= cut
                innerChipLabel.lineBreakMode = .byTruncatingTail
            } else {
                innerChipLabel.lineBreakMode = .byClipping
            }
            sumW = widths.reduce(0, +) + pad * 2
        }

        // Center-distribute extra room if the caller gave us a fixed width larger than sumW
        let effectiveW = min(availableW, sumW)
        var xCursor = pad
        if bounds.width > sumW + 1 {
            // Keep track snug to content; `LibraryTopBarView` centers `MorphingTabSegmentView`
            xCursor = pad
        }

        var rects: [NSRect] = []
        var pRects: [NSRect] = []
        var caretRect: NSRect = .zero
        var chipRect: NSRect = .zero

        for i in titles.indices {
            let w = widths[i]
            let r = NSRect(x: xCursor, y: pad, width: w, height: slotH)
            rects.append(r)

            if i == selectedIndex {
                if showInnerChip {
                    let chipH = max(16, slotH - 4)
                    let chipX = r.maxX - 3 - innerChipW
                    let chipY = r.minY + (slotH - chipH) * 0.5
                    chipRect = NSRect(x: chipX, y: chipY, width: innerChipW, height: chipH)
                    pRects.append(NSRect(x: r.minX + activePadL, y: r.minY, width: max(12, chipX - r.minX - activePadL - 4), height: slotH))
                } else if showStandaloneCaret {
                    let cy = r.minY + (slotH - caretW) * 0.5
                    caretRect = NSRect(x: r.maxX - activePadR - caretW, y: cy, width: caretW, height: caretW)
                    pRects.append(NSRect(x: r.minX + activePadL, y: r.minY, width: max(12, caretRect.minX - r.minX - activePadL - caretGap), height: slotH))
                } else {
                    pRects.append(r)
                }
            } else {
                pRects.append(r)
            }

            xCursor += w
        }

        return LayoutMetrics(
            tabRects: rects,
            primaryLabelRects: pRects,
            caretRect: caretRect,
            innerChipRect: chipRect,
            totalWidth: effectiveW
        )
    }

    public override func layout() {
        super.layout()
        trackView.frame = bounds
        trackView.layer?.cornerRadius = bounds.height * 0.5
        relayoutGeometry(animated: false)
    }

    private func relayoutGeometry(animated: Bool) {
        guard !titles.isEmpty, bounds.width > 10, bounds.height > 10 else { return }
        let metrics = computeMetrics(maxWidth: bounds.width)
        let trackW = min(bounds.width, metrics.totalWidth)
        trackView.frame = NSRect(x: floor((bounds.width - trackW) * 0.5), y: 0, width: trackW, height: bounds.height)
        trackView.layer?.cornerRadius = bounds.height * 0.5

        cachedTabRects = metrics.tabRects
        cachedInnerChipRect = metrics.innerChipRect
        cachedActivePrimaryRect = metrics.primaryLabelRects[selectedIndex]

        let targetActiveRect = metrics.tabRects[selectedIndex]
        let targetRadius = targetActiveRect.height * 0.5
        let showInnerChip = hasSubTags && (selectedSubTagTitle != nil)
        let showStandaloneCaret = hasSubTags && (selectedSubTagTitle == nil)

        for (i, slot) in tabButtons.enumerated() {
            let isActive = (i == selectedIndex)
            slot.setActive(isActive)
            if isActive && (showInnerChip || showStandaloneCaret) {
                slot.labelAlignment = .left
                slot.labelInsetLeft = metrics.primaryLabelRects[i].minX - metrics.tabRects[i].minX
            } else {
                slot.labelAlignment = .center
                slot.labelInsetLeft = 0
            }
        }

        caretView.setExpanded(isSubTagExpanded, animated: animated && !MotionCoordinator.shared.isReduceMotionEnabled && window != nil)
        innerChipCaret.setExpanded(isSubTagExpanded, animated: animated && !MotionCoordinator.shared.isReduceMotionEnabled && window != nil)

        if showInnerChip {
            innerChipButton.isHidden = false
            innerChipButton.layer?.cornerRadius = metrics.innerChipRect.height * 0.5
            let innerW = metrics.innerChipRect.width
            let innerH = metrics.innerChipRect.height
            let caretSize: CGFloat = 11
            let innerLabelW = max(12, innerW - 7 - 3 - caretSize - 6)
            innerChipCaret.frame = NSRect(x: innerW - 6 - caretSize, y: (innerH - caretSize) * 0.5, width: caretSize, height: caretSize)
            innerChipLabel.frame = NSRect(x: 7, y: floor((innerH - 16) * 0.5), width: innerLabelW, height: 16)
        } else {
            innerChipButton.alphaValue = 0.0
            innerChipButton.isHidden = true
        }

        if showStandaloneCaret {
            caretView.isHidden = false
        } else {
            caretView.isHidden = true
        }

        let shouldAnimate = animated && !MotionCoordinator.shared.isReduceMotionEnabled && window != nil
        let key = TransitionKey(owner: motionID, channel: "morph")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .controlInteraction)

        if !shouldAnimate {
            for (i, slot) in tabButtons.enumerated() {
                slot.frame = metrics.tabRects[i]
            }
            activeHighlightView.frame = targetActiveRect
            activeHighlightView.layer?.cornerRadius = targetRadius
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            activeHighlightBorderLayer.frame = activeHighlightView.bounds
            CATransaction.commit()
            if showStandaloneCaret {
                caretView.frame = metrics.caretRect
            }
            if showInnerChip {
                innerChipButton.frame = metrics.innerChipRect
                innerChipButton.alphaValue = 1.0
            }
            updateInnerChipTrackingArea()
            _ = MotionCoordinator.shared.complete(ticket)
            return
        }

        // Capture live frame for interruptible animation
        if let pres = activeHighlightView.layer?.presentation()?.frame, pres.width > 0 {
            activeHighlightView.frame = pres
        }
        if showInnerChip {
            innerChipButton.isHidden = false
            innerChipButton.frame = metrics.innerChipRect
        }
        if showStandaloneCaret {
            caretView.frame = metrics.caretRect
        }

        MotionCoordinator.shared.animate(
            duration: 0.26,
            timingFunction: .easeOut,
            ticket: ticket,
            action: {
                for (i, slot) in self.tabButtons.enumerated() {
                    slot.animator().frame = metrics.tabRects[i]
                }
                self.activeHighlightView.animator().frame = targetActiveRect
                self.activeHighlightView.layer?.cornerRadius = targetRadius
                self.innerChipButton.animator().alphaValue = showInnerChip ? 1.0 : 0.0
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.24)
                self.activeHighlightBorderLayer.frame = NSRect(origin: .zero, size: targetActiveRect.size)
                CATransaction.commit()
            },
            completion: { [weak self] committed in
                guard committed, let self else { return }
                self.activeHighlightBorderLayer.frame = self.activeHighlightView.bounds
                self.updateInnerChipTrackingArea()
            }
        )
    }

    private func updateInnerChipTrackingArea() {
        if let existing = innerChipTracking {
            innerChipButton.removeTrackingArea(existing)
            innerChipTracking = nil
        }
        guard !innerChipButton.isHidden else { return }
        let area = NSTrackingArea(
            rect: innerChipButton.bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        innerChipButton.addTrackingArea(area)
        innerChipTracking = area
    }

    public override func mouseEntered(with event: NSEvent) {
        isInnerChipHovered = true
    }

    public override func mouseExited(with event: NSEvent) {
        isInnerChipHovered = false
    }

    public override func mouseUp(with event: NSEvent) {
        let ptInTrack = trackView.convert(event.locationInWindow, from: nil)
        guard trackView.bounds.contains(ptInTrack) else { return }

        // Check inner sub-tag capsule click first
        if hasSubTags && selectedSubTagTitle != nil && !innerChipButton.isHidden && cachedInnerChipRect.contains(ptInTrack) {
            onToggleSubTagExpand?()
            return
        }

        for (i, rect) in cachedTabRects.enumerated() where rect.contains(ptInTrack) {
            if i == selectedIndex {
                if hasSubTags {
                    if selectedSubTagTitle != nil {
                        onClearSubTag?()
                    } else {
                        onToggleSubTagExpand?()
                    }
                }
            } else {
                selectedIndex = i
                onSelectTab?(i)
            }
            return
        }
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

// MARK: - TabSlotView

@MainActor
private final class TabSlotView: NSView {
    override var isFlipped: Bool { true }

    private let titleLabel = NSTextField(labelWithString: "")
    private let baseFont: NSFont
    private let activeFont: NSFont
    private var isActive: Bool = false

    var labelAlignment: NSTextAlignment = .center {
        didSet {
            titleLabel.alignment = labelAlignment
            needsLayout = true
        }
    }

    var labelInsetLeft: CGFloat = 0 {
        didSet { needsLayout = true }
    }

    init(title: String, baseFont: NSFont, activeFont: NSFont) {
        self.baseFont = baseFont
        self.activeFont = activeFont
        super.init(frame: .zero)
        wantsLayer = true
        titleLabel.stringValue = title
        titleLabel.font = baseFont
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = NSColor(white: 0.78, alpha: 1.0)
        addSubview(titleLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setActive(_ active: Bool) {
        isActive = active
        titleLabel.font = active ? activeFont : baseFont
        titleLabel.textColor = active ? .white : NSColor(white: 0.76, alpha: 1.0)
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let textH: CGFloat = 16
        if labelAlignment == .left {
            titleLabel.frame = NSRect(x: labelInsetLeft, y: (h - textH) * 0.5, width: max(12, bounds.width - labelInsetLeft - 4), height: textH)
        } else {
            titleLabel.frame = NSRect(x: 2, y: (h - textH) * 0.5, width: max(12, bounds.width - 4), height: textH)
        }
    }
}

// MARK: - ChevronIndicatorView

/// Draws a bold, mathematically centered downward chevron that rotates smoothly around its
/// geometric center via `CGContext` without ever mutating `layer.anchorPoint`.
@MainActor
private final class ChevronIndicatorView: NSView {
    override var isFlipped: Bool { true }

    var lineWidth: CGFloat = 1.9 {
        didSet { needsDisplay = true }
    }

    var strokeColor: NSColor = NSColor(white: 1.0, alpha: 0.96) {
        didSet { needsDisplay = true }
    }

    private var currentAngle: CGFloat = 0
    private var targetAngle: CGFloat = 0
    private var driverID: UUID?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        if let id = driverID {
            MotionCoordinator.shared.displayDriver.stop(id: id)
        }
    }

    func setExpanded(_ expanded: Bool, animated: Bool) {
        let nextAngle: CGFloat = expanded ? .pi : 0
        guard abs(targetAngle - nextAngle) > 0.001 || abs(currentAngle - nextAngle) > 0.001 else {
            return
        }
        targetAngle = nextAngle
        if let id = driverID {
            MotionCoordinator.shared.displayDriver.stop(id: id)
            driverID = nil
        }
        guard animated, window != nil else {
            currentAngle = nextAngle
            needsDisplay = true
            return
        }
        let startAngle = currentAngle
        var elapsed: TimeInterval = 0
        let duration: TimeInterval = 0.22
        driverID = MotionCoordinator.shared.displayDriver.start { [weak self] dt, _ in
            guard let self else { return false }
            elapsed += dt
            let t = min(1.0, elapsed / duration)
            let eased = 1.0 - pow(1.0 - t, 3.0)
            self.currentAngle = startAngle + (self.targetAngle - startAngle) * CGFloat(eased)
            self.needsDisplay = true
            if t >= 1.0 {
                self.currentAngle = self.targetAngle
                self.driverID = nil
                return false
            }
            return true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width
        let h = bounds.height
        guard w > 2, h > 2 else { return }

        ctx.saveGState()
        ctx.translateBy(x: w * 0.5, y: h * 0.5)
        ctx.rotate(by: currentAngle)

        let halfW = min(w, h) * 0.32
        let halfH = min(w, h) * 0.17

        let path = CGMutablePath()
        path.move(to: CGPoint(x: -halfW, y: -halfH))
        path.addLine(to: CGPoint(x: 0, y: halfH))
        path.addLine(to: CGPoint(x: halfW, y: -halfH))

        ctx.addPath(path)
        ctx.setStrokeColor(strokeColor.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }
}
