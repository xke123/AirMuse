import AppKit
import Domain
import DesignSystem

// MARK: - Flipped Helpers

private final class FlippedResultsStackView: NSStackView {
    override var isFlipped: Bool { true }
}

// MARK: - LyricsSearchResultsPanelView

/// Floating in-panel overlay inside `LyricsView` displaying ranked public lyrics candidates
/// (up to 5 from LRCLIB + 5 from NetEase) sorted by confidence score descending.
@MainActor
public final class LyricsSearchResultsPanelView: NSView, NSTextFieldDelegate {

    public override var isFlipped: Bool { true }

    public var onClose: (() -> Void)?
    public var onSearchRequested: ((String?, Bool) -> Void)?
    public var onSelectCandidate: ((LyricsSearchCandidate) -> Void)?

    // MARK: - Public State

    public private(set) var displayedCandidates: [LyricsSearchCandidate] = []
    public private(set) var isLoading: Bool = false
    public private(set) var activeCandidateID: String?
    public private(set) var applyingCandidateID: String?
    public private(set) var errorBannerText: String?

    // MARK: - Views

    private let glassContainer = NSGlassEffectContainerView(frame: .zero)
    private let glassView = NSGlassEffectView(frame: .zero)
    private let fallbackLayer = CALayer()

    private let titleLabel = NSTextField(labelWithString: "公共歌词检索结果")
    private let subtitleLabel = NSTextField(labelWithString: "按置信度排序")
    private let refreshButton = NSButton()
    private let closeButton = NSButton()

    private let searchField = NSTextField()
    private let searchButton = NSButton()

    private let errorBannerContainer = NSView()
    private let errorBannerLabel = NSTextField(labelWithString: "")

    private let loadingIndicator = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "正在检索歌词候选…")

    private let scrollView = NSScrollView()
    private let rowsStack = FlippedResultsStackView()

    private var rowViews: [LyricsCandidateRowView] = []
    private var defaultQuery: String = ""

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
    }

    // MARK: - Setup

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.borderColor = NSColor(white: 1.0, alpha: 0.22).cgColor
        layer?.borderWidth = 0.75

        fallbackLayer.backgroundColor = NSColor(srgbRed: 22 / 255.0, green: 24 / 255.0, blue: 28 / 255.0, alpha: 0.96).cgColor
        fallbackLayer.borderColor = NSColor(white: 1.0, alpha: 0.22).cgColor
        fallbackLayer.borderWidth = 0.75
        fallbackLayer.cornerRadius = 12
        layer?.addSublayer(fallbackLayer)

        glassView.style = .regular
        glassView.cornerRadius = 12
        glassContainer.addSubview(glassView)
        addSubview(glassContainer)

        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = OriginalDesignTokens.Colors.titleSilver
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        subtitleLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        subtitleLabel.textColor = OriginalDesignTokens.Colors.subSilver
        subtitleLabel.lineBreakMode = .byTruncatingTail
        addSubview(subtitleLabel)

        configureIconButton(refreshButton, symbol: "arrow.clockwise", tooltip: "重新检索", action: #selector(handleRefreshClick))
        addSubview(refreshButton)

        configureIconButton(closeButton, symbol: "xmark", tooltip: "关闭检索面板", action: #selector(handleCloseClick))
        addSubview(closeButton)

        searchField.placeholderString = "输入歌名或歌手检索…"
        searchField.font = NSFont.systemFont(ofSize: 11.5)
        searchField.textColor = OriginalDesignTokens.Colors.titleSilver
        searchField.isBezeled = false
        searchField.drawsBackground = true
        searchField.backgroundColor = NSColor(white: 1.0, alpha: 0.08)
        searchField.focusRingType = .none
        searchField.wantsLayer = true
        searchField.layer?.cornerRadius = 6
        searchField.layer?.borderWidth = 0.75
        searchField.layer?.borderColor = NSColor(white: 1.0, alpha: 0.16).cgColor
        searchField.delegate = self
        addSubview(searchField)

        searchButton.title = "检索"
        searchButton.bezelStyle = .inline
        searchButton.isBordered = false
        searchButton.wantsLayer = true
        searchButton.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.14).cgColor
        searchButton.layer?.borderColor = NSColor(white: 1.0, alpha: 0.24).cgColor
        searchButton.layer?.borderWidth = 0.75
        searchButton.layer?.cornerRadius = 6
        searchButton.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        searchButton.contentTintColor = OriginalDesignTokens.Colors.titleSilver
        searchButton.target = self
        searchButton.action = #selector(handleSearchClick)
        addSubview(searchButton)

        errorBannerContainer.wantsLayer = true
        errorBannerContainer.layer?.backgroundColor = NSColor(srgbRed: 245 / 255.0, green: 158 / 255.0, blue: 11 / 255.0, alpha: 0.16).cgColor
        errorBannerContainer.layer?.borderColor = NSColor(srgbRed: 245 / 255.0, green: 176 / 255.0, blue: 65 / 255.0, alpha: 0.35).cgColor
        errorBannerContainer.layer?.borderWidth = 0.75
        errorBannerContainer.layer?.cornerRadius = 6
        errorBannerContainer.isHidden = true
        addSubview(errorBannerContainer)

        errorBannerLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        errorBannerLabel.textColor = NSColor(srgbRed: 252 / 255.0, green: 211 / 255.0, blue: 77 / 255.0, alpha: 1.0)
        errorBannerLabel.alignment = .center
        errorBannerLabel.lineBreakMode = .byTruncatingTail
        errorBannerContainer.addSubview(errorBannerLabel)

        loadingIndicator.style = .spinning
        loadingIndicator.controlSize = .small
        loadingIndicator.isDisplayedWhenStopped = false
        addSubview(loadingIndicator)

        statusLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.textColor = OriginalDesignTokens.Colors.subSilver
        statusLabel.alignment = .center
        statusLabel.isHidden = true
        addSubview(statusLabel)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.applySubtleOverlayScrollbar()

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 6
        rowsStack.edgeInsets = NSEdgeInsets(top: 2, left: 0, bottom: 8, right: 0)
        scrollView.documentView = rowsStack
        addSubview(scrollView)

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

    private func configureIconButton(_ btn: NSButton, symbol: String, tooltip: String, action: Selector) {
        btn.title = ""
        btn.bezelStyle = .regularSquare
        btn.isBordered = false
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        btn.contentTintColor = OriginalDesignTokens.Colors.subSilver
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
    }

    @objc private func handleAppearanceChange() {
        updateMaterialMode()
    }

    private func updateMaterialMode() {
        let useGlass = GlassInteractionCoordinator.shared.isEnhancedMode && !MotionCoordinator.shared.isReduceTransparencyEnabled
        glassContainer.isHidden = !useGlass
        fallbackLayer.isHidden = useGlass
    }

    // MARK: - Public API

    public func setDefaultQuery(_ query: String) {
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        defaultQuery = cleaned
        if searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            searchField.stringValue = cleaned
        }
    }

    public func setLoading(_ loading: Bool) {
        isLoading = loading
        if loading {
            loadingIndicator.startAnimation(nil)
            statusLabel.stringValue = "正在检索 LRCLIB 与网易云音乐…"
            statusLabel.isHidden = false
            scrollView.isHidden = true
            errorBannerContainer.isHidden = true
            errorBannerText = nil
        } else {
            loadingIndicator.stopAnimation(nil)
            updateContentVisibility()
        }
        needsLayout = true
    }

    public func updateResults(_ result: PublicLyricsSearchResult, activeCandidateID: String?) {
        self.displayedCandidates = result.candidates
        self.activeCandidateID = activeCandidateID
        self.applyingCandidateID = nil
        self.isLoading = false
        loadingIndicator.stopAnimation(nil)

        if !result.queryUsed.isEmpty {
            searchField.stringValue = result.queryUsed
        }

        if result.candidates.isEmpty {
            subtitleLabel.stringValue = "LRCLIB 0 · 网易云 0"
        } else {
            subtitleLabel.stringValue = "LRCLIB \(result.lrclibCount) · 网易云 \(result.neteaseCount) · 按置信度排序"
        }

        if !result.errors.isEmpty && result.candidates.isEmpty {
            showErrorBanner("部分平台检索失败，请稍后重试")
        } else {
            showErrorBanner(nil)
        }

        rebuildRows()
        updateContentVisibility()
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    public func setApplying(candidateID: String?) {
        applyingCandidateID = candidateID
        for row in rowViews {
            row.setApplying(row.candidate.id == candidateID)
        }
    }

    public func showErrorBanner(_ message: String?) {
        errorBannerText = message
        if let message, !message.isEmpty {
            errorBannerLabel.stringValue = message
            errorBannerContainer.isHidden = false
        } else {
            errorBannerLabel.stringValue = ""
            errorBannerContainer.isHidden = true
        }
        needsLayout = true
    }

    public func clear() {
        displayedCandidates = []
        activeCandidateID = nil
        applyingCandidateID = nil
        isLoading = false
        errorBannerText = nil
        loadingIndicator.stopAnimation(nil)
        errorBannerContainer.isHidden = true
        subtitleLabel.stringValue = "按置信度排序"
        searchField.stringValue = defaultQuery
        rowViews.removeAll()
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        updateContentVisibility()
        needsLayout = true
    }

    // MARK: - Actions

    @objc private func handleCloseClick() {
        onClose?()
    }

    @objc private func handleRefreshClick() {
        let query = currentQueryOrNil()
        onSearchRequested?(query, true)
    }

    @objc private func handleSearchClick() {
        let query = currentQueryOrNil()
        onSearchRequested?(query, true)
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        if let movement = obj.userInfo?["NSTextMovement"] as? Int, movement == NSReturnTextMovement {
            handleSearchClick()
        }
    }

    private func currentQueryOrNil() -> String? {
        let trimmed = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Rows & Visibility

    private func rebuildRows() {
        rowViews.removeAll()
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        for candidate in displayedCandidates {
            let row = LyricsCandidateRowView(
                candidate: candidate,
                isApplied: candidate.id == activeCandidateID,
                isApplying: candidate.id == applyingCandidateID
            )
            row.onSelect = { [weak self] selected in
                guard let self, self.applyingCandidateID == nil else { return }
                self.setApplying(candidateID: selected.id)
                self.showErrorBanner(nil)
                self.onSelectCandidate?(selected)
            }
            row.translatesAutoresizingMaskIntoConstraints = false
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
            row.heightAnchor.constraint(equalToConstant: 56).isActive = true
            rowViews.append(row)
        }
        scrollView.contentView.setBoundsOrigin(.zero)
    }

    private func updateContentVisibility() {
        if isLoading {
            loadingIndicator.isHidden = false
            statusLabel.isHidden = false
            scrollView.isHidden = true
        } else if displayedCandidates.isEmpty {
            loadingIndicator.isHidden = true
            statusLabel.stringValue = "未找到匹配的公共歌词"
            statusLabel.isHidden = false
            scrollView.isHidden = true
        } else {
            loadingIndicator.isHidden = true
            statusLabel.isHidden = true
            scrollView.isHidden = false
        }
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fallbackLayer.frame = bounds
        CATransaction.commit()
        glassContainer.frame = bounds
        glassView.frame = glassContainer.bounds

        let padX: CGFloat = 10
        let w = max(80, bounds.width)

        // Header (y: 8...38)
        let closeW: CGFloat = 20
        let refreshW: CGFloat = 20
        closeButton.frame = NSRect(x: w - padX - closeW, y: 10, width: closeW, height: 20)
        refreshButton.frame = NSRect(x: closeButton.frame.minX - 6 - refreshW, y: 10, width: refreshW, height: 20)
        let headerTextW = max(60, refreshButton.frame.minX - padX - 6)
        titleLabel.frame = NSRect(x: padX, y: 6, width: headerTextW, height: 16)
        subtitleLabel.frame = NSRect(x: padX, y: 22, width: headerTextW, height: 14)

        // Search Bar (y: 42...66)
        let searchBtnW: CGFloat = 44
        let searchY: CGFloat = 42
        let searchH: CGFloat = 24
        searchButton.frame = NSRect(x: w - padX - searchBtnW, y: searchY, width: searchBtnW, height: searchH)
        searchField.frame = NSRect(x: padX, y: searchY, width: max(50, searchButton.frame.minX - padX - 6), height: searchH)

        // Optional error banner
        var contentTopY: CGFloat = searchY + searchH + 8
        if !errorBannerContainer.isHidden {
            let bannerH: CGFloat = 22
            errorBannerContainer.frame = NSRect(x: padX, y: contentTopY, width: w - padX * 2, height: bannerH)
            errorBannerLabel.frame = NSRect(x: 8, y: 3, width: max(20, errorBannerContainer.bounds.width - 16), height: 16)
            contentTopY += bannerH + 6
        }

        let contentH = max(20, bounds.height - contentTopY - 8)
        scrollView.frame = NSRect(x: padX, y: contentTopY, width: max(40, w - padX * 2), height: contentH)

        let stackWidth = max(40, scrollView.contentView.bounds.width)
        let stackHeight = max(scrollView.contentView.bounds.height, rowsStack.fittingSize.height)
        rowsStack.frame = NSRect(x: 0, y: 0, width: stackWidth, height: stackHeight)

        let centerY = contentTopY + contentH * 0.5
        loadingIndicator.frame = NSRect(x: (w - 16) * 0.5, y: centerY - 22, width: 16, height: 16)
        statusLabel.frame = NSRect(x: padX, y: centerY - 2, width: w - padX * 2, height: 20)
    }
}

// MARK: - LyricsCandidateRowView

@MainActor
public final class LyricsCandidateRowView: NSView {

    public override var isFlipped: Bool { true }

    public let candidate: LyricsSearchCandidate
    public var onSelect: ((LyricsSearchCandidate) -> Void)?

    private var isApplied: Bool
    private var isApplying: Bool
    private var isHovering: Bool = false
    private var trackingArea: NSTrackingArea?

    private let titleLabel = NSTextField(labelWithString: "")
    private let sourceBadge = NSTextField(labelWithString: "")
    private let appliedBadge = NSTextField(labelWithString: "已应用")
    private let metaLabel = NSTextField(labelWithString: "")
    private let breakdownLabel = NSTextField(labelWithString: "")

    private let confidenceContainer = NSView()
    private let confidenceScoreLabel = NSTextField(labelWithString: "")
    private let confidenceTierLabel = NSTextField(labelWithString: "")

    public init(candidate: LyricsSearchCandidate, isApplied: Bool, isApplying: Bool) {
        self.candidate = candidate
        self.isApplied = isApplied
        self.isApplying = isApplying
        super.init(frame: .zero)
        setup()
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 0.75

        titleLabel.stringValue = candidate.title
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = OriginalDesignTokens.Colors.titleSilver
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        sourceBadge.stringValue = candidate.source.shortLabel
        sourceBadge.font = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
        sourceBadge.alignment = .center
        sourceBadge.wantsLayer = true
        sourceBadge.layer?.cornerRadius = 4
        switch candidate.source {
        case .lrclib:
            sourceBadge.textColor = NSColor(srgbRed: 125 / 255.0, green: 195 / 255.0, blue: 255 / 255.0, alpha: 1.0)
            sourceBadge.layer?.backgroundColor = NSColor(srgbRed: 56 / 255.0, green: 139 / 255.0, blue: 253 / 255.0, alpha: 0.20).cgColor
        case .netease:
            sourceBadge.textColor = NSColor(srgbRed: 255 / 255.0, green: 138 / 255.0, blue: 145 / 255.0, alpha: 1.0)
            sourceBadge.layer?.backgroundColor = NSColor(srgbRed: 230 / 255.0, green: 57 / 255.0, blue: 70 / 255.0, alpha: 0.22).cgColor
        }
        addSubview(sourceBadge)

        appliedBadge.font = NSFont.systemFont(ofSize: 9, weight: .semibold)
        appliedBadge.alignment = .center
        appliedBadge.textColor = NSColor(srgbRed: 102 / 255.0, green: 224 / 255.0, blue: 150 / 255.0, alpha: 1.0)
        appliedBadge.wantsLayer = true
        appliedBadge.layer?.cornerRadius = 4
        appliedBadge.layer?.backgroundColor = NSColor(srgbRed: 46 / 255.0, green: 204 / 255.0, blue: 113 / 255.0, alpha: 0.20).cgColor
        appliedBadge.isHidden = !isApplied
        addSubview(appliedBadge)

        var metaParts: [String] = []
        if !candidate.artistName.isEmpty { metaParts.append(candidate.artistName) }
        if !candidate.albumTitle.isEmpty { metaParts.append(candidate.albumTitle) }
        if candidate.durationMs > 0 { metaParts.append(Self.formatDuration(candidate.durationMs)) }
        metaLabel.stringValue = metaParts.joined(separator: " · ")
        metaLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        metaLabel.textColor = OriginalDesignTokens.Colors.subSilver
        metaLabel.lineBreakMode = .byTruncatingTail
        addSubview(metaLabel)

        let b = candidate.confidence
        var breakdownParts = ["时长 \(b.durationScore)/50", "歌名 \(b.titleScore)/30", "歌手 \(b.artistScore)/20"]
        if candidate.hasSyncedLyrics == false {
            breakdownParts.append("纯文本")
        } else if b.penalty > 0 {
            breakdownParts.append("扣分 -\(b.penalty)")
        }
        breakdownLabel.stringValue = breakdownParts.joined(separator: " · ")
        breakdownLabel.font = NSFont.systemFont(ofSize: 9.5, weight: .regular)
        breakdownLabel.textColor = candidate.hasSyncedLyrics == false
            ? NSColor(srgbRed: 245 / 255.0, green: 176 / 255.0, blue: 65 / 255.0, alpha: 0.9)
            : OriginalDesignTokens.Colors.dimSilver
        breakdownLabel.lineBreakMode = .byTruncatingTail
        addSubview(breakdownLabel)

        confidenceContainer.wantsLayer = true
        confidenceContainer.layer?.cornerRadius = 7
        addSubview(confidenceContainer)

        confidenceScoreLabel.stringValue = isApplying ? "应用中" : "\(candidate.confidenceScore)%"
        confidenceScoreLabel.font = isApplying
            ? NSFont.systemFont(ofSize: 10.5, weight: .semibold)
            : NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        confidenceScoreLabel.alignment = .center
        confidenceContainer.addSubview(confidenceScoreLabel)

        confidenceTierLabel.stringValue = b.tier.displayName
        confidenceTierLabel.font = NSFont.systemFont(ofSize: 9.5, weight: .medium)
        confidenceTierLabel.alignment = .center
        confidenceContainer.addSubview(confidenceTierLabel)

        applyTierColors()
        updateSurfaceStyle()
    }

    public func setApplying(_ applying: Bool) {
        isApplying = applying
        confidenceScoreLabel.stringValue = applying ? "应用中" : "\(candidate.confidenceScore)%"
        confidenceScoreLabel.font = applying
            ? NSFont.systemFont(ofSize: 10.5, weight: .semibold)
            : NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        updateSurfaceStyle()
    }

    public func triggerSelect() {
        onSelect?(candidate)
    }

    private func applyTierColors() {
        let fg: NSColor
        let bg: NSColor
        switch candidate.confidence.tier {
        case .high:
            fg = NSColor(srgbRed: 74 / 255.0, green: 222 / 255.0, blue: 128 / 255.0, alpha: 1.0)
            bg = NSColor(srgbRed: 46 / 255.0, green: 204 / 255.0, blue: 113 / 255.0, alpha: 0.16)
        case .medium:
            fg = NSColor(srgbRed: 251 / 255.0, green: 191 / 255.0, blue: 36 / 255.0, alpha: 1.0)
            bg = NSColor(srgbRed: 245 / 255.0, green: 176 / 255.0, blue: 65 / 255.0, alpha: 0.16)
        case .low:
            fg = NSColor(srgbRed: 240 / 255.0, green: 128 / 255.0, blue: 136 / 255.0, alpha: 1.0)
            bg = NSColor(srgbRed: 224 / 255.0, green: 108 / 255.0, blue: 117 / 255.0, alpha: 0.14)
        }
        confidenceScoreLabel.textColor = fg
        confidenceTierLabel.textColor = fg.withAlphaComponent(0.92)
        confidenceContainer.layer?.backgroundColor = bg.cgColor
    }

    private func updateSurfaceStyle() {
        if isApplied {
            layer?.backgroundColor = NSColor(srgbRed: 46 / 255.0, green: 204 / 255.0, blue: 113 / 255.0, alpha: 0.12).cgColor
            layer?.borderColor = NSColor(srgbRed: 74 / 255.0, green: 222 / 255.0, blue: 128 / 255.0, alpha: 0.45).cgColor
        } else if isHovering || isApplying {
            layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.10).cgColor
            layer?.borderColor = NSColor(white: 1.0, alpha: 0.24).cgColor
        } else {
            layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.045).cgColor
            layer?.borderColor = NSColor(white: 1.0, alpha: 0.10).cgColor
        }
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    public override func mouseEntered(with event: NSEvent) {
        isHovering = true
        updateSurfaceStyle()
    }

    public override func mouseExited(with event: NSEvent) {
        isHovering = false
        updateSurfaceStyle()
    }

    public override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onSelect?(candidate)
        }
    }

    public override func layout() {
        super.layout()
        let padX: CGFloat = 8
        let badgeW: CGFloat = 54
        let badgeH: CGFloat = 40
        let badgeX = bounds.width - padX - badgeW
        let badgeY = (bounds.height - badgeH) * 0.5
        confidenceContainer.frame = NSRect(x: badgeX, y: badgeY, width: badgeW, height: badgeH)
        confidenceScoreLabel.frame = NSRect(x: 2, y: 5, width: badgeW - 4, height: 17)
        confidenceTierLabel.frame = NSRect(x: 2, y: 22, width: badgeW - 4, height: 14)

        let rightLimit = badgeX - 8
        let sourceW: CGFloat = candidate.source == .lrclib ? 44 : 40
        let appliedW: CGFloat = isApplied ? 36 : 0
        let appliedGap: CGFloat = isApplied ? 4 : 0
        let titleMaxW = max(40, rightLimit - padX - sourceW - 6 - appliedW - appliedGap)

        let measuredTitleW = ceil(titleLabel.attributedStringValue.size().width)
        let actualTitleW = min(titleMaxW, max(24, measuredTitleW))
        titleLabel.frame = NSRect(x: padX, y: 6, width: actualTitleW, height: 16)
        sourceBadge.frame = NSRect(x: titleLabel.frame.maxX + 6, y: 7, width: sourceW, height: 14)
        if isApplied {
            appliedBadge.frame = NSRect(x: sourceBadge.frame.maxX + 4, y: 7, width: appliedW, height: 14)
        }

        let fullLineW = max(40, rightLimit - padX)
        metaLabel.frame = NSRect(x: padX, y: 23, width: fullLineW, height: 14)
        breakdownLabel.frame = NSRect(x: padX, y: 38, width: fullLineW, height: 13)
    }

    private static func formatDuration(_ ms: Int64) -> String {
        let totalSec = max(0, Int(ms / 1000))
        return String(format: "%d:%02d", totalSec / 60, totalSec % 60)
    }
}
