import AppKit
import QuartzCore
import Domain
import DesignSystem

// MARK: - GuidePrimaryButton

@MainActor
private final class GuidePrimaryButton: NSView {
    var onClick: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false
    private var accentColor: NSColor = NSColor(srgbRed: 250.0 / 255.0, green: 35.0 / 255.0, blue: 59.0 / 255.0, alpha: 1.0)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true

        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.usesSingleLineMode = true
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        addSubview(titleLabel)

        setAccessibilityRole(.button)
        applyVisualState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, accentColor: NSColor) {
        self.accentColor = accentColor
        titleLabel.stringValue = title
        setAccessibilityLabel(title)
        needsLayout = true
        applyVisualState()
    }

    override func layout() {
        super.layout()
        let labelH = min(bounds.height, ceil(titleLabel.intrinsicContentSize.height))
        let padX: CGFloat = 14
        titleLabel.frame = NSRect(
            x: padX,
            y: floor((bounds.height - labelH) * 0.5),
            width: max(40, bounds.width - padX * 2),
            height: labelH
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyVisualState()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        applyVisualState()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        applyVisualState()
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        applyVisualState()
        if inside {
            onClick?()
        }
    }

    private func applyVisualState() {
        let alpha: CGFloat = isPressed ? 0.78 : (isHovered ? 0.96 : 0.88)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = accentColor.withAlphaComponent(alpha).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor(white: 1.0, alpha: isHovered ? 0.28 : 0.16).cgColor
        CATransaction.commit()
    }
}

// MARK: - LibraryUnauthenticatedGuideView

/// Dark Liquid Glass unauthenticated prompt displayed inside the Library panel
/// whenever the currently browsed music platform is signed out or expired.
@MainActor
public final class LibraryUnauthenticatedGuideView: NSView {
    public override var isFlipped: Bool { true }

    public var onLoginClicked: (() -> Void)?

    public private(set) var currentProviderID: ProviderID = .appleMusic
    public private(set) var currentTitleText: String = ""
    public private(set) var currentButtonTitle: String = ""

    private let logoView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let loginButton = GuidePrimaryButton()

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        logoView.imageScaling = .scaleProportionallyDown
        addSubview(logoView)

        titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = NSColor(white: 0.94, alpha: 1.0)
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.usesSingleLineMode = true
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        addSubview(titleLabel)

        subtitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = NSColor(white: 0.58, alpha: 1.0)
        subtitleLabel.alignment = .center
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.maximumNumberOfLines = 3
        subtitleLabel.isBezeled = false
        subtitleLabel.drawsBackground = false
        subtitleLabel.isEditable = false
        subtitleLabel.isSelectable = false
        addSubview(subtitleLabel)

        loginButton.onClick = { [weak self] in
            self?.onLoginClicked?()
        }
        addSubview(loginButton)

        configure(for: .appleMusic, isExpired: false)
    }

    public func configure(for providerID: ProviderID, isExpired: Bool) {
        currentProviderID = providerID
        let platformName = providerID.displayName

        logoView.image = PlatformLogoRenderer.makeTabLogo(for: providerID, size: 56, colored: false)
        logoView.alphaValue = isExpired ? 0.92 : 0.78

        if isExpired {
            currentTitleText = "\(platformName) 登录状态已过期"
            subtitleLabel.stringValue = "当前账号会话已失效，重新登录后即可恢复浏览专属推荐、个人歌单与完整曲库。"
            currentButtonTitle = "重新登录 \(platformName)"
        } else {
            currentTitleText = "尚未登录 \(platformName)"
            subtitleLabel.stringValue = "登录官方账号即可浏览专属推荐、个人歌单与完整曲库。"
            currentButtonTitle = "立即登录 \(platformName)"
        }

        titleLabel.stringValue = currentTitleText
        loginButton.configure(title: currentButtonTitle, accentColor: PlatformLogoRenderer.brandColor(for: providerID))
        needsLayout = true
    }

    public func triggerLoginActionForTesting() {
        onLoginClicked?()
    }

    public override func layout() {
        super.layout()
        guard bounds.width > 40, bounds.height > 40 else { return }

        let logoSz: CGFloat = 56
        let titleH: CGFloat = 22
        let subW = min(280, max(120, bounds.width - 48))
        let subRect = (subtitleLabel.stringValue as NSString).boundingRect(
            with: NSSize(width: subW, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: subtitleLabel.font ?? NSFont.systemFont(ofSize: 11.5)]
        )
        let subH = max(32, ceil(subRect.height) + 4)
        let btnH: CGFloat = 34
        let btnTextW = ceil((currentButtonTitle as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold)]).width)
        let btnW = min(max(168, btnTextW + 40), max(160, bounds.width - 48))

        let gapLogoTitle: CGFloat = 16
        let gapTitleSub: CGFloat = 8
        let gapSubBtn: CGFloat = 20
        let totalH = logoSz + gapLogoTitle + titleH + gapTitleSub + subH + gapSubBtn + btnH

        // Slight upward optical offset to leave breathing room for the bottom queue dock
        var curY = max(24, floor((bounds.height - totalH) * 0.5) - 18)

        logoView.frame = NSRect(x: floor((bounds.width - logoSz) * 0.5), y: curY, width: logoSz, height: logoSz)
        curY += logoSz + gapLogoTitle

        titleLabel.frame = NSRect(x: 20, y: curY, width: max(60, bounds.width - 40), height: titleH)
        curY += titleH + gapTitleSub

        subtitleLabel.frame = NSRect(x: floor((bounds.width - subW) * 0.5), y: curY, width: subW, height: subH)
        curY += subH + gapSubBtn

        loginButton.frame = NSRect(x: floor((bounds.width - btnW) * 0.5), y: curY, width: btnW, height: btnH)
    }
}
