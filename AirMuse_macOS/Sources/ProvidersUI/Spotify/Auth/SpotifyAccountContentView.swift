import AppKit
import Domain
import DesignSystem
import Providers
import Infrastructure

// MARK: - SpotifyAccountContentView

/// Liquid Glass account view for Spotify inside the centralized Multi-Platform Account Center.
/// Uses official OAuth 2.0 PKCE with a user-supplied Spotify Developer Client ID and system browser login.
@MainActor
public final class SpotifyAccountContentView: NSView {
    public override var isFlipped: Bool { true }

    public var onLoginClicked: (() -> Void)?
    public var onSaveClientIDClicked: ((String) -> Void)?
    public var onSignOutClicked: (() -> Void)?
    public var onReverifyClicked: (() -> Void)?
    public var onResetSessionClicked: (() -> Void)?

    // Hero Header
    private let heroContainer = NSView()
    private let emblemView = NSImageView()
    private let heroTitleLabel = NSTextField(labelWithString: "Spotify")
    private let heroSubtitleLabel = NSTextField(labelWithString: "官方 OAuth PKCE · Web Playback SDK")
    private let statusPill = AuthStatusPillView()

    // Card 1: Account & Session Info
    private let sessionCard = AuthCardView()
    private let accountTitleLabel = NSTextField(labelWithString: "账户身份")
    private let accountNameLabel = NSTextField(labelWithString: "尚未登录")
    private let sessionDivider = NSView()
    private let regionTitleLabel = NSTextField(labelWithString: "订阅与连接")
    private let regionLabel = NSTextField(labelWithString: "—")

    // Card 2: Developer Client ID Setup
    private let configCard = AuthCardView()
    private let configTitleLabel = NSTextField(labelWithString: "Developer Client ID（免费 · 本地保存）")
    private lazy var openDashboardButton = AuthActionButton(title: "获取 Client ID", symbolName: "arrow.up.right.square", style: .secondary)
    private let configDivider = NSView()
    private let configHintLabel = NSTextField(wrappingLabelWithString: "点击右上角打开 Spotify 开发者后台（免费），创建应用后复制 Client ID，并在 Redirect URIs 添加回调地址：\n\(SpotifyAuthConfig.redirectURI)")
    private let clientIDField = NSTextField(frame: .zero)
    private lazy var saveClientIDButton = AuthActionButton(title: "保存", symbolName: "checkmark", style: .secondary)
    private let feedbackLabel = NSTextField(labelWithString: "")

    // Security Notice Box
    private let noticeBox = NSView()
    private let noticeIconView = NSImageView()
    private let noticeLabel = NSTextField(wrappingLabelWithString: "")

    // Bottom Action Buttons
    private let buttonContainer = NSView()
    private lazy var loginButton = AuthActionButton(title: "授权登录 Spotify", symbolName: "arrow.up.right.square", style: .primary)
    private lazy var signOutButton = AuthActionButton(title: "退出登录", symbolName: "rectangle.portrait.and.arrow.right", style: .destructive)
    private lazy var reverifyButton = AuthActionButton(title: "刷新验证", symbolName: "arrow.clockwise", style: .secondary)
    private lazy var resetButton = AuthActionButton(title: "重置会话", symbolName: "arrow.counterclockwise", style: .secondary)
    private var visibleActionButtons: [AuthActionButton] = []

    private var currentSessionState: SessionState = .signedOut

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
        setupConfigCard()
        setupNoticeBox()
        setupButtons()
        updateButtonVisibility()
    }

    private func setupHeroHeader() {
        addSubview(heroContainer)
        emblemView.image = PlatformLogoRenderer.makeTabLogo(for: .spotify, size: 38, colored: true)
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
    }

    private func setupConfigCard() {
        addSubview(configCard)

        configTitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        configTitleLabel.textColor = NSColor(white: 0.88, alpha: 1.0)
        configCard.addSubview(configTitleLabel)

        openDashboardButton.onClick = { [weak self] in
            guard let url = URL(string: SpotifyAuthConfig.developerDashboardURL) else { return }
            let opened = NSWorkspace.shared.open(url)
            if opened {
                self?.setFeedback("已在浏览器打开 Spotify 开发者后台", isError: false)
            } else {
                self?.setFeedback("无法打开浏览器，请手动访问 developer.spotify.com/dashboard", isError: true)
            }
        }
        configCard.addSubview(openDashboardButton)

        configDivider.wantsLayer = true
        configDivider.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        configCard.addSubview(configDivider)

        configHintLabel.font = NSFont.systemFont(ofSize: 10.2, weight: .regular)
        configHintLabel.textColor = NSColor(white: 0.58, alpha: 1.0)
        configHintLabel.lineBreakMode = .byWordWrapping
        configHintLabel.maximumNumberOfLines = 3
        configCard.addSubview(configHintLabel)

        clientIDField.placeholderString = "粘贴 32 位 Client ID"
        clientIDField.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        clientIDField.textColor = NSColor(white: 0.94, alpha: 1.0)
        clientIDField.backgroundColor = NSColor(white: 0.0, alpha: 0.30)
        clientIDField.drawsBackground = true
        clientIDField.isBezeled = true
        clientIDField.bezelStyle = .roundedBezel
        clientIDField.focusRingType = .none
        clientIDField.usesSingleLineMode = true
        clientIDField.cell?.isScrollable = true
        clientIDField.stringValue = SpotifyAuthConfig.loadClientID()
        configCard.addSubview(clientIDField)

        saveClientIDButton.onClick = { [weak self] in
            guard let self else { return }
            let raw = self.clientIDField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            SpotifyAuthConfig.saveClientID(raw)
            self.onSaveClientIDClicked?(raw)
            self.setFeedback(raw.isEmpty ? "已清空 Client ID" : "已保存 Client ID，可点击下方授权登录", isError: false)
        }
        configCard.addSubview(saveClientIDButton)

        feedbackLabel.font = NSFont.systemFont(ofSize: 10.2, weight: .medium)
        feedbackLabel.textColor = NSColor(white: 0.72, alpha: 1.0)
        feedbackLabel.lineBreakMode = .byTruncatingTail
        feedbackLabel.maximumNumberOfLines = 1
        feedbackLabel.cell?.usesSingleLineMode = true
        feedbackLabel.isHidden = true
        configCard.addSubview(feedbackLabel)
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

        noticeLabel.stringValue = "应用内直接播放需要 Spotify Premium 账号；授权通过系统浏览器完成，令牌仅安全保存在本地。歌词继续使用内置三源歌词引擎自动匹配。"
        noticeLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        noticeLabel.textColor = NSColor(white: 0.56, alpha: 1.0)
        noticeLabel.lineBreakMode = .byWordWrapping
        noticeLabel.maximumNumberOfLines = 0
        noticeBox.addSubview(noticeLabel)
    }

    private func setupButtons() {
        addSubview(buttonContainer)

        loginButton.onClick = { [weak self] in
            guard let self else { return }
            let raw = self.clientIDField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty {
                SpotifyAuthConfig.saveClientID(raw)
                self.onSaveClientIDClicked?(raw)
            }
            self.onLoginClicked?()
        }
        signOutButton.onClick = { [weak self] in self?.onSignOutClicked?() }
        reverifyButton.onClick = { [weak self] in self?.onReverifyClicked?() }
        resetButton.onClick = { [weak self] in self?.onResetSessionClicked?() }

        for btn in [loginButton, signOutButton, reverifyButton, resetButton] {
            buttonContainer.addSubview(btn)
        }
    }

    // MARK: - Public API

    public func syncClientID(_ clientID: String) {
        clientIDField.stringValue = clientID
    }

    public func focusClientIDField() {
        window?.makeFirstResponder(clientIDField)
    }

    public func setFeedback(_ message: String, isError: Bool) {
        if message.isEmpty {
            feedbackLabel.isHidden = true
            feedbackLabel.stringValue = ""
        } else {
            feedbackLabel.isHidden = false
            feedbackLabel.stringValue = message
            feedbackLabel.textColor = isError
                ? NSColor(srgbRed: 1.0, green: 112.0 / 255.0, blue: 102.0 / 255.0, alpha: 1.0)
                : NSColor(srgbRed: 30.0 / 255.0, green: 215.0 / 255.0, blue: 96.0 / 255.0, alpha: 1.0)
        }
        needsLayout = true
    }

    public func updateState(snapshot: SessionSnapshot) {
        self.currentSessionState = snapshot.sessionState

        switch snapshot.sessionState {
        case .signedOut, .invalidating:
            statusPill.configure(text: "未登录", color: .systemGray)
            accountNameLabel.stringValue = "尚未登录"
            regionLabel.stringValue = "—"
        case .restoring, .verifying:
            statusPill.configure(text: "验证中…", color: .systemTeal)
            accountNameLabel.stringValue = "正在验证 Spotify 会话…"
            regionLabel.stringValue = snapshot.context?.storefront ?? "—"
        case .authenticating:
            statusPill.configure(text: "等待授权", color: .systemYellow)
            accountNameLabel.stringValue = "请在浏览器完成授权…"
            regionLabel.stringValue = "—"
        case .authenticated:
            statusPill.configure(
                text: "已验证登录",
                color: NSColor(srgbRed: 30.0 / 255.0, green: 215.0 / 255.0, blue: 96.0 / 255.0, alpha: 1.0)
            )
            accountNameLabel.stringValue = snapshot.account?.displayName ?? "Spotify 用户"
            let sf = snapshot.context?.storefront ?? "GLOBAL"
            let subText = (snapshot.subscriptionState == .active) ? "Premium · 可播放" : "Free · 仅浏览搜索"
            regionLabel.stringValue = "\(sf) · \(subText)"
        case .offlineUnverified:
            statusPill.configure(text: "待重验", color: .systemOrange)
            accountNameLabel.stringValue = "网络恢复后自动重验"
            regionLabel.stringValue = "—"
        case .expired(let reason):
            statusPill.configure(text: "会话失效", color: .systemOrange)
            accountNameLabel.stringValue = "令牌已过期（\(reason)）"
            regionLabel.stringValue = "请重新授权"
        case .failed(let msg):
            statusPill.configure(text: "登录失败", color: .systemRed)
            accountNameLabel.stringValue = msg
            regionLabel.stringValue = "—"
        }

        updateButtonVisibility()
        needsLayout = true
    }

    private func updateButtonVisibility() {
        switch currentSessionState {
        case .signedOut, .invalidating, .authenticating:
            loginButton.setTitle("授权登录 Spotify")
            visibleActionButtons = [loginButton, resetButton]
        case .restoring, .verifying:
            visibleActionButtons = [reverifyButton, signOutButton]
        case .authenticated:
            visibleActionButtons = [reverifyButton, signOutButton]
        case .expired, .failed, .offlineUnverified:
            loginButton.setTitle("重新授权")
            visibleActionButtons = [loginButton, reverifyButton, resetButton]
        }

        let visibleSet = Set(visibleActionButtons.map(ObjectIdentifier.init))
        for btn in [loginButton, signOutButton, reverifyButton, resetButton] {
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
        let sessionCardH: CGFloat = 80
        sessionCard.frame = NSRect(x: padX, y: curY, width: innerW, height: sessionCardH)
        let cardPad: CGFloat = 14
        let rowH: CGFloat = 39.5
        let titleW: CGFloat = 74

        let t1H = ceil(accountTitleLabel.intrinsicContentSize.height)
        let v1H = ceil(accountNameLabel.intrinsicContentSize.height)
        accountTitleLabel.frame = NSRect(x: cardPad, y: floor((rowH - t1H) * 0.5), width: titleW, height: t1H)
        accountNameLabel.frame = NSRect(x: cardPad + titleW + 8, y: floor((rowH - v1H) * 0.5), width: max(40, innerW - cardPad * 2 - titleW - 8), height: v1H)

        sessionDivider.frame = NSRect(x: cardPad, y: rowH, width: max(20, innerW - cardPad * 2), height: 0.5)

        let row2Y = rowH + 0.5
        let t2H = ceil(regionTitleLabel.intrinsicContentSize.height)
        let v2H = ceil(regionLabel.intrinsicContentSize.height)
        regionTitleLabel.frame = NSRect(x: cardPad, y: row2Y + floor((rowH - t2H) * 0.5), width: titleW, height: t2H)
        regionLabel.frame = NSRect(x: cardPad + titleW + 8, y: row2Y + floor((rowH - v2H) * 0.5), width: max(40, innerW - cardPad * 2 - titleW - 8), height: v2H)
        curY += sessionCardH + sectionGap

        // 3. Developer Client ID Card
        let configCardH: CGFloat = 148
        configCard.frame = NSRect(x: padX, y: curY, width: innerW, height: configCardH)
        let dashBtnW: CGFloat = 104
        let dashBtnH: CGFloat = 22
        let ctH = ceil(configTitleLabel.intrinsicContentSize.height)
        configTitleLabel.frame = NSRect(x: cardPad, y: 10, width: max(60, innerW - cardPad * 2 - dashBtnW - 8), height: ctH)
        openDashboardButton.frame = NSRect(x: innerW - cardPad - dashBtnW, y: 7, width: dashBtnW, height: dashBtnH)
        configDivider.frame = NSRect(x: cardPad, y: 34, width: max(20, innerW - cardPad * 2), height: 0.5)
        configHintLabel.frame = NSRect(x: cardPad, y: 40, width: max(60, innerW - cardPad * 2), height: 48)
        let saveW: CGFloat = 68
        clientIDField.frame = NSRect(x: cardPad, y: 94, width: max(60, innerW - cardPad * 2 - saveW - 8), height: 24)
        saveClientIDButton.frame = NSRect(x: innerW - cardPad - saveW, y: 93, width: saveW, height: 26)
        feedbackLabel.frame = NSRect(x: cardPad, y: 124, width: max(60, innerW - cardPad * 2), height: 16)
        curY += configCardH + sectionGap

        // 4. Bottom Action Buttons
        let btnH: CGFloat = 34
        let btnY = max(curY + 46, bounds.height - bottomPad - btnH)
        buttonContainer.frame = NSRect(x: padX, y: btnY, width: innerW, height: btnH)
        let count = visibleActionButtons.count
        if count > 0 {
            let gap: CGFloat = 10
            let btnW = floor((innerW - gap * CGFloat(count - 1)) / CGFloat(count))
            for (idx, btn) in visibleActionButtons.enumerated() {
                let x = CGFloat(idx) * (btnW + gap)
                let actualW = (idx == count - 1) ? max(btnW, innerW - x) : btnW
                btn.frame = NSRect(x: x, y: 0, width: actualW, height: btnH)
            }
        }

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
    }
}
