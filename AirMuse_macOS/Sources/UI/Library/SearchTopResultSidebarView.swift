import AppKit
import Domain
import DesignSystem

// MARK: - SearchTopResultSidebarView

/// Left-sidebar Liquid Glass showcase for YouTube Music's top search result (`musicCardShelfRenderer`).
/// Displays:
/// 1. Hero card (cover/avatar, title, subtitle) with hover feedback & click navigation.
/// 2. Action buttons (e.g., `随机播放`, `合辑`) styled as Liquid Glass capsules.
/// 3. Related tracks list (typically 3 songs) inside a Liquid Glass card container.
@MainActor
public final class SearchTopResultSidebarView: NSView {

    public override var isFlipped: Bool { true }

    public var onHeroClicked: ((MediaCardModel) -> Void)?
    public var onActionClicked: ((SearchTopResultAction) -> Void)?
    public var onRelatedItemClicked: ((MediaCardModel, Int) -> Void)?

    public private(set) var currentTopResult: SearchTopResultModel?

    private let scrollView = NSScrollView()
    private let documentView = FlippedDocumentView()
    private let heroCardView = TopResultHeroCardView()
    private var actionButtons: [TopResultActionPillView] = []
    private let relatedContainerGlass = NSGlassEffectView(frame: .zero)
    private let relatedContainerFallback = NSView(frame: .zero)
    private let relatedContentView = FlippedDocumentView()
    private var relatedRowViews: [TopResultRelatedRowView] = []

    private var imageTasks: [Task<Void, Never>] = []

    // Inspection helpers for UI tests
    public var heroCardFrame: NSRect { heroCardView.frame }
    public var actionButtonFrames: [NSRect] { actionButtons.map(\.frame) }
    public var relatedRowFrames: [NSRect] { relatedRowViews.map(\.frame) }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        cancelImageTasks()
    }

    private func setup() {
        wantsLayer = true

        let clip = FlippedClipView()
        clip.drawsBackground = false
        scrollView.contentView = clip
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = documentView
        addSubview(scrollView)

        heroCardView.onClick = { [weak self] in
            guard let card = self?.currentTopResult?.card else { return }
            self?.onHeroClicked?(card)
        }
        documentView.addSubview(heroCardView)

        relatedContainerFallback.wantsLayer = true
        relatedContainerFallback.layer?.backgroundColor = NSColor(srgbRed: 24/255.0, green: 26/255.0, blue: 30/255.0, alpha: 0.90).cgColor
        relatedContainerFallback.layer?.borderColor = NSColor(white: 1.0, alpha: 0.14).cgColor
        relatedContainerFallback.layer?.borderWidth = 0.75
        relatedContainerFallback.layer?.cornerRadius = 12
        relatedContainerFallback.layer?.masksToBounds = true
        documentView.addSubview(relatedContainerFallback)

        relatedContainerGlass.style = .regular
        relatedContainerGlass.cornerRadius = 12
        relatedContainerGlass.contentView = relatedContentView
        documentView.addSubview(relatedContainerGlass)

        updateMaterialMode()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(updateMaterialMode),
            name: GlassInteractionCoordinator.modeDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(updateMaterialMode),
            name: MotionAccessibility.preferencesDidChangeNotification,
            object: nil
        )
    }

    @objc private func updateMaterialMode() {
        let useGlass = GlassInteractionCoordinator.shared.isEnhancedMode && !MotionCoordinator.shared.isReduceTransparencyEnabled
        heroCardView.setUseGlass(useGlass)
        for btn in actionButtons {
            btn.setUseGlass(useGlass)
        }
        relatedContainerGlass.style = useGlass ? .regular : .clear
        relatedContainerFallback.isHidden = useGlass
    }

    private func cancelImageTasks() {
        for task in imageTasks {
            task.cancel()
        }
        imageTasks.removeAll()
    }

    public func configure(topResult: SearchTopResultModel?) {
        cancelImageTasks()
        currentTopResult = topResult

        for btn in actionButtons { btn.removeFromSuperview() }
        actionButtons.removeAll()

        for row in relatedRowViews { row.removeFromSuperview() }
        relatedRowViews.removeAll()

        guard let topResult else {
            heroCardView.isHidden = true
            relatedContainerGlass.isHidden = true
            relatedContainerFallback.isHidden = true
            needsLayout = true
            return
        }

        let useGlass = GlassInteractionCoordinator.shared.isEnhancedMode && !MotionCoordinator.shared.isReduceTransparencyEnabled

        heroCardView.isHidden = false
        heroCardView.configure(card: topResult.card, useGlass: useGlass)
        if let url = topResult.card.artworkURL {
            loadImage(from: url) { [weak heroCardView] image in
                heroCardView?.setImage(image)
            }
        }

        for action in topResult.actions {
            let pill = TopResultActionPillView(action: action, useGlass: useGlass)
            pill.onClick = { [weak self] in
                self?.onActionClicked?(action)
            }
            documentView.addSubview(pill)
            actionButtons.append(pill)
        }

        let hasRelated = !topResult.relatedItems.isEmpty
        relatedContainerGlass.isHidden = !hasRelated
        relatedContainerFallback.isHidden = !hasRelated || useGlass

        for (idx, item) in topResult.relatedItems.enumerated() {
            let row = TopResultRelatedRowView(item: item, showDivider: idx > 0)
            row.onClick = { [weak self] in
                self?.onRelatedItemClicked?(item, idx)
            }
            relatedContentView.addSubview(row)
            relatedRowViews.append(row)
            if let url = item.artworkURL {
                loadImage(from: url) { [weak row] image in
                    row?.setImage(image)
                }
            }
        }

        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func loadImage(from url: URL, apply: @escaping @MainActor (NSImage) -> Void) {
        let task = Task { @MainActor in
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard !Task.isCancelled, let image = NSImage(data: data) else { return }
                apply(image)
            } catch {}
        }
        imageTasks.append(task)
    }

    public override func layout() {
        super.layout()
        scrollView.frame = bounds

        let w = max(80.0, bounds.width)
        let gap: CGFloat = 8
        var y: CGFloat = 0

        if !heroCardView.isHidden {
            let heroH = heroCardView.preferredHeight(forWidth: w)
            heroCardView.frame = NSRect(x: 0, y: y, width: w, height: heroH)
            y += heroH + gap
        }

        if !actionButtons.isEmpty {
            let pillH: CGFloat = 30
            let pillGap: CGFloat = 6
            if actionButtons.count >= 2 && w >= 140 {
                let cols = 2
                let btnW = floor((w - pillGap) / CGFloat(cols))
                for (idx, btn) in actionButtons.enumerated() {
                    let row = idx / cols
                    let col = idx % cols
                    let bx = CGFloat(col) * (btnW + pillGap)
                    let by = y + CGFloat(row) * (pillH + pillGap)
                    let isLastOdd = (idx == actionButtons.count - 1) && (col == 0)
                    let actualW = isLastOdd ? w : btnW
                    btn.frame = NSRect(x: bx, y: by, width: actualW, height: pillH)
                }
                let rows = Int(ceil(Double(actionButtons.count) / Double(cols)))
                y += CGFloat(rows) * pillH + CGFloat(max(0, rows - 1)) * pillGap + gap
            } else {
                for btn in actionButtons {
                    btn.frame = NSRect(x: 0, y: y, width: w, height: pillH)
                    y += pillH + pillGap
                }
                y += max(0, gap - pillGap)
            }
        }

        if !relatedRowViews.isEmpty {
            let rowH: CGFloat = 46
            let padV: CGFloat = 4
            let containerH = padV * 2 + CGFloat(relatedRowViews.count) * rowH
            let rect = NSRect(x: 0, y: y, width: w, height: containerH)
            relatedContainerGlass.frame = rect
            relatedContainerFallback.frame = rect
            relatedContentView.frame = NSRect(x: 0, y: 0, width: w, height: containerH)
            for (idx, row) in relatedRowViews.enumerated() {
                row.frame = NSRect(x: 0, y: padV + CGFloat(idx) * rowH, width: w, height: rowH)
            }
            y += containerH
        }

        let docH = max(bounds.height, y)
        documentView.frame = NSRect(x: 0, y: 0, width: w, height: docH)
    }

    // MARK: - Z-Axis Pass-Through Protection

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        return super.hitTest(point) ?? self
    }

    public override func mouseDown(with event: NSEvent) {}
    public override func rightMouseDown(with event: NSEvent) {}
    public override func otherMouseDown(with event: NSEvent) {}
}

// MARK: - Helper Views

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class FlippedClipView: NSClipView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class AspectFillImageView: NSView {
    override var isFlipped: Bool { true }

    private let imageLayer = CALayer()
    private let fallbackView = NSImageView()
    private var hasRemoteImage: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.06).cgColor

        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.masksToBounds = true
        imageLayer.isHidden = true
        layer?.addSublayer(imageLayer)

        fallbackView.imageScaling = .scaleProportionallyDown
        fallbackView.contentTintColor = NSColor(white: 0.65, alpha: 1.0)
        addSubview(fallbackView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setCornerRadius(_ radius: CGFloat) {
        layer?.cornerRadius = radius
        imageLayer.cornerRadius = radius
    }

    func setFallbackSymbol(_ symbolName: String, tint: NSColor = NSColor(white: 0.65, alpha: 1.0)) {
        hasRemoteImage = false
        imageLayer.contents = nil
        imageLayer.isHidden = true
        fallbackView.isHidden = false
        fallbackView.contentTintColor = tint
        fallbackView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
    }

    func setImage(_ image: NSImage) {
        hasRemoteImage = true
        imageLayer.contents = image
        imageLayer.isHidden = false
        fallbackView.isHidden = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
        let iconSize = min(bounds.width, bounds.height) * 0.48
        fallbackView.frame = NSRect(
            x: floor((bounds.width - iconSize) * 0.5),
            y: floor((bounds.height - iconSize) * 0.5),
            width: iconSize,
            height: iconSize
        )
        imageLayer.isHidden = !hasRemoteImage
        fallbackView.isHidden = hasRemoteImage
    }
}

@MainActor
private final class TopResultHeroCardView: NSView {
    override var isFlipped: Bool { true }

    var onClick: (() -> Void)?

    private let glassView = NSGlassEffectView(frame: .zero)
    private let fallbackView = NSView(frame: .zero)
    private let contentView = FlippedDocumentView()
    private let hoverOverlay = NSView()
    private let artworkView = AspectFillImageView()
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private var isArtist: Bool = false
    private var trackingArea: NSTrackingArea?
    private var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            hoverOverlay.layer?.backgroundColor = NSColor(white: 1.0, alpha: isHovered ? 0.08 : 0.0).cgColor
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true

        fallbackView.wantsLayer = true
        fallbackView.layer?.backgroundColor = NSColor(srgbRed: 24/255.0, green: 26/255.0, blue: 30/255.0, alpha: 0.94).cgColor
        fallbackView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.14).cgColor
        fallbackView.layer?.borderWidth = 0.75
        fallbackView.layer?.cornerRadius = 12
        fallbackView.layer?.masksToBounds = true
        addSubview(fallbackView)

        glassView.style = .regular
        glassView.cornerRadius = 12
        glassView.contentView = contentView
        addSubview(glassView)

        hoverOverlay.wantsLayer = true
        hoverOverlay.layer?.cornerRadius = 12
        hoverOverlay.layer?.masksToBounds = true
        contentView.addSubview(hoverOverlay)

        contentView.addSubview(artworkView)

        titleLabel.font = NSFont.systemFont(ofSize: 13.0, weight: .semibold)
        titleLabel.textColor = NSColor(white: 0.96, alpha: 1.0)
        titleLabel.alignment = .center
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(titleLabel)

        subtitleLabel.font = NSFont.systemFont(ofSize: 11.0, weight: .regular)
        subtitleLabel.textColor = NSColor(white: 0.68, alpha: 1.0)
        subtitleLabel.alignment = .center
        subtitleLabel.maximumNumberOfLines = 2
        subtitleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(subtitleLabel)
    }

    func setUseGlass(_ useGlass: Bool) {
        glassView.style = useGlass ? .regular : .clear
        fallbackView.isHidden = useGlass
    }

    func configure(card: MediaCardModel, useGlass: Bool) {
        setUseGlass(useGlass)
        isArtist = (card.identity.kind == .artist)
        titleLabel.stringValue = card.title
        subtitleLabel.stringValue = card.subtitle
        subtitleLabel.isHidden = card.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let fallbackSymbol = isArtist ? "music.mic" : "music.note"
        artworkView.setFallbackSymbol(fallbackSymbol)
        needsLayout = true
    }

    func setImage(_ image: NSImage) {
        artworkView.setImage(image)
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let pad: CGFloat = 10
        let innerW = max(40.0, width - pad * 2)
        let artSize = min(innerW, max(64.0, floor(innerW * 0.82)))
        let titleH = min(36.0, ceil(titleLabel.sizeThatFits(NSSize(width: innerW, height: 40)).height))
        let subH: CGFloat = subtitleLabel.isHidden
            ? 0
            : min(30.0, ceil(subtitleLabel.sizeThatFits(NSSize(width: innerW, height: 34)).height))
        return pad + artSize + 8 + titleH + (subH > 0 ? (3 + subH) : 0) + pad
    }

    override func layout() {
        super.layout()
        glassView.frame = bounds
        fallbackView.frame = bounds
        contentView.frame = bounds
        hoverOverlay.frame = bounds

        let pad: CGFloat = 10
        let innerW = max(40.0, bounds.width - pad * 2)
        let artSize = min(innerW, max(64.0, floor(innerW * 0.82)))
        let artX = floor((bounds.width - artSize) * 0.5)
        artworkView.frame = NSRect(x: artX, y: pad, width: artSize, height: artSize)
        artworkView.setCornerRadius(isArtist ? artSize * 0.5 : 10)

        var y = pad + artSize + 8
        let titleH = min(36.0, ceil(titleLabel.sizeThatFits(NSSize(width: innerW, height: 40)).height))
        titleLabel.frame = NSRect(x: pad, y: y, width: innerW, height: titleH)
        y += titleH

        if !subtitleLabel.isHidden {
            y += 3
            let subH = min(30.0, ceil(subtitleLabel.sizeThatFits(NSSize(width: innerW, height: 34)).height))
            subtitleLabel.frame = NSRect(x: pad, y: y, width: innerW, height: subH)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local) else { return }
        onClick?()
    }
}

@MainActor
private final class TopResultActionPillView: NSView {
    override var isFlipped: Bool { true }

    var onClick: (() -> Void)?

    private let glassView = NSGlassEffectView(frame: .zero)
    private let fallbackView = NSView(frame: .zero)
    private let contentWrapper = FlippedDocumentView()
    private let accentOverlay = NSView()
    private let button = NSButton()
    private let isPrimary: Bool
    private var trackingArea: NSTrackingArea?
    private var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            updateHoverAppearance()
        }
    }

    init(action: SearchTopResultAction, useGlass: Bool) {
        self.isPrimary = action.isShuffle
        super.init(frame: .zero)
        wantsLayer = true

        fallbackView.wantsLayer = true
        fallbackView.layer?.backgroundColor = NSColor(white: 0.16, alpha: 0.90).cgColor
        fallbackView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.18).cgColor
        fallbackView.layer?.borderWidth = 0.6
        fallbackView.layer?.cornerRadius = 15
        fallbackView.layer?.masksToBounds = true
        addSubview(fallbackView)

        glassView.style = useGlass ? .regular : .clear
        glassView.cornerRadius = 15
        addSubview(glassView)
        fallbackView.isHidden = useGlass

        accentOverlay.wantsLayer = true
        accentOverlay.layer?.masksToBounds = true
        contentWrapper.addSubview(accentOverlay)

        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let tintColor = NSColor(white: 0.96, alpha: 1.0)
        button.contentTintColor = tintColor
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        button.image = NSImage(systemSymbolName: action.symbolName, accessibilityDescription: action.title)?
            .withSymbolConfiguration(cfg)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        button.attributedTitle = NSAttributedString(
            string: " \(action.title)",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: tintColor,
                .paragraphStyle: style
            ]
        )
        button.lineBreakMode = .byTruncatingTail
        button.target = self
        button.action = #selector(tapped)
        button.toolTip = action.title
        contentWrapper.addSubview(button)
        glassView.contentView = contentWrapper

        updateHoverAppearance()
    }

    private func updateHoverAppearance() {
        if isPrimary {
            let alpha: CGFloat = isHovered ? 0.34 : 0.24
            accentOverlay.layer?.backgroundColor = NSColor(srgbRed: 250/255.0, green: 64/255.0, blue: 97/255.0, alpha: alpha).cgColor
            accentOverlay.layer?.borderColor = NSColor(srgbRed: 255/255.0, green: 120/255.0, blue: 145/255.0, alpha: isHovered ? 0.50 : 0.35).cgColor
            accentOverlay.layer?.borderWidth = 0.6
        } else {
            accentOverlay.layer?.backgroundColor = NSColor(white: 1.0, alpha: isHovered ? 0.12 : 0.0).cgColor
            accentOverlay.layer?.borderWidth = 0.0
        }
        fallbackView.layer?.backgroundColor = NSColor(white: isHovered ? 0.24 : 0.16, alpha: 0.90).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setUseGlass(_ useGlass: Bool) {
        glassView.style = useGlass ? .regular : .clear
        fallbackView.isHidden = useGlass
    }

    @objc private func tapped() {
        onClick?()
    }

    override func layout() {
        super.layout()
        let radius = bounds.height * 0.5
        glassView.frame = bounds
        glassView.cornerRadius = radius
        fallbackView.frame = bounds
        fallbackView.layer?.cornerRadius = radius
        contentWrapper.frame = bounds
        accentOverlay.frame = bounds
        accentOverlay.layer?.cornerRadius = radius
        button.frame = bounds.insetBy(dx: 6, dy: 0)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
    }
}

@MainActor
private final class TopResultRelatedRowView: NSView {
    override var isFlipped: Bool { true }

    var onClick: (() -> Void)?

    private let hoverBg = NSView()
    private let divider = NSView()
    private let thumbView = AspectFillImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            hoverBg.layer?.backgroundColor = NSColor(white: 1.0, alpha: isHovered ? 0.09 : 0.0).cgColor
        }
    }

    init(item: MediaCardModel, showDivider: Bool) {
        super.init(frame: .zero)
        wantsLayer = true

        hoverBg.wantsLayer = true
        hoverBg.layer?.cornerRadius = 7
        addSubview(hoverBg)

        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.07).cgColor
        divider.isHidden = !showDivider
        addSubview(divider)

        thumbView.setCornerRadius(5)
        thumbView.setFallbackSymbol("music.note", tint: NSColor(white: 0.60, alpha: 1.0))
        addSubview(thumbView)

        titleLabel.stringValue = item.title
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.textColor = NSColor(white: 0.94, alpha: 1.0)
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        subtitleLabel.stringValue = item.subtitle
        subtitleLabel.font = NSFont.systemFont(ofSize: 10.0, weight: .regular)
        subtitleLabel.textColor = NSColor(white: 0.62, alpha: 1.0)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        addSubview(subtitleLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setImage(_ image: NSImage) {
        thumbView.setImage(image)
    }

    override func layout() {
        super.layout()
        hoverBg.frame = bounds.insetBy(dx: 4, dy: 2)
        divider.frame = NSRect(x: 10, y: 0, width: max(0, bounds.width - 20), height: 0.5)

        let thumbSize: CGFloat = 32
        let padX: CGFloat = 8
        thumbView.frame = NSRect(x: padX, y: floor((bounds.height - thumbSize) * 0.5), width: thumbSize, height: thumbSize)

        let textX = padX + thumbSize + 7
        let textW = max(10, bounds.width - textX - padX)
        titleLabel.frame = NSRect(x: textX, y: 8, width: textW, height: 15)
        subtitleLabel.frame = NSRect(x: textX, y: 24, width: textW, height: 13)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local) else { return }
        onClick?()
    }
}
