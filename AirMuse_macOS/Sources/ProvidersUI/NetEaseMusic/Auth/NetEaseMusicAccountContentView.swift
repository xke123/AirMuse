import AppKit
import QuartzCore
import WebKit
import Domain
import DesignSystem
import Providers
import Infrastructure

// MARK: - NetEaseMusicAccountContentView

/// Liquid Glass account view for NetEase Cloud Music inside the centralized Multi-Platform Account Center.
/// Supports interactive official QR / phone login inside an isolated WebView plus a manual Cookie / MUSIC_U import fallback.
@MainActor
public final class NetEaseMusicAccountContentView: NSView {
    public override var isFlipped: Bool { true }

    public var onLoginClicked: (() -> Void)?
    public var onSignOutClicked: (() -> Void)?
    public var onSwitchAccountClicked: (() -> Void)?
    public var onReverifyClicked: (() -> Void)?
    public var onResetSessionClicked: (() -> Void)?
    public var onCancelWebLogin: (() -> Void)?
    public var onImportCookieClicked: ((String) -> Void)?
    public var onQualityChanged: ((NetEaseAudioQuality) -> Void)?

    // Hero Header
    private let heroContainer = NSView()
    private let emblemView = NSImageView()
    private let heroTitleLabel = NSTextField(labelWithString: "网易云音乐")
    private let heroSubtitleLabel = NSTextField(labelWithString: "官方 Web 会话 · 本地独立隔离鉴权")
    private let statusPill = AuthStatusPillView()

    // Card 1: Account & Session Info
    private let sessionCard = AuthCardView()
    private let accountTitleLabel = NSTextField(labelWithString: "账户身份")
    private let accountNameLabel = NSTextField(labelWithString: "尚未登录")
    private let sessionDivider = NSView()
    private let regionTitleLabel = NSTextField(labelWithString: "连接状态")
    private let regionLabel = NSTextField(labelWithString: "—")
    private let sessionDivider2 = NSView()
    private let qualityTitleLabel = NSTextField(labelWithString: "播放音质")
    private let qualityPopUpButton = NSPopUpButton(frame: .zero, pullsDown: false)

    // Card 2: Collapsible Manual Cookie Fallback
    private let fallbackCard = AuthCardView()
    private let fallbackHeaderButton = NSButton(frame: .zero)
    private let fallbackDivider = NSView()
    private let fallbackHintLabel = NSTextField(wrappingLabelWithString: "在浏览器登录 music.163.com 后，复制请求头中的 Cookie 或 MUSIC_U 粘贴到下方：")
    private let cookieTextField = NSTextField(frame: .zero)
    private let fallbackFeedbackLabel = NSTextField(labelWithString: "")
    private lazy var importCookieButton = AuthActionButton(title: "导入并验证", symbolName: "key.fill", style: .secondary)
    public private(set) var isFallbackExpanded: Bool = false

    // Security Notice Box
    private let noticeBox = NSView()
    private let noticeIconView = NSImageView()
    private let noticeLabel = NSTextField(wrappingLabelWithString: "")

    // Bottom Action Buttons
    private let buttonContainer = NSView()
    private lazy var loginButton = AuthActionButton(title: "登录网易云音乐", symbolName: "person.crop.circle", style: .primary)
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
    private let webLoginTitle = NSTextField(labelWithString: "网易云音乐官方登录")
    private lazy var webLoginCancelButton = AuthActionButton(title: "返回", style: .secondary)
    private let webTipLabel = NSTextField(wrappingLabelWithString: "请使用网易云音乐 App 扫码或手机号完成官方登录，登录成功后将自动识别会话。")
    private var embeddedWebView: WKWebView?

    private var currentSessionState: SessionState = .signedOut
    public private(set) var isWebLoginPresented: Bool = false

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
        setupFallbackCard()
        setupNoticeBox()
        setupButtons()
        setupWebLoginContainer()
        updateButtonVisibility()
    }

    private func setupHeroHeader() {
        addSubview(heroContainer)
        emblemView.image = PlatformLogoRenderer.makeTabLogo(for: .neteaseMusic, size: 38, colored: true)
        emblemView.imageScaling = .scaleProportionallyDown
        heroContainer.addSubview(emblemView)

        heroTitleLabel.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        heroTitleLabel.textColor = NSColor(white: 0.97, alpha: 1.0)
        heroTitleLabel.maximumNumberOfLines = 1
        heroTitleLabel.cell?.usesSingleLineMode = true
        heroContainer.addSubview(heroTitleLabel)

        heroSubtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        heroSubtitleLabel.textColor = NSColor(white: 0.60, alpha: 1.0)
        heroSubtitleLabel.maximumNumberOfLines = 1
        heroSubtitleLabel.cell?.usesSingleLineMode = true
        heroContainer.addSubview(heroSubtitleLabel)

        statusPill.configure(text: "未登录", color: .systemGray)
        heroContainer.addSubview(statusPill)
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

        regionTitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        regionTitleLabel.textColor = NSColor(white: 0.58, alpha: 1.0)
        sessionCard.addSubview(regionTitleLabel)

        regionLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        regionLabel.textColor = NSColor(white: 0.86, alpha: 1.0)
        regionLabel.alignment = .right
        regionLabel.lineBreakMode = .byTruncatingTail
        regionLabel.maximumNumberOfLines = 1
        regionLabel.cell?.usesSingleLineMode = true
        sessionCard.addSubview(regionLabel)

        sessionDivider2.wantsLayer = true
        sessionDivider2.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        sessionCard.addSubview(sessionDivider2)

        qualityTitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        qualityTitleLabel.textColor = NSColor(white: 0.58, alpha: 1.0)
        sessionCard.addSubview(qualityTitleLabel)

        qualityPopUpButton.controlSize = .small
        qualityPopUpButton.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        qualityPopUpButton.removeAllItems()
        for q in NetEaseAudioQuality.allCases {
            qualityPopUpButton.addItem(withTitle: q.detailLabel)
        }
        qualityPopUpButton.target = self
        qualityPopUpButton.action = #selector(qualityPopUpChanged)
        setSelectedQuality(NetEaseAudioQuality.persisted)
        sessionCard.addSubview(qualityPopUpButton)
    }

    private func setupFallbackCard() {
        addSubview(fallbackCard)

        fallbackHeaderButton.isBordered = false
        fallbackHeaderButton.alignment = .left
        fallbackHeaderButton.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        fallbackHeaderButton.contentTintColor = NSColor(white: 0.82, alpha: 1.0)
        fallbackHeaderButton.target = self
        fallbackHeaderButton.action = #selector(toggleFallbackClicked)
        fallbackHeaderButton.title = "登录受阻？手动导入浏览器 Cookie ▸"
        fallbackCard.addSubview(fallbackHeaderButton)

        fallbackDivider.wantsLayer = true
        fallbackDivider.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        fallbackCard.addSubview(fallbackDivider)

        fallbackHintLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        fallbackHintLabel.textColor = NSColor(white: 0.58, alpha: 1.0)
        fallbackHintLabel.lineBreakMode = .byWordWrapping
        fallbackHintLabel.maximumNumberOfLines = 2
        fallbackCard.addSubview(fallbackHintLabel)

        cookieTextField.placeholderString = "粘贴 MUSIC_U=...; __csrf=...; ..."
        cookieTextField.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        cookieTextField.textColor = NSColor(white: 0.94, alpha: 1.0)
        cookieTextField.backgroundColor = NSColor(white: 0.0, alpha: 0.30)
        cookieTextField.drawsBackground = true
        cookieTextField.isBezeled = true
        cookieTextField.bezelStyle = .roundedBezel
        cookieTextField.focusRingType = .none
        cookieTextField.usesSingleLineMode = true
        cookieTextField.cell?.isScrollable = true
        fallbackCard.addSubview(cookieTextField)

        fallbackFeedbackLabel.font = NSFont.systemFont(ofSize: 10.2, weight: .medium)
        fallbackFeedbackLabel.textColor = NSColor.systemOrange
        fallbackFeedbackLabel.lineBreakMode = .byTruncatingTail
        fallbackFeedbackLabel.maximumNumberOfLines = 1
        fallbackFeedbackLabel.cell?.usesSingleLineMode = true
        fallbackFeedbackLabel.isHidden = true
        fallbackCard.addSubview(fallbackFeedbackLabel)

        importCookieButton.onClick = { [weak self] in
            guard let self else { return }
            let raw = self.cookieTextField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else {
                self.setFallbackFeedback("请先粘贴浏览器 Cookie 或 MUSIC_U 字符串", isError: true)
                return
            }
            self.setFallbackFeedback("正在校验 Cookie…", isError: false)
            self.onImportCookieClicked?(raw)
        }
        fallbackCard.addSubview(importCookieButton)

        updateFallbackVisibility()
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
        noticeLabel.stringValue = "网易云音乐登录会话与其他平台完全隔离；\(appName)仅在本地安全保存验证凭据，退出登录后立即清除。黑胶 VIP 权益与官方网页端保持一致。"
        noticeLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        noticeLabel.textColor = NSColor(white: 0.56, alpha: 1.0)
        noticeLabel.lineBreakMode = .byWordWrapping
        noticeLabel.maximumNumberOfLines = 0
        noticeBox.addSubview(noticeLabel)
    }

    private func setupButtons() {
        addSubview(buttonContainer)

        loginButton.onClick = { [weak self] in self?.onLoginClicked?() }
        signOutButton.onClick = { [weak self] in self?.onSignOutClicked?() }
        switchAccountButton.onClick = { [weak self] in self?.onSwitchAccountClicked?() }
        reverifyButton.onClick = { [weak self] in self?.onReverifyClicked?() }
        resetButton.onClick = { [weak self] in self?.onResetSessionClicked?() }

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
        webLoginLockIcon.contentTintColor = PlatformLogoRenderer.brandColor(for: .neteaseMusic)
        webLoginTopBar.addSubview(webLoginLockIcon)

        webLoginTitle.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        webLoginTitle.textColor = NSColor(white: 0.96, alpha: 1.0)
        webLoginTitle.maximumNumberOfLines = 1
        webLoginTitle.cell?.usesSingleLineMode = true
        webLoginTopBar.addSubview(webLoginTitle)

        webLoginCancelButton.onClick = { [weak self] in
            self?.dismissWebLogin()
            self?.onCancelWebLogin?()
        }
        webLoginTopBar.addSubview(webLoginCancelButton)

        webTipLabel.font = NSFont.systemFont(ofSize: 10.2, weight: .regular)
        webTipLabel.textColor = NSColor(calibratedRed: 1.0, green: 0.68, blue: 0.72, alpha: 1.0)
        webTipLabel.lineBreakMode = .byWordWrapping
        webTipLabel.maximumNumberOfLines = 2
        webLoginContainer.addSubview(webTipLabel)
    }

    // MARK: - Public API

    public func updateState(snapshot: SessionSnapshot) {
        self.currentSessionState = snapshot.sessionState

        switch snapshot.sessionState {
        case .signedOut, .invalidating:
            statusPill.configure(text: "未登录", color: .systemGray)
            accountNameLabel.stringValue = "尚未登录"
            regionLabel.stringValue = "—"
        case .restoring, .verifying:
            statusPill.configure(text: "验证中…", color: .systemTeal)
            accountNameLabel.stringValue = "正在验证网易云音乐会话…"
            regionLabel.stringValue = snapshot.context?.storefront ?? "CN"
        case .authenticating:
            statusPill.configure(text: "正在登录", color: .systemYellow)
            accountNameLabel.stringValue = "等待官方扫码或账号登录…"
            regionLabel.stringValue = "—"
        case .authenticated:
            statusPill.configure(text: "已验证登录", color: NSColor(srgbRed: 48.0 / 255.0, green: 209.0 / 255.0, blue: 88.0 / 255.0, alpha: 1.0))
            accountNameLabel.stringValue = snapshot.account?.displayName ?? "网易云音乐用户"
            let sf = snapshot.context?.storefront ?? "CN"
            let vipTag = (snapshot.subscriptionState == .active) ? " · 黑胶 VIP" : ""
            regionLabel.stringValue = "\(sf) · 已连接\(vipTag)"
            setFallbackFeedback("", isError: false)
            cookieTextField.stringValue = ""
        case .offlineUnverified:
            statusPill.configure(text: "待重验", color: .systemOrange)
            accountNameLabel.stringValue = "网络恢复后自动重验"
            regionLabel.stringValue = "—"
        case .expired(let reason):
            statusPill.configure(text: "会话失效", color: .systemOrange)
            accountNameLabel.stringValue = "登录凭证已过期（\(reason)）"
            regionLabel.stringValue = "请重新扫码登录"
        case .failed(let msg):
            statusPill.configure(text: "登录失败", color: .systemRed)
            accountNameLabel.stringValue = msg
            regionLabel.stringValue = "—"
        }

        updateButtonVisibility()
        needsLayout = true
    }

    public func setFallbackExpanded(_ expanded: Bool) {
        isFallbackExpanded = expanded
        updateFallbackVisibility()
        needsLayout = true
    }

    public func setFallbackFeedback(_ message: String, isError: Bool) {
        if message.isEmpty {
            fallbackFeedbackLabel.isHidden = true
            fallbackFeedbackLabel.stringValue = ""
        } else {
            fallbackFeedbackLabel.isHidden = false
            fallbackFeedbackLabel.stringValue = message
            fallbackFeedbackLabel.textColor = isError
                ? NSColor(srgbRed: 1.0, green: 112.0 / 255.0, blue: 102.0 / 255.0, alpha: 1.0)
                : NSColor(srgbRed: 48.0 / 255.0, green: 209.0 / 255.0, blue: 88.0 / 255.0, alpha: 1.0)
        }
        needsLayout = true
    }

    public func presentWebLogin(with webView: WKWebView) {
        self.embeddedWebView = webView
        webView.removeFromSuperview()
        webLoginContainer.addSubview(webView)
        webLoginContainer.isHidden = false
        isWebLoginPresented = true
        needsLayout = true
    }

    public func dismissWebLogin() {
        embeddedWebView?.removeFromSuperview()
        embeddedWebView = nil
        webLoginContainer.isHidden = true
        isWebLoginPresented = false
    }

    public func setSelectedQuality(_ quality: NetEaseAudioQuality) {
        if let idx = NetEaseAudioQuality.allCases.firstIndex(of: quality) {
            qualityPopUpButton.selectItem(at: idx)
        }
    }

    @objc private func qualityPopUpChanged() {
        let idx = qualityPopUpButton.indexOfSelectedItem
        let cases = NetEaseAudioQuality.allCases
        guard cases.indices.contains(idx) else { return }
        onQualityChanged?(cases[idx])
    }

    @objc private func toggleFallbackClicked() {
        setFallbackExpanded(!isFallbackExpanded)
    }

    private func updateFallbackVisibility() {
        fallbackHeaderButton.title = isFallbackExpanded
            ? "登录受阻？手动导入浏览器 Cookie ▾"
            : "登录受阻？手动导入浏览器 Cookie ▸"
        fallbackDivider.isHidden = !isFallbackExpanded
        fallbackHintLabel.isHidden = !isFallbackExpanded
        cookieTextField.isHidden = !isFallbackExpanded
        importCookieButton.isHidden = !isFallbackExpanded
        if !isFallbackExpanded {
            fallbackFeedbackLabel.isHidden = true
        }
    }

    private func updateButtonVisibility() {
        switch currentSessionState {
        case .signedOut, .invalidating, .authenticating:
            loginButton.setTitle("登录网易云音乐")
            visibleActionButtons = [loginButton, resetButton]
        case .restoring, .verifying:
            visibleActionButtons = [reverifyButton, signOutButton]
        case .authenticated:
            visibleActionButtons = [reverifyButton, switchAccountButton, signOutButton]
        case .expired, .failed, .offlineUnverified:
            loginButton.setTitle("重新登录")
            visibleActionButtons = [loginButton, reverifyButton, resetButton]
        }

        let visibleSet = Set(visibleActionButtons.map(ObjectIdentifier.init))
        for btn in [loginButton, signOutButton, switchAccountButton, reverifyButton, resetButton] {
            btn.isHidden = !visibleSet.contains(ObjectIdentifier(btn))
        }
        needsLayout = true
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        guard bounds.width > 40, bounds.height > 40 else { return }
        let padX: CGFloat = 16
        let topPad: CGFloat = 12
        let bottomPad: CGFloat = 14
        let sectionGap: CGFloat = 10
        let innerW = max(120, bounds.width - padX * 2)

        // 1. Hero Header
        let heroH: CGFloat = 44
        heroContainer.frame = NSRect(x: padX, y: topPad, width: innerW, height: heroH)
        emblemView.frame = NSRect(x: 0, y: 3, width: 38, height: 38)

        let pillH: CGFloat = 22
        let pillW = min(innerW * 0.42, statusPill.preferredWidth(forHeight: pillH))
        statusPill.frame = NSRect(x: innerW - pillW, y: floor((heroH - pillH) * 0.5), width: pillW, height: pillH)

        let textX: CGFloat = 50
        let textW = max(60, statusPill.frame.minX - 12 - textX)
        heroTitleLabel.frame = NSRect(x: textX, y: 3, width: textW, height: 20)
        heroSubtitleLabel.frame = NSRect(x: textX, y: 24, width: textW, height: 16)

        var curY = topPad + heroH + sectionGap

        // 2. Session Card
        let sessionCardH: CGFloat = 120
        sessionCard.frame = NSRect(x: padX, y: curY, width: innerW, height: sessionCardH)
        layoutSessionCard(width: innerW)
        curY += sessionCardH + sectionGap

        // 3. Collapsible Cookie Fallback Card
        let fallbackCardH: CGFloat = isFallbackExpanded ? 142 : 38
        fallbackCard.frame = NSRect(x: padX, y: curY, width: innerW, height: fallbackCardH)
        layoutFallbackCard(width: innerW)
        curY += fallbackCardH + sectionGap

        // 4. Bottom Action Buttons
        let btnH: CGFloat = 34
        let btnY = max(curY + 46, bounds.height - bottomPad - btnH)
        buttonContainer.frame = NSRect(x: padX, y: btnY, width: innerW, height: btnH)
        layoutActionButtons(width: innerW, height: btnH)

        // 5. Security Notice Box
        let noticeTextW = max(80, innerW - 44)
        let measureRect = (noticeLabel.stringValue as NSString).boundingRect(
            with: NSSize(width: noticeTextW, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: noticeLabel.font ?? NSFont.systemFont(ofSize: 10.5)]
        )
        let noticeTextH = ceil(measureRect.height) + 2
        let noticeH = max(44, noticeTextH + 14)
        let maxNoticeH = max(36, btnY - sectionGap - curY)
        let finalNoticeH = min(noticeH, maxNoticeH)
        noticeBox.frame = NSRect(x: padX, y: curY, width: innerW, height: finalNoticeH)
        noticeIconView.frame = NSRect(x: 12, y: floor((finalNoticeH - 14) * 0.5), width: 14, height: 14)
        noticeLabel.frame = NSRect(
            x: 32,
            y: floor((finalNoticeH - min(finalNoticeH - 6, noticeTextH)) * 0.5),
            width: noticeTextW,
            height: min(finalNoticeH - 6, noticeTextH)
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

        let tipH: CGFloat = 32
        webTipLabel.frame = NSRect(x: 12, y: topBarH + 4, width: max(40, overlayW - 24), height: tipH)
        let webY = topBarH + tipH + 8
        embeddedWebView?.frame = NSRect(x: 0, y: webY, width: overlayW, height: max(0, overlayH - webY))
    }

    private func layoutSessionCard(width w: CGFloat) {
        let padX: CGFloat = 14
        let rowH: CGFloat = 39.5
        let titleW: CGFloat = 68

        let t1H = ceil(accountTitleLabel.intrinsicContentSize.height)
        let v1H = ceil(accountNameLabel.intrinsicContentSize.height)
        accountTitleLabel.frame = NSRect(x: padX, y: floor((rowH - t1H) * 0.5), width: titleW, height: t1H)
        accountNameLabel.frame = NSRect(x: padX + titleW + 8, y: floor((rowH - v1H) * 0.5), width: max(40, w - padX * 2 - titleW - 8), height: v1H)

        sessionDivider.frame = NSRect(x: padX, y: rowH, width: max(20, w - padX * 2), height: 0.5)

        let row2Y = rowH + 0.5
        let t2H = ceil(regionTitleLabel.intrinsicContentSize.height)
        let v2H = ceil(regionLabel.intrinsicContentSize.height)
        regionTitleLabel.frame = NSRect(x: padX, y: row2Y + floor((rowH - t2H) * 0.5), width: titleW, height: t2H)
        regionLabel.frame = NSRect(x: padX + titleW + 8, y: row2Y + floor((rowH - v2H) * 0.5), width: max(40, w - padX * 2 - titleW - 8), height: v2H)

        sessionDivider2.frame = NSRect(x: padX, y: row2Y + rowH, width: max(20, w - padX * 2), height: 0.5)

        let row3Y = row2Y + rowH + 0.5
        let t3H = ceil(qualityTitleLabel.intrinsicContentSize.height)
        qualityTitleLabel.frame = NSRect(x: padX, y: row3Y + floor((rowH - t3H) * 0.5), width: titleW, height: t3H)
        let popW: CGFloat = min(176, max(120, w - padX * 2 - titleW - 8))
        let popH: CGFloat = 24
        qualityPopUpButton.frame = NSRect(x: w - padX - popW, y: row3Y + floor((rowH - popH) * 0.5), width: popW, height: popH)
    }

    private func layoutFallbackCard(width w: CGFloat) {
        let padX: CGFloat = 14
        fallbackHeaderButton.frame = NSRect(x: padX, y: 8, width: max(60, w - padX * 2), height: 22)
        guard isFallbackExpanded else { return }

        fallbackDivider.frame = NSRect(x: padX, y: 37, width: max(20, w - padX * 2), height: 0.5)
        fallbackHintLabel.frame = NSRect(x: padX, y: 45, width: max(60, w - padX * 2), height: 30)
        cookieTextField.frame = NSRect(x: padX, y: 78, width: max(60, w - padX * 2), height: 24)

        let importW: CGFloat = 104
        importCookieButton.frame = NSRect(x: w - padX - importW, y: 108, width: importW, height: 26)
        fallbackFeedbackLabel.frame = NSRect(x: padX, y: 113, width: max(40, importCookieButton.frame.minX - padX - 8), height: 16)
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
}
