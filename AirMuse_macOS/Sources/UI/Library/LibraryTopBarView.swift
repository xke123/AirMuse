import AppKit
import DesignSystem
import Infrastructure

// MARK: - LibraryTopBarView

/// Liquid Glass Top Bar replicating airmuse_ui_core.js:
/// - Navigation mode: Refresh button, capsule tab group [主页, 新发现, 广播, 资料库, 歌单], Layout toggle, Search toggle, Log button, Close button.
/// - Search mode: Back button, search input field with clear button, scope selector [曲库 | 资料库], Layout toggle, Close button.
@MainActor
open class LibraryTopBarView: NSView, NSSearchFieldDelegate {

    private let glassView = NSGlassEffectView(frame: .zero)

    public var onTabSelected: ((Int) -> Void)?
    public var onSubTagExpandToggle: (() -> Void)?
    public var onSubTagClear: (() -> Void)?
    public var onRefresh: (() -> Void)?
    public var onToggleLayout: (() -> Void)?
    public var onSearchQuery: ((String, Int) -> Void)?
    public var onSearchSubmit: ((String, Int) -> Void)?
    public var onSearchModeChanged: ((Bool) -> Void)?
    public var onSearchFieldEmpty: (() -> Void)?
    public var onSearchSubTagExpandToggle: (() -> Void)?
    public var onSearchSubTagClear: (() -> Void)?
    public var onArtistBack: (() -> Void)?
    public var onArtistPlayTop: (() -> Void)?
    public var onSubPageBack: (() -> Void)?
    public var onSubPageAction: (() -> Void)?
    public var onToggleLog: (() -> Void)?
    public var onToggleAccount: (() -> Void)?
    public var onClose: (() -> Void)?

    public var autoSearchOnTyping: Bool = true
    public private(set) var isSearchScopeVisible: Bool = true

    public private(set) var selectedTabIndex: Int = 0
    public private(set) var isSearchMode: Bool = false
    public private(set) var isArtistMode: Bool = false
    public private(set) var isSubPageMode: Bool = false
    public private(set) var is2Col: Bool = true
    public var currentSearchScope: Int { currentScope }
    public var currentSearchText: String { searchField.stringValue }

    /// Frame of the active primary tab pill in `LibraryTopBarView` coordinates.
    public var activeTabAnchorFrame: NSRect {
        tabControl.convert(tabControl.activeTabFrame, to: self)
    }

    /// Frame of the active search scope tab pill in `LibraryTopBarView` coordinates.
    public var activeSearchScopeAnchorFrame: NSRect {
        scopeTabControl.convert(scopeTabControl.activeTabFrame, to: self)
    }

    /// Current scope tab titles shown to the right of the search field.
    public var currentSearchScopeTitles: [String] {
        scopeTabControl.titles
    }

    /// Current secondary tag state on the active search scope tab.
    public var searchSubTagHasItems: Bool { scopeTabControl.hasSubTags }
    public var searchSubTagSelectedTitle: String? { scopeTabControl.selectedSubTagTitle }
    public var searchSubTagIsExpanded: Bool { scopeTabControl.isSubTagExpanded }

    // MARK: - Subviews: Navigation Mode

    private let navContainer = NSView()
    private let refreshButton = NSButton()
    private let tabControl = MorphingTabSegmentView()
    private let layoutButton = NSButton()
    private let searchButton = NSButton()
    private let logButton = NSButton()
    private let accountButton = NSButton()
    private let closeButton = NSButton()

    // MARK: - Subviews: Search Mode (3 Capsules: Back | SearchField | Scope)

    private let searchContainer = NSView()
    private let searchGlassContainer = NSGlassEffectContainerView(frame: .zero)
    private let backCapsuleGlass = NSGlassEffectView(frame: .zero)
    private let fieldCapsuleGlass = NSGlassEffectView(frame: .zero)
    private let fieldWrapperView = NSView()
    private let searchIconView = NSImageView()
    private let searchBackButton = NSButton()
    private let searchField = NSSearchField()
    private let scopeTabControl = MorphingTabSegmentView()
    private var currentCatalogScopeTitle: String = "Apple Music"
    private var currentLibraryScopeTitle: String = "资料库"

    /// Frame of the middle search-box capsule in `LibraryTopBarView` coordinates.
    public var searchBoxFrame: NSRect { fieldCapsuleGlass.frame }

    // MARK: - Subviews: Artist Mode (3 Liquid Glass Capsules: Back | ArtistName | PlayTop)

    private let artistContainer = NSView()
    private let artistGlassContainer = NSGlassEffectContainerView(frame: .zero)
    private let artistBackCapsuleGlass = NSGlassEffectView(frame: .zero)
    private let artistTitleCapsuleGlass = NSGlassEffectView(frame: .zero)
    private let artistTitleWrapper = NSView()
    private let artistPlayCapsuleGlass = NSGlassEffectView(frame: .zero)
    private let artistBackButton = NSButton()
    private let artistTitleLabel = NSTextField(labelWithString: "")
    private let artistPlayButton = NSButton()

    // MARK: - Subviews: Sub-Page Mode (3 Liquid Glass Capsules: Back | Title | Layout)

    private let subPageContainer = NSView()
    private let subPageGlassContainer = NSGlassEffectContainerView(frame: .zero)
    private let subPageBackCapsuleGlass = NSGlassEffectView(frame: .zero)
    private let subPageTitleCapsuleGlass = NSGlassEffectView(frame: .zero)
    private let subPageTitleWrapper = NSView()
    private let subPageActionCapsuleGlass = NSGlassEffectView(frame: .zero)
    private let subPageBackButton = NSButton()
    private let subPageTitleLabel = NSTextField(labelWithString: "")
    private let subPageActionButton = NSButton()

    private let topBarMotionID = "LibraryTopBar-\(UUID().uuidString)"
    private var debounceTask: Task<Void, Never>?
    private var currentScope: Int = 0

    // MARK: - Init

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupGlass()
        setupNavMode()
        setupSearchMode()
        setupArtistMode()
        setupSubPageMode()
        setSearchMode(false, animated: false)
        updateLayoutIcon(is2Col: true)
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupGlass()
        setupNavMode()
        setupSearchMode()
        setupArtistMode()
        setupSubPageMode()
        setSearchMode(false, animated: false)
        updateLayoutIcon(is2Col: true)
    }

    deinit {
        debounceTask?.cancel()
    }

    // MARK: - Setup Glass

    private func setupGlass() {
        wantsLayer = true

        // Single-layer native macOS 26+ Liquid Glass floating pill backdrop.
        glassView.style = .regular
        glassView.cornerRadius = 17
        glassView.autoresizingMask = [.width, .height]
        addSubview(glassView, positioned: .below, relativeTo: nil)
    }

    // MARK: - Setup Navigation Mode

    private func setupNavMode() {
        navContainer.wantsLayer = true
        addSubview(navContainer)

        // Refresh Button (⟳)
        configureIconButton(refreshButton, symbolName: "arrow.clockwise", tooltip: "刷新数据", action: #selector(refreshClicked))
        navContainer.addSubview(refreshButton)

        // Center Morphing Tab Group: [主页, 新发现, 广播, 资料库, 歌单]
        tabControl.setTabs(["主页", "新发现", "广播", "资料库", "歌单"], selectedIndex: 0)
        tabControl.onSelectTab = { [weak self] index in
            guard let self else { return }
            self.selectedTabIndex = index
            self.tabControl.selectTab(index, animated: true)
            self.needsLayout = true
            self.layoutSubtreeIfNeeded()
            self.onTabSelected?(index)
        }
        tabControl.onToggleSubTagExpand = { [weak self] in
            self?.onSubTagExpandToggle?()
        }
        tabControl.onClearSubTag = { [weak self] in
            self?.onSubTagClear?()
        }
        navContainer.addSubview(tabControl)

        // Layout Toggle (⚏ / ☰)
        configureIconButton(layoutButton, symbolName: "square.grid.2x2", tooltip: "切换单栏 / 双栏 (⚏)", action: #selector(layoutClicked))
        navContainer.addSubview(layoutButton)

        // Search Button (🔍)
        configureIconButton(searchButton, symbolName: "magnifyingglass", tooltip: "搜索音乐 (替换顶部栏)", action: #selector(searchOpenClicked))
        navContainer.addSubview(searchButton)
    }

    // MARK: - Setup Search Mode

    private func setupSearchMode() {
        searchContainer.wantsLayer = true
        searchContainer.isHidden = true
        addSubview(searchContainer)

        searchGlassContainer.spacing = 6
        searchContainer.addSubview(searchGlassContainer)

        backCapsuleGlass.style = .regular
        fieldCapsuleGlass.style = .regular
        searchGlassContainer.addSubview(backCapsuleGlass)
        searchGlassContainer.addSubview(fieldCapsuleGlass)

        // 1. Left Capsule: Back Button (‹)
        configureIconButton(searchBackButton, symbolName: "chevron.backward", tooltip: "返回主导航 (Esc)", action: #selector(searchBackClicked))
        backCapsuleGlass.contentView = searchBackButton

        // 2. Middle Capsule: Magnifying Glass + Borderless Search Field (prevents icon/placeholder overlap)
        fieldWrapperView.wantsLayer = true
        let iconCfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        searchIconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(iconCfg)
        searchIconView.contentTintColor = NSColor(white: 0.65, alpha: 1.0)
        fieldWrapperView.addSubview(searchIconView)

        searchField.placeholderString = "搜索音乐、艺人或歌单…"
        searchField.focusRingType = .none
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.font = NSFont.systemFont(ofSize: 13.0, weight: .regular)
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchFieldSubmitted(_:))
        if let cell = searchField.cell as? NSSearchFieldCell {
            cell.searchButtonCell = nil
            cell.cancelButtonCell?.target = self
            cell.cancelButtonCell?.action = #selector(clearSearchClicked)
        }
        fieldWrapperView.addSubview(searchField)
        fieldCapsuleGlass.contentView = fieldWrapperView

        // 3. Right Capsule: Morphing Scope Tab Control [Apple Music | 资料库] / [YouTube Music | 媒体库]
        scopeTabControl.setTabs([currentCatalogScopeTitle, currentLibraryScopeTitle], selectedIndex: 0)
        scopeTabControl.onSelectTab = { [weak self] index in
            guard let self else { return }
            self.currentScope = index
            self.scopeTabControl.selectTab(index, animated: true)
            self.needsLayout = true
            self.layoutSubtreeIfNeeded()
            self.triggerSearch()
        }
        scopeTabControl.onToggleSubTagExpand = { [weak self] in
            self?.onSearchSubTagExpandToggle?()
        }
        scopeTabControl.onClearSubTag = { [weak self] in
            self?.onSearchSubTagClear?()
        }
        searchContainer.addSubview(scopeTabControl)
    }

    // MARK: - Setup Artist Mode

    private func setupArtistMode() {
        artistContainer.wantsLayer = true
        artistContainer.isHidden = true
        addSubview(artistContainer)

        artistGlassContainer.spacing = 6
        artistContainer.addSubview(artistGlassContainer)

        artistBackCapsuleGlass.style = .regular
        artistTitleCapsuleGlass.style = .regular
        artistPlayCapsuleGlass.style = .regular
        artistGlassContainer.addSubview(artistBackCapsuleGlass)
        artistGlassContainer.addSubview(artistTitleCapsuleGlass)
        artistGlassContainer.addSubview(artistPlayCapsuleGlass)

        configureIconButton(artistBackButton, symbolName: "chevron.backward", tooltip: "返回", action: #selector(artistBackClicked))
        artistBackCapsuleGlass.contentView = artistBackButton

        artistTitleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        artistTitleLabel.textColor = NSColor(white: 0.96, alpha: 1.0)
        artistTitleLabel.alignment = .center
        artistTitleLabel.lineBreakMode = .byTruncatingTail
        artistTitleWrapper.addSubview(artistTitleLabel)
        artistTitleCapsuleGlass.contentView = artistTitleWrapper

        artistPlayButton.bezelStyle = .regularSquare
        artistPlayButton.isBordered = false
        artistPlayButton.title = "▶ 播放热门"
        artistPlayButton.font = NSFont.systemFont(ofSize: 12.0, weight: .semibold)
        artistPlayButton.contentTintColor = NSColor(red: 0.98, green: 0.25, blue: 0.38, alpha: 1.0)
        artistPlayButton.target = self
        artistPlayButton.action = #selector(artistPlayClicked)
        artistPlayCapsuleGlass.contentView = artistPlayButton
    }

    // MARK: - Setup Sub-Page Mode

    private func setupSubPageMode() {
        subPageContainer.wantsLayer = true
        subPageContainer.isHidden = true
        addSubview(subPageContainer)

        subPageGlassContainer.spacing = 6
        subPageContainer.addSubview(subPageGlassContainer)

        subPageBackCapsuleGlass.style = .regular
        subPageTitleCapsuleGlass.style = .regular
        subPageActionCapsuleGlass.style = .regular
        subPageGlassContainer.addSubview(subPageBackCapsuleGlass)
        subPageGlassContainer.addSubview(subPageTitleCapsuleGlass)
        subPageGlassContainer.addSubview(subPageActionCapsuleGlass)

        configureIconButton(subPageBackButton, symbolName: "chevron.backward", tooltip: "返回上一页 (Esc)", action: #selector(subPageBackClicked))
        subPageBackCapsuleGlass.contentView = subPageBackButton

        subPageTitleLabel.font = NSFont.systemFont(ofSize: 13.0, weight: .semibold)
        subPageTitleLabel.textColor = NSColor(white: 0.96, alpha: 1.0)
        subPageTitleLabel.alignment = .center
        subPageTitleLabel.lineBreakMode = .byTruncatingTail
        subPageTitleWrapper.addSubview(subPageTitleLabel)
        subPageTitleCapsuleGlass.contentView = subPageTitleWrapper

        configureIconButton(subPageActionButton, symbolName: "rectangle.grid.1x2", tooltip: "切换网格 / 单栏列表", action: #selector(subPageActionClicked))
        subPageActionCapsuleGlass.contentView = subPageActionButton
    }

    private func configureIconButton(_ btn: NSButton, symbolName: String, tooltip: String, action: Selector) {
        btn.bezelStyle = .regularSquare
        btn.isBordered = false
        btn.focusRingType = .none
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action

        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip) {
            btn.image = img.withSymbolConfiguration(cfg)
        }
        btn.contentTintColor = NSColor(white: 0.78, alpha: 1.0)
    }

    // MARK: - Layout

    open override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height

        glassView.frame = bounds
        glassView.cornerRadius = h * 0.5
        navContainer.frame = bounds
        searchContainer.frame = bounds

        // Nav Mode Layout: Two ends aligned, tab group centered
        let btnSize: CGFloat = 24
        let padding: CGFloat = 6

        // Left end: Refresh Button
        refreshButton.frame = NSRect(x: padding, y: (h - btnSize) / 2, width: btnSize, height: btnSize)

        // Right end: Search Button & Layout Button
        let searchX = w - padding - btnSize
        searchButton.frame = NSRect(x: searchX, y: (h - btnSize) / 2, width: btnSize, height: btnSize)
        let layoutX = searchButton.frame.minX - 4 - btnSize
        layoutButton.frame = NSRect(x: layoutX, y: (h - btnSize) / 2, width: btnSize, height: btnSize)

        // Center: Morphing Tab Control spanning actual available width between refresh and layout buttons
        let tabH: CGFloat = 27
        let leftLimit = refreshButton.frame.maxX + 6
        let rightLimit = layoutButton.frame.minX - 6
        let maxCenterW = max(80.0, rightLimit - leftLimit)
        let desiredW = tabControl.preferredWidth(maxWidth: maxCenterW)
        let centeredX = floor((w - desiredW) * 0.5)
        let clampedX = min(max(leftLimit, centeredX), max(leftLimit, rightLimit - desiredW))
        tabControl.frame = NSRect(x: clampedX, y: (h - tabH) * 0.5, width: desiredW, height: tabH)

        // Search Mode Layout: 3 capsules (Back | SearchField | Scope) or 2 capsules when scope is hidden
        let gap: CGFloat = 6
        let backW: CGFloat = h
        let maxScopeW = min(280.0, max(148.0, w * 0.56))
        let scopeW = isSearchScopeVisible ? scopeTabControl.preferredWidth(maxWidth: maxScopeW) : 0
        let fieldCapW = isSearchScopeVisible
            ? max(60, w - backW - scopeW - gap * 2)
            : max(60, w - backW - gap)

        searchGlassContainer.frame = NSRect(x: 0, y: 0, width: backW + gap + fieldCapW, height: h)

        backCapsuleGlass.frame = NSRect(x: 0, y: 0, width: backW, height: h)
        backCapsuleGlass.cornerRadius = h * 0.5

        fieldCapsuleGlass.frame = NSRect(x: backW + gap, y: 0, width: fieldCapW, height: h)
        fieldCapsuleGlass.cornerRadius = h * 0.5
        fieldWrapperView.frame = NSRect(x: 0, y: 0, width: fieldCapW, height: h)
        searchIconView.frame = NSRect(x: 11, y: (h - 14) / 2, width: 14, height: 14)
        searchField.frame = NSRect(x: 28, y: (h - 20) / 2, width: max(30, fieldCapW - 36), height: 20)

        scopeTabControl.isHidden = !isSearchScopeVisible
        if isSearchScopeVisible {
            let scopeH: CGFloat = 27
            scopeTabControl.frame = NSRect(x: backW + gap + fieldCapW + gap, y: (h - scopeH) * 0.5, width: scopeW, height: scopeH)
        }

        // Artist Mode Layout: 3 Liquid Glass capsules (Back | ArtistName | PlayTop)
        artistContainer.frame = bounds
        artistGlassContainer.frame = bounds
        let playW: CGFloat = 94
        let titleCapW = max(60, w - backW - playW - gap * 2)
        artistBackCapsuleGlass.frame = NSRect(x: 0, y: 0, width: backW, height: h)
        artistBackCapsuleGlass.cornerRadius = h * 0.5
        artistTitleCapsuleGlass.frame = NSRect(x: backW + gap, y: 0, width: titleCapW, height: h)
        artistTitleCapsuleGlass.cornerRadius = h * 0.5
        artistTitleWrapper.frame = NSRect(x: 0, y: 0, width: titleCapW, height: h)
        artistTitleLabel.frame = NSRect(x: 10, y: (h - 18) * 0.5, width: max(20, titleCapW - 20), height: 18)
        artistPlayCapsuleGlass.frame = NSRect(x: backW + gap + titleCapW + gap, y: 0, width: playW, height: h)
        artistPlayCapsuleGlass.cornerRadius = h * 0.5

        // Sub-Page Mode Layout: 3 Liquid Glass capsules (Back | Title | LayoutToggle)
        subPageContainer.frame = bounds
        subPageGlassContainer.frame = bounds
        let actionW: CGFloat = h
        let subTitleCapW = max(60, w - backW - actionW - gap * 2)
        subPageBackCapsuleGlass.frame = NSRect(x: 0, y: 0, width: backW, height: h)
        subPageBackCapsuleGlass.cornerRadius = h * 0.5
        subPageTitleCapsuleGlass.frame = NSRect(x: backW + gap, y: 0, width: subTitleCapW, height: h)
        subPageTitleCapsuleGlass.cornerRadius = h * 0.5
        subPageTitleWrapper.frame = NSRect(x: 0, y: 0, width: subTitleCapW, height: h)
        subPageTitleLabel.frame = NSRect(x: 10, y: (h - 18) * 0.5, width: max(20, subTitleCapW - 20), height: 18)
        subPageActionCapsuleGlass.frame = NSRect(x: backW + gap + subTitleCapW + gap, y: 0, width: actionW, height: h)
        subPageActionCapsuleGlass.cornerRadius = h * 0.5
    }

    // MARK: - Public State Controls

    public var currentTabTitles: [String] {
        tabControl.titles
    }

    public func setTabTitles(_ titles: [String], selectedIndex: Int = 0) {
        guard !titles.isEmpty else { return }
        let clamped = min(max(0, selectedIndex), titles.count - 1)
        selectedTabIndex = clamped
        tabControl.setTabs(titles, selectedIndex: clamped)
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    public func selectTab(index: Int) {
        guard index >= 0 && index < tabControl.titles.count else { return }
        selectedTabIndex = index
        tabControl.selectTab(index, animated: true)
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    public func setActiveTabSubTagState(
        hasSubTags: Bool,
        selectedSubTagTitle: String?,
        isExpanded: Bool,
        animated: Bool = true
    ) {
        tabControl.setSubTagState(
            hasSubTags: hasSubTags,
            selectedTitle: selectedSubTagTitle,
            isExpanded: isExpanded,
            animated: animated
        )
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    public func setSubPageMode(_ active: Bool, title: String = "", animated: Bool = true) {
        isSubPageMode = active
        if active {
            subPageTitleLabel.stringValue = title
            glassView.isHidden = true
            navContainer.isHidden = true
            searchContainer.isHidden = true
            artistContainer.isHidden = true
            subPageContainer.isHidden = false
            subPageContainer.alphaValue = 1.0
        } else {
            subPageContainer.isHidden = true
            if isArtistMode {
                glassView.isHidden = true
                navContainer.isHidden = true
                searchContainer.isHidden = true
                artistContainer.isHidden = false
                artistContainer.alphaValue = 1.0
            } else {
                artistContainer.isHidden = true
                glassView.isHidden = isSearchMode
                navContainer.isHidden = isSearchMode
                navContainer.alphaValue = isSearchMode ? 0.0 : 1.0
                searchContainer.isHidden = !isSearchMode
                searchContainer.alphaValue = isSearchMode ? 1.0 : 0.0
            }
        }
    }

    public func setArtistMode(
        _ active: Bool,
        artistName: String = "",
        accentColor: NSColor? = nil,
        animated: Bool = true
    ) {
        isArtistMode = active
        if active {
            isSubPageMode = false
            subPageContainer.isHidden = true
            artistTitleLabel.stringValue = artistName
            artistPlayButton.contentTintColor = accentColor ?? NSColor(red: 0.98, green: 0.25, blue: 0.38, alpha: 1.0)
            glassView.isHidden = true
            navContainer.isHidden = true
            searchContainer.isHidden = true
            artistContainer.isHidden = false
            artistContainer.alphaValue = 1.0
        } else {
            artistContainer.isHidden = true
            if isSubPageMode {
                glassView.isHidden = true
                navContainer.isHidden = true
                searchContainer.isHidden = true
                subPageContainer.isHidden = false
            } else {
                glassView.isHidden = isSearchMode
                navContainer.isHidden = isSearchMode
                navContainer.alphaValue = isSearchMode ? 0.0 : 1.0
                searchContainer.isHidden = !isSearchMode
                searchContainer.alphaValue = isSearchMode ? 1.0 : 0.0
            }
        }
    }

    public func setSearchMode(_ active: Bool, animated: Bool = true) {
        isArtistMode = false
        isSubPageMode = false
        artistContainer.isHidden = true
        subPageContainer.isHidden = true
        let wasActive = isSearchMode
        isSearchMode = active
        let key = TransitionKey(owner: topBarMotionID, channel: "searchMode")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .controlInteraction)

        if active {
            currentScope = 0
            scopeTabControl.selectTab(0, animated: false)
            setSearchSubTagState(hasSubTags: false, selectedSubTagTitle: nil, isExpanded: false, animated: false)
            searchContainer.isHidden = false
            focusSearchField()
        } else {
            debounceTask?.cancel()
            searchField.stringValue = ""
            setSearchSubTagState(hasSubTags: false, selectedSubTagTitle: nil, isExpanded: false, animated: false)
        }

        if !animated || MotionCoordinator.shared.isReduceMotionEnabled {
            glassView.isHidden = active
            navContainer.isHidden = active
            navContainer.alphaValue = active ? 0.0 : 1.0
            searchContainer.isHidden = !active
            searchContainer.alphaValue = active ? 1.0 : 0.0
            _ = MotionCoordinator.shared.complete(ticket)
            if active { focusSearchField() }
            if wasActive != active { onSearchModeChanged?(active) }
            return
        }

        glassView.isHidden = active
        navContainer.isHidden = false
        searchContainer.isHidden = false
        MotionCoordinator.shared.animate(
            duration: MotionTokens.Duration.searchFocus,
            timingFunction: .easeInEaseOut,
            ticket: ticket,
            action: {
                self.navContainer.animator().alphaValue = active ? 0.0 : 1.0
                self.searchContainer.animator().alphaValue = active ? 1.0 : 0.0
            },
            completion: { [weak self] committed in
                guard committed, let self else { return }
                self.navContainer.isHidden = self.isSearchMode
                self.searchContainer.isHidden = !self.isSearchMode
                if self.isSearchMode {
                    self.focusSearchField()
                }
            }
        )
        if wasActive != active {
            onSearchModeChanged?(active)
        }
    }

    public func focusSearchField() {
        guard let win = window else { return }
        if !win.isKeyWindow {
            win.makeKey()
        }
        win.makeFirstResponder(searchField)
    }

    public func setSearchScopeVisible(_ visible: Bool) {
        isSearchScopeVisible = visible
        scopeTabControl.isHidden = !visible
        if !visible {
            currentScope = 0
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    public func setSearchScopeTitles(catalog: String, library: String) {
        currentCatalogScopeTitle = catalog
        currentLibraryScopeTitle = library
        scopeTabControl.setTabs([catalog, library], selectedIndex: currentScope)
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    public func setCatalogScopeTitle(_ title: String) {
        setSearchScopeTitles(catalog: title, library: currentLibraryScopeTitle)
    }

    public func setSearchSubTagState(
        hasSubTags: Bool,
        selectedSubTagTitle: String?,
        isExpanded: Bool,
        animated: Bool = true
    ) {
        scopeTabControl.setSubTagState(
            hasSubTags: hasSubTags,
            selectedTitle: selectedSubTagTitle,
            isExpanded: isExpanded,
            animated: animated
        )
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    public func setSearchScope(_ scopeIndex: Int) {
        let clamped = (scopeIndex == 1) ? 1 : 0
        currentScope = clamped
        scopeTabControl.selectTab(clamped, animated: false)
        needsLayout = true
    }

    public func setSearchQuery(_ query: String, submit: Bool = true) {
        debounceTask?.cancel()
        searchField.stringValue = query
        if submit {
            triggerSearch(recordHistory: true)
        }
    }

    public func updateLayoutIcon(is2Col: Bool) {
        self.is2Col = is2Col
        let iconName = is2Col ? "rectangle.grid.1x2" : "square.grid.2x2"
        let tip = is2Col ? "切换为单栏列表 (☰)" : "切换为双栏卡片 (⚏)"
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        if let img = NSImage(systemSymbolName: iconName, accessibilityDescription: tip) {
            let configured = img.withSymbolConfiguration(cfg)
            layoutButton.image = configured
            subPageActionButton.image = configured
        }
        layoutButton.toolTip = tip
        subPageActionButton.toolTip = tip
    }

    // MARK: - Actions

    @objc private func refreshClicked() {
        onRefresh?()
    }

    @objc private func layoutClicked() {
        is2Col.toggle()
        updateLayoutIcon(is2Col: is2Col)
        onToggleLayout?()
    }

    @objc private func subPageBackClicked() {
        onSubPageBack?()
    }

    @objc private func subPageActionClicked() {
        is2Col.toggle()
        updateLayoutIcon(is2Col: is2Col)
        onSubPageAction?()
    }

    @objc private func artistBackClicked() {
        onArtistBack?()
    }

    @objc private func artistPlayClicked() {
        onArtistPlayTop?()
    }

    @objc private func searchOpenClicked() {
        setSearchMode(true)
    }

    @objc private func searchBackClicked() {
        setSearchMode(false)
        onTabSelected?(selectedTabIndex)
    }

    @objc private func logClicked() {
        onToggleLog?()
    }

    @objc private func accountClicked() {
        onToggleAccount?()
    }

    @objc private func closeClicked() {
        onClose?()
    }

    @objc private func searchQueryChanged(_ sender: NSSearchField) {
        debounceTask?.cancel()
        let text = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !autoSearchOnTyping {
            if text.isEmpty {
                onSearchFieldEmpty?()
            }
            return
        }
        if text.isEmpty {
            triggerSearch(recordHistory: false)
            return
        }
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled else { return }
            self.triggerSearch(recordHistory: false)
        }
    }

    @objc private func clearSearchClicked() {
        debounceTask?.cancel()
        searchField.stringValue = ""
        focusSearchField()
        if !autoSearchOnTyping {
            onSearchFieldEmpty?()
        } else {
            triggerSearch(recordHistory: false)
        }
    }

    @objc private func searchFieldSubmitted(_ sender: NSSearchField) {
        debounceTask?.cancel()
        triggerSearch(recordHistory: true)
    }

    private func triggerSearch(recordHistory: Bool = false) {
        let q = searchField.stringValue
        if recordHistory {
            onSearchSubmit?(q, currentScope)
        }
        onSearchQuery?(q, currentScope)
    }

    // MARK: - NSSearchFieldDelegate

    public func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSSearchField, field === searchField else { return }
        searchQueryChanged(field)
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if !searchField.stringValue.isEmpty {
                debounceTask?.cancel()
                searchField.stringValue = ""
                if !autoSearchOnTyping {
                    onSearchFieldEmpty?()
                } else {
                    triggerSearch(recordHistory: false)
                }
            } else {
                searchBackClicked()
            }
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            debounceTask?.cancel()
            triggerSearch(recordHistory: true)
            return true
        }
        return false
    }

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
