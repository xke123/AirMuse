import AppKit
import Domain
import DesignSystem

// MARK: - SearchSingerHeaderView

/// Compact Liquid Glass related-singer card placed above the left sidebar in QQ Music search results:
/// - Circular avatar, singer name, and `单曲 X · 专辑 Y` stats (clicking opens the singer detail page).
/// - Green-accented `▶ 播放热门` Liquid Glass capsule button right below it.
@MainActor
public final class SearchSingerHeaderView: NSView {

    public override var isFlipped: Bool { true }

    public var onOpenSinger: ((MediaCardModel) -> Void)?
    public var onPlayHotSongs: ((MediaCardModel) -> Void)?

    private let cardGlass = NSGlassEffectView(frame: .zero)
    private let cardFallback = NSView(frame: .zero)
    private let cardContent = FlippedSearchSingerContentView()
    private let cardHoverOverlay = NSView()
    private let avatarContainer = NSView()
    private let avatarLayer = CALayer()
    private let avatarFallbackIcon = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let statsLabel = NSTextField(labelWithString: "")

    private let playGlass = NSGlassEffectView(frame: .zero)
    private let playFallback = NSView(frame: .zero)
    private let playButton = NSButton()

    private var currentCard: MediaCardModel?
    private var imageTask: Task<Void, Never>?
    private var hasImage: Bool = false
    private var trackingArea: NSTrackingArea?
    private var isCardHovered: Bool = false {
        didSet {
            guard oldValue != isCardHovered else { return }
            cardHoverOverlay.layer?.backgroundColor = NSColor(white: 1.0, alpha: isCardHovered ? 0.08 : 0.0).cgColor
        }
    }

    private static let qqGreen = NSColor(red: 0.19, green: 0.76, blue: 0.49, alpha: 1.0)
    private static let playButtonHeight: CGFloat = 26
    private static let playButtonGap: CGFloat = 6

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

        cardFallback.wantsLayer = true
        cardFallback.layer?.backgroundColor = NSColor(srgbRed: 24 / 255.0, green: 26 / 255.0, blue: 30 / 255.0, alpha: 0.94).cgColor
        cardFallback.layer?.borderColor = NSColor(white: 1.0, alpha: 0.14).cgColor
        cardFallback.layer?.borderWidth = 0.75
        cardFallback.layer?.cornerRadius = 12
        cardFallback.layer?.masksToBounds = true
        addSubview(cardFallback)

        cardGlass.style = .regular
        cardGlass.cornerRadius = 12
        cardGlass.contentView = cardContent
        addSubview(cardGlass)

        cardHoverOverlay.wantsLayer = true
        cardHoverOverlay.layer?.cornerRadius = 12
        cardHoverOverlay.layer?.masksToBounds = true
        cardContent.addSubview(cardHoverOverlay)

        avatarContainer.wantsLayer = true
        avatarContainer.layer?.masksToBounds = true
        avatarContainer.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        avatarContainer.layer?.borderColor = NSColor(white: 1.0, alpha: 0.18).cgColor
        avatarContainer.layer?.borderWidth = 0.75
        avatarLayer.contentsGravity = .resizeAspectFill
        avatarLayer.masksToBounds = true
        avatarLayer.isHidden = true
        avatarContainer.layer?.addSublayer(avatarLayer)
        avatarFallbackIcon.imageScaling = .scaleProportionallyDown
        avatarFallbackIcon.image = NSImage(systemSymbolName: "music.mic", accessibilityDescription: nil)
        avatarFallbackIcon.contentTintColor = NSColor(white: 0.65, alpha: 1.0)
        avatarContainer.addSubview(avatarFallbackIcon)
        cardContent.addSubview(avatarContainer)

        nameLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        nameLabel.textColor = NSColor(white: 0.96, alpha: 1.0)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1
        cardContent.addSubview(nameLabel)

        statsLabel.font = NSFont.systemFont(ofSize: 10.0, weight: .regular)
        statsLabel.textColor = NSColor(white: 0.70, alpha: 1.0)
        statsLabel.alignment = .center
        statsLabel.lineBreakMode = .byTruncatingTail
        statsLabel.maximumNumberOfLines = 1
        cardContent.addSubview(statsLabel)

        playFallback.wantsLayer = true
        playFallback.layer?.backgroundColor = Self.qqGreen.withAlphaComponent(0.22).cgColor
        playFallback.layer?.borderColor = Self.qqGreen.withAlphaComponent(0.42).cgColor
        playFallback.layer?.borderWidth = 0.75
        playFallback.layer?.cornerRadius = Self.playButtonHeight * 0.5
        playFallback.layer?.masksToBounds = true
        addSubview(playFallback)

        playGlass.style = .regular
        playGlass.cornerRadius = Self.playButtonHeight * 0.5
        addSubview(playGlass)

        playButton.bezelStyle = .regularSquare
        playButton.isBordered = false
        playButton.title = "▶ 播放热门"
        playButton.font = NSFont.systemFont(ofSize: 11.0, weight: .semibold)
        playButton.contentTintColor = Self.qqGreen
        playButton.toolTip = "播放该歌手热门歌曲"
        playButton.target = self
        playButton.action = #selector(playTapped)
        playGlass.contentView = playButton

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
        cardGlass.style = useGlass ? .regular : .clear
        cardFallback.isHidden = useGlass
        playGlass.style = useGlass ? .regular : .clear
        playFallback.isHidden = useGlass
    }

    public func configure(topResult: SearchTopResultModel?) {
        imageTask?.cancel()
        currentCard = topResult?.card
        hasImage = false
        avatarLayer.contents = nil
        avatarLayer.isHidden = true
        avatarFallbackIcon.isHidden = false

        guard let card = topResult?.card else {
            nameLabel.stringValue = ""
            statsLabel.stringValue = ""
            needsLayout = true
            return
        }

        nameLabel.stringValue = card.title
        statsLabel.stringValue = card.subtitle
        statsLabel.isHidden = card.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        needsLayout = true

        if let url = card.artworkURL {
            imageTask = Task { @MainActor [weak self] in
                do {
                    let (data, _) = try await URLSession.shared.data(from: url)
                    guard !Task.isCancelled, let self, self.currentCard?.id == card.id else { return }
                    if let img = NSImage(data: data) {
                        self.hasImage = true
                        self.avatarLayer.contents = img
                        self.avatarLayer.isHidden = false
                        self.avatarFallbackIcon.isHidden = true
                    }
                } catch {}
            }
        }
    }

    public func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let avatarSide = min(56.0, max(44.0, floor(width * 0.44)))
        let cardH = 10.0 + avatarSide + 6.0 + 16.0 + (statsLabel.isHidden ? 0.0 : 15.0) + 9.0
        return cardH + Self.playButtonGap + Self.playButtonHeight
    }

    public override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let playH = Self.playButtonHeight
        let cardH = max(64.0, h - playH - Self.playButtonGap)

        let cardRect = NSRect(x: 0, y: 0, width: w, height: cardH)
        cardFallback.frame = cardRect
        cardGlass.frame = cardRect
        cardContent.frame = NSRect(x: 0, y: 0, width: w, height: cardH)
        cardHoverOverlay.frame = cardContent.bounds

        let avatarSide = min(56.0, max(44.0, floor(w * 0.44)))
        let avatarX = floor((w - avatarSide) * 0.5)
        avatarContainer.frame = NSRect(x: avatarX, y: 10, width: avatarSide, height: avatarSide)
        avatarContainer.layer?.cornerRadius = avatarSide * 0.5
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        avatarLayer.frame = avatarContainer.bounds
        avatarLayer.cornerRadius = avatarSide * 0.5
        CATransaction.commit()
        let iconSide = avatarSide * 0.46
        avatarFallbackIcon.frame = NSRect(
            x: floor((avatarSide - iconSide) * 0.5),
            y: floor((avatarSide - iconSide) * 0.5),
            width: iconSide,
            height: iconSide
        )
        avatarLayer.isHidden = !hasImage
        avatarFallbackIcon.isHidden = hasImage

        let nameY = 10.0 + avatarSide + 6.0
        nameLabel.frame = NSRect(x: 6, y: nameY, width: max(10, w - 12), height: 16)
        if !statsLabel.isHidden {
            statsLabel.frame = NSRect(x: 6, y: nameY + 17.0, width: max(10, w - 12), height: 14)
        }

        let playRect = NSRect(x: 0, y: cardH + Self.playButtonGap, width: w, height: playH)
        playFallback.frame = playRect
        playGlass.frame = playRect
    }

    @objc private func playTapped() {
        guard let card = currentCard else { return }
        onPlayHotSongs?(card)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: cardGlass.frame,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    public override func mouseEntered(with event: NSEvent) {
        isCardHovered = true
        NSCursor.pointingHand.set()
    }

    public override func mouseExited(with event: NSEvent) {
        isCardHovered = false
        NSCursor.arrow.set()
    }

    public override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if cardGlass.frame.contains(local), let card = currentCard {
            onOpenSinger?(card)
        }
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
    public override func scrollWheel(with event: NSEvent) {}
}

private final class FlippedSearchSingerContentView: NSView {
    override var isFlipped: Bool { true }
}
