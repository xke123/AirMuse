import AppKit
import DesignSystem

// MARK: - ArtistSidebarHeaderView

/// Floating Liquid Glass artist profile stack placed above the left sidebar:
/// 1. Aspect-matched Liquid Glass card displaying the artist cover/portrait.
/// 2. Three separate circular Liquid Glass buttons (`!`, `★`, `···`) below the cover.
@MainActor
public final class ArtistSidebarHeaderView: NSView {

    public override var isFlipped: Bool { true }

    public var onInfoClicked: ((NSView) -> Void)?
    public var onFavoriteClicked: (() -> Void)?
    public var onMoreClicked: ((NSView) -> Void)?
    public var onPreferredHeightChanged: (() -> Void)?

    private let glassContainer = NSGlassEffectContainerView(frame: .zero)
    private let coverGlass = NSGlassEffectView(frame: .zero)
    private let infoGlass = NSGlassEffectView(frame: .zero)
    private let favoriteGlass = NSGlassEffectView(frame: .zero)
    private let moreGlass = NSGlassEffectView(frame: .zero)

    private let coverFallbackLayer = CALayer()
    private let avatarView = NSImageView()
    private let infoButton = NSButton()
    private let favoriteButton = NSButton()
    private let moreButton = NSButton()
    private let statsLabel = NSTextField(labelWithString: "")

    private var imageTask: Task<Void, Never>?
    private var currentArtworkURL: URL?
    private var isFavorited: Bool = false
    private var coverAspectRatio: CGFloat = 1.0 // height / width
    private var isCircularAvatar: Bool = false
    private var statsText: String?
    private var showInfoButton: Bool = true
    private var showFavoriteButton: Bool = true
    private var showMoreButton: Bool = true

    public static let defaultWidth: CGFloat = 126
    public static let buttonSize: CGFloat = 30
    public static let verticalGap: CGFloat = 8
    private static let statsRowHeight: CGFloat = 16
    private static let statsGap: CGFloat = 6

    public static let preferredHeight: CGFloat = 126 + verticalGap + buttonSize

    public var currentPreferredHeight: CGFloat {
        let w = bounds.width > 10 ? bounds.width : Self.defaultWidth
        return preferredHeight(forWidth: w)
    }

    private var hasAnyVisibleActionButton: Bool {
        showInfoButton || showFavoriteButton || showMoreButton
    }

    private var hasStatsRow: Bool {
        guard let t = statsText?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !t.isEmpty
    }

    /// Computes preferred header height for a given adaptive sidebar width.
    public func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let w = width > 10 ? width : Self.defaultWidth
        let coverH = isCircularAvatar ? round(max(60, w - 8)) : round(w * min(max(coverAspectRatio, 0.65), 1.35))
        let statsExtra = hasStatsRow ? (Self.statsGap + Self.statsRowHeight) : 0
        guard hasAnyVisibleActionButton else { return coverH + statsExtra }
        let btnSize = Self.effectiveButtonSize(for: w)
        return coverH + statsExtra + Self.verticalGap + btnSize
    }

    private static func effectiveButtonSize(for width: CGFloat) -> CGFloat {
        min(buttonSize, max(22.0, floor((width - 12.0) / 3.0)))
    }

    public var actionButtonFrames: [NSRect] {
        [infoGlass.frame, favoriteGlass.frame, moreGlass.frame]
    }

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
        imageTask?.cancel()
    }

    private func setup() {
        wantsLayer = true

        glassContainer.spacing = 6
        addSubview(glassContainer)

        coverGlass.style = .regular
        coverGlass.cornerRadius = 12
        glassContainer.addSubview(coverGlass)

        for glassBtn in [infoGlass, favoriteGlass, moreGlass] {
            glassBtn.style = .regular
            glassBtn.cornerRadius = Self.buttonSize * 0.5
            glassContainer.addSubview(glassBtn)
        }

        coverFallbackLayer.backgroundColor = NSColor(srgbRed: 24 / 255.0, green: 26 / 255.0, blue: 30 / 255.0, alpha: 0.94).cgColor
        coverFallbackLayer.borderColor = NSColor(white: 1.0, alpha: 0.14).cgColor
        coverFallbackLayer.borderWidth = 0.75
        coverFallbackLayer.cornerRadius = 12
        layer?.addSublayer(coverFallbackLayer)

        avatarView.wantsLayer = true
        avatarView.imageScaling = .scaleAxesIndependently
        avatarView.layer?.cornerRadius = 12
        avatarView.layer?.masksToBounds = true
        avatarView.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.06).cgColor
        avatarView.image = NSImage(systemSymbolName: "music.mic", accessibilityDescription: nil)
        avatarView.contentTintColor = NSColor(white: 0.65, alpha: 1.0)
        coverGlass.contentView = avatarView

        configureActionButton(infoButton, in: infoGlass, symbolName: "exclamationmark", tooltip: "艺人基本信息", action: #selector(infoTapped))
        configureActionButton(favoriteButton, in: favoriteGlass, symbolName: "star", tooltip: "收藏艺人", action: #selector(favoriteTapped))
        configureActionButton(moreButton, in: moreGlass, symbolName: "ellipsis", tooltip: "更多选项", action: #selector(moreTapped))

        statsLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        statsLabel.textColor = NSColor(white: 0.78, alpha: 1.0)
        statsLabel.alignment = .center
        statsLabel.lineBreakMode = .byTruncatingTail
        statsLabel.maximumNumberOfLines = 1
        statsLabel.isHidden = true
        addSubview(statsLabel)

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
        coverFallbackLayer.isHidden = useGlass
    }

    private func configureActionButton(_ btn: NSButton, in glass: NSGlassEffectView, symbolName: String, tooltip: String, action: Selector) {
        btn.bezelStyle = .regularSquare
        btn.isBordered = false
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        let cfg = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .semibold)
        btn.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip)?.withSymbolConfiguration(cfg)
        btn.contentTintColor = NSColor(white: 0.92, alpha: 1.0)
        glass.contentView = btn
    }

    public func configure(
        artworkURL: URL?,
        isFavorited: Bool,
        showInfoButton: Bool = true,
        showFavoriteButton: Bool = true,
        showMoreButton: Bool = true,
        isCircularAvatar: Bool = false,
        statsText: String? = nil
    ) {
        let layoutChanged = (self.showInfoButton != showInfoButton)
            || (self.showFavoriteButton != showFavoriteButton)
            || (self.showMoreButton != showMoreButton)
            || (self.isCircularAvatar != isCircularAvatar)
            || (self.statsText != statsText)
        self.showInfoButton = showInfoButton
        self.showFavoriteButton = showFavoriteButton
        self.showMoreButton = showMoreButton
        self.isCircularAvatar = isCircularAvatar
        self.statsText = statsText
        infoGlass.isHidden = !showInfoButton
        favoriteGlass.isHidden = !showFavoriteButton
        moreGlass.isHidden = !showMoreButton

        if let stats = statsText?.trimmingCharacters(in: .whitespacesAndNewlines), !stats.isEmpty {
            statsLabel.stringValue = stats
            statsLabel.isHidden = false
        } else {
            statsLabel.stringValue = ""
            statsLabel.isHidden = true
        }

        let isCompactInfoPill = showInfoButton && !showFavoriteButton && !showMoreButton
        if isCompactInfoPill {
            infoButton.image = nil
            infoButton.title = "歌手简介"
            infoButton.font = NSFont.systemFont(ofSize: 11.0, weight: .medium)
            infoButton.contentTintColor = NSColor(white: 0.92, alpha: 1.0)
            infoButton.toolTip = "查看歌手基本资料与简介"
        } else {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .semibold)
            infoButton.title = ""
            infoButton.image = NSImage(systemSymbolName: "exclamationmark", accessibilityDescription: "艺人基本信息")?.withSymbolConfiguration(cfg)
            infoButton.contentTintColor = NSColor(white: 0.92, alpha: 1.0)
            infoButton.toolTip = "艺人基本信息"
        }

        setFavorited(isFavorited)
        if layoutChanged {
            needsLayout = true
            onPreferredHeightChanged?()
        }
        guard currentArtworkURL != artworkURL else { return }
        currentArtworkURL = artworkURL
        imageTask?.cancel()

        guard let url = artworkURL else {
            coverAspectRatio = 1.0
            avatarView.image = NSImage(systemSymbolName: "music.mic", accessibilityDescription: nil)
            needsLayout = true
            onPreferredHeightChanged?()
            return
        }

        imageTask = Task { @MainActor [weak self] in
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard !Task.isCancelled, let self, self.currentArtworkURL == url else { return }
                if let img = NSImage(data: data) {
                    if img.size.width > 1, img.size.height > 1 {
                        self.coverAspectRatio = img.size.height / img.size.width
                    } else {
                        self.coverAspectRatio = 1.0
                    }
                    self.avatarView.image = img
                    self.needsLayout = true
                    self.onPreferredHeightChanged?()
                }
            } catch {}
        }
    }

    public func setFavorited(_ favorited: Bool) {
        isFavorited = favorited
        let symbol = favorited ? "star.fill" : "star"
        let cfg = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .semibold)
        favoriteButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "收藏艺人")?.withSymbolConfiguration(cfg)
        favoriteButton.contentTintColor = favorited
            ? NSColor(red: 0.98, green: 0.25, blue: 0.38, alpha: 1.0)
            : NSColor(white: 0.92, alpha: 1.0)
        favoriteButton.toolTip = favorited ? "已收藏艺人（点击取消）" : "收藏艺人"
    }

    public override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let btnSize = Self.effectiveButtonSize(for: w)
        let gap = Self.verticalGap
        let hasButtons = hasAnyVisibleActionButton
        let statsExtra = hasStatsRow ? (Self.statsGap + Self.statsRowHeight) : 0
        let bottomArea = (hasButtons ? (btnSize + gap) : 0) + statsExtra
        let availableCoverH = max(40, h - bottomArea)

        // Note: NSGlassEffectContainerView is non-flipped (y = 0 is bottom)!
        glassContainer.frame = bounds
        let coverRect: NSRect
        let coverRadius: CGFloat
        if isCircularAvatar {
            let side = min(max(40, w - 8), availableCoverH)
            let cx = floor((w - side) * 0.5)
            coverRect = NSRect(x: cx, y: h - side, width: side, height: side)
            coverRadius = side * 0.5
        } else {
            coverRect = NSRect(x: 0, y: bottomArea, width: w, height: availableCoverH)
            coverRadius = 12
        }
        coverGlass.frame = coverRect
        coverGlass.cornerRadius = coverRadius
        avatarView.layer?.cornerRadius = coverRadius

        if hasStatsRow {
            let coverBottomInFlipped = isCircularAvatar ? coverRect.height : availableCoverH
            statsLabel.frame = NSRect(x: 4, y: coverBottomInFlipped + Self.statsGap, width: max(10, w - 8), height: Self.statsRowHeight)
        }

        var visibleButtons: [NSGlassEffectView] = []
        if showInfoButton { visibleButtons.append(infoGlass) }
        if showFavoriteButton { visibleButtons.append(favoriteGlass) }
        if showMoreButton { visibleButtons.append(moreGlass) }

        let isCompactInfoPill = showInfoButton && !showFavoriteButton && !showMoreButton
        if isCompactInfoPill {
            let pillW = min(max(76, w - 16), 108)
            let pillH = min(btnSize, 26)
            infoGlass.cornerRadius = pillH * 0.5
            infoGlass.frame = NSRect(x: floor((w - pillW) * 0.5), y: floor((btnSize - pillH) * 0.5), width: pillW, height: pillH)
        } else if !visibleButtons.isEmpty {
            let count = CGFloat(visibleButtons.count)
            let btnSpacing = max(4.0, min(12.0, (w - btnSize * count) / (count + 1.0)))
            let totalW = btnSize * count + btnSpacing * max(0, count - 1.0)
            let startX = max(0.0, (w - totalW) * 0.5)
            for (i, glass) in visibleButtons.enumerated() {
                glass.cornerRadius = btnSize * 0.5
                glass.frame = NSRect(x: startX + CGFloat(i) * (btnSize + btnSpacing), y: 0, width: btnSize, height: btnSize)
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // coverFallbackLayer lives in self (flipped), so y = 0 is top
        coverFallbackLayer.cornerRadius = coverRadius
        coverFallbackLayer.frame = NSRect(x: coverRect.minX, y: 0, width: coverRect.width, height: coverRect.height)
        CATransaction.commit()
    }

    @objc private func infoTapped() { onInfoClicked?(infoGlass) }
    @objc private func favoriteTapped() { onFavoriteClicked?() }
    @objc private func moreTapped() { onMoreClicked?(moreGlass) }

    // MARK: - Z-Axis Pass-Through Protection

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        return super.hitTest(point) ?? self
    }

    public override func mouseDown(with event: NSEvent) {}
    public override func mouseUp(with event: NSEvent) {}
    public override func rightMouseDown(with event: NSEvent) {}
    public override func otherMouseDown(with event: NSEvent) {}
    public override func scrollWheel(with event: NSEvent) {}
}
