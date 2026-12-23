import AppKit
import QuartzCore
import Domain
import DesignSystem
import Infrastructure

// MARK: - LyricsView (M18)

private class FlippedStackView: NSStackView {
    override var isFlipped: Bool { true }
}

private final class LyricsSearchFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Synced lyrics presentation view with M18 time-anchored spring scrolling (320ms),
/// out-of-order line normalization, seek jump snap, manual-scroll pause with resume pill,
/// and dedicated single-line soft-halo mini-lyrics mode.
open class LyricsView: NSView {

    public var onAdjustOffset: ((Int64) -> Void)?
    public var onRequestSearchCandidates: ((String?, Bool) -> Void)?
    public var onSelectSearchCandidate: ((LyricsSearchCandidate) -> Void)?

    public let searchResultsPanel = LyricsSearchResultsPanelView()
    public private(set) var isSearchPanelVisible: Bool = false

    private let lyricsMotionID = "LyricsView-\(UUID().uuidString)"
    private let scrollView = NSScrollView()
    private let documentView = FlippedStackView()
    private let statusLabel = NSTextField(labelWithString: "暂无歌词")
    private let miniLyricView = CarouselHaloTextView()
    private let resumeFollowButton = NSButton()

    private let offsetControlBar = NSView()
    private let offsetLabel = NSTextField(labelWithString: "偏移: 0.0s")
    private let minusButton = GlassButton(image: NSImage(systemSymbolName: "minus", accessibilityDescription: "-0.5s"), size: CGSize(width: 24, height: 24))
    private let plusButton = GlassButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "+0.5s"), size: CGSize(width: 24, height: 24))
    private let searchResultsButton = NSButton()

    private var currentDocument: LyricsDocument = .empty
    public private(set) var activeLineIndex: Int = -1
    private var currentOffsetMs: Int64 = 0
    private var isMiniMode: Bool = false
    private var transitionMiniOverride: Bool? = nil
    private var lastPlaybackPositionMs: Int64 = 0
    private var loadedSearchTrackKey: String? = nil
    private var lastScrollViewportHeight: CGFloat = 0

    /// M18: Manual scroll pause state; resets on resume click, track switch, or view hide.
    public private(set) var isManualScrollPaused: Bool = false

    private var scrollDriverID: UUID?
    private var scrollTicket: MotionTicket?
    private var searchFloatingPanel: LyricsSearchFloatingPanel?
    private var searchPanelKeyMonitor: Any?

    public override var mouseDownCanMoveWindow: Bool { false }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupViews()
    }

    isolated deinit {
        dismissSearchFloatingPanel()
        stopScrollDriver()
        MotionCoordinator.shared.cancelAll(owner: lyricsMotionID)
        NotificationCenter.default.removeObserver(self)
    }

    private func setupViews() {
        wantsLayer = true

        scrollView.drawsBackground = false
        scrollView.applySubtleOverlayScrollbar()

        documentView.orientation = .vertical
        documentView.alignment = .centerX
        documentView.spacing = 18
        documentView.edgeInsets = NSEdgeInsets(top: 100, left: 20, bottom: 100, right: 20)
        scrollView.documentView = documentView
        addSubview(scrollView)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleUserDidStartLiveScroll),
            name: NSScrollView.willStartLiveScrollNotification,
            object: scrollView
        )

        statusLabel.font = DesignTokens.Typography.titleFont
        statusLabel.textColor = OriginalDesignTokens.Colors.subSilver
        statusLabel.alignment = .center
        addSubview(statusLabel)

        miniLyricView.isHidden = true
        addSubview(miniLyricView)

        resumeFollowButton.title = "回到当前歌词"
        resumeFollowButton.bezelStyle = .inline
        resumeFollowButton.isBordered = false
        resumeFollowButton.wantsLayer = true
        resumeFollowButton.layer?.backgroundColor = NSColor(srgbRed: 30/255.0, green: 34/255.0, blue: 42/255.0, alpha: 0.90).cgColor
        resumeFollowButton.layer?.borderColor = NSColor(white: 1.0, alpha: 0.28).cgColor
        resumeFollowButton.layer?.borderWidth = 0.75
        resumeFollowButton.layer?.cornerRadius = 11
        resumeFollowButton.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        resumeFollowButton.contentTintColor = OriginalDesignTokens.Colors.titleSilver
        resumeFollowButton.target = self
        resumeFollowButton.action = #selector(resumeAutoFollow)
        resumeFollowButton.isHidden = true
        addSubview(resumeFollowButton)

        offsetControlBar.wantsLayer = true
        offsetLabel.font = DesignTokens.Typography.timeFont
        offsetLabel.textColor = OriginalDesignTokens.Colors.subSilver
        offsetControlBar.addSubview(offsetLabel)

        minusButton.onClick = { [weak self] in
            guard let self else { return }
            self.currentOffsetMs -= 500
            AppLogger.shared.log(category: .userAction, level: .info, message: "用户点击歌词微调 [-0.5s] (当前偏移: \(self.currentOffsetMs)ms)")
            self.updateOffsetLabel()
            self.onAdjustOffset?(-500)
            self.updatePlaybackPosition(ms: self.lastPlaybackPositionMs, allowSmallBackward: true)
        }
        offsetControlBar.addSubview(minusButton)

        plusButton.onClick = { [weak self] in
            guard let self else { return }
            self.currentOffsetMs += 500
            AppLogger.shared.log(category: .userAction, level: .info, message: "用户点击歌词微调 [+0.5s] (当前偏移: \(self.currentOffsetMs)ms)")
            self.updateOffsetLabel()
            self.onAdjustOffset?(500)
            self.updatePlaybackPosition(ms: self.lastPlaybackPositionMs, allowSmallBackward: true)
        }
        offsetControlBar.addSubview(plusButton)

        searchResultsButton.title = "匹配结果"
        searchResultsButton.bezelStyle = .inline
        searchResultsButton.isBordered = false
        searchResultsButton.wantsLayer = true
        searchResultsButton.layer?.backgroundColor = NSColor(srgbRed: 30/255.0, green: 34/255.0, blue: 42/255.0, alpha: 0.85).cgColor
        searchResultsButton.layer?.borderColor = NSColor(white: 1.0, alpha: 0.24).cgColor
        searchResultsButton.layer?.borderWidth = 0.75
        searchResultsButton.layer?.cornerRadius = 11
        searchResultsButton.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        searchResultsButton.contentTintColor = OriginalDesignTokens.Colors.titleSilver
        searchResultsButton.toolTip = "查看公共歌词检索结果（LRCLIB + 网易云）"
        searchResultsButton.target = self
        searchResultsButton.action = #selector(handleSearchResultsButtonClicked)
        offsetControlBar.addSubview(searchResultsButton)

        addSubview(offsetControlBar)

        searchResultsPanel.isHidden = true
        searchResultsPanel.onClose = { [weak self] in
            self?.setSearchPanelVisible(false)
        }
        searchResultsPanel.onSearchRequested = { [weak self] query, forceRefresh in
            guard let self else { return }
            self.searchResultsPanel.setLoading(true)
            self.onRequestSearchCandidates?(query, forceRefresh)
        }
        searchResultsPanel.onSelectCandidate = { [weak self] candidate in
            self?.onSelectSearchCandidate?(candidate)
        }
        addSubview(searchResultsPanel)
    }

    @objc private func handleSearchResultsButtonClicked() {
        toggleSearchPanel()
    }

    public func toggleSearchPanel() {
        setSearchPanelVisible(!isSearchPanelVisible)
    }

    public func setSearchPanelVisible(_ visible: Bool) {
        let targetVisible = visible && !isMiniMode
        isSearchPanelVisible = targetVisible
        searchResultsPanel.isHidden = !targetVisible
        updateSearchResultsButtonStyle()
        needsLayout = true

        if targetVisible {
            if window != nil {
                presentSearchFloatingPanel()
            }
            if loadedSearchTrackKey != currentDocument.trackKey || searchResultsPanel.displayedCandidates.isEmpty {
                searchResultsPanel.setLoading(true)
                onRequestSearchCandidates?(nil, false)
            }
        } else {
            dismissSearchFloatingPanel()
        }
    }

    private func computeSearchFloatingPanelFrame(in parentWindow: NSWindow) -> NSRect {
        let barH: CGFloat = 32
        let anchorLocal = NSRect(x: 8, y: barH + 6, width: max(220, bounds.width - 16), height: 1)
        let anchorInWindow = convert(anchorLocal, to: nil)
        let anchorInScreen = parentWindow.convertToScreen(anchorInWindow)
        let visibleFrame = parentWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? parentWindow.frame

        let panelW = max(260, anchorInScreen.width)
        let maxAvailH = max(180, visibleFrame.height - 24)
        let panelH = min(320, maxAvailH)

        var originX = anchorInScreen.minX
        originX = max(visibleFrame.minX + 8, min(originX, visibleFrame.maxX - panelW - 8))

        var originY = anchorInScreen.minY
        if originY + panelH > visibleFrame.maxY - 8 {
            originY = max(visibleFrame.minY + 8, visibleFrame.maxY - panelH - 8)
        }
        if originY < visibleFrame.minY + 8 {
            originY = visibleFrame.minY + 8
        }
        return NSRect(x: round(originX), y: round(originY), width: round(panelW), height: round(panelH))
    }

    private func presentSearchFloatingPanel() {
        guard let parentWindow = window else { return }
        let frame = computeSearchFloatingPanelFrame(in: parentWindow)

        let panel: LyricsSearchFloatingPanel
        if let existing = searchFloatingPanel {
            panel = existing
        } else {
            let created = LyricsSearchFloatingPanel(
                contentRect: frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.hidesOnDeactivate = false
            created.isReleasedWhenClosed = false
            created.collectionBehavior = parentWindow.collectionBehavior
            searchFloatingPanel = created
            panel = created
        }

        if searchResultsPanel.superview !== panel.contentView {
            searchResultsPanel.removeFromSuperview()
            searchResultsPanel.frame = NSRect(origin: .zero, size: frame.size)
            searchResultsPanel.autoresizingMask = [.width, .height]
            panel.contentView = searchResultsPanel
        }
        panel.setFrame(frame, display: true)
        searchResultsPanel.isHidden = false
        searchResultsPanel.needsLayout = true

        if panel.parent !== parentWindow {
            panel.parent?.removeChildWindow(panel)
            parentWindow.addChildWindow(panel, ordered: .above)
        }
        panel.makeKeyAndOrderFront(nil)

        if searchPanelKeyMonitor == nil {
            searchPanelKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isSearchPanelVisible, event.keyCode == 53 else { return event }
                self.setSearchPanelVisible(false)
                return nil
            }
        }
    }

    private func updateSearchFloatingPanelFrame() {
        guard isSearchPanelVisible, let panel = searchFloatingPanel, let parentWindow = window else { return }
        let frame = computeSearchFloatingPanelFrame(in: parentWindow)
        if abs(panel.frame.origin.x - frame.origin.x) > 0.5
            || abs(panel.frame.origin.y - frame.origin.y) > 0.5
            || abs(panel.frame.width - frame.width) > 0.5
            || abs(panel.frame.height - frame.height) > 0.5 {
            panel.setFrame(frame, display: true)
        }
    }

    private func dismissSearchFloatingPanel() {
        if let monitor = searchPanelKeyMonitor {
            NSEvent.removeMonitor(monitor)
            searchPanelKeyMonitor = nil
        }
        if let panel = searchFloatingPanel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            panel.contentView = nil
            searchFloatingPanel = nil
        }
        if searchResultsPanel.superview !== self {
            searchResultsPanel.removeFromSuperview()
            searchResultsPanel.autoresizingMask = []
            addSubview(searchResultsPanel)
        }
        searchResultsPanel.isHidden = true
    }

    public func updateTrackMetadata(title: String, artist: String) {
        let q = [title, artist].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: " ")
        searchResultsPanel.setDefaultQuery(q)
    }

    public func setSearchLoading(_ loading: Bool) {
        searchResultsPanel.setLoading(loading)
    }

    public func updateSearchResults(_ result: PublicLyricsSearchResult) {
        loadedSearchTrackKey = result.trackKey
        searchResultsPanel.updateResults(result, activeCandidateID: currentDocument.matchedCandidateID)
    }

    public func finishApplyingCandidate(success: Bool, errorMessage: String? = nil) {
        searchResultsPanel.setApplying(candidateID: nil)
        if success {
            searchResultsPanel.showErrorBanner(nil)
            setSearchPanelVisible(false)
        } else {
            searchResultsPanel.showErrorBanner(errorMessage ?? "该候选暂无可用歌词")
        }
    }

    @objc private func handleUserDidStartLiveScroll() {
        guard !currentDocument.lines.isEmpty, currentDocument.isSynced, !isMiniMode else { return }
        pauseAutoFollowForManualScroll()
    }

    public func pauseAutoFollowForManualScroll() {
        isManualScrollPaused = true
        stopScrollDriver()
        resumeFollowButton.isHidden = false
    }

    @objc public func resumeAutoFollow() {
        isManualScrollPaused = false
        resumeFollowButton.isHidden = true
        if activeLineIndex >= 0 {
            scrollToLine(index: activeLineIndex, immediate: false)
        }
    }

    public func setMiniMode(_ mini: Bool) {
        isMiniMode = mini
        if mini {
            stopScrollDriver()
            resumeFollowButton.isHidden = true
            isSearchPanelVisible = false
            dismissSearchFloatingPanel()
            updateSearchResultsButtonStyle()
        }
        needsLayout = true
        updateMiniLyricText()
    }

    public func setTransitionPresentationMode(mini: Bool?, pauseMarquee: Bool = false) {
        transitionMiniOverride = mini
        miniLyricView.setPaused(pauseMarquee)
        if mini == true {
            stopScrollDriver()
            resumeFollowButton.isHidden = true
            if isSearchPanelVisible {
                setSearchPanelVisible(false)
            }
        }
        needsLayout = true
        if mini ?? isMiniMode {
            updateMiniLyricText()
        }
    }

    open override func viewDidHide() {
        super.viewDidHide()
        stopScrollDriver()
        if isSearchPanelVisible {
            setSearchPanelVisible(false)
        }
    }

    open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            dismissSearchFloatingPanel()
        } else if isSearchPanelVisible {
            presentSearchFloatingPanel()
        }
    }

    open override func layout() {
        super.layout()
        let s = GlassInteractionCoordinator.shared.uiScale
        let mini = transitionMiniOverride ?? (isMiniMode || bounds.height < 60 * s)
        offsetControlBar.isHidden = mini
        miniLyricView.isHidden = !mini

        if mini {
            scrollView.isHidden = true
            statusLabel.isHidden = true
            resumeFollowButton.isHidden = true
            if isSearchPanelVisible {
                setSearchPanelVisible(false)
            } else {
                searchResultsPanel.isHidden = true
            }
            let sidePad = min(48.0 * s, bounds.width * 0.2)
            miniLyricView.frame = NSRect(x: sidePad, y: 0, width: max(20, bounds.width - sidePad * 2), height: bounds.height)
            return
        }

        let barH: CGFloat = 32
        offsetControlBar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: barH)
        scrollView.frame = NSRect(x: 0, y: barH, width: bounds.width, height: max(10, bounds.height - barH))
        statusLabel.frame = NSRect(x: 0, y: (bounds.height - 36) / 2, width: bounds.width, height: 36)

        let btnW: CGFloat = 94
        let btnH: CGFloat = 22
        resumeFollowButton.frame = NSRect(x: bounds.width - btnW - 12, y: barH + 8, width: btnW, height: btnH)

        if isSearchPanelVisible && searchFloatingPanel != nil {
            updateSearchFloatingPanelFrame()
        } else if searchResultsPanel.superview === self {
            searchResultsPanel.frame = NSRect(
                x: 8,
                y: barH + 6,
                width: max(60, bounds.width - 16),
                height: max(40, bounds.height - barH - 10)
            )
            searchResultsPanel.isHidden = !isSearchPanelVisible
        }

        if currentDocument.lines.isEmpty {
            statusLabel.isHidden = false
            scrollView.isHidden = true
            resumeFollowButton.isHidden = true
        } else {
            statusLabel.isHidden = true
            scrollView.isHidden = false
        }

        let searchBtnW: CGFloat = 82
        minusButton.frame = NSRect(x: 14, y: 4, width: 22, height: 22)
        plusButton.frame = NSRect(x: 42, y: 4, width: 22, height: 22)
        searchResultsButton.frame = NSRect(x: max(140, bounds.width - searchBtnW - 12), y: 5, width: searchBtnW, height: 22)
        offsetLabel.frame = NSRect(x: 70, y: 2, width: max(60, searchResultsButton.frame.minX - 76), height: 24)

        let viewportH = scrollView.contentView.bounds.height
        updateLyricsVerticalMetrics(forViewportHeight: viewportH)
        updateDocumentFrame()
        if abs(viewportH - lastScrollViewportHeight) > 1.0 {
            lastScrollViewportHeight = viewportH
            if !isManualScrollPaused && activeLineIndex >= 0 && !currentDocument.lines.isEmpty {
                Task { @MainActor [weak self] in
                    guard let self,
                          !self.isManualScrollPaused,
                          !self.isMiniMode,
                          self.activeLineIndex >= 0,
                          !self.currentDocument.lines.isEmpty else { return }
                    self.scrollToLine(index: self.activeLineIndex, immediate: true)
                }
            }
        }
    }

    private func updateLyricsVerticalMetrics(forViewportHeight viewportH: CGFloat) {
        guard viewportH > 10 else { return }
        let s = GlassInteractionCoordinator.shared.uiScale
        let isCompact = viewportH < 160.0 * s
        let targetSpacing: CGFloat = isCompact ? 10.0 : 18.0
        if abs(documentView.spacing - targetSpacing) > 0.5 {
            documentView.spacing = targetSpacing
        }

        let targetTop: CGFloat
        let targetBottom: CGFloat
        if !currentDocument.isSynced && !currentDocument.lines.isEmpty {
            targetTop = 14.0
            targetBottom = 20.0
        } else {
            let centeredPad = min(100.0, max(12.0, floor((viewportH - 22.0) * 0.5)))
            targetTop = centeredPad
            targetBottom = centeredPad
        }
        let current = documentView.edgeInsets
        if abs(current.top - targetTop) > 0.5 || abs(current.bottom - targetBottom) > 0.5 {
            documentView.edgeInsets = NSEdgeInsets(top: targetTop, left: 20, bottom: targetBottom, right: 20)
        }
    }

    private func updateDocumentFrame() {
        let contentWidth = max(50, scrollView.contentView.bounds.width)
        let fittingH = max(scrollView.contentView.bounds.height, documentView.fittingSize.height)
        documentView.frame = NSRect(x: 0, y: 0, width: contentWidth, height: fittingH)
    }

    public var currentMiniLyricText: String {
        if currentDocument.isSynced && !currentDocument.lines.isEmpty {
            let idx = (activeLineIndex >= 0 && activeLineIndex < currentDocument.lines.count) ? activeLineIndex : 0
            return currentDocument.lines[idx].text
        }
        return currentDocument.statusText
    }

    private func updateMiniLyricText() {
        miniLyricView.setSingleLine(currentMiniLyricText)
    }

    public func updateLyrics(_ doc: LyricsDocument) {
        // M18: Normalize out-of-order synced lyrics stably by timeMs; preserve order for plain-text lyrics.
        var normalizedDoc = doc
        if doc.isSynced && doc.lines.count > 1 {
            let isSorted = zip(doc.lines, doc.lines.dropFirst()).allSatisfy { $0.timeMs <= $1.timeMs }
            if !isSorted {
                normalizedDoc.lines = doc.lines.sorted { $0.timeMs < $1.timeMs }
            }
        }

        if !normalizedDoc.lines.isEmpty,
           normalizedDoc.trackKey == currentDocument.trackKey,
           normalizedDoc.isSynced == currentDocument.isSynced,
           normalizedDoc.lines.count == currentDocument.lines.count,
           zip(normalizedDoc.lines, currentDocument.lines).allSatisfy({ $0.timeMs == $1.timeMs && $0.text == $1.text && $0.translation == $1.translation }),
           documentView.arrangedSubviews.count == normalizedDoc.lines.count {
            if currentOffsetMs != normalizedDoc.offsetMs {
                currentOffsetMs = normalizedDoc.offsetMs
                updateOffsetLabel()
                updatePlaybackPosition(ms: lastPlaybackPositionMs, allowSmallBackward: true)
            }
            return
        }

        let trackChanged = (normalizedDoc.trackKey != currentDocument.trackKey)
        currentDocument = normalizedDoc
        currentOffsetMs = normalizedDoc.offsetMs
        isManualScrollPaused = false
        resumeFollowButton.isHidden = true
        stopScrollDriver()
        updateOffsetLabel()
        updateSearchResultsButtonStyle()

        if trackChanged {
            loadedSearchTrackKey = nil
            searchResultsPanel.clear()
            if isSearchPanelVisible && !normalizedDoc.trackKey.isEmpty {
                searchResultsPanel.setLoading(true)
                onRequestSearchCandidates?(nil, false)
            }
        }

        documentView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        activeLineIndex = -1
        lastPlaybackPositionMs = 0
        scrollView.contentView.setBoundsOrigin(NSPoint(x: 0, y: 0))

        updateMiniLyricText()

        if normalizedDoc.lines.isEmpty {
            statusLabel.stringValue = normalizedDoc.statusText
            if !isMiniMode {
                statusLabel.isHidden = false
                scrollView.isHidden = true
            }
            return
        }

        if !isMiniMode {
            statusLabel.isHidden = true
            scrollView.isHidden = false
        }

        for line in normalizedDoc.lines {
            let lineView = makeLineView(for: line, isPlainText: !normalizedDoc.isSynced)
            documentView.addArrangedSubview(lineView)
        }

        updateLyricsVerticalMetrics(forViewportHeight: scrollView.contentView.bounds.height)
        needsLayout = true
        layoutSubtreeIfNeeded()
        updateDocumentFrame()
        scrollView.contentView.setBoundsOrigin(NSPoint(x: 0, y: 0))
    }

    public func resetToTop() {
        activeLineIndex = -1
        updateMiniLyricText()
        stopScrollDriver()
        if !isManualScrollPaused {
            scrollView.contentView.setBoundsOrigin(NSPoint(x: 0, y: 0))
        }
        for view in documentView.arrangedSubviews {
            guard let stack = view as? NSStackView,
                  let mainLabel = stack.arrangedSubviews.first as? NSTextField else { continue }
            mainLabel.font = DesignTokens.Typography.lyricsNormal
            mainLabel.textColor = OriginalDesignTokens.Colors.dimSilver
            stack.alphaValue = 0.70
        }
    }

    public func updatePlaybackPosition(ms: Int64) {
        updatePlaybackPosition(ms: ms, allowSmallBackward: false)
    }

    private func updatePlaybackPosition(ms: Int64, allowSmallBackward: Bool) {
        let prevPos = lastPlaybackPositionMs
        let isSeekJump = (ms < prevPos - 500) || (ms - prevPos > 1800)
        let effectiveMs: Int64
        if isSeekJump || allowSmallBackward {
            effectiveMs = ms
        } else {
            // Suppress <500ms backward jitter from estimatedPositionMs extrapolation vs engine updates
            effectiveMs = max(prevPos, ms)
        }
        lastPlaybackPositionMs = effectiveMs
        guard !currentDocument.lines.isEmpty, currentDocument.isSynced else { return }

        let adjustedMs = effectiveMs - currentOffsetMs

        if let firstLine = currentDocument.lines.first, adjustedMs + 150 < firstLine.timeMs {
            if activeLineIndex != -1 {
                resetToTop()
            }
            return
        }

        var newIdx = -1
        for (i, line) in currentDocument.lines.enumerated() {
            if line.timeMs <= adjustedMs + 150 {
                newIdx = i
            } else {
                break
            }
        }

        guard newIdx != activeLineIndex else { return }
        activeLineIndex = newIdx
        updateMiniLyricText()
        highlightActiveLine(index: newIdx, immediateScroll: isSeekJump)
    }

    private func makeLineView(for line: LyricsLine, isPlainText: Bool = false) -> NSView {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .centerX
        container.spacing = 4.0

        let mainLabel = NSTextField(labelWithString: line.text)
        mainLabel.font = DesignTokens.Typography.lyricsNormal
        mainLabel.textColor = isPlainText ? OriginalDesignTokens.Colors.titleSilver : OriginalDesignTokens.Colors.dimSilver
        mainLabel.alignment = .center
        mainLabel.lineBreakMode = .byWordWrapping
        mainLabel.maximumNumberOfLines = 0
        container.addArrangedSubview(mainLabel)

        if let trans = line.translation, !trans.isEmpty {
            let transLabel = NSTextField(labelWithString: trans)
            transLabel.font = DesignTokens.Typography.artistFont
            transLabel.textColor = OriginalDesignTokens.Colors.subSilver
            transLabel.alignment = .center
            transLabel.lineBreakMode = .byWordWrapping
            transLabel.maximumNumberOfLines = 0
            container.addArrangedSubview(transLabel)
        }

        if isPlainText {
            container.alphaValue = 0.90
        }
        return container
    }

    private func highlightActiveLine(index: Int, immediateScroll: Bool) {
        let subviews = documentView.arrangedSubviews
        let key = TransitionKey(owner: lyricsMotionID, channel: "highlight")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .content)

        MotionCoordinator.shared.animate(
            duration: 0.22,
            timingFunction: .easeOut,
            ticket: ticket,
            action: {
                for (i, view) in subviews.enumerated() {
                    guard let stack = view as? NSStackView,
                          let mainLabel = stack.arrangedSubviews.first as? NSTextField else { continue }
                    let isActive = (i == index)
                    if isActive {
                        mainLabel.font = DesignTokens.Typography.lyricsActive
                        mainLabel.textColor = OriginalDesignTokens.Colors.highlightSilver
                        stack.animator().alphaValue = 1.0
                    } else {
                        mainLabel.font = DesignTokens.Typography.lyricsNormal
                        mainLabel.textColor = OriginalDesignTokens.Colors.dimSilver
                        stack.animator().alphaValue = 0.70
                    }
                }
            }
        )

        if !isManualScrollPaused && !isMiniMode {
            scrollToLine(index: index, immediate: immediateScroll)
        }
    }

    private func scrollToLine(index: Int, immediate: Bool) {
        let subviews = documentView.arrangedSubviews
        guard index >= 0 && index < subviews.count else { return }

        documentView.layoutSubtreeIfNeeded()
        updateDocumentFrame()

        let view = subviews[index]
        let rawY = view.frame.origin.y - (scrollView.contentView.bounds.height / 2) + (view.frame.height / 2)
        let maxY = max(0, documentView.frame.height - scrollView.contentView.bounds.height)
        let targetY = max(0, min(maxY, rawY))

        stopScrollDriver()
        let key = TransitionKey(owner: lyricsMotionID, channel: "scroll")
        let ticket = MotionCoordinator.shared.beginTransition(for: key, category: .content) { [weak self] in
            self?.stopScrollDriver()
        }
        scrollTicket = ticket

        if immediate || MotionCoordinator.shared.isReduceMotionEnabled || window == nil || isHidden {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            _ = MotionCoordinator.shared.complete(ticket)
            scrollTicket = nil
            return
        }

        let startY = scrollView.contentView.bounds.origin.y
        var elapsed: TimeInterval = 0
        let total = MotionTokens.Duration.lyricLineScroll
        scrollDriverID = MotionCoordinator.shared.displayDriver.start { [weak self] dt, _ in
            guard let self, MotionCoordinator.shared.isCurrent(ticket), !self.isManualScrollPaused else {
                return false
            }
            elapsed += dt
            let raw = min(1.0, elapsed / max(0.01, total))
            let t = CGFloat(1.0 - pow(1.0 - raw, 3.0))
            let curY = startY + (targetY - startY) * t
            self.scrollView.contentView.scroll(to: NSPoint(x: 0, y: curY))
            self.scrollView.reflectScrolledClipView(self.scrollView.contentView)
            if raw >= 1.0 {
                if MotionCoordinator.shared.complete(ticket) {
                    self.scrollDriverID = nil
                    self.scrollTicket = nil
                }
                return false
            }
            return true
        }
    }

    private func stopScrollDriver() {
        if let id = scrollDriverID {
            MotionCoordinator.shared.displayDriver.stop(id: id)
            scrollDriverID = nil
        }
        scrollTicket = nil
    }

    private func updateOffsetLabel() {
        if !currentDocument.isSynced && !currentDocument.lines.isEmpty {
            offsetLabel.stringValue = "纯文本 · 无时间轴"
            minusButton.isEnabled = false
            plusButton.isEnabled = false
            minusButton.alphaValue = 0.35
            plusButton.alphaValue = 0.35
        } else {
            let sec = Double(currentOffsetMs) / 1000.0
            offsetLabel.stringValue = String(format: "偏移: %+.1fs", sec)
            minusButton.isEnabled = true
            plusButton.isEnabled = true
            minusButton.alphaValue = 1.0
            plusButton.alphaValue = 1.0
        }
    }

    private func updateSearchResultsButtonStyle() {
        if let score = currentDocument.confidenceScore {
            searchResultsButton.title = "匹配 \(score)%"
        } else {
            searchResultsButton.title = "匹配结果"
        }
        if isSearchPanelVisible {
            searchResultsButton.layer?.backgroundColor = NSColor(srgbRed: 56/255.0, green: 139/255.0, blue: 253/255.0, alpha: 0.28).cgColor
            searchResultsButton.layer?.borderColor = NSColor(srgbRed: 125/255.0, green: 195/255.0, blue: 255/255.0, alpha: 0.55).cgColor
        } else {
            searchResultsButton.layer?.backgroundColor = NSColor(srgbRed: 30/255.0, green: 34/255.0, blue: 42/255.0, alpha: 0.85).cgColor
            searchResultsButton.layer?.borderColor = NSColor(white: 1.0, alpha: 0.24).cgColor
        }
    }
}
