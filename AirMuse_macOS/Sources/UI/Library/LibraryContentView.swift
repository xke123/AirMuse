import AppKit
import Domain
import DesignSystem
import Infrastructure

// MARK: - MediaItemType

public enum MediaItemType: String, Sendable {
    case song = "单曲"
    case album = "专辑"
    case playlist = "歌单"
    case radio = "电台"
    case artist = "艺人"
    case chart = "精选"

    public var badgeColor: NSColor {
        switch self {
        case .song:
            return NSColor(calibratedRed: 71/255.0, green: 85/255.0, blue: 105/255.0, alpha: 0.92)
        case .album:
            return NSColor(calibratedRed: 82/255.0, green: 82/255.0, blue: 91/255.0, alpha: 0.92)
        case .playlist:
            return NSColor(calibratedRed: 63/255.0, green: 63/255.0, blue: 70/255.0, alpha: 0.92)
        case .radio:
            return NSColor(calibratedRed: 87/255.0, green: 83/255.0, blue: 78/255.0, alpha: 0.92)
        case .artist:
            return NSColor(calibratedRed: 71/255.0, green: 85/255.0, blue: 105/255.0, alpha: 0.92)
        case .chart:
            return NSColor(calibratedRed: 68/255.0, green: 64/255.0, blue: 60/255.0, alpha: 0.92)
        }
    }
}

// MARK: - MediaCardItem

public struct MediaCardItem: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let type: MediaItemType
    public let artworkURL: URL?
    public let duration: String?
    public let track: MusicTrack?
    public let albumID: String?
    public let playlistID: String?
    public let browseCategoryID: String?
    public let isLibrary: Bool?
    public let playlistOwnership: PlaylistOwnership?
    public let catalogID: String?
    public let libraryID: String?
    public let providerID: String?
    public let scope: ResourceScope?

    public init(
        id: String,
        title: String,
        subtitle: String,
        type: MediaItemType,
        artworkURL: URL? = nil,
        duration: String? = nil,
        track: MusicTrack? = nil,
        albumID: String? = nil,
        playlistID: String? = nil,
        browseCategoryID: String? = nil,
        isLibrary: Bool? = nil,
        playlistOwnership: PlaylistOwnership? = nil,
        catalogID: String? = nil,
        libraryID: String? = nil,
        providerID: String? = nil,
        scope: ResourceScope? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.type = type
        self.artworkURL = artworkURL
        self.duration = duration
        self.track = track
        self.albumID = albumID
        self.playlistID = playlistID
        self.browseCategoryID = browseCategoryID
        self.isLibrary = isLibrary
        self.playlistOwnership = playlistOwnership
        self.catalogID = catalogID
        self.libraryID = libraryID
        self.providerID = providerID
        self.scope = scope
    }
}

// MARK: - ItemBadgeView

final class ItemBadgeView: NSView {
    override var isFlipped: Bool { true }

    private let text: String
    private let bgColor: NSColor

    init(text: String, bgColor: NSColor) {
        self.text = text
        self.bgColor = bgColor
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let path = NSBezierPath(roundedRect: bounds, xRadius: 3.5, yRadius: 3.5)
        bgColor.setFill()
        path.fill()

        NSColor(white: 1.0, alpha: 0.18).setStroke()
        path.lineWidth = 0.5
        path.stroke()

        let font = NSFont.systemFont(ofSize: 10, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(calibratedRed: 0.97, green: 0.98, blue: 0.99, alpha: 1.0)
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let strSize = str.size()
        let textRect = NSRect(
            x: (bounds.width - strSize.width) / 2,
            y: (bounds.height - strSize.height) / 2,
            width: strSize.width,
            height: strSize.height
        )
        str.draw(in: textRect)
    }
}

// MARK: - VIPBadgeView

final class VIPBadgeView: NSView {
    override var isFlipped: Bool { true }

    enum Style {
        case qqGreen
        case neteaseRed
        case neteaseRedOverlay
    }

    static let badgeSize = NSSize(width: 28, height: 14)
    static let coverBadgeSize = NSSize(width: 30, height: 16)

    private let label = NSTextField(labelWithString: "VIP")
    private var style: Style

    init(frame frameRect: NSRect = .zero, style: Style = .qqGreen) {
        self.style = style
        let defaultSize = (style == .neteaseRedOverlay) ? Self.coverBadgeSize : Self.badgeSize
        let initialFrame = frameRect.size == .zero
            ? NSRect(origin: frameRect.origin, size: defaultSize)
            : frameRect
        super.init(frame: initialFrame)
        setupBadge()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyStyle(_ newStyle: Style) {
        style = newStyle
        updateStyleAppearance()
    }

    private func setupBadge() {
        wantsLayer = true
        layer?.cornerRadius = 3.5
        layer?.masksToBounds = true

        label.alignment = .center
        label.isBordered = false
        label.drawsBackground = false
        label.lineBreakMode = .byClipping
        label.maximumNumberOfLines = 1
        addSubview(label)
        updateStyleAppearance()
        layoutLabel()
    }

    private func updateStyleAppearance() {
        switch style {
        case .qqGreen:
            layer?.backgroundColor = NSColor(calibratedRed: 0.19, green: 0.76, blue: 0.49, alpha: 0.24).cgColor
            layer?.borderColor = NSColor(calibratedRed: 0.22, green: 0.84, blue: 0.54, alpha: 0.90).cgColor
            layer?.borderWidth = 1.0
            label.font = NSFont.systemFont(ofSize: 8.5, weight: .bold)
            label.textColor = NSColor(calibratedRed: 0.26, green: 0.90, blue: 0.59, alpha: 1.0)
        case .neteaseRed:
            layer?.backgroundColor = NSColor(calibratedRed: 0.90, green: 0.15, blue: 0.15, alpha: 0.24).cgColor
            layer?.borderColor = NSColor(calibratedRed: 0.95, green: 0.24, blue: 0.24, alpha: 0.92).cgColor
            layer?.borderWidth = 1.0
            label.font = NSFont.systemFont(ofSize: 8.5, weight: .bold)
            label.textColor = NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.36, alpha: 1.0)
        case .neteaseRedOverlay:
            layer?.backgroundColor = NSColor(calibratedRed: 0.86, green: 0.12, blue: 0.12, alpha: 0.92).cgColor
            layer?.borderColor = NSColor(white: 1.0, alpha: 0.22).cgColor
            layer?.borderWidth = 0.5
            label.font = NSFont.systemFont(ofSize: 9.0, weight: .bold)
            label.textColor = NSColor(calibratedRed: 0.99, green: 0.99, blue: 0.99, alpha: 1.0)
        }
    }

    private func layoutLabel() {
        let textH = ceil(label.intrinsicContentSize.height)
        let y = floor((bounds.height - textH) * 0.5)
        label.frame = NSRect(x: 0, y: y, width: bounds.width, height: textH)
    }

    override func layout() {
        super.layout()
        layoutLabel()
    }
}

// MARK: - MediaCardRowView (1-Column: 66px height)

final class MediaCardRowView: NSView {
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 66)
    }

    public var onClick: (() -> Void)?
    public var onContextMenuRequested: (() -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        onContextMenuRequested?()
    }

    private let cardMotionID = "MediaCardRow-\(UUID().uuidString)"
    private var trackingArea: NSTrackingArea?
    private var artworkTask: Task<Void, Never>?
    private var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            needsDisplay = true
        }
    }

    private let item: MediaCardItem
    private let thumbWrap = NSView()
    private let artView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let durationLabel = NSTextField(labelWithString: "")
    private let vipBadge = VIPBadgeView()
    private var isVIPSong: Bool { item.type == .song && (item.track?.isVIP == true) }
    private var isNetEaseProvider: Bool { (item.providerID ?? item.track?.providerID) == ProviderID.neteaseMusic.rawValue }

    init(item: MediaCardItem) {
        self.item = item
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 66))
        setupCard()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupCard() {
        wantsLayer = true

        // Thumbnail Wrap (57x57)
        thumbWrap.wantsLayer = true
        thumbWrap.layer?.cornerRadius = 6
        thumbWrap.layer?.masksToBounds = true
        addSubview(thumbWrap)

        artView.imageScaling = .scaleProportionallyUpOrDown
        artView.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: item.title)
        artView.wantsLayer = true
        artView.layer?.cornerRadius = 6
        artView.layer?.masksToBounds = true
        thumbWrap.addSubview(artView)

        // Corner badge
        let badgeW: CGFloat = CGFloat(item.type.rawValue.count * 11 + 8)
        let badge = ItemBadgeView(text: item.type.rawValue, bgColor: item.type.badgeColor)
        badge.frame = NSRect(x: 57 - badgeW - 3, y: 3, width: badgeW, height: 16)
        thumbWrap.addSubview(badge)

        // Load artwork asynchronously via ImageCacheV2
        if let artURL = item.artworkURL {
            artworkTask = Task { [weak artView] in
                let img = await ImageCacheV2.shared.image(for: artURL, targetPixelSize: 120)
                guard !Task.isCancelled else { return }
                if let img {
                    await MainActor.run {
                        artView?.image = img
                    }
                }
            }
        }

        // Labels
        titleLabel.stringValue = item.title
        titleLabel.font = NSFont.systemFont(ofSize: 14.5, weight: .semibold)
        titleLabel.textColor = NSColor(calibratedRed: 0.96, green: 0.96, blue: 0.96, alpha: 1.0)
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        subtitleLabel.stringValue = item.subtitle
        subtitleLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        subtitleLabel.textColor = NSColor(calibratedRed: 0.63, green: 0.63, blue: 0.67, alpha: 1.0)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        addSubview(subtitleLabel)

        durationLabel.stringValue = item.duration ?? ""
        durationLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        durationLabel.textColor = NSColor(white: 0.45, alpha: 1.0)
        durationLabel.alignment = .right
        addSubview(durationLabel)

        vipBadge.applyStyle(isNetEaseProvider ? .neteaseRedOverlay : .qqGreen)
        vipBadge.isHidden = !isVIPSong
        if isNetEaseProvider {
            thumbWrap.addSubview(vipBadge)
        } else {
            addSubview(vipBadge)
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        thumbWrap.frame = NSRect(x: 4.5, y: 4.5, width: 57, height: 57)
        artView.frame = NSRect(x: 0, y: 0, width: 57, height: 57)

        let durW: CGFloat = (item.duration?.isEmpty == false) ? 55 : 0
        let showTrailingVIP = isVIPSong && !isNetEaseProvider
        let vipW: CGFloat = showTrailingVIP ? VIPBadgeView.badgeSize.width : 0
        let rightReserve = max(durW, vipW > 0 ? vipW + 6 : 0)
        let textW = max(10, w - 69 - rightReserve - 6)

        titleLabel.frame = NSRect(x: 69, y: 8, width: textW, height: 22)
        subtitleLabel.frame = NSRect(x: 69, y: 34, width: textW, height: 20)

        if durW > 0 {
            let durY: CGFloat = showTrailingVIP ? 13 : 22
            durationLabel.frame = NSRect(x: w - durW - 6, y: durY, width: durW, height: 20)
            durationLabel.isHidden = false
        } else {
            durationLabel.isHidden = true
        }

        if isVIPSong {
            if isNetEaseProvider {
                let bs = VIPBadgeView.badgeSize
                vipBadge.frame = NSRect(x: 57 - bs.width - 3, y: 57 - bs.height - 3, width: bs.width, height: bs.height)
            } else {
                let bs = VIPBadgeView.badgeSize
                vipBadge.frame = NSRect(x: w - bs.width - 6, y: bounds.height - bs.height - 8, width: bs.width, height: bs.height)
            }
            vipBadge.isHidden = false
        } else {
            vipBadge.isHidden = true
        }
    }

    func setHoveredState(_ hovered: Bool) {
        isHovered = hovered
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

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview == nil {
            artworkTask?.cancel()
            isHovered = false
            MotionCoordinator.shared.cancelAll(owner: cardMotionID)
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        isHovered = false
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            let key = TransitionKey(owner: cardMotionID, channel: "select")
            let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .controlInteraction)
            if !MotionCoordinator.shared.isReduceMotionEnabled {
                MotionCoordinator.shared.animate(duration: MotionTokens.Duration.cardSelect, ticket: ticket, action: {
                    self.animator().alphaValue = 0.85
                }) { [weak self] _ in
                    self?.alphaValue = 1.0
                }
            } else {
                _ = MotionCoordinator.shared.complete(ticket)
            }
            onClick?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 7.5, yRadius: 7.5)

        if isHovered {
            NSColor(calibratedWhite: 0.16, alpha: 0.70).setFill()
            path.fill()
            NSColor(calibratedRed: 0.79, green: 0.79, blue: 0.79, alpha: 0.25).setStroke()
            path.lineWidth = 1.0
            path.stroke()
        } else {
            NSColor(calibratedWhite: 0.12, alpha: 0.45).setFill()
            path.fill()
            NSColor(white: 1.0, alpha: 0.04).setStroke()
            path.lineWidth = 1.0
            path.stroke()
        }
    }
}

// MARK: - MediaGridCardView (2-Column: Square artwork card per airmuse_ui_core.js)

final class MediaGridCardView: NSView {
    override var isFlipped: Bool { true }

    public var onClick: (() -> Void)?
    public var onContextMenuRequested: (() -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        onContextMenuRequested?()
    }

    private let cardMotionID = "MediaGridCard-\(UUID().uuidString)"
    private var trackingArea: NSTrackingArea?
    private var artworkTask: Task<Void, Never>?
    private var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            updateHoverOverlay(animated: true)
            needsDisplay = true
        }
    }

    private let item: MediaCardItem
    private let thumbWrap = NSView()
    private let artView = NSImageView()
    private let playHoverOverlay = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let vipBadge = VIPBadgeView()
    private var isVIPSong: Bool { item.type == .song && (item.track?.isVIP == true) }
    private var isNetEaseProvider: Bool { (item.providerID ?? item.track?.providerID) == ProviderID.neteaseMusic.rawValue }

    init(item: MediaCardItem) {
        self.item = item
        super.init(frame: NSRect(x: 0, y: 0, width: 150, height: 210))
        setupGridCard()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupGridCard() {
        wantsLayer = true

        thumbWrap.wantsLayer = true
        thumbWrap.layer?.cornerRadius = 9
        thumbWrap.layer?.masksToBounds = true
        addSubview(thumbWrap)

        artView.imageScaling = .scaleProportionallyUpOrDown
        artView.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: item.title)
        artView.wantsLayer = true
        thumbWrap.addSubview(artView)

        // Play hover overlay (M21: 120ms fade-in, zero per-card NSGlassEffectView creation)
        playHoverOverlay.image = NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: "Play")
        playHoverOverlay.contentTintColor = NSColor(white: 1.0, alpha: 0.92)
        playHoverOverlay.wantsLayer = true
        playHoverOverlay.alphaValue = 0.0
        playHoverOverlay.isHidden = true
        thumbWrap.addSubview(playHoverOverlay)

        // Corner Badge
        let badgeW: CGFloat = CGFloat(item.type.rawValue.count * 11 + 8)
        let badge = ItemBadgeView(text: item.type.rawValue, bgColor: item.type.badgeColor)
        badge.frame = NSRect(x: 6, y: 6, width: badgeW, height: 16)
        thumbWrap.addSubview(badge)

        // Load artwork asynchronously via ImageCacheV2
        if let artURL = item.artworkURL {
            artworkTask = Task { [weak artView] in
                let img = await ImageCacheV2.shared.image(for: artURL, targetPixelSize: 320)
                guard !Task.isCancelled else { return }
                if let img {
                    await MainActor.run {
                        artView?.image = img
                    }
                }
            }
        }

        // Labels
        titleLabel.stringValue = item.title
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = NSColor(calibratedRed: 0.95, green: 0.95, blue: 0.95, alpha: 1.0)
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        subtitleLabel.stringValue = item.subtitle
        subtitleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        subtitleLabel.textColor = NSColor(calibratedRed: 0.60, green: 0.60, blue: 0.65, alpha: 1.0)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        addSubview(subtitleLabel)

        vipBadge.applyStyle(isNetEaseProvider ? .neteaseRedOverlay : .qqGreen)
        vipBadge.isHidden = !isVIPSong
        if isNetEaseProvider {
            thumbWrap.addSubview(vipBadge)
        } else {
            addSubview(vipBadge)
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let artSize = max(50, w - 12)

        thumbWrap.frame = NSRect(x: 6, y: 6, width: artSize, height: artSize)
        artView.frame = NSRect(x: 0, y: 0, width: artSize, height: artSize)
        playHoverOverlay.frame = NSRect(x: (artSize - 42) / 2, y: (artSize - 42) / 2, width: 42, height: 42)

        let textY = 6 + artSize + 4
        titleLabel.frame = NSRect(x: 6, y: textY, width: artSize, height: 20)
        if isVIPSong && isNetEaseProvider {
            let bs = VIPBadgeView.coverBadgeSize
            vipBadge.frame = NSRect(x: artSize - bs.width - 6, y: 6, width: bs.width, height: bs.height)
            vipBadge.isHidden = false
            subtitleLabel.frame = NSRect(x: 6, y: textY + 20, width: artSize, height: 18)
        } else if isVIPSong {
            let bs = VIPBadgeView.badgeSize
            let subW = max(20, artSize - bs.width - 4)
            subtitleLabel.frame = NSRect(x: 6, y: textY + 20, width: subW, height: 18)
            vipBadge.frame = NSRect(x: 6 + artSize - bs.width, y: textY + 21, width: bs.width, height: bs.height)
            vipBadge.isHidden = false
        } else {
            subtitleLabel.frame = NSRect(x: 6, y: textY + 20, width: artSize, height: 18)
            vipBadge.isHidden = true
        }
    }

    func setHoveredState(_ hovered: Bool) {
        isHovered = hovered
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

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview == nil {
            artworkTask?.cancel()
            isHovered = false
            MotionCoordinator.shared.cancelAll(owner: cardMotionID)
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        isHovered = false
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    private func updateHoverOverlay(animated: Bool) {
        let key = TransitionKey(owner: cardMotionID, channel: "hover")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .controlInteraction)
        let show = isHovered
        if show { playHoverOverlay.isHidden = false }

        if !animated || MotionCoordinator.shared.isReduceMotionEnabled {
            playHoverOverlay.alphaValue = show ? 1.0 : 0.0
            playHoverOverlay.isHidden = !show
            _ = MotionCoordinator.shared.complete(ticket)
            return
        }

        MotionCoordinator.shared.animate(
            duration: MotionTokens.Duration.cardHover,
            timingFunction: .easeOut,
            ticket: ticket,
            action: {
                self.playHoverOverlay.animator().alphaValue = show ? 1.0 : 0.0
            },
            completion: { [weak self] committed in
                guard committed, let self, !self.isHovered else { return }
                self.playHoverOverlay.isHidden = true
            }
        )
    }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            let key = TransitionKey(owner: cardMotionID, channel: "select")
            let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .controlInteraction)
            if !MotionCoordinator.shared.isReduceMotionEnabled {
                MotionCoordinator.shared.animate(duration: MotionTokens.Duration.cardSelect, ticket: ticket, action: {
                    self.animator().alphaValue = 0.85
                }) { [weak self] _ in
                    self?.alphaValue = 1.0
                }
            } else {
                _ = MotionCoordinator.shared.complete(ticket)
            }
            onClick?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9)

        if isHovered {
            NSColor(calibratedWhite: 0.18, alpha: 0.65).setFill()
            path.fill()
            NSColor(calibratedRed: 0.85, green: 0.85, blue: 0.85, alpha: 0.25).setStroke()
            path.lineWidth = 1.0
            path.stroke()
        } else {
            NSColor(calibratedWhite: 0.12, alpha: 0.35).setFill()
            path.fill()
            NSColor(white: 1.0, alpha: 0.04).setStroke()
            path.lineWidth = 0.5
            path.stroke()
        }
    }
}

// MARK: - DetailTrackRowView (Rows inside album/playlist drawer)

final class DetailTrackRowView: NSView {
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 42)
    }

    public var onClick: (() -> Void)?
    public var onContextMenuRequested: (() -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        onContextMenuRequested?()
    }

    private let cardMotionID = "MediaCardRow-\(UUID().uuidString)"
    private var trackingArea: NSTrackingArea?
    private var artworkTask: Task<Void, Never>?
    private var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            needsDisplay = true
        }
    }

    private let indexLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let artistLabel = NSTextField(labelWithString: "")
    private let durLabel = NSTextField(labelWithString: "")
    private let vipBadge = VIPBadgeView()
    private let isVIPSong: Bool

    init(index: Int, track: MusicTrack) {
        self.isVIPSong = track.isVIP
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 42))
        wantsLayer = true

        indexLabel.stringValue = "\(index)"
        indexLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 13.5, weight: .regular)
        indexLabel.textColor = NSColor(white: 0.45, alpha: 1.0)
        indexLabel.alignment = .center
        addSubview(indexLabel)

        titleLabel.stringValue = track.title
        titleLabel.font = NSFont.systemFont(ofSize: 14.5, weight: .medium)
        titleLabel.textColor = NSColor(calibratedWhite: 0.90, alpha: 1.0)
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        artistLabel.stringValue = track.artistName
        artistLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        artistLabel.textColor = NSColor(calibratedWhite: 0.56, alpha: 1.0)
        artistLabel.lineBreakMode = .byTruncatingTail
        addSubview(artistLabel)

        let durationSec = Double(track.durationMs) / 1000.0
        if durationSec > 0 {
            let m = Int(durationSec) / 60
            let s = Int(durationSec) % 60
            durLabel.stringValue = String(format: "%02d:%02d", m, s)
        } else {
            durLabel.stringValue = ""
        }
        durLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        durLabel.textColor = NSColor(white: 0.45, alpha: 1.0)
        durLabel.alignment = .right
        addSubview(durLabel)

        vipBadge.applyStyle(track.providerID == ProviderID.neteaseMusic.rawValue ? .neteaseRed : .qqGreen)
        vipBadge.isHidden = !isVIPSong
        addSubview(vipBadge)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        indexLabel.frame = NSRect(x: 3, y: 9, width: 30, height: 24)
        if isVIPSong {
            durLabel.frame = NSRect(x: w - 57, y: 3, width: 51, height: 18)
            let bs = VIPBadgeView.badgeSize
            vipBadge.frame = NSRect(x: w - bs.width - 6, y: bounds.height - bs.height - 4, width: bs.width, height: bs.height)
            vipBadge.isHidden = false
        } else {
            durLabel.frame = NSRect(x: w - 57, y: 9, width: 51, height: 24)
            vipBadge.isHidden = true
        }

        let bodyW = max(10, w - 36 - 60)
        titleLabel.frame = NSRect(x: 36, y: 3, width: bodyW, height: 20)
        artistLabel.frame = NSRect(x: 36, y: 22, width: bodyW, height: 18)
    }

    func setHoveredState(_ hovered: Bool) {
        isHovered = hovered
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

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview == nil {
            isHovered = false
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        isHovered = false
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
        super.draw(dirtyRect)
        if isHovered {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
            NSColor(calibratedRed: 0.79, green: 0.79, blue: 0.79, alpha: 0.08).setFill()
            path.fill()
        }
    }
}

// MARK: - DetailMarqueeTitleView

@MainActor
private final class DetailMarqueeTitleView: NSView {
    override var isFlipped: Bool { true }

    private var text: String = ""
    private let font = NSFont.systemFont(ofSize: 14.5, weight: .semibold)
    private let textColor = NSColor(calibratedWhite: 0.94, alpha: 1.0)
    private let horizontalPadding: CGFloat = 14.0
    private var marqueeOffset: CGFloat = 0
    private var delayRemaining: TimeInterval = 2.0
    private var driverID: UUID?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    isolated deinit {
        stopScrolling()
    }

    func setTitle(_ newTitle: String) {
        text = newTitle
        marqueeOffset = 0
        delayRemaining = 2.0
        restartIfNeeded()
        needsDisplay = true
    }

    func stopScrolling() {
        if let id = driverID {
            MotionCoordinator.shared.displayDriver.stop(id: id)
            driverID = nil
        }
        marqueeOffset = 0
        delayRemaining = 2.0
        needsDisplay = true
    }

    override func viewDidHide() {
        super.viewDidHide()
        stopScrolling()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopScrolling()
        } else {
            restartIfNeeded()
        }
    }

    override func layout() {
        super.layout()
        restartIfNeeded()
    }

    private func measureWidth() -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let attr = NSAttributedString(string: text, attributes: [.font: font])
        return ceil(attr.size().width)
    }

    private func restartIfNeeded() {
        if let id = driverID {
            MotionCoordinator.shared.displayDriver.stop(id: id)
            driverID = nil
        }
        marqueeOffset = 0
        delayRemaining = 2.0
        let clipW = max(0, bounds.width - horizontalPadding * 2)
        guard !MotionCoordinator.shared.isReduceMotionEnabled,
              window != nil,
              !isHiddenOrHasHiddenAncestor,
              clipW > 12 else {
            return
        }
        let textW = measureWidth()
        guard textW > clipW + 2.0 else { return }

        let gap: CGFloat = 36.0
        let cycleSpan = textW + gap
        let speed: CGFloat = 28.0

        driverID = MotionCoordinator.shared.displayDriver.start { [weak self] dt, _ in
            guard let self,
                  !MotionCoordinator.shared.isReduceMotionEnabled,
                  self.window != nil,
                  !self.isHiddenOrHasHiddenAncestor else {
                self?.driverID = nil
                self?.marqueeOffset = 0
                return false
            }
            if self.delayRemaining > 0 {
                self.delayRemaining -= dt
                return true
            }
            self.marqueeOffset += speed * CGFloat(dt)
            if self.marqueeOffset >= cycleSpan {
                self.marqueeOffset -= cycleSpan
                self.delayRemaining = 2.0
            }
            self.needsDisplay = true
            return true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !text.isEmpty, bounds.width > 4, bounds.height > 4 else { return }
        let clipRect = bounds.insetBy(dx: min(horizontalPadding, bounds.width * 0.25), dy: 0)
        guard clipRect.width > 4 else { return }

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: clipRect).addClip()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor
        ]
        let attr = NSAttributedString(string: text, attributes: attrs)
        let size = attr.size()
        let y = (bounds.height - size.height) * 0.5
        let textW = ceil(size.width)

        if textW <= clipRect.width + 2.0 {
            let x = clipRect.minX + (clipRect.width - textW) * 0.5
            attr.draw(at: NSPoint(x: x, y: y))
        } else if MotionCoordinator.shared.isReduceMotionEnabled {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            style.alignment = .left
            let truncAttrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: style
            ]
            let drawRect = NSRect(x: clipRect.minX, y: y, width: clipRect.width, height: size.height + 2)
            (text as NSString).draw(in: drawRect, withAttributes: truncAttrs)
        } else {
            let gap: CGFloat = 36.0
            let cycleSpan = textW + gap
            let x1 = clipRect.minX - marqueeOffset
            attr.draw(at: NSPoint(x: x1, y: y))
            let x2 = x1 + cycleSpan
            if x2 < clipRect.maxX {
                attr.draw(at: NSPoint(x: x2, y: y))
            }
        }

        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - DetailOverlayView (Slide-over drawer for Album/Playlist tracks)

@MainActor
private final class BlockingOverlayView: NSView {
    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        return super.hitTest(point) ?? self
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
}

final class DetailOverlayView: NSView {
    override var isFlipped: Bool { true }

    public var onBack: (() -> Void)?
    public var onPlayIntent: ((MediaPlayIntent) -> Void)?
    public var onMediaAction: ((MediaAction) -> Void)?
    public var playMenuDescriptorProvider: (() -> MediaActionMenuDescriptor)?
    public var onDetailContextMenuRequested: (() -> NSMenu?)?
    public var onTrackSelected: ((MusicTrack) -> Void)?
    public var onTrackIndexSelected: ((Int, MusicTrack) -> Void)?
    public var onTrackContextMenuRequested: ((MusicTrack) -> NSMenu?)?

    public var topContentInset: CGFloat = 0 {
        didSet {
            guard oldValue != topContentInset else { return }
            updateTrackStackInsets()
            needsLayout = true
        }
    }

    private let headerHeight: CGFloat = 36
    private let headerTopGap: CGFloat = 4
    private let headerView = BlockingOverlayView()
    private let headerGlassContainer = NSGlassEffectContainerView(frame: .zero)
    private let backCapsuleGlass = NSGlassEffectView(frame: .zero)
    private let titleCapsuleGlass = NSGlassEffectView(frame: .zero)
    private let playCapsuleGlass = NSGlassEffectView(frame: .zero)
    private let backButton = NSButton()
    private let titleMarqueeView = DetailMarqueeTitleView()
    private let playMenuButton = MediaPlayCapsuleButton()
    private let scrollView = NSScrollView()
    private let trackStack = FlippedStackView()
    private let loadingIndicator = NSProgressIndicator()
    private let emptyLabel = NSTextField(labelWithString: "加载中...")

    private var currentTracks: [MusicTrack] = []
    private var rowWidthConstraints: [NSLayoutConstraint] = []
    private var isLiveScrolling: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func refreshPlayMenuIfOpen() {
        playMenuButton.refreshMenuIfOpen()
    }

    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 0.96).cgColor

        // Track List Scroll with FlippedClipView (added first so scrolled tracks pass underneath the pinned Liquid Glass header)
        let clip = FlippedClipView()
        clip.drawsBackground = false
        clip.postsBoundsChangedNotifications = true
        scrollView.contentView = clip
        scrollView.drawsBackground = false
        scrollView.applySubtleOverlayScrollbar()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDetailScrollBoundsChanged),
            name: NSView.boundsDidChangeNotification,
            object: clip
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDetailWillStartLiveScroll),
            name: NSScrollView.willStartLiveScrollNotification,
            object: scrollView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDetailDidEndLiveScroll),
            name: NSScrollView.didEndLiveScrollNotification,
            object: scrollView
        )

        trackStack.orientation = .vertical
        trackStack.alignment = .leading
        trackStack.spacing = 2
        updateTrackStackInsets()
        trackStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = trackStack
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            trackStack.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            trackStack.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            trackStack.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor)
        ])

        // Pinned 3-Capsule Liquid Glass Header floating above scrollView
        headerView.wantsLayer = true
        headerGlassContainer.spacing = 6
        headerView.addSubview(headerGlassContainer)

        backCapsuleGlass.style = .regular
        backCapsuleGlass.cornerRadius = headerHeight * 0.5
        titleCapsuleGlass.style = .regular
        titleCapsuleGlass.cornerRadius = headerHeight * 0.5
        playCapsuleGlass.style = .regular
        playCapsuleGlass.cornerRadius = headerHeight * 0.5

        headerGlassContainer.addSubview(backCapsuleGlass)
        headerGlassContainer.addSubview(titleCapsuleGlass)
        headerGlassContainer.addSubview(playCapsuleGlass)
        addSubview(headerView)

        backButton.bezelStyle = .regularSquare
        backButton.isBordered = false
        backButton.focusRingType = .none
        backButton.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: "返回")?
            .withSymbolConfiguration(.init(pointSize: 13.5, weight: .medium))
        backButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        backButton.toolTip = "返回"
        backButton.target = self
        backButton.action = #selector(backClicked)
        backCapsuleGlass.contentView = backButton

        titleCapsuleGlass.contentView = titleMarqueeView

        playMenuButton.isIconOnly = true
        playMenuButton.usesTransparentBackground = true
        playMenuButton.menuDescriptorProvider = { [weak self] in
            self?.playMenuDescriptorProvider?() ?? MediaActionMenuDescriptor(sections: [])
        }
        playMenuButton.onSelectAction = { [weak self] action in
            self?.onMediaAction?(action)
        }
        playMenuButton.onSelectIntent = { [weak self] intent in
            self?.onPlayIntent?(intent)
        }
        playCapsuleGlass.contentView = playMenuButton

        loadingIndicator.style = .spinning
        loadingIndicator.controlSize = .small
        loadingIndicator.isDisplayedWhenStopped = false
        addSubview(loadingIndicator)

        emptyLabel.font = NSFont.systemFont(ofSize: 14, weight: .regular)
        emptyLabel.textColor = NSColor(white: 0.5, alpha: 1.0)
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        addSubview(emptyLabel)
    }

    private func updateTrackStackInsets() {
        let topOffset = topContentInset + headerTopGap + headerHeight + 6
        trackStack.edgeInsets = NSEdgeInsets(top: topOffset, left: 3, bottom: 12, right: 3)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let headerY = topContentInset + headerTopGap

        scrollView.frame = bounds

        headerView.frame = NSRect(x: 6, y: headerY, width: max(40, w - 12), height: headerHeight)
        headerGlassContainer.frame = headerView.bounds

        let hw = headerView.bounds.width
        let btnSize = headerHeight
        let gap: CGFloat = 6
        backCapsuleGlass.frame = NSRect(x: 0, y: 0, width: btnSize, height: btnSize)
        playCapsuleGlass.frame = NSRect(x: hw - btnSize, y: 0, width: btnSize, height: btnSize)
        let titleX = btnSize + gap
        let titleW = max(20, hw - btnSize * 2 - gap * 2)
        titleCapsuleGlass.frame = NSRect(x: titleX, y: 0, width: titleW, height: btnSize)

        let contentTop = headerY + headerHeight
        let contentH = max(10, h - contentTop)
        loadingIndicator.frame = NSRect(x: (w - 28) / 2, y: contentTop + (contentH - 28) / 2, width: 28, height: 28)
        emptyLabel.frame = NSRect(x: 0, y: contentTop + (contentH - 28) / 2, width: w, height: 28)

        let rowW = max(100, w - 12)
        for constraint in rowWidthConstraints {
            constraint.constant = rowW
        }
    }

    public func configure(title: String, tracks: [MusicTrack]) {
        titleMarqueeView.setTitle(title)
        updateTracks(tracks)
    }

    public func stopTitleMarquee() {
        titleMarqueeView.stopScrolling()
    }

    @discardableResult
    public func highlightTrack(matchingIDs: Set<String>) -> Bool {
        guard !matchingIDs.isEmpty,
              let idx = currentTracks.firstIndex(where: { track in
                  matchingIDs.contains(track.id)
                      || matchingIDs.contains(track.providerTrackID)
                      || (track.catalogID.map { matchingIDs.contains($0) } ?? false)
                      || (track.libraryID.map { matchingIDs.contains($0) } ?? false)
              }),
              idx < trackStack.arrangedSubviews.count else {
            return false
        }
        let row = trackStack.arrangedSubviews[idx]
        row.scrollToVisible(row.bounds)
        row.wantsLayer = true
        row.layer?.cornerRadius = 6
        row.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        return true
    }

    public func updateTracks(_ tracks: [MusicTrack]) {
        self.currentTracks = tracks
        rowWidthConstraints.removeAll()
        trackStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        if tracks.isEmpty {
            loadingIndicator.startAnimation(nil)
            emptyLabel.stringValue = "加载曲目中..."
            emptyLabel.isHidden = false
        } else {
            loadingIndicator.stopAnimation(nil)
            emptyLabel.isHidden = true

            let rowW = max(100, bounds.width - 12)
            for (idx, track) in tracks.enumerated() {
                let row = DetailTrackRowView(index: idx + 1, track: track)
                row.translatesAutoresizingMaskIntoConstraints = false
                row.heightAnchor.constraint(equalToConstant: 42).isActive = true
                let widthConstraint = row.widthAnchor.constraint(equalToConstant: rowW)
                widthConstraint.isActive = true
                rowWidthConstraints.append(widthConstraint)
                row.onClick = { [weak self] in
                    self?.onTrackIndexSelected?(idx, track)
                    self?.onTrackSelected?(track)
                }
                row.onContextMenuRequested = { [weak self] in
                    self?.onTrackContextMenuRequested?(track)
                }
                trackStack.addArrangedSubview(row)
            }
        }
    }

    @objc private func handleDetailWillStartLiveScroll() {
        isLiveScrolling = true
        clearAllTrackHoverStates()
    }

    @objc private func handleDetailDidEndLiveScroll() {
        isLiveScrolling = false
        syncTrackHoverStatesToPointer()
    }

    @objc private func handleDetailScrollBoundsChanged() {
        if isLiveScrolling {
            clearAllTrackHoverStates()
        } else {
            syncTrackHoverStatesToPointer()
        }
    }

    private func clearAllTrackHoverStates() {
        for case let row as DetailTrackRowView in trackStack.arrangedSubviews {
            row.setHoveredState(false)
        }
    }

    private func syncTrackHoverStatesToPointer() {
        guard !isHidden, let window, window.isVisible else {
            clearAllTrackHoverStates()
            return
        }
        let windowPoint = window.mouseLocationOutsideOfEventStream
        let pointInHeader = headerView.convert(windowPoint, from: nil)
        if !headerView.isHidden, headerView.bounds.contains(pointInHeader) {
            clearAllTrackHoverStates()
            return
        }
        let clip = scrollView.contentView
        let pointInClip = clip.convert(windowPoint, from: nil)
        let insideClip = clip.bounds.contains(pointInClip)
        for case let row as DetailTrackRowView in trackStack.arrangedSubviews {
            if insideClip {
                let localPoint = row.convert(windowPoint, from: nil)
                row.setHoveredState(row.bounds.contains(localPoint))
            } else {
                row.setHoveredState(false)
            }
        }
    }

    @objc private func backClicked() {
        AppLogger.shared.log(category: .userAction, level: .info, message: "用户点击详情抽屉 [← 返回] 按钮")
        onBack?()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !currentTracks.isEmpty else { return nil }
        return onDetailContextMenuRequested?()
    }
}

// MARK: - LibraryContentView

/// Right content view presenting media cards (1-col rows or 2-col grid) and slide-over DetailView.
@MainActor
open class LibraryContentView: NSView {

    open override var isFlipped: Bool { true }

    public var onItemClicked: ((MediaCardItem) -> Void)?
    public var onItemContextMenuRequested: ((MediaCardItem) -> NSMenu?)?
    public var onTrackSelected: ((MusicTrack) -> Void)?
    public var onTrackIndexSelected: ((Int, MusicTrack) -> Void)?
    public var onTrackContextMenuRequested: ((MusicTrack) -> NSMenu?)?
    public var onDetailPlayIntent: (([MusicTrack], MediaPlayIntent) -> Void)?
    public var detailPlayMenuDescriptorProvider: (() -> MediaActionMenuDescriptor)?
    public var onDetailContextMenuRequested: (([MusicTrack]) -> NSMenu?)?
    public var onDetailMediaAction: (([MusicTrack], MediaAction) -> Void)?
    public var onReachedBottom: (() -> Void)?
    public var onSectionActionClicked: (() -> Void)?
    public var onFilterMenuClicked: ((NSView) -> Void)?
    public var onFooterActionClicked: (() -> Void)?

    public private(set) var is2Col: Bool = true
    public private(set) var columnCountOverride: Int? = nil
    public var topContentInset: CGFloat = 0 {
        didSet {
            guard oldValue != topContentInset else { return }
            stackView.edgeInsets = NSEdgeInsets(top: topContentInset + 4, left: 3, bottom: 12, right: 3)
            detailOverlay.topContentInset = topContentInset
            needsLayout = true
        }
    }

    private let sectionHeaderView = SectionHeaderBarView()
    private let titleLabel = NSTextField(labelWithString: "为你推荐")
    private let filterMenuButton = SectionActionCapsuleButton()
    private let sectionActionButton = SectionActionCapsuleButton()
    private let footerActionWrap = NSView()
    private let footerActionButton = SectionActionCapsuleButton()
    private let scrollView = NSScrollView()
    private let stackView = FlippedStackView()
    private let loadingIndicator = NSProgressIndicator()
    private let emptyLabel = NSTextField(labelWithString: "没有找到相关项目")
    private let detailOverlay = DetailOverlayView()

    private let contentMotionID = "LibraryContentView-\(UUID().uuidString)"
    private var headerWidthConstraint: NSLayoutConstraint?
    private var headerHeightConstraint: NSLayoutConstraint?
    private var footerWidthConstraint: NSLayoutConstraint?
    private var footerHeightConstraint: NSLayoutConstraint?
    private var currentFooterActionTitle: String?
    private var currentItems: [MediaCardItem] = []
    private var currentDetailTracks: [MusicTrack] = []
    private var isLiveScrolling: Bool = false
    private var shouldShowSectionHeaderBar: Bool {
        !filterMenuButton.isHidden || !sectionActionButton.isHidden
    }

    public var currentDetailTracksList: [MusicTrack] { currentDetailTracks }
    public var displayedItems: [MediaCardItem] { currentItems }
    public var currentTitleText: String { titleLabel.stringValue }
    public var currentScrollOrigin: NSPoint { scrollView.contentView.bounds.origin }

    public func restoreScrollOrigin(_ origin: NSPoint) {
        layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupViews()
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupViews() {
        wantsLayer = true

        titleLabel.font = NSFont.systemFont(ofSize: 16.5, weight: .bold)
        titleLabel.textColor = DesignTokens.Colors.primaryText
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isHidden = true

        filterMenuButton.isHidden = true
        filterMenuButton.onClick = { [weak self] in
            guard let self else { return }
            self.onFilterMenuClicked?(self.filterMenuButton)
        }
        sectionActionButton.isHidden = true
        sectionActionButton.onClick = { [weak self] in
            self?.onSectionActionClicked?()
        }
        sectionHeaderView.translatesAutoresizingMaskIntoConstraints = false
        sectionHeaderView.configure(titleLabel: titleLabel, filterButton: filterMenuButton, actionButton: sectionActionButton)

        footerActionWrap.translatesAutoresizingMaskIntoConstraints = false
        footerActionButton.onClick = { [weak self] in
            self?.onFooterActionClicked?()
        }
        footerActionWrap.addSubview(footerActionButton)

        // Use FlippedClipView so content always pins to top!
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
        stackView.alignment = .leading
        stackView.spacing = 6
        stackView.edgeInsets = NSEdgeInsets(top: topContentInset + 4, left: 3, bottom: 12, right: 3)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = stackView
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor)
        ])

        loadingIndicator.style = .spinning
        loadingIndicator.controlSize = .small
        loadingIndicator.isDisplayedWhenStopped = false
        addSubview(loadingIndicator)

        emptyLabel.font = NSFont.systemFont(ofSize: 14, weight: .regular)
        emptyLabel.textColor = DesignTokens.Colors.tertiaryText
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        addSubview(emptyLabel)

        // Detail overlay starts hidden
        detailOverlay.topContentInset = topContentInset
        detailOverlay.isHidden = true
        detailOverlay.onBack = { [weak self] in
            self?.hideDetail()
        }
        detailOverlay.playMenuDescriptorProvider = { [weak self] in
            self?.detailPlayMenuDescriptorProvider?() ?? MediaActionMenuDescriptor(sections: [])
        }
        detailOverlay.onPlayIntent = { [weak self] intent in
            guard let self else { return }
            self.onDetailPlayIntent?(self.currentDetailTracks, intent)
        }
        detailOverlay.onDetailContextMenuRequested = { [weak self] in
            guard let self else { return nil }
            return self.onDetailContextMenuRequested?(self.currentDetailTracks)
        }
        detailOverlay.onMediaAction = { [weak self] action in
            guard let self else { return }
            self.onDetailMediaAction?(self.currentDetailTracks, action)
        }
        detailOverlay.onTrackIndexSelected = { [weak self] idx, track in
            self?.onTrackIndexSelected?(idx, track)
        }
        detailOverlay.onTrackSelected = { [weak self] track in
            self?.onTrackSelected?(track)
        }
        detailOverlay.onTrackContextMenuRequested = { [weak self] track in
            self?.onTrackContextMenuRequested?(track)
        }
        addSubview(detailOverlay)
    }

    open override func layout() {
        super.layout()
        scrollView.frame = bounds
        let contentH = max(10, bounds.height - topContentInset)
        loadingIndicator.frame = NSRect(x: (bounds.width - 28) / 2, y: topContentInset + (contentH - 28) / 2, width: 28, height: 28)
        emptyLabel.frame = NSRect(x: 0, y: topContentInset + (contentH - 28) / 2, width: bounds.width, height: 28)
        detailOverlay.topContentInset = topContentInset
        detailOverlay.frame = bounds
    }

    public func setTitle(_ title: String) {
        titleLabel.stringValue = title
        sectionHeaderView.needsLayout = true
    }

    public func setSectionAction(title: String?, symbolName: String? = nil, leadingSymbol: Bool = false) {
        if let title, !title.isEmpty {
            sectionActionButton.configure(title: title, symbolName: symbolName, leadingSymbol: leadingSymbol)
            sectionActionButton.isHidden = false
        } else {
            sectionActionButton.isHidden = true
        }
        syncSectionHeaderBarPresence()
        sectionHeaderView.needsLayout = true
    }

    public func setFilterMenu(title: String?) {
        if let title, !title.isEmpty {
            filterMenuButton.configure(title: title, symbolName: "chevron.down", leadingSymbol: false)
            filterMenuButton.isHidden = false
        } else {
            filterMenuButton.isHidden = true
        }
        syncSectionHeaderBarPresence()
        sectionHeaderView.needsLayout = true
    }

    private func syncSectionHeaderBarPresence() {
        if shouldShowSectionHeaderBar {
            let headerWidth = max(100, bounds.width - 14)
            if let headerWidthConstraint {
                headerWidthConstraint.constant = headerWidth
            } else {
                let w = sectionHeaderView.widthAnchor.constraint(equalToConstant: headerWidth)
                w.isActive = true
                headerWidthConstraint = w
            }
            if headerHeightConstraint == nil {
                let h = sectionHeaderView.heightAnchor.constraint(equalToConstant: 26)
                h.isActive = true
                headerHeightConstraint = h
            }
            if sectionHeaderView.superview == nil {
                stackView.insertArrangedSubview(sectionHeaderView, at: 0)
            }
        } else if sectionHeaderView.superview != nil {
            sectionHeaderView.removeFromSuperview()
        }
    }

    public var isFilterMenuVisible: Bool {
        !filterMenuButton.isHidden
    }

    public func setFooterAction(title: String?) {
        currentFooterActionTitle = (title?.isEmpty == false) ? title : nil
        if let title = currentFooterActionTitle {
            footerActionButton.configure(title: title, symbolName: "chevron.right", leadingSymbol: false)
            footerActionButton.isHidden = false
        } else {
            footerActionButton.isHidden = true
        }
    }

    public func setLoading(_ loading: Bool) {
        if loading {
            loadingIndicator.startAnimation(nil)
            emptyLabel.isHidden = true
        } else {
            loadingIndicator.stopAnimation(nil)
        }
    }

    public func setLayout2Col(_ is2Col: Bool) {
        self.is2Col = is2Col
        displayItems(self.currentItems)
    }

    public func setColumnCountOverride(_ count: Int?) {
        guard columnCountOverride != count else { return }
        columnCountOverride = count
    }

    public func appendItems(_ moreItems: [MediaCardItem]) {
        guard !moreItems.isEmpty else { return }
        let savedOrigin = scrollView.contentView.bounds.origin
        let merged = currentItems + moreItems
        displayItems(merged, animated: false)
        scrollView.contentView.scroll(to: savedOrigin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    @objc private func handleWillStartLiveScroll() {
        isLiveScrolling = true
        clearAllContentHoverStates()
    }

    @objc private func handleDidEndLiveScroll() {
        isLiveScrolling = false
        syncContentHoverStatesToPointer()
    }

    private func clearAllContentHoverStates() {
        filterMenuButton.setHoveredState(false)
        sectionActionButton.setHoveredState(false)
        footerActionButton.setHoveredState(false)
        for subview in stackView.arrangedSubviews {
            if let row = subview as? MediaCardRowView {
                row.setHoveredState(false)
            } else if let rowStack = subview as? NSStackView {
                for case let card as MediaGridCardView in rowStack.arrangedSubviews {
                    card.setHoveredState(false)
                }
            }
        }
    }

    private func syncContentHoverStatesToPointer() {
        guard detailOverlay.isHidden, !isHidden, let window, window.isVisible else {
            clearAllContentHoverStates()
            return
        }
        let windowPoint = window.mouseLocationOutsideOfEventStream
        let clip = scrollView.contentView
        let pointInClip = clip.convert(windowPoint, from: nil)
        let insideClip = clip.bounds.contains(pointInClip)

        for button in [filterMenuButton, sectionActionButton, footerActionButton] {
            if insideClip && !button.isHidden && button.superview != nil {
                let localPoint = button.convert(windowPoint, from: nil)
                button.setHoveredState(button.bounds.contains(localPoint))
            } else {
                button.setHoveredState(false)
            }
        }

        for subview in stackView.arrangedSubviews {
            if let row = subview as? MediaCardRowView {
                if insideClip {
                    let localPoint = row.convert(windowPoint, from: nil)
                    row.setHoveredState(row.bounds.contains(localPoint))
                } else {
                    row.setHoveredState(false)
                }
            } else if let rowStack = subview as? NSStackView {
                for case let card as MediaGridCardView in rowStack.arrangedSubviews {
                    if insideClip {
                        let localPoint = card.convert(windowPoint, from: nil)
                        card.setHoveredState(card.bounds.contains(localPoint))
                    } else {
                        card.setHoveredState(false)
                    }
                }
            }
        }
    }

    @objc private func handleScrollBoundsChanged() {
        if isLiveScrolling {
            clearAllContentHoverStates()
        } else {
            syncContentHoverStatesToPointer()
        }
        guard let docView = scrollView.documentView, !currentItems.isEmpty, detailOverlay.isHidden else { return }
        let visibleMaxY = scrollView.contentView.bounds.maxY
        let docH = docView.bounds.height
        if docH > 0, visibleMaxY >= docH - 120 {
            onReachedBottom?()
        }
    }

    public func displayItems(_ items: [MediaCardItem], animated: Bool = false) {
        self.currentItems = items
        detailOverlay.isHidden = true
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        emptyLabel.isHidden = !items.isEmpty

        let key = TransitionKey(owner: contentMotionID, channel: "crossfade")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .content)
        if animated && !MotionCoordinator.shared.isReduceMotionEnabled && window != nil && !isHidden {
            scrollView.alphaValue = 0.25
            MotionCoordinator.shared.animate(
                duration: MotionTokens.Duration.categoryCrossfade,
                timingFunction: .easeOut,
                ticket: ticket,
                action: {
                    self.scrollView.animator().alphaValue = 1.0
                }
            )
        } else {
            scrollView.alphaValue = 1.0
            _ = MotionCoordinator.shared.complete(ticket)
        }

        syncSectionHeaderBarPresence()

        AppLogger.shared.log(
            category: .render,
            level: .info,
            message: "LibraryContentView 渲染 \(items.count) 个卡片项目 (模式: \(is2Col ? "双栏卡片" : "单栏列表"), 宽: \(Int(bounds.width)))",
            details: items.first.map { "首项: [\($0.type.rawValue)] \($0.title) - \($0.subtitle)" }
        )

        let availableWidth = max(100, bounds.width - 14)

        let cols = columnCountOverride ?? (is2Col ? 2 : 1)
        if cols >= 2 {
            let spacing: CGFloat = 9
            let cardWidth = max(40, (availableWidth - spacing * CGFloat(cols - 1)) / CGFloat(cols))
            let cardHeight = cardWidth + (cols >= 3 ? 46 : 54)

            var i = 0
            while i < items.count {
                let rowStack = NSStackView()
                rowStack.orientation = .horizontal
                rowStack.spacing = spacing
                rowStack.distribution = .fillEqually
                rowStack.translatesAutoresizingMaskIntoConstraints = false
                rowStack.heightAnchor.constraint(equalToConstant: cardHeight).isActive = true
                rowStack.widthAnchor.constraint(equalToConstant: availableWidth).isActive = true

                for col in 0..<cols {
                    if i + col < items.count {
                        let item = items[i + col]
                        let card = MediaGridCardView(item: item)
                        card.onClick = { [weak self] in
                            self?.onItemClicked?(item)
                        }
                        card.onContextMenuRequested = { [weak self] in
                            self?.onItemContextMenuRequested?(item)
                        }
                        rowStack.addArrangedSubview(card)
                    } else {
                        let spacer = NSView()
                        spacer.translatesAutoresizingMaskIntoConstraints = false
                        rowStack.addArrangedSubview(spacer)
                    }
                }

                stackView.addArrangedSubview(rowStack)
                i += cols
            }
        } else {
            // 1-Column Row Layout (66px)
            for item in items {
                let row = MediaCardRowView(item: item)
                row.translatesAutoresizingMaskIntoConstraints = false
                row.heightAnchor.constraint(equalToConstant: 66).isActive = true
                row.widthAnchor.constraint(equalToConstant: availableWidth).isActive = true
                row.onClick = { [weak self] in
                    self?.onItemClicked?(item)
                }
                row.onContextMenuRequested = { [weak self] in
                    self?.onItemContextMenuRequested?(item)
                }
                stackView.addArrangedSubview(row)
            }
        }

        if let footerTitle = currentFooterActionTitle, !items.isEmpty {
            footerActionButton.configure(title: footerTitle, symbolName: "chevron.right", leadingSymbol: false)
            let fw = min(availableWidth - 16, max(120, footerActionButton.idealWidth))
            footerActionButton.frame = NSRect(x: floor((availableWidth - fw) * 0.5), y: 4, width: fw, height: 24)
            if let footerWidthConstraint {
                footerWidthConstraint.constant = availableWidth
            } else {
                let w = footerActionWrap.widthAnchor.constraint(equalToConstant: availableWidth)
                w.isActive = true
                footerWidthConstraint = w
            }
            if footerHeightConstraint == nil {
                let h = footerActionWrap.heightAnchor.constraint(equalToConstant: 32)
                h.isActive = true
                footerHeightConstraint = h
            }
            stackView.addArrangedSubview(footerActionWrap)
        }
    }

    public func displayTracks(_ tracks: [MusicTrack]) {
        let items = tracks.map { track in
            let durationSec = Double(track.durationMs) / 1000.0
            var durStr: String? = nil
            if durationSec > 0 {
                let m = Int(durationSec) / 60
                let s = Int(durationSec) % 60
                durStr = String(format: "%02d:%02d", m, s)
            }
            return MediaCardItem(
                id: track.id,
                title: track.title,
                subtitle: track.artistName,
                type: .song,
                artworkURL: track.artworkURL,
                duration: durStr,
                track: track
            )
        }
        displayItems(items)
    }

    public func showDetail(title: String, tracks: [MusicTrack] = []) {
        AppLogger.shared.log(category: .render, level: .info, message: "展开详情抽屉: \"\(title)\" (曲目数: \(tracks.count))")
        self.currentDetailTracks = tracks
        detailOverlay.topContentInset = topContentInset
        detailOverlay.configure(title: title, tracks: tracks)
        detailOverlay.frame = bounds
        detailOverlay.isHidden = false
    }

    public func updateDetailTracks(_ tracks: [MusicTrack]) {
        AppLogger.shared.log(category: .render, level: .info, message: "更新详情抽屉曲目: 共 \(tracks.count) 首")
        self.currentDetailTracks = tracks
        detailOverlay.updateTracks(tracks)
    }

    @discardableResult
    public func highlightDetailTrack(matchingIDs: Set<String>) -> Bool {
        detailOverlay.highlightTrack(matchingIDs: matchingIDs)
    }

    public func refreshOpenDetailPlayMenu() {
        detailOverlay.refreshPlayMenuIfOpen()
    }

    public var isDetailVisible: Bool {
        !detailOverlay.isHidden
    }

    public func hideDetail() {
        detailOverlay.stopTitleMarquee()
        detailOverlay.isHidden = true
    }
}

// MARK: - SectionHeaderBarView & SectionActionCapsuleButton

@MainActor
private final class SectionHeaderBarView: NSView {
    override var isFlipped: Bool { true }
    private weak var titleLabel: NSTextField?
    private weak var filterButton: SectionActionCapsuleButton?
    private weak var actionButton: SectionActionCapsuleButton?

    func configure(titleLabel: NSTextField, filterButton: SectionActionCapsuleButton, actionButton: SectionActionCapsuleButton) {
        self.titleLabel = titleLabel
        self.filterButton = filterButton
        self.actionButton = actionButton
        addSubview(titleLabel)
        addSubview(filterButton)
        addSubview(actionButton)
    }

    override func layout() {
        super.layout()
        guard let titleLabel, let filterButton, let actionButton else { return }
        let w = bounds.width
        let h = bounds.height
        let btnH: CGFloat = 22
        var rightEdge = w

        if !actionButton.isHidden {
            let btnW = min(max(52, actionButton.idealWidth), w * 0.42)
            actionButton.frame = NSRect(x: rightEdge - btnW, y: floor((h - btnH) * 0.5), width: btnW, height: btnH)
            rightEdge = actionButton.frame.minX - 6
        }
        if !filterButton.isHidden {
            let btnW = min(max(56, filterButton.idealWidth), w * 0.45)
            filterButton.frame = NSRect(x: rightEdge - btnW, y: floor((h - btnH) * 0.5), width: btnW, height: btnH)
            rightEdge = filterButton.frame.minX - 6
        }
        let titleW = (rightEdge < w) ? max(40, rightEdge - 2) : max(40, w)
        titleLabel.frame = NSRect(x: 0, y: floor((h - 22) * 0.5), width: titleW, height: 22)
    }
}

@MainActor
private final class SectionActionCapsuleButton: NSView {
    override var isFlipped: Bool { true }
    var onClick: (() -> Void)?

    private var titleText: String = ""
    private var symbolName: String?
    private var leadingSymbol: Bool = false
    private let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    private var trackingArea: NSTrackingArea?
    private var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            needsDisplay = true
        }
    }

    var idealWidth: CGFloat {
        let tw = ceil((titleText as NSString).size(withAttributes: [.font: font]).width)
        let symBonus: CGFloat = (symbolName != nil) ? 14 : 0
        return tw + symBonus + 18
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, symbolName: String?, leadingSymbol: Bool) {
        self.titleText = title
        self.symbolName = symbolName
        self.leadingSymbol = leadingSymbol
        needsDisplay = true
    }

    func setHoveredState(_ hovered: Bool) {
        isHovered = hovered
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
        let r = bounds.height * 0.5
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: r, yRadius: r)
        NSColor(white: 1.0, alpha: isHovered ? 0.18 : 0.10).setFill()
        path.fill()
        NSColor(white: 1.0, alpha: isHovered ? 0.24 : 0.12).setStroke()
        path.lineWidth = 0.5
        path.stroke()

        let textColor = NSColor(white: isHovered ? 1.0 : 0.90, alpha: 1.0)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let str = NSAttributedString(string: titleText, attributes: attrs)
        let strSize = str.size()

        let baseCfg = NSImage.SymbolConfiguration(pointSize: 9.0, weight: .semibold)
        let hasSymbol = symbolName != nil && NSImage(systemSymbolName: symbolName!, accessibilityDescription: titleText) != nil
        let symSize: CGFloat = hasSymbol ? 10 : 0
        let gap: CGFloat = hasSymbol ? 4 : 0
        let totalW = strSize.width + symSize + gap
        var x = max(6, (bounds.width - totalW) * 0.5)

        if leadingSymbol, hasSymbol, let symbolName {
            let tint = (symbolName == "play.fill")
                ? NSColor(calibratedRed: 0.35, green: 0.65, blue: 1.0, alpha: 1.0)
                : textColor
            let cfg = baseCfg.applying(.init(paletteColors: [tint]))
            if let symImg = NSImage(systemSymbolName: symbolName, accessibilityDescription: titleText)?.withSymbolConfiguration(cfg) {
                let rect = NSRect(x: x, y: (bounds.height - symSize) * 0.5, width: symSize, height: symSize)
                symImg.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
            }
            x += symSize + gap
        }

        str.draw(at: NSPoint(x: x, y: (bounds.height - strSize.height) * 0.5))
        x += strSize.width + gap

        if !leadingSymbol, hasSymbol, let symbolName {
            let cfg = baseCfg.applying(.init(paletteColors: [textColor.withAlphaComponent(0.8)]))
            if let symImg = NSImage(systemSymbolName: symbolName, accessibilityDescription: titleText)?.withSymbolConfiguration(cfg) {
                let rect = NSRect(x: x, y: (bounds.height - symSize) * 0.5, width: symSize, height: symSize)
                symImg.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
            }
        }
    }
}
