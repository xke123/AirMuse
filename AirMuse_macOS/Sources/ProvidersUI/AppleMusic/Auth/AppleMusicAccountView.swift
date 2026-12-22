// Sources/ProvidersUI/AppleMusic/Auth/AppleMusicAccountView.swift
// M.log macOS – Native Liquid Glass Apple Music Account & Session View
// Swift 6 strict concurrency – @MainActor

import AppKit
import QuartzCore
import WebKit
import Domain
import DesignSystem
import Providers
import Infrastructure

// MARK: - Local Flipped Card & Pill Controls

@MainActor
final class AuthCardView: NSView {
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.045).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor(white: 1.0, alpha: 0.10).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
final class AuthStatusPillView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5

        label.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.usesSingleLineMode = true
        label.cell?.truncatesLastVisibleLine = true
        label.isBezeled = false
        label.drawsBackground = false
        label.isEditable = false
        label.isSelectable = false
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(text: String, color: NSColor) {
        label.stringValue = text
        label.textColor = color
        layer?.backgroundColor = color.withAlphaComponent(0.16).cgColor
        layer?.borderColor = color.withAlphaComponent(0.36).cgColor
        needsLayout = true
    }

    func preferredWidth(forHeight height: CGFloat) -> CGFloat {
        let font = label.font ?? NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        let attrW = ceil((label.stringValue as NSString).size(withAttributes: [.font: font]).width)
        let intrinsicW = ceil(label.intrinsicContentSize.width)
        return max(height + 16, max(attrW, intrinsicW) + 20)
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        layer?.cornerRadius = h * 0.5
        let labelH = min(h, ceil(label.intrinsicContentSize.height))
        let padX: CGFloat = 8
        label.frame = NSRect(
            x: padX,
            y: floor((h - labelH) * 0.5),
            width: max(12, bounds.width - padX * 2),
            height: labelH
        )
    }
}

@MainActor
final class AuthActionButton: NSView {
    enum Style {
        case primary
        case secondary
        case destructive
    }

    var onClick: (() -> Void)?
    private let style: Style
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    init(title: String, symbolName: String? = nil, style: Style) {
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true

        if let symbolName {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
            iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?.withSymbolConfiguration(cfg)
            iconView.imageScaling = .scaleProportionallyDown
            addSubview(iconView)
        }

        titleLabel.stringValue = title
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: style == .primary ? .semibold : .medium)
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.usesSingleLineMode = true
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        addSubview(titleLabel)

        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        applyVisualState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setTitle(_ title: String) {
        titleLabel.stringValue = title
        setAccessibilityLabel(title)
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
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
        let shouldFire = isPressed && inside
        isPressed = false
        isHovered = inside
        applyVisualState()
        if shouldFire {
            onClick?()
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let labelH = min(h, ceil(titleLabel.intrinsicContentSize.height))
        let font = titleLabel.font ?? NSFont.systemFont(ofSize: 12, weight: .medium)
        let textW = min(max(16, bounds.width - 16), ceil((titleLabel.stringValue as NSString).size(withAttributes: [.font: font]).width) + 4)

        if iconView.image != nil {
            let iconSz: CGFloat = 13
            let gap: CGFloat = 5
            let totalW = min(bounds.width - 16, iconSz + gap + textW)
            let startX = floor((bounds.width - totalW) * 0.5)
            iconView.frame = NSRect(x: startX, y: floor((h - iconSz) * 0.5), width: iconSz, height: iconSz)
            titleLabel.frame = NSRect(
                x: startX + iconSz + gap,
                y: floor((h - labelH) * 0.5),
                width: max(12, totalW - iconSz - gap),
                height: labelH
            )
            titleLabel.alignment = .left
        } else {
            titleLabel.frame = NSRect(
                x: 8,
                y: floor((h - labelH) * 0.5),
                width: max(12, bounds.width - 16),
                height: labelH
            )
            titleLabel.alignment = .center
        }
    }

    private func applyVisualState() {
        let bgColor: NSColor
        let borderColor: NSColor
        let fgColor: NSColor

        switch style {
        case .primary:
            if isPressed {
                bgColor = NSColor(white: 0.80, alpha: 1.0)
            } else if isHovered {
                bgColor = NSColor(white: 0.96, alpha: 1.0)
            } else {
                bgColor = NSColor(white: 0.90, alpha: 1.0)
            }
            borderColor = NSColor(white: 1.0, alpha: 0.35)
            fgColor = NSColor(calibratedWhite: 0.10, alpha: 1.0)

        case .secondary:
            if isPressed {
                bgColor = NSColor(white: 1.0, alpha: 0.18)
            } else if isHovered {
                bgColor = NSColor(white: 1.0, alpha: 0.13)
            } else {
                bgColor = NSColor(white: 1.0, alpha: 0.085)
            }
            borderColor = NSColor(white: 1.0, alpha: isHovered ? 0.22 : 0.14)
            fgColor = NSColor(white: 0.93, alpha: 1.0)

        case .destructive:
            let base = NSColor(srgbRed: 1.0, green: 69.0 / 255.0, blue: 58.0 / 255.0, alpha: 1.0)
            if isPressed {
                bgColor = base.withAlphaComponent(0.26)
            } else if isHovered {
                bgColor = base.withAlphaComponent(0.20)
            } else {
                bgColor = base.withAlphaComponent(0.13)
            }
            borderColor = base.withAlphaComponent(isHovered ? 0.44 : 0.30)
            fgColor = NSColor(srgbRed: 1.0, green: 112.0 / 255.0, blue: 102.0 / 255.0, alpha: 1.0)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = bgColor.cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = borderColor.cgColor
        CATransaction.commit()
        titleLabel.textColor = fgColor
        iconView.contentTintColor = fgColor
    }
}

@MainActor
private final class AppleMusicEmblemView: NSView {
    private let gradientLayer = CAGradientLayer()
    private let logoView = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor(white: 1.0, alpha: 0.20).cgColor

        gradientLayer.colors = [
            NSColor(srgbRed: 250.0 / 255.0, green: 72.0 / 255.0, blue: 92.0 / 255.0, alpha: 1.0).cgColor,
            NSColor(srgbRed: 215.0 / 255.0, green: 36.0 / 255.0, blue: 62.0 / 255.0, alpha: 1.0).cgColor,
        ]
        gradientLayer.startPoint = CGPoint(x: 0.15, y: 1.0)
        gradientLayer.endPoint = CGPoint(x: 0.85, y: 0.0)
        layer?.addSublayer(gradientLayer)

        let cfg = NSImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        logoView.image = NSImage(systemSymbolName: "apple.logo", accessibilityDescription: "Apple Music")?.withSymbolConfiguration(cfg)
        logoView.contentTintColor = .white
        logoView.imageScaling = .scaleProportionallyDown
        addSubview(logoView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        gradientLayer.frame = bounds
        let iconSz = round(min(bounds.width, bounds.height) * 0.56)
        logoView.frame = NSRect(
            x: floor((bounds.width - iconSz) * 0.5),
            y: floor((bounds.height - iconSz) * 0.5),
            width: iconSz,
            height: iconSz
        )
    }
}

// MARK: - AppleMusicAccountContentView

/// Reusable flipped body view for Apple Music account details, capabilities, actions,
/// and embedded WebKit login overlay. Hosted inside either standalone `AppleMusicAccountView`
/// or the centralized `MultiPlatformAccountView`.
@MainActor
public final class AppleMusicAccountContentView: NSView {
    public override var isFlipped: Bool { true }

    public var onLoginClicked: (() -> Void)?
    public var onSignOutClicked: (() -> Void)?
    public var onSwitchAccountClicked: (() -> Void)?
    public var onReverifyClicked: (() -> Void)?
    public var onResetSessionClicked: (() -> Void)?
    public var onCancelWebLogin: (() -> Void)?

    private let heroContainer = NSView()
    private let emblemView = AppleMusicEmblemView()
    private let heroTitleLabel = NSTextField(labelWithString: "Apple Music")
    private let heroSubtitleLabel = NSTextField(labelWithString: "官方 Web 会话 · 本地严格隔离鉴权")
    private let webStatusPill = AuthStatusPillView()

    // Card 1: Account & Session Info
    private let sessionCard = AuthCardView()
    private let accountTitleLabel = NSTextField(labelWithString: "账户身份")
    private let accountNameLabel = NSTextField(labelWithString: "尚未登录")
    private let sessionDivider = NSView()
    private let storefrontTitleLabel = NSTextField(labelWithString: "服务区域")
    private let storefrontLabel = NSTextField(labelWithString: "—")

    // Card 2: Authorization & Capabilities
    private let apiCard = AuthCardView()
    private let apiTitleLabel = NSTextField(labelWithString: "授权模式")
    private let apiStatusPill = AuthStatusPillView()
    private let apiDivider = NSView()
    private var capabilityRows: [(icon: NSImageView, label: NSTextField)] = []

    // Security Notice Banner
    private let noticeBox = NSView()
    private let noticeIconView = NSImageView()
    private let noticeLabel = NSTextField(wrappingLabelWithString: "")

    // Action Buttons
    private let buttonContainer = NSView()
    private lazy var loginButton = AuthActionButton(title: "登录 Apple 官方网页", symbolName: "person.crop.circle", style: .primary)
    private lazy var signOutButton = AuthActionButton(title: "退出登录", symbolName: "rectangle.portrait.and.arrow.right", style: .destructive)
    private lazy var switchAccountButton = AuthActionButton(title: "切换账号", symbolName: "arrow.triangle.2.circlepath", style: .secondary)
    private lazy var reverifyButton = AuthActionButton(title: "刷新验证", symbolName: "arrow.clockwise", style: .secondary)
    private lazy var resetButton = AuthActionButton(title: "重置会话", symbolName: "arrow.counterclockwise", style: .secondary)
    private var visibleActionButtons: [AuthActionButton] = []

    // Embedded Web Login Overlay
    private let webLoginContainer = NSView()
    private let webLoginTopBar = NSView()
    private let webLoginDivider = NSView()
    private let webLoginLockIcon = NSImageView()
    private let webLoginTitle = NSTextField(labelWithString: "Apple 官方安全登录")
    private lazy var webLoginCancelButton = AuthActionButton(title: "返回", style: .secondary)
    private let webWarningLabel = NSTextField(wrappingLabelWithString: "")
    private var embeddedWebView: WKWebView?

    private var currentWebState: AppleMusicWebSessionState = .loggedOut
    public private(set) var isWebLoginPresented = false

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
        setupHeroHeader()
        setupSessionCard()
        setupAPICard()
        setupNoticeBox()
        setupButtons()
        setupWebLoginContainer()
        updateButtonVisibility()
    }

    private func setupHeroHeader() {
        addSubview(heroContainer)
        heroContainer.addSubview(emblemView)

        heroTitleLabel.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        heroTitleLabel.textColor = NSColor(white: 0.97, alpha: 1.0)
        heroTitleLabel.maximumNumberOfLines = 1
        heroTitleLabel.cell?.usesSingleLineMode = true
        heroContainer.addSubview(heroTitleLabel)

        heroSubtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        heroSubtitleLabel.textColor = NSColor(white: 0.60, alpha: 1.0)
        heroSubtitleLabel.lineBreakMode = .byTruncatingTail
        heroSubtitleLabel.maximumNumberOfLines = 1
        heroSubtitleLabel.cell?.usesSingleLineMode = true
        heroContainer.addSubview(heroSubtitleLabel)

        webStatusPill.configure(text: "未登录", color: .systemGray)
        heroContainer.addSubview(webStatusPill)
    }

    private func setupSessionCard() {
        addSubview(sessionCard)

        accountTitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        accountTitleLabel.textColor = NSColor(white: 0.58, alpha: 1.0)
        sessionCard.addSubview(accountTitleLabel)

        accountNameLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        accountNameLabel.textColor = NSColor(white: 0.96, alpha: 1.0)
        accountNameLabel.alignment = .right
        accountNameLabel.lineBreakMode = .byTruncatingTail
        accountNameLabel.maximumNumberOfLines = 1
        accountNameLabel.cell?.usesSingleLineMode = true
        sessionCard.addSubview(accountNameLabel)

        sessionDivider.wantsLayer = true
        sessionDivider.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        sessionCard.addSubview(sessionDivider)

        storefrontTitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        storefrontTitleLabel.textColor = NSColor(white: 0.58, alpha: 1.0)
        sessionCard.addSubview(storefrontTitleLabel)

        storefrontLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        storefrontLabel.textColor = NSColor(white: 0.86, alpha: 1.0)
        storefrontLabel.alignment = .right
        storefrontLabel.lineBreakMode = .byTruncatingTail
        storefrontLabel.maximumNumberOfLines = 1
        storefrontLabel.cell?.usesSingleLineMode = true
        sessionCard.addSubview(storefrontLabel)
    }

    private func setupAPICard() {
        addSubview(apiCard)

        apiTitleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        apiTitleLabel.textColor = NSColor(white: 0.94, alpha: 1.0)
        apiCard.addSubview(apiTitleLabel)

        apiStatusPill.configure(text: "Web 官方会话模式", color: .systemBlue)
        apiCard.addSubview(apiStatusPill)

        apiDivider.wantsLayer = true
        apiDivider.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        apiCard.addSubview(apiDivider)

        let descriptions = [
            "全球公共曲库检索：完全可用",
            "广播电台与精选专区：完全可用",
            "完整曲库与自建歌单高保真播放：登录官方账号畅享",
        ]
        let iconCfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        for text in descriptions {
            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(iconCfg)
            icon.contentTintColor = NSColor(srgbRed: 48.0 / 255.0, green: 209.0 / 255.0, blue: 88.0 / 255.0, alpha: 0.88)
            icon.imageScaling = .scaleProportionallyDown
            apiCard.addSubview(icon)

            let label = NSTextField(labelWithString: text)
            label.font = NSFont.systemFont(ofSize: 11.2, weight: .regular)
            label.textColor = NSColor(white: 0.72, alpha: 1.0)
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.cell?.usesSingleLineMode = true
            apiCard.addSubview(label)

            capabilityRows.append((icon, label))
        }
    }

    private func setupNoticeBox() {
        noticeBox.wantsLayer = true
        noticeBox.layer?.cornerRadius = 8
        noticeBox.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.03).cgColor
        noticeBox.layer?.borderWidth = 0.5
        noticeBox.layer?.borderColor = NSColor(white: 1.0, alpha: 0.07).cgColor
        addSubview(noticeBox)

        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        noticeIconView.image = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        noticeIconView.contentTintColor = NSColor(white: 0.55, alpha: 1.0)
        noticeIconView.imageScaling = .scaleProportionallyDown
        noticeBox.addSubview(noticeIconView)

        let appName = BrandLogoRenderer.localizedAppName()
        noticeLabel.stringValue = "登录过程直接在 Apple 官方页面执行，\(appName)不采集、不中继、不存储您的密码与双重验证码；退出登录时会立即清除本地凭据与会话 Cookie。"
        noticeLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        noticeLabel.textColor = NSColor(white: 0.56, alpha: 1.0)
        noticeLabel.lineBreakMode = .byWordWrapping
        noticeLabel.maximumNumberOfLines = 0
        noticeBox.addSubview(noticeLabel)
    }

    private func setupButtons() {
        addSubview(buttonContainer)

        loginButton.onClick = { [weak self] in self?.loginClicked() }
        signOutButton.onClick = { [weak self] in self?.signOutClicked() }
        switchAccountButton.onClick = { [weak self] in self?.switchAccountClicked() }
        reverifyButton.onClick = { [weak self] in self?.reverifyClicked() }
        resetButton.onClick = { [weak self] in self?.resetClicked() }

        for btn in [loginButton, signOutButton, switchAccountButton, reverifyButton, resetButton] {
            buttonContainer.addSubview(btn)
        }
    }

    private func setupWebLoginContainer() {
        webLoginContainer.wantsLayer = true
        webLoginContainer.layer?.cornerRadius = 10
        webLoginContainer.layer?.masksToBounds = true
        webLoginContainer.layer?.backgroundColor = NSColor(calibratedRed: 0.11, green: 0.11, blue: 0.13, alpha: 0.99).cgColor
        webLoginContainer.layer?.borderWidth = 0.5
        webLoginContainer.layer?.borderColor = NSColor(white: 1.0, alpha: 0.14).cgColor
        webLoginContainer.isHidden = true
        addSubview(webLoginContainer)

        webLoginTopBar.wantsLayer = true
        webLoginTopBar.layer?.backgroundColor = NSColor(white: 0.14, alpha: 1.0).cgColor
        webLoginContainer.addSubview(webLoginTopBar)

        webLoginDivider.wantsLayer = true
        webLoginDivider.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.10).cgColor
        webLoginTopBar.addSubview(webLoginDivider)

        let lockCfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        webLoginLockIcon.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)?.withSymbolConfiguration(lockCfg)
        webLoginLockIcon.contentTintColor = NSColor(srgbRed: 48.0 / 255.0, green: 209.0 / 255.0, blue: 88.0 / 255.0, alpha: 0.92)
        webLoginTopBar.addSubview(webLoginLockIcon)

        webLoginTitle.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        webLoginTitle.textColor = NSColor(white: 0.96, alpha: 1.0)
        webLoginTitle.maximumNumberOfLines = 1
        webLoginTitle.cell?.usesSingleLineMode = true
        webLoginTopBar.addSubview(webLoginTitle)

        webLoginCancelButton.onClick = { [weak self] in self?.cancelWebLoginClicked() }
        webLoginTopBar.addSubview(webLoginCancelButton)

        webWarningLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        webWarningLabel.textColor = NSColor.systemYellow
        webWarningLabel.isHidden = true
        webLoginContainer.addSubview(webWarningLabel)
    }

    public override func layout() {
        super.layout()
        layoutBody(in: bounds)
    }

    private func layoutBody(in bounds: NSRect) {
        guard bounds.width > 40, bounds.height > 40 else { return }
        let padX: CGFloat = 16
        let topPad: CGFloat = 12
        let bottomPad: CGFloat = 14
        let sectionGap: CGFloat = 12
        let innerW = max(120, bounds.width - padX * 2)

        // 1. Hero Header
        let heroH: CGFloat = 44
        heroContainer.frame = NSRect(x: padX, y: topPad, width: innerW, height: heroH)
        emblemView.frame = NSRect(x: 0, y: 3, width: 38, height: 38)

        let pillH: CGFloat = 22
        let pillW = min(innerW * 0.42, webStatusPill.preferredWidth(forHeight: pillH))
        webStatusPill.frame = NSRect(x: innerW - pillW, y: floor((heroH - pillH) * 0.5), width: pillW, height: pillH)

        let textX: CGFloat = 50
        let textW = max(60, webStatusPill.frame.minX - 12 - textX)
        heroTitleLabel.frame = NSRect(x: textX, y: 3, width: textW, height: 20)
        heroSubtitleLabel.frame = NSRect(x: textX, y: 24, width: textW, height: 16)

        var curY = topPad + heroH + sectionGap

        // 2. Account & Session Card
        let sessionCardH: CGFloat = 84
        sessionCard.frame = NSRect(x: padX, y: curY, width: innerW, height: sessionCardH)
        layoutSessionCard(width: innerW)
        curY += sessionCardH + sectionGap

        // 3. Authorization & Capabilities Card
        let apiCardH: CGFloat = 122
        apiCard.frame = NSRect(x: padX, y: curY, width: innerW, height: apiCardH)
        layoutAPICard(width: innerW)
        curY += apiCardH + sectionGap

        // 4. Bottom Action Buttons Row
        let btnH: CGFloat = 34
        let btnY = max(curY + 52, bounds.height - bottomPad - btnH)
        buttonContainer.frame = NSRect(x: padX, y: btnY, width: innerW, height: btnH)
        layoutActionButtons(width: innerW, height: btnH)

        // 5. Security Notice Banner (dynamic height tucked cleanly above buttons)
        let noticeTextW = max(80, innerW - 44)
        let measureRect = (noticeLabel.stringValue as NSString).boundingRect(
            with: NSSize(width: noticeTextW, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: noticeLabel.font ?? NSFont.systemFont(ofSize: 10.5)]
        )
        let noticeTextH = ceil(measureRect.height) + 2
        let noticeH = max(46, noticeTextH + 18)
        let maxNoticeH = max(40, btnY - sectionGap - curY)
        let finalNoticeH = min(noticeH, maxNoticeH)
        noticeBox.frame = NSRect(x: padX, y: curY, width: innerW, height: finalNoticeH)
        noticeIconView.frame = NSRect(x: 12, y: floor((finalNoticeH - 14) * 0.5), width: 14, height: 14)
        noticeLabel.frame = NSRect(
            x: 32,
            y: floor((finalNoticeH - min(finalNoticeH - 8, noticeTextH)) * 0.5),
            width: noticeTextW,
            height: min(finalNoticeH - 8, noticeTextH)
        )

        // 6. Embedded Web Login Overlay
        webLoginContainer.frame = bounds.insetBy(dx: 8, dy: 4)
        let overlayW = webLoginContainer.bounds.width
        let overlayH = webLoginContainer.bounds.height
        let topBarH: CGFloat = 40
        webLoginTopBar.frame = NSRect(x: 0, y: 0, width: overlayW, height: topBarH)
        webLoginDivider.frame = NSRect(x: 0, y: topBarH - 0.5, width: overlayW, height: 0.5)
        webLoginLockIcon.frame = NSRect(x: 14, y: floor((topBarH - 14) * 0.5), width: 14, height: 14)
        webLoginCancelButton.frame = NSRect(x: overlayW - 72, y: 7, width: 60, height: 26)
        let webTitleH = min(topBarH, ceil(webLoginTitle.intrinsicContentSize.height))
        webLoginTitle.frame = NSRect(
            x: 34,
            y: floor((topBarH - webTitleH) * 0.5),
            width: max(60, webLoginCancelButton.frame.minX - 44),
            height: webTitleH
        )

        var webY = topBarH
        var webH = max(0, overlayH - webY)
        if !webWarningLabel.isHidden {
            let warnH: CGFloat = 30
            webWarningLabel.frame = NSRect(x: 12, y: webY + 4, width: max(40, overlayW - 24), height: warnH)
            webY += warnH + 8
            webH = max(0, overlayH - webY)
        }
        embeddedWebView?.frame = NSRect(x: 0, y: webY, width: overlayW, height: webH)
    }

    private func layoutSessionCard(width w: CGFloat) {
        let padX: CGFloat = 14
        let rowH: CGFloat = 41.5
        let titleW: CGFloat = 68

        let t1H = ceil(accountTitleLabel.intrinsicContentSize.height)
        let v1H = ceil(accountNameLabel.intrinsicContentSize.height)
        accountTitleLabel.frame = NSRect(x: padX, y: floor((rowH - t1H) * 0.5), width: titleW, height: t1H)
        accountNameLabel.frame = NSRect(x: padX + titleW + 8, y: floor((rowH - v1H) * 0.5), width: max(40, w - padX * 2 - titleW - 8), height: v1H)

        sessionDivider.frame = NSRect(x: padX, y: rowH, width: max(20, w - padX * 2), height: 0.5)

        let row2Y = rowH + 0.5
        let t2H = ceil(storefrontTitleLabel.intrinsicContentSize.height)
        let v2H = ceil(storefrontLabel.intrinsicContentSize.height)
        storefrontTitleLabel.frame = NSRect(x: padX, y: row2Y + floor((rowH - t2H) * 0.5), width: titleW, height: t2H)
        storefrontLabel.frame = NSRect(x: padX + titleW + 8, y: row2Y + floor((rowH - v2H) * 0.5), width: max(40, w - padX * 2 - titleW - 8), height: v2H)
    }

    private func layoutAPICard(width w: CGFloat) {
        let padX: CGFloat = 14
        let pillH: CGFloat = 20
        let pillW = min(w * 0.56, apiStatusPill.preferredWidth(forHeight: pillH))
        apiStatusPill.frame = NSRect(x: w - padX - pillW, y: 10, width: pillW, height: pillH)

        let titleH = ceil(apiTitleLabel.intrinsicContentSize.height)
        apiTitleLabel.frame = NSRect(x: padX, y: 10 + floor((pillH - titleH) * 0.5), width: max(40, apiStatusPill.frame.minX - 10 - padX), height: titleH)

        apiDivider.frame = NSRect(x: padX, y: 40, width: max(20, w - padX * 2), height: 0.5)

        let startY: CGFloat = 49
        let stepY: CGFloat = 22
        let rowH: CGFloat = 18
        for (idx, row) in capabilityRows.enumerated() {
            let y = startY + CGFloat(idx) * stepY
            row.icon.frame = NSRect(x: padX, y: y + floor((rowH - 12) * 0.5), width: 12, height: 12)
            let labelH = min(rowH, ceil(row.label.intrinsicContentSize.height))
            row.label.frame = NSRect(x: padX + 19, y: y + floor((rowH - labelH) * 0.5), width: max(40, w - padX * 2 - 19), height: labelH)
        }
    }

    private func layoutActionButtons(width w: CGFloat, height h: CGFloat) {
        let count = visibleActionButtons.count
        guard count > 0 else { return }
        let gap: CGFloat = 10
        let btnW = floor((w - gap * CGFloat(count - 1)) / CGFloat(count))
        for (idx, btn) in visibleActionButtons.enumerated() {
            let x = CGFloat(idx) * (btnW + gap)
            let actualW = (idx == count - 1) ? max(btnW, w - x) : btnW
            btn.frame = NSRect(x: x, y: 0, width: actualW, height: h)
        }
    }

    public func updateState(
        webState: AppleMusicWebSessionState,
        apiState: AppleMusicAPIAuthorizationState,
        account: MusicAccount?,
        storefront: String?
    ) {
        self.currentWebState = webState

        switch webState {
        case .loggedOut:
            webStatusPill.configure(text: "未登录", color: .systemGray)
            accountNameLabel.stringValue = "尚未登录"
            storefrontLabel.stringValue = "—"
        case .loggingIn(let progress):
            webStatusPill.configure(text: progress ?? "正在登录", color: .systemYellow)
            accountNameLabel.stringValue = "等待官方登录完成…"
            storefrontLabel.stringValue = "—"
        case .verifying:
            webStatusPill.configure(text: "验证中…", color: .systemTeal)
            accountNameLabel.stringValue = "正在核对 Apple 官方令牌…"
            storefrontLabel.stringValue = storefront?.uppercased() ?? "—"
        case .loggedIn(let acc, let sf):
            webStatusPill.configure(text: "已验证登录", color: NSColor(srgbRed: 48.0 / 255.0, green: 209.0 / 255.0, blue: 88.0 / 255.0, alpha: 1.0))
            accountNameLabel.stringValue = acc.displayName
            storefrontLabel.stringValue = (sf != nil) ? "\(sf!.uppercased()) · 官方已连接" : "官方已连接"
        case .expired(let reason):
            webStatusPill.configure(text: "会话失效", color: .systemRed)
            accountNameLabel.stringValue = "令牌已过期（\(reason)）"
            storefrontLabel.stringValue = "请重新登录"
        case .error(let err):
            webStatusPill.configure(text: "会话异常", color: .systemRed)
            accountNameLabel.stringValue = err.localizedDescription
            storefrontLabel.stringValue = "—"
        case .unknown:
            webStatusPill.configure(text: "待重验", color: .systemOrange)
            accountNameLabel.stringValue = "网络可用时自动重验"
            storefrontLabel.stringValue = "—"
        }

        switch apiState {
        case .authorized:
            apiStatusPill.configure(text: "MusicKit 已授权", color: NSColor(srgbRed: 48.0 / 255.0, green: 209.0 / 255.0, blue: 88.0 / 255.0, alpha: 1.0))
        case .denied:
            apiStatusPill.configure(text: "MusicKit 已拒绝", color: .systemRed)
        case .restricted:
            apiStatusPill.configure(text: "MusicKit 受限", color: .systemRed)
        case .developerCredentialsMissing:
            apiStatusPill.configure(text: "Web 官方会话模式", color: NSColor(srgbRed: 64.0 / 255.0, green: 156.0 / 255.0, blue: 1.0, alpha: 1.0))
        case .notDetermined:
            apiStatusPill.configure(text: "未检测", color: .systemGray)
        }

        updateButtonVisibility()
        needsLayout = true
    }

    public func presentWebLogin(with webView: WKWebView, warning: String? = nil) {
        self.embeddedWebView = webView
        webView.removeFromSuperview()
        webLoginContainer.addSubview(webView)

        if let warning, !warning.isEmpty {
            webWarningLabel.stringValue = "⚠️ \(warning)"
            webWarningLabel.isHidden = false
        } else {
            webWarningLabel.isHidden = true
        }

        webLoginContainer.isHidden = false
        isWebLoginPresented = true
        needsLayout = true
    }

    public func showWebLoginWarning(_ message: String) {
        webWarningLabel.stringValue = "⚠️ \(message)"
        webWarningLabel.isHidden = false
        needsLayout = true
    }

    public func dismissWebLogin() {
        embeddedWebView?.removeFromSuperview()
        embeddedWebView = nil
        webWarningLabel.isHidden = true
        webLoginContainer.isHidden = true
        isWebLoginPresented = false
    }

    private func updateButtonVisibility() {
        switch currentWebState {
        case .loggedOut, .loggingIn:
            loginButton.setTitle("登录 Apple 官方网页")
            visibleActionButtons = [loginButton, resetButton]
        case .verifying:
            visibleActionButtons = [reverifyButton, signOutButton]
        case .loggedIn:
            visibleActionButtons = [reverifyButton, switchAccountButton, signOutButton]
        case .expired, .error, .unknown:
            loginButton.setTitle("重新登录")
            visibleActionButtons = [loginButton, reverifyButton, resetButton]
        }

        let visibleSet = Set(visibleActionButtons.map(ObjectIdentifier.init))
        for btn in [loginButton, signOutButton, switchAccountButton, reverifyButton, resetButton] {
            btn.isHidden = !visibleSet.contains(ObjectIdentifier(btn))
        }
        needsLayout = true
    }

    @objc private func loginClicked() {
        AppLogger.shared.log(category: .userAction, level: .info, message: "用户点击 [登录 Apple 官方账号] 按钮")
        onLoginClicked?()
    }

    @objc private func signOutClicked() {
        AppLogger.shared.log(category: .userAction, level: .info, message: "用户点击 [退出登录] 按钮")
        onSignOutClicked?()
    }

    @objc private func switchAccountClicked() {
        AppLogger.shared.log(category: .userAction, level: .info, message: "用户点击 [切换账号] 按钮")
        onSwitchAccountClicked?()
    }

    @objc private func reverifyClicked() {
        AppLogger.shared.log(category: .userAction, level: .info, message: "用户点击 [刷新验证] 按钮")
        onReverifyClicked?()
    }

    @objc private func resetClicked() {
        AppLogger.shared.log(category: .userAction, level: .info, message: "用户点击 [重置会话] 按钮")
        onResetSessionClicked?()
    }

    @objc private func cancelWebLoginClicked() {
        AppLogger.shared.log(category: .userAction, level: .info, message: "用户取消网页登录流程")
        dismissWebLogin()
        onCancelWebLogin?()
    }
}

// MARK: - AppleMusicAccountView

/// Standalone Liquid Glass window view wrapping `AppleMusicAccountContentView`.
@MainActor
open class AppleMusicAccountView: GlassPanel {

    public var onLoginClicked: (() -> Void)? {
        get { bodyView.onLoginClicked }
        set { bodyView.onLoginClicked = newValue }
    }
    public var onSignOutClicked: (() -> Void)? {
        get { bodyView.onSignOutClicked }
        set { bodyView.onSignOutClicked = newValue }
    }
    public var onSwitchAccountClicked: (() -> Void)? {
        get { bodyView.onSwitchAccountClicked }
        set { bodyView.onSwitchAccountClicked = newValue }
    }
    public var onReverifyClicked: (() -> Void)? {
        get { bodyView.onReverifyClicked }
        set { bodyView.onReverifyClicked = newValue }
    }
    public var onResetSessionClicked: (() -> Void)? {
        get { bodyView.onResetSessionClicked }
        set { bodyView.onResetSessionClicked = newValue }
    }
    public var onCloseClicked: (() -> Void)?
    public var onCancelWebLogin: (() -> Void)? {
        get { bodyView.onCancelWebLogin }
        set { bodyView.onCancelWebLogin = newValue }
    }

    private let topBarTitleLabel = NSTextField(labelWithString: "Apple Music 账号与认证")
    private let closeButton = GlassButton(image: nil, size: CGSize(width: 13, height: 13), buttonStyle: .glassBar)
    public let bodyView = AppleMusicAccountContentView()

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        alwaysShowGlassBars = true
        hasMainGloss = false
        cornerRadius = OriginalDesignTokens.BaseMetrics.glassCornerRadius

        topBarTitleLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        topBarTitleLabel.textColor = OriginalDesignTokens.Colors.glassBarForeground
        topBarTitleLabel.lineBreakMode = .byTruncatingTail
        topBarTitleLabel.maximumNumberOfLines = 1
        topBarTitleLabel.cell?.usesSingleLineMode = true
        topBarTitleLabel.isBezeled = false
        topBarTitleLabel.drawsBackground = false
        topBarTitleLabel.isEditable = false
        topBarTitleLabel.isSelectable = false
        addSubview(topBarTitleLabel)

        closeButton.enableDarkHalo = false
        closeButton.toolTip = "关闭窗口"
        closeButton.onClick = { [weak self] in self?.onCloseClicked?() }
        addSubview(closeButton)

        contentView.addSubview(bodyView)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAccountAppearanceChange),
            name: GlassInteractionCoordinator.modeDidChangeNotification,
            object: nil
        )
        reloadGlassBarSymbols()
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleAccountAppearanceChange() {
        reloadGlassBarSymbols()
        needsLayout = true
    }

    private func reloadGlassBarSymbols() {
        let s = GlassInteractionCoordinator.shared.uiScale
        topBarTitleLabel.font = NSFont.systemFont(ofSize: 10.5 * s, weight: .medium)
        closeButton.setSymbol(name: "xmark", pointSize: 8.5 * s, weight: .bold)
    }

    open override func layout() {
        super.layout()
        let s = GlassInteractionCoordinator.shared.uiScale
        let capH = OriginalDesignTokens.BaseMetrics.glassCapHeight * s
        let wb = 13.0 * s
        let barY = bounds.height - capH
        let btnY = barY + (capH - wb) * 0.5

        closeButton.frame = NSRect(x: bounds.width - 14.0 * s - wb, y: btnY, width: wb, height: wb)

        let titleH = min(capH, ceil(topBarTitleLabel.intrinsicContentSize.height))
        let titleX = 14.0 * s
        topBarTitleLabel.frame = NSRect(
            x: titleX,
            y: barY + floor((capH - titleH) * 0.5),
            width: max(40, closeButton.frame.minX - 10.0 * s - titleX),
            height: titleH
        )
        bodyView.frame = contentView.bounds
    }

    public func updateState(
        webState: AppleMusicWebSessionState,
        apiState: AppleMusicAPIAuthorizationState,
        account: MusicAccount?,
        storefront: String?
    ) {
        bodyView.updateState(webState: webState, apiState: apiState, account: account, storefront: storefront)
    }

    public func presentWebLogin(with webView: WKWebView, warning: String? = nil) {
        bodyView.presentWebLogin(with: webView, warning: warning)
    }

    public func showWebLoginWarning(_ message: String) {
        bodyView.showWebLoginWarning(message)
    }

    public func dismissWebLogin() {
        bodyView.dismissWebLogin()
    }
}
