import AppKit
import DesignSystem

// MARK: - SidebarCategory

public struct SidebarCategory: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let iconName: String?
    public let groupID: String?
    public let groupTitle: String?

    public init(
        id: String,
        title: String,
        iconName: String? = nil,
        groupID: String? = nil,
        groupTitle: String? = nil
    ) {
        self.id = id
        self.title = title
        self.iconName = iconName
        self.groupID = groupID
        self.groupTitle = groupTitle
    }
}

// MARK: - SidebarFilterButtonItem

public struct SidebarFilterButtonItem: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let selectedValue: String
    public let isActive: Bool

    public init(id: String, title: String, selectedValue: String, isActive: Bool) {
        self.id = id
        self.title = title
        self.selectedValue = selectedValue
        self.isActive = isActive
    }
}

// MARK: - SidebarHairlineDividerView

@MainActor
final class SidebarHairlineDividerView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let y = floor(bounds.midY) + 0.5
        let lineRect = NSRect(x: 8, y: y, width: max(0, bounds.width - 16), height: 0.75)
        NSColor(white: 1.0, alpha: 0.12).setFill()
        lineRect.fill()
    }
}

// MARK: - SidebarFilterExpandButtonView

@MainActor
final class SidebarFilterExpandButtonView: NSView {
    override var isFlipped: Bool { true }

    let item: SidebarFilterButtonItem
    var onClick: (() -> Void)?

    var isExpanded: Bool = false {
        didSet {
            guard oldValue != isExpanded else { return }
            needsDisplay = true
        }
    }

    private var trackingArea: NSTrackingArea?
    private var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            needsDisplay = true
        }
    }

    init(item: SidebarFilterButtonItem) {
        self.item = item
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
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func setHoveredState(_ hovered: Bool) { isHovered = hovered }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let bgRect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 6, yRadius: 6)
        if isExpanded {
            NSColor(white: 1.0, alpha: 0.16).setFill()
            bgPath.fill()
            NSColor(white: 1.0, alpha: 0.22).setStroke()
            bgPath.lineWidth = 0.75
            bgPath.stroke()
        } else if isHovered {
            NSColor(white: 1.0, alpha: 0.09).setFill()
            bgPath.fill()
        } else if item.isActive {
            NSColor(white: 1.0, alpha: 0.10).setFill()
            bgPath.fill()
        } else {
            NSColor(white: 1.0, alpha: 0.035).setFill()
            bgPath.fill()
        }

        let s = GlassInteractionCoordinator.shared.uiScale
        let titleFont = NSFont.systemFont(ofSize: round(10.75 * s * 2.0) / 2.0, weight: .medium)
        let valueFont = NSFont.systemFont(ofSize: round(10.0 * s * 2.0) / 2.0, weight: item.isActive ? .semibold : .regular)

        // Chevron on far right
        let chevronColor = NSColor(white: (isExpanded || isHovered) ? 0.90 : 0.52, alpha: 1.0)
        let cfg = NSImage.SymbolConfiguration(pointSize: round(8.0 * s * 2.0) / 2.0, weight: .semibold)
            .applying(.init(paletteColors: [chevronColor]))
        var chevronW: CGFloat = 10
        if let sym = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
            chevronW = sym.size.width
            let iconRect = NSRect(
                x: bounds.width - sym.size.width - 7,
                y: (bounds.height - sym.size.height) * 0.5,
                width: sym.size.width,
                height: sym.size.height
            )
            sym.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
        }

        // Title on left
        let titleH = ceil(titleFont.ascender - titleFont.descender + 2)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: titleFont,
            .foregroundColor: (isExpanded || isHovered || item.isActive) ? NSColor(white: 0.94, alpha: 1.0) : NSColor(white: 0.72, alpha: 1.0)
        ]
        let titleX: CGFloat = 9
        let measuredTitleW = ceil((item.title as NSString).size(withAttributes: titleAttrs).width)
        let titleRect = NSRect(x: titleX, y: (bounds.height - titleH) * 0.5, width: min(measuredTitleW + 2, bounds.width * 0.52), height: titleH)
        (item.title as NSString).draw(in: titleRect, withAttributes: titleAttrs)

        // Selected value right-aligned before chevron
        let valueH = ceil(valueFont.ascender - valueFont.descender + 2)
        let valueParagraph = NSMutableParagraphStyle()
        valueParagraph.alignment = .right
        valueParagraph.lineBreakMode = .byTruncatingTail
        let valueAttrs: [NSAttributedString.Key: Any] = [
            .font: valueFont,
            .foregroundColor: item.isActive ? NSColor.white : NSColor(white: 0.55, alpha: 1.0),
            .paragraphStyle: valueParagraph
        ]
        let valueX = titleRect.maxX + 4
        let valueMaxX = bounds.width - chevronW - 11
        if valueMaxX > valueX + 6 {
            let valueRect = NSRect(x: valueX, y: (bounds.height - valueH) * 0.5, width: valueMaxX - valueX, height: valueH)
            (item.selectedValue as NSString).draw(in: valueRect, withAttributes: valueAttrs)
        }
    }
}

// MARK: - SidebarGroupHeaderView

@MainActor
final class SidebarGroupHeaderView: NSView {
    override var isFlipped: Bool { true }

    let groupID: String
    let title: String
    var onToggle: (() -> Void)?

    var isCollapsed: Bool = false {
        didSet {
            guard oldValue != isCollapsed else { return }
            needsDisplay = true
        }
    }

    var containsSelectedItem: Bool = false {
        didSet {
            guard oldValue != containsSelectedItem else { return }
            needsDisplay = true
        }
    }

    private var trackingArea: NSTrackingArea?
    private var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            needsDisplay = true
        }
    }

    init(groupID: String, title: String, isCollapsed: Bool) {
        self.groupID = groupID
        self.title = title
        self.isCollapsed = isCollapsed
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var currentFont: NSFont {
        let s = GlassInteractionCoordinator.shared.uiScale
        let fontSize = round(11.0 * s * 2.0) / 2.0
        return NSFont.systemFont(ofSize: fontSize, weight: .semibold)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func setHoveredState(_ hovered: Bool) { isHovered = hovered }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onToggle?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            let bgPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 6, yRadius: 6)
            NSColor(white: 1.0, alpha: 0.07).setFill()
            bgPath.fill()
        } else if isCollapsed && containsSelectedItem {
            let bgPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 6, yRadius: 6)
            NSColor(white: 1.0, alpha: 0.10).setFill()
            bgPath.fill()
        }

        let font = currentFont
        let textH = ceil(font.ascender - font.descender + 2)
        let chevronW: CGFloat = 14
        let textX: CGFloat = 9
        let textW = max(10, bounds.width - textX - chevronW - 8)
        let textRect = NSRect(x: textX, y: (bounds.height - textH) * 0.5, width: textW, height: textH)

        let textColor: NSColor
        if isHovered || (isCollapsed && containsSelectedItem) {
            textColor = NSColor(white: 0.96, alpha: 1.0)
        } else {
            textColor = NSColor(white: 0.80, alpha: 1.0)
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        paragraph.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraph
        ]
        (title as NSString).draw(in: textRect, withAttributes: attrs)

        // Draw crisp chevron on the right
        let symbolName = isCollapsed ? "chevron.right" : "chevron.down"
        let s = GlassInteractionCoordinator.shared.uiScale
        let chevronColor = NSColor(white: isHovered ? 0.90 : 0.62, alpha: 1.0)
        let cfg = NSImage.SymbolConfiguration(pointSize: round(8.5 * s * 2.0) / 2.0, weight: .semibold)
            .applying(.init(paletteColors: [chevronColor]))
        if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
            let iconRect = NSRect(
                x: bounds.width - sym.size.width - 8,
                y: (bounds.height - sym.size.height) * 0.5,
                width: sym.size.width,
                height: sym.size.height
            )
            sym.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
        }
    }
}

// MARK: - SidebarCategoryItemView

@MainActor
final class SidebarCategoryItemView: NSView {
    override var isFlipped: Bool { true }

    let title: String
    let isIndented: Bool
    let groupID: String?
    var onClick: (() -> Void)?

    var isSelected: Bool = false {
        didSet {
            guard oldValue != isSelected else { return }
            if isSelected {
                startMarqueeIfNeeded()
            } else {
                stopMarquee()
            }
            needsDisplay = true
        }
    }

    private var trackingArea: NSTrackingArea?
    private var isHovered: Bool = false {
        didSet {
            needsDisplay = true
        }
    }

    private var scrollOffset: CGFloat = 0
    private var marqueeDwellTask: Task<Void, Never>?
    private var marqueeDriverID: UUID?

    init(title: String, isIndented: Bool = false, groupID: String? = nil) {
        self.title = title
        self.isIndented = isIndented
        self.groupID = groupID
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        stopMarquee()
    }

    private var currentFont: NSFont {
        let s = GlassInteractionCoordinator.shared.uiScale
        let base: CGFloat = isIndented ? 10.75 : 11.25
        let fontSize = round(base * s * 2.0) / 2.0
        return NSFont.systemFont(ofSize: fontSize, weight: isSelected ? .semibold : .regular)
    }

    private var currentTextColor: NSColor {
        if isSelected {
            return .white
        } else if isHovered {
            return NSColor(white: 0.92, alpha: 1.0)
        } else {
            return NSColor(white: isIndented ? 0.68 : 0.65, alpha: 1.0)
        }
    }

    private var textLeadingInset: CGFloat {
        isIndented ? 18 : 11
    }

    private var availableTextWidth: CGFloat {
        max(10, bounds.width - textLeadingInset - 8)
    }

    private func fullTextWidth() -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: currentFont]
        return ceil((title as NSString).size(withAttributes: attrs).width)
    }

    func restartMarqueeAfterLayoutIfSelected() {
        if isSelected {
            startMarqueeIfNeeded()
        }
    }

    private func stopMarquee() {
        marqueeDwellTask?.cancel()
        marqueeDwellTask = nil
        if let driverID = marqueeDriverID {
            MotionCoordinator.shared.displayDriver.stop(id: driverID)
            marqueeDriverID = nil
        }
        if scrollOffset != 0 {
            scrollOffset = 0
            needsDisplay = true
        }
    }

    private func startMarqueeIfNeeded() {
        stopMarquee()
        guard isSelected, window != nil, !isHiddenOrHasHiddenAncestor, !MotionCoordinator.shared.isReduceMotionEnabled else { return }

        let overflow = fullTextWidth() - availableTextWidth
        guard overflow > 2.0 else { return }

        marqueeDwellTask = Task { @MainActor [weak self] in
            // Wait 5 seconds after clicking before scrolling
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled,
                  let self,
                  self.isSelected,
                  self.window != nil,
                  !self.isHiddenOrHasHiddenAncestor,
                  !MotionCoordinator.shared.isReduceMotionEnabled else { return }
            self.beginDisplayDrivenMarquee()
        }
    }

    private func beginDisplayDrivenMarquee() {
        if let existing = marqueeDriverID {
            MotionCoordinator.shared.displayDriver.stop(id: existing)
            marqueeDriverID = nil
        }
        let speedPtPerSec: CGFloat = 28.0
        var phase: Int = 0 // 0: scroll, 1: pause at end (1.5s), 2: pause at start (2.0s)
        var holdElapsed: TimeInterval = 0
        marqueeDriverID = MotionCoordinator.shared.displayDriver.start { [weak self] dt, _ in
            guard let self,
                  self.isSelected,
                  self.window != nil,
                  !self.isHiddenOrHasHiddenAncestor,
                  !MotionCoordinator.shared.isReduceMotionEnabled else {
                self?.marqueeDriverID = nil
                return false
            }
            let currentOverflow = self.fullTextWidth() - self.availableTextWidth
            guard currentOverflow > 2.0 else {
                self.scrollOffset = 0
                self.needsDisplay = true
                self.marqueeDriverID = nil
                return false
            }
            let targetScroll = currentOverflow + 6.0
            switch phase {
            case 0:
                self.scrollOffset = min(targetScroll, self.scrollOffset + speedPtPerSec * CGFloat(dt))
                self.needsDisplay = true
                if self.scrollOffset >= targetScroll {
                    phase = 1
                    holdElapsed = 0
                }
            case 1:
                holdElapsed += dt
                if holdElapsed >= 1.5 {
                    self.scrollOffset = 0
                    self.needsDisplay = true
                    phase = 2
                    holdElapsed = 0
                }
            default:
                holdElapsed += dt
                if holdElapsed >= 2.0 {
                    phase = 0
                    holdElapsed = 0
                }
            }
            return true
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        stopMarquee()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil && isSelected {
            startMarqueeIfNeeded()
        } else if window == nil {
            stopMarquee()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func setHoveredState(_ hovered: Bool) { isHovered = hovered }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let insetX: CGFloat = isIndented ? 4.0 : 1.5
        if isSelected {
            let bgPath = NSBezierPath(roundedRect: bounds.insetBy(dx: insetX, dy: 1.5), xRadius: 6, yRadius: 6)
            NSColor(white: 1.0, alpha: 0.14).setFill()
            bgPath.fill()

            // Left silver accent indicator
            let barX: CGFloat = isIndented ? 6.5 : 2.0
            let barRect = NSRect(x: barX, y: 4, width: 3.0, height: bounds.height - 8)
            let barPath = NSBezierPath(roundedRect: barRect, xRadius: 1.5, yRadius: 1.5)
            NSColor(calibratedRed: 0.85, green: 0.85, blue: 0.85, alpha: 0.95).setFill()
            barPath.fill()
        } else if isHovered {
            let bgPath = NSBezierPath(roundedRect: bounds.insetBy(dx: insetX, dy: 1.5), xRadius: 6, yRadius: 6)
            NSColor(white: 1.0, alpha: 0.07).setFill()
            bgPath.fill()
        }

        let font = currentFont
        let textH = ceil(font.ascender - font.descender + 2)
        let textRect = NSRect(
            x: textLeadingInset,
            y: (bounds.height - textH) * 0.5,
            width: availableTextWidth,
            height: textH
        )

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: textRect).addClip()

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        paragraph.lineBreakMode = scrollOffset > 0.1 ? .byClipping : .byTruncatingTail

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: currentTextColor,
            .paragraphStyle: paragraph
        ]

        if scrollOffset > 0.1 {
            let fullW = fullTextWidth() + 4
            let drawRect = NSRect(x: textRect.minX - scrollOffset, y: textRect.minY, width: fullW, height: textH)
            (title as NSString).draw(in: drawRect, withAttributes: attrs)
        } else {
            (title as NSString).draw(in: textRect, withAttributes: attrs)
        }

        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - LibrarySidebarView

/// Left category bar (专区栏) rendered in Liquid Glass with dynamic text-only category items
/// and optional collapsible parent groups.
@MainActor
open class LibrarySidebarView: NSVisualEffectView {

    open override var isFlipped: Bool { true }

    public var onCategorySelected: ((Int) -> Void)?
    public var onFilterButtonClicked: ((Int, NSView) -> Void)?

    private let scrollView = NSScrollView()
    private let stackView = NSStackView()
    private var categoryViews: [SidebarCategoryItemView] = []
    private var groupHeaderViews: [String: SidebarGroupHeaderView] = [:]
    private var groupChildViews: [String: [SidebarCategoryItemView]] = [:]
    private var collapsedGroupIDs: Set<String> = []
    private var rowHeightConstraints: [(constraint: NSLayoutConstraint, isIndented: Bool)] = []
    public private(set) var selectedIndex: Int = 0
    public private(set) var categories: [SidebarCategory] = []
    private var filterButtonItems: [SidebarFilterButtonItem] = []
    private var expandedFilterIndex: Int?
    private var filterDividerView: SidebarHairlineDividerView?
    private var filterButtonViews: [SidebarFilterExpandButtonView] = []
    private var filterRowHeightConstraints: [NSLayoutConstraint] = []
    private var topHeaderView: NSView?
    private var topHeaderHeight: CGFloat = 0
    private var isLiveScrolling: Bool = false

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupGlass()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupGlass()
    }

    private func setupGlass() {
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor(white: 1.0, alpha: 0.10).cgColor

        // Scroll View with Flipped Clip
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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWillStartLiveScroll),
            name: NSScrollView.willStartLiveScrollNotification,
            object: scrollView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDidEndLiveScroll),
            name: NSScrollView.didEndLiveScrollNotification,
            object: scrollView
        )

        stackView.orientation = .vertical
        stackView.alignment = .width
        stackView.spacing = 3
        stackView.edgeInsets = NSEdgeInsets(top: 6, left: 4.5, bottom: 6, right: 4.5)
        stackView.translatesAutoresizingMaskIntoConstraints = false

        scrollView.documentView = stackView
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            stackView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor)
        ])

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAccessibilityChanged),
            name: MotionAccessibility.preferencesDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScaleChanged),
            name: GlassInteractionCoordinator.modeDidChangeNotification,
            object: nil
        )
        handleAccessibilityChanged()
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleWillStartLiveScroll() {
        isLiveScrolling = true
        clearAllHoverStates()
    }

    @objc private func handleDidEndLiveScroll() {
        isLiveScrolling = false
        syncHoverStatesToCurrentPointer()
    }

    @objc private func handleScrollBoundsChanged() {
        if isLiveScrolling {
            clearAllHoverStates()
        } else {
            syncHoverStatesToCurrentPointer()
        }
    }

    private func clearAllHoverStates() {
        for itemView in categoryViews { itemView.setHoveredState(false) }
        for headerView in groupHeaderViews.values { headerView.setHoveredState(false) }
        for btn in filterButtonViews { btn.setHoveredState(false) }
    }

    private func syncHoverStatesToCurrentPointer() {
        guard let window else {
            clearAllHoverStates()
            return
        }
        let ptInWindow = window.mouseLocationOutsideOfEventStream
        let clipRectInWindow = scrollView.contentView.convert(scrollView.contentView.bounds, to: nil)
        guard clipRectInWindow.contains(ptInWindow) else {
            clearAllHoverStates()
            return
        }
        for itemView in categoryViews {
            let pt = itemView.convert(ptInWindow, from: nil)
            itemView.setHoveredState(!itemView.isHidden && itemView.bounds.contains(pt))
        }
        for headerView in groupHeaderViews.values {
            let pt = headerView.convert(ptInWindow, from: nil)
            headerView.setHoveredState(!headerView.isHidden && headerView.bounds.contains(pt))
        }
        for btn in filterButtonViews {
            let pt = btn.convert(ptInWindow, from: nil)
            btn.setHoveredState(!btn.isHidden && btn.bounds.contains(pt))
        }
    }

    @objc private func handleScaleChanged() {
        let regularH = Self.scaledRowHeight
        let indentedH = Self.scaledIndentedRowHeight
        for entry in rowHeightConstraints {
            entry.constraint.constant = entry.isIndented ? indentedH : regularH
        }
        for itemView in categoryViews {
            itemView.needsDisplay = true
            itemView.restartMarqueeAfterLayoutIfSelected()
        }
        for headerView in groupHeaderViews.values {
            headerView.needsDisplay = true
        }
        for hc in filterRowHeightConstraints {
            hc.constant = regularH
        }
        for btn in filterButtonViews {
            btn.needsDisplay = true
        }
        needsLayout = true
    }

    private static var scaledRowHeight: CGFloat {
        round(32.5 * GlassInteractionCoordinator.shared.uiScale)
    }

    private static var scaledIndentedRowHeight: CGFloat {
        round(29.0 * GlassInteractionCoordinator.shared.uiScale)
    }

    @objc private func handleAccessibilityChanged() {
        if MotionCoordinator.shared.isReduceTransparencyEnabled {
            state = .inactive
            layer?.backgroundColor = NSColor(srgbRed: 22/255.0, green: 24/255.0, blue: 28/255.0, alpha: 0.96).cgColor
        } else {
            state = .active
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }

    open override func layout() {
        super.layout()
        let h = max(0, min(topHeaderHeight, bounds.height))
        topHeaderView?.frame = NSRect(x: 0, y: 0, width: bounds.width, height: h)
        scrollView.frame = NSRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
    }

    public func setTopHeaderView(_ header: NSView?, height: CGFloat = 0) {
        if topHeaderView !== header {
            topHeaderView?.removeFromSuperview()
            topHeaderView = header
            if let header {
                addSubview(header)
            }
        }
        topHeaderHeight = (header != nil) ? max(0, height) : 0
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    public func setCategories(_ categories: [SidebarCategory], selectedIndex: Int = 0) {
        self.categories = categories
        self.selectedIndex = selectedIndex

        // Prune collapsed state for groups that no longer exist
        let activeGroupIDs = Set(categories.compactMap(\.groupID))
        collapsedGroupIDs = collapsedGroupIDs.intersection(activeGroupIDs)

        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        categoryViews.removeAll()
        groupHeaderViews.removeAll()
        groupChildViews.removeAll()
        rowHeightConstraints.removeAll()

        let regularHeight = Self.scaledRowHeight
        let indentedHeight = Self.scaledIndentedRowHeight
        var emittedGroupIDs: Set<String> = []

        for (idx, cat) in categories.enumerated() {
            if let gid = cat.groupID, !gid.isEmpty {
                if !emittedGroupIDs.contains(gid) {
                    emittedGroupIDs.insert(gid)
                    let isCollapsed = collapsedGroupIDs.contains(gid)
                    let headerView = SidebarGroupHeaderView(
                        groupID: gid,
                        title: cat.groupTitle ?? gid,
                        isCollapsed: isCollapsed
                    )
                    headerView.onToggle = { [weak self] in
                        self?.toggleGroup(gid)
                    }
                    headerView.translatesAutoresizingMaskIntoConstraints = false
                    let hc = headerView.heightAnchor.constraint(equalToConstant: regularHeight)
                    hc.isActive = true
                    rowHeightConstraints.append((hc, false))
                    stackView.addArrangedSubview(headerView)
                    groupHeaderViews[gid] = headerView
                }

                let itemView = SidebarCategoryItemView(title: cat.title, isIndented: true, groupID: gid)
                itemView.isHidden = collapsedGroupIDs.contains(gid)
                itemView.onClick = { [weak self] in
                    self?.categoryClicked(index: idx)
                }
                itemView.translatesAutoresizingMaskIntoConstraints = false
                let hc = itemView.heightAnchor.constraint(equalToConstant: indentedHeight)
                hc.isActive = true
                rowHeightConstraints.append((hc, true))
                stackView.addArrangedSubview(itemView)
                categoryViews.append(itemView)
                groupChildViews[gid, default: []].append(itemView)
            } else {
                let itemView = SidebarCategoryItemView(title: cat.title, isIndented: false, groupID: nil)
                itemView.onClick = { [weak self] in
                    self?.categoryClicked(index: idx)
                }
                itemView.translatesAutoresizingMaskIntoConstraints = false
                let hc = itemView.heightAnchor.constraint(equalToConstant: regularHeight)
                hc.isActive = true
                rowHeightConstraints.append((hc, false))
                stackView.addArrangedSubview(itemView)
                categoryViews.append(itemView)
            }
        }

        updateSelection(index: selectedIndex)
        rebuildFilterButtonsInStack()
    }

    public func setFilterButtons(_ items: [SidebarFilterButtonItem], expandedIndex: Int? = nil) {
        self.filterButtonItems = items
        self.expandedFilterIndex = expandedIndex
        rebuildFilterButtonsInStack()
    }

    public func setExpandedFilterIndex(_ index: Int?) {
        self.expandedFilterIndex = index
        for (i, btn) in filterButtonViews.enumerated() {
            btn.isExpanded = (i == index)
        }
    }

    public func filterButtonView(at index: Int) -> NSView? {
        guard filterButtonViews.indices.contains(index) else { return nil }
        return filterButtonViews[index]
    }

    private func rebuildFilterButtonsInStack() {
        filterDividerView?.removeFromSuperview()
        filterDividerView = nil
        filterButtonViews.forEach { $0.removeFromSuperview() }
        filterButtonViews.removeAll()
        filterRowHeightConstraints.removeAll()

        guard !filterButtonItems.isEmpty else { return }

        let divider = SidebarHairlineDividerView()
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 9).isActive = true
        stackView.addArrangedSubview(divider)
        filterDividerView = divider

        let rowH = Self.scaledRowHeight
        for (idx, item) in filterButtonItems.enumerated() {
            let btn = SidebarFilterExpandButtonView(item: item)
            btn.isExpanded = (idx == expandedFilterIndex)
            btn.translatesAutoresizingMaskIntoConstraints = false
            let hc = btn.heightAnchor.constraint(equalToConstant: rowH)
            hc.isActive = true
            filterRowHeightConstraints.append(hc)
            btn.onClick = { [weak self, weak btn] in
                guard let self, let btn else { return }
                self.onFilterButtonClicked?(idx, btn)
            }
            stackView.addArrangedSubview(btn)
            filterButtonViews.append(btn)
        }
    }

    private func toggleGroup(_ groupID: String) {
        let willCollapse = !collapsedGroupIDs.contains(groupID)
        if willCollapse {
            collapsedGroupIDs.insert(groupID)
        } else {
            collapsedGroupIDs.remove(groupID)
        }
        groupHeaderViews[groupID]?.isCollapsed = willCollapse
        let children = groupChildViews[groupID] ?? []
        if MotionCoordinator.shared.isReduceMotionEnabled {
            children.forEach { $0.isHidden = willCollapse }
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.allowsImplicitAnimation = true
                children.forEach { $0.isHidden = willCollapse }
                stackView.layoutSubtreeIfNeeded()
            }
        }
    }

    private func categoryClicked(index: Int) {
        updateSelection(index: index)
        onCategorySelected?(index)
    }

    public func updateSelection(index: Int) {
        self.selectedIndex = index
        var selectedGroupID: String?
        for (i, view) in categoryViews.enumerated() {
            let sel = (i == index)
            view.isSelected = sel
            if sel {
                selectedGroupID = view.groupID
            }
        }
        for (gid, headerView) in groupHeaderViews {
            headerView.containsSelectedItem = (gid == selectedGroupID)
        }
    }
}
