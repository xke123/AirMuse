// Sources/ProvidersUI/AccountCenter/MultiPlatformAccountView.swift
// M.log macOS – Centralized Multi-Platform Account Center View (5 logo tabs)
// Swift 6 strict concurrency – @MainActor

import AppKit
import QuartzCore
import WebKit
import Domain
import DesignSystem
import Providers
import Infrastructure

// MARK: - PlatformAccountTabState

public struct PlatformAccountTabState: Sendable, Equatable {
    public let providerID: ProviderID
    public let isImplemented: Bool
    public let sessionState: SessionState

    public var isColored: Bool {
        guard isImplemented else { return false }
        switch sessionState {
        case .authenticated, .expired:
            return true
        default:
            return false
        }
    }

    public var showsExpiredBadge: Bool {
        if isImplemented, case .expired = sessionState {
            return true
        }
        return false
    }

    public var tooltipText: String {
        guard isImplemented else {
            return "\(providerID.displayName)（即将支持）"
        }
        switch sessionState {
        case .authenticated:
            return "\(providerID.displayName) · 已登录"
        case .expired:
            return "\(providerID.displayName) · 会话已过期"
        case .restoring, .verifying:
            return "\(providerID.displayName) · 验证中"
        case .authenticating:
            return "\(providerID.displayName) · 登录中"
        default:
            return "\(providerID.displayName) · 未登录"
        }
    }

    public init(providerID: ProviderID, isImplemented: Bool, sessionState: SessionState) {
        self.providerID = providerID
        self.isImplemented = isImplemented
        self.sessionState = sessionState
    }
}

// MARK: - PlatformTabItemView

@MainActor
private final class PlatformTabItemView: NSView {
    override var isFlipped: Bool { true }

    let providerID: ProviderID
    var onClick: (() -> Void)?

    private let logoView = NSImageView()
    private let expiredDot = CALayer()
    private let accentBar = CALayer()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isSelected = false
    private var currentState: PlatformAccountTabState

    init(providerID: ProviderID) {
        self.providerID = providerID
        self.currentState = PlatformAccountTabState(providerID: providerID, isImplemented: false, sessionState: .signedOut)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = false

        logoView.imageScaling = .scaleProportionallyDown
        addSubview(logoView)

        expiredDot.backgroundColor = NSColor(srgbRed: 1.0, green: 159.0 / 255.0, blue: 10.0 / 255.0, alpha: 1.0).cgColor
        expiredDot.cornerRadius = 4
        expiredDot.borderWidth = 1.2
        expiredDot.borderColor = NSColor(calibratedRed: 0.11, green: 0.11, blue: 0.13, alpha: 1.0).cgColor
        expiredDot.isHidden = true
        layer?.addSublayer(expiredDot)

        accentBar.cornerRadius = 1.5
        accentBar.isHidden = true
        layer?.addSublayer(accentBar)

        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(providerID.displayName)
        applyVisualState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(state: PlatformAccountTabState, selected: Bool) {
        let logoChanged = (currentState.isColored != state.isColored) || (currentState.isImplemented != state.isImplemented) || logoView.image == nil
        self.currentState = state
        self.isSelected = selected
        self.toolTip = state.tooltipText
        if logoChanged {
            logoView.image = PlatformLogoRenderer.makeTabLogo(for: providerID, size: 28, colored: state.isColored)
        }
        logoView.alphaValue = state.isImplemented ? 1.0 : 0.45
        expiredDot.isHidden = !state.showsExpiredBadge
        setAccessibilityValue(selected ? 1 : 0)
        applyVisualState()
    }

    override func layout() {
        super.layout()
        let logoSz: CGFloat = 28
        let logoX = floor((bounds.width - logoSz) * 0.5)
        let logoY = floor((bounds.height - logoSz) * 0.5) - 1
        logoView.frame = NSRect(x: logoX, y: logoY, width: logoSz, height: logoSz)

        expiredDot.frame = CGRect(x: logoX + logoSz - 5, y: logoY - 2, width: 8, height: 8)
        let barW: CGFloat = 18
        accentBar.frame = CGRect(x: floor((bounds.width - barW) * 0.5), y: bounds.height - 4.5, width: barW, height: 2.5)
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
        applyVisualState()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    private func applyVisualState() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isSelected {
            layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.12).cgColor
            layer?.borderWidth = 0.75
            layer?.borderColor = NSColor(white: 1.0, alpha: 0.24).cgColor
            let barColor = currentState.isColored
                ? PlatformLogoRenderer.brandColor(for: providerID)
                : NSColor(white: 0.72, alpha: 0.85)
            accentBar.backgroundColor = barColor.cgColor
            accentBar.isHidden = false
        } else if isHovered {
            layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.06).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor(white: 1.0, alpha: 0.10).cgColor
            accentBar.isHidden = true
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderWidth = 0
            layer?.borderColor = NSColor.clear.cgColor
            accentBar.isHidden = true
        }
        CATransaction.commit()
    }
}

// MARK: - UnimplementedPlatformPlaceholderView

@MainActor
private final class UnimplementedPlatformPlaceholderView: NSView {
    override var isFlipped: Bool { true }

    private let heroContainer = NSView()
    private let emblemView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "多平台统一接入规划中")
    private let statusPill = AuthStatusPillView()

    private let infoCard = AuthCardView()
    private let infoTitleLabel = NSTextField(labelWithString: "接入状态")
    private let infoDivider = NSView()
    private let infoBodyLabel = NSTextField(wrappingLabelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true

        addSubview(heroContainer)
        emblemView.imageScaling = .scaleProportionallyDown
        heroContainer.addSubview(emblemView)

        titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = NSColor(white: 0.92, alpha: 1.0)
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.usesSingleLineMode = true
        heroContainer.addSubview(titleLabel)

        subtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = NSColor(white: 0.55, alpha: 1.0)
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.cell?.usesSingleLineMode = true
        heroContainer.addSubview(subtitleLabel)

        statusPill.configure(text: "即将支持", color: .systemGray)
        heroContainer.addSubview(statusPill)

        addSubview(infoCard)
        infoTitleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        infoTitleLabel.textColor = NSColor(white: 0.88, alpha: 1.0)
        infoCard.addSubview(infoTitleLabel)

        infoDivider.wantsLayer = true
        infoDivider.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        infoCard.addSubview(infoDivider)

        infoBodyLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        infoBodyLabel.textColor = NSColor(white: 0.64, alpha: 1.0)
        infoBodyLabel.lineBreakMode = .byWordWrapping
        infoBodyLabel.maximumNumberOfLines = 0
        infoCard.addSubview(infoBodyLabel)
    }

    func configure(for providerID: ProviderID) {
        emblemView.image = PlatformLogoRenderer.makeTabLogo(for: providerID, size: 38, colored: false)
        emblemView.alphaValue = 0.72
        titleLabel.stringValue = providerID.displayName
        infoBodyLabel.stringValue = "该音乐平台接入正在规划与开发中，暂未开放登录与曲库同步。完成接入后，您将可以在此直接登录，并在主面板底部切换浏览与播放来源。"
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard bounds.width > 40, bounds.height > 40 else { return }
        let padX: CGFloat = 16
        let topPad: CGFloat = 12
        let innerW = max(120, bounds.width - padX * 2)

        let heroH: CGFloat = 44
        heroContainer.frame = NSRect(x: padX, y: topPad, width: innerW, height: heroH)
        emblemView.frame = NSRect(x: 0, y: 3, width: 38, height: 38)

        let pillH: CGFloat = 22
        let pillW = min(innerW * 0.4, statusPill.preferredWidth(forHeight: pillH))
        statusPill.frame = NSRect(x: innerW - pillW, y: floor((heroH - pillH) * 0.5), width: pillW, height: pillH)

        let textX: CGFloat = 50
        let textW = max(60, statusPill.frame.minX - 12 - textX)
        titleLabel.frame = NSRect(x: textX, y: 3, width: textW, height: 20)
        subtitleLabel.frame = NSRect(x: textX, y: 24, width: textW, height: 16)

        let cardY = topPad + heroH + 14
        let cardH: CGFloat = 122
        infoCard.frame = NSRect(x: padX, y: cardY, width: innerW, height: cardH)

        let cardPad: CGFloat = 14
        let titleH = ceil(infoTitleLabel.intrinsicContentSize.height)
        infoTitleLabel.frame = NSRect(x: cardPad, y: 12, width: max(40, innerW - cardPad * 2), height: titleH)
        infoDivider.frame = NSRect(x: cardPad, y: 38, width: max(20, innerW - cardPad * 2), height: 0.5)

        infoBodyLabel.frame = NSRect(x: cardPad, y: 50, width: max(40, innerW - cardPad * 2), height: cardH - 62)
    }
}

// MARK: - MultiPlatformAccountView

/// Centralized Liquid Glass account center displaying 5 canonical platform logo tabs
/// and hosting either the active platform's account view or a "即将支持" placeholder.
@MainActor
public final class MultiPlatformAccountView: GlassPanel {

    public var onSelectTab: ((ProviderID) -> Void)?
    public var onCloseClicked: (() -> Void)?

    public private(set) var selectedProviderID: ProviderID = .appleMusic
    public private(set) var tabStates: [ProviderID: PlatformAccountTabState] = [:]

    private let topBarTitleLabel = NSTextField(labelWithString: "多平台账号与认证")
    private let closeButton = GlassButton(image: nil, size: CGSize(width: 13, height: 13), buttonStyle: .glassBar)

    private let tabStripContainer = NSView()
    private let tabDivider = NSView()
    private var tabItems: [ProviderID: PlatformTabItemView] = [:]

    public let appleMusicBodyView = AppleMusicAccountContentView()
    public let youtubeMusicBodyView = YouTubeMusicAccountContentView()
    public let qqMusicBodyView = QQMusicAccountContentView()
    public let neteaseMusicBodyView = NetEaseMusicAccountContentView()
    public let spotifyBodyView = SpotifyAccountContentView()
    private let placeholderView = UnimplementedPlatformPlaceholderView()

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

        // 5-platform logo tab strip inside flipped `contentView`
        tabStripContainer.wantsLayer = true
        contentView.addSubview(tabStripContainer)

        for pid in ProviderID.visibleMusicPlatforms {
            let item = PlatformTabItemView(providerID: pid)
            let initialState = PlatformAccountTabState(
                providerID: pid,
                isImplemented: pid == .appleMusic,
                sessionState: .signedOut
            )
            tabStates[pid] = initialState
            item.update(state: initialState, selected: pid == selectedProviderID)
            item.onClick = { [weak self] in
                self?.selectTab(pid)
                self?.onSelectTab?(pid)
            }
            tabStripContainer.addSubview(item)
            tabItems[pid] = item
        }

        tabDivider.wantsLayer = true
        tabDivider.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        contentView.addSubview(tabDivider)

        contentView.addSubview(appleMusicBodyView)
        youtubeMusicBodyView.isHidden = true
        contentView.addSubview(youtubeMusicBodyView)
        qqMusicBodyView.isHidden = true
        contentView.addSubview(qqMusicBodyView)
        neteaseMusicBodyView.isHidden = true
        contentView.addSubview(neteaseMusicBodyView)
        spotifyBodyView.isHidden = true
        contentView.addSubview(spotifyBodyView)
        placeholderView.isHidden = true
        contentView.addSubview(placeholderView)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppearanceChange),
            name: GlassInteractionCoordinator.modeDidChangeNotification,
            object: nil
        )
        reloadGlassBarSymbols()
        updateActiveBodyVisibility()
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public func selectTab(_ providerID: ProviderID) {
        selectedProviderID = providerID
        for pid in ProviderID.visibleMusicPlatforms {
            if let state = tabStates[pid] {
                tabItems[pid]?.update(state: state, selected: pid == selectedProviderID)
            }
        }
        updateActiveBodyVisibility()
        needsLayout = true
    }

    public func updateTabState(_ state: PlatformAccountTabState) {
        tabStates[state.providerID] = state
        tabItems[state.providerID]?.update(state: state, selected: state.providerID == selectedProviderID)
        if state.providerID == selectedProviderID {
            updateActiveBodyVisibility()
        }
    }

    public func isTabLogoColored(for providerID: ProviderID) -> Bool {
        tabStates[providerID]?.isColored ?? false
    }

    private func updateActiveBodyVisibility() {
        let isAppleMusic = (selectedProviderID == .appleMusic)
        let isYouTubeMusic = (selectedProviderID == .youtubeMusic)
        let isQQMusic = (selectedProviderID == .qqMusic)
        let isNetEaseMusic = (selectedProviderID == .neteaseMusic)
        let isSpotify = (selectedProviderID == .spotify)
        appleMusicBodyView.isHidden = !isAppleMusic
        youtubeMusicBodyView.isHidden = !isYouTubeMusic
        qqMusicBodyView.isHidden = !isQQMusic
        neteaseMusicBodyView.isHidden = !isNetEaseMusic
        spotifyBodyView.isHidden = !isSpotify
        placeholderView.isHidden = isAppleMusic || isYouTubeMusic || isQQMusic || isNetEaseMusic || isSpotify
        if !isAppleMusic && !isYouTubeMusic && !isQQMusic && !isNetEaseMusic && !isSpotify {
            placeholderView.configure(for: selectedProviderID)
        }
    }

    @objc private func handleAppearanceChange() {
        reloadGlassBarSymbols()
        needsLayout = true
    }

    private func reloadGlassBarSymbols() {
        let s = GlassInteractionCoordinator.shared.uiScale
        topBarTitleLabel.font = NSFont.systemFont(ofSize: 10.5 * s, weight: .medium)
        closeButton.setSymbol(name: "xmark", pointSize: 8.5 * s, weight: .bold)
    }

    public override func layout() {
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

        let cBounds = contentView.bounds
        guard cBounds.width > 40, cBounds.height > 40 else { return }

        let tabPadX: CGFloat = 14
        let tabTopY: CGFloat = 8
        let tabH: CGFloat = 46
        let stripW = max(120, cBounds.width - tabPadX * 2)
        tabStripContainer.frame = NSRect(x: tabPadX, y: tabTopY, width: stripW, height: tabH)

        let count = ProviderID.visibleMusicPlatforms.count
        let gap: CGFloat = 6
        let itemW = floor((stripW - gap * CGFloat(count - 1)) / CGFloat(count))
        for (idx, pid) in ProviderID.visibleMusicPlatforms.enumerated() {
            let x = CGFloat(idx) * (itemW + gap)
            let actualW = (idx == count - 1) ? max(itemW, stripW - x) : itemW
            tabItems[pid]?.frame = NSRect(x: x, y: 0, width: actualW, height: tabH)
        }

        let dividerY = tabTopY + tabH + 8
        tabDivider.frame = NSRect(x: 16, y: dividerY, width: max(20, cBounds.width - 32), height: 0.5)

        let bodyY = dividerY + 1
        let bodyFrame = NSRect(x: 0, y: bodyY, width: cBounds.width, height: max(40, cBounds.height - bodyY))
        appleMusicBodyView.frame = bodyFrame
        youtubeMusicBodyView.frame = bodyFrame
        qqMusicBodyView.frame = bodyFrame
        neteaseMusicBodyView.frame = bodyFrame
        spotifyBodyView.frame = bodyFrame
        placeholderView.frame = bodyFrame
    }
}
