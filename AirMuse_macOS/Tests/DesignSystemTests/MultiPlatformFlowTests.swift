import AppKit
import Testing
@testable import Domain
@testable import DesignSystem
@testable import UI
@testable import ProvidersUI

@Suite("MultiPlatformFlow")
@MainActor
struct MultiPlatformFlowTests {

    @Test("All 5 canonical platforms have colored, silhouette, and glass-bar logo assets")
    func platformLogosRenderForAllCanonicalPlatforms() {
        let platforms = ProviderID.canonicalMusicPlatforms
        #expect(platforms == [.appleMusic, .spotify, .youtubeMusic, .qqMusic, .neteaseMusic])

        for pid in platforms {
            let colored = PlatformLogoRenderer.makeTabLogo(for: pid, size: 28, colored: true)
            let silhouette = PlatformLogoRenderer.makeTabLogo(for: pid, size: 28, colored: false)
            let barIcon = PlatformLogoRenderer.makeGlassBarIcon(for: pid, pointSize: 10)

            #expect(colored.size == NSSize(width: 28, height: 28))
            #expect(!colored.isTemplate)
            #expect(hasNonTransparentPixels(colored, pixelSize: 28))

            #expect(silhouette.size == NSSize(width: 28, height: 28))
            #expect(!silhouette.isTemplate)
            #expect(hasNonTransparentPixels(silhouette, pixelSize: 28))

            #expect(barIcon.isTemplate)
            #expect(barIcon.size.width >= 10)
            #expect(hasNonTransparentPixels(barIcon, pixelSize: 20))
        }
    }

    @Test("PlayerView bottom bar shows 5 platforms, disables unimplemented, and fires implemented clicks")
    func playerViewPlatformButtonsRespectImplementationState() {
        let view = PlayerView(frame: NSRect(x: 0, y: 0, width: 396, height: 127))
        var selectedEvents: [ProviderID] = []
        view.onSelectPlatform = { pid in selectedEvents.append(pid) }

        view.updatePlatformStates(implemented: [.appleMusic], selected: .appleMusic)

        for pid in ProviderID.canonicalMusicPlatforms {
            let btn = view.platformButton(for: pid)
            #expect(btn != nil)
            if pid == .appleMusic {
                #expect(btn?.isEnabled == true)
                #expect(btn?.isHighlightedState == true)
                #expect(btn?.alphaValue == 1.0)
            } else {
                #expect(btn?.isEnabled == false)
                #expect(btn?.isHighlightedState == false)
                #expect((btn?.alphaValue ?? 1.0) < 0.5)
                #expect(btn?.toolTip?.contains("即将支持") == true)
            }
        }

        // Firing unimplemented button callback must not emit onSelectPlatform
        view.platformButton(for: .youtubeMusic)?.onClick?()
        #expect(selectedEvents.isEmpty)

        // Firing implemented button callback emits onSelectPlatform
        view.platformButton(for: .appleMusic)?.onClick?()
        #expect(selectedEvents == [.appleMusic])

        // Enabling a second platform allows switching highlight and callback
        view.updatePlatformStates(implemented: [.appleMusic, .youtubeMusic], selected: .youtubeMusic)
        #expect(view.platformButton(for: .youtubeMusic)?.isEnabled == true)
        #expect(view.platformButton(for: .youtubeMusic)?.isHighlightedState == true)
        #expect(view.platformButton(for: .appleMusic)?.isHighlightedState == false)
        view.platformButton(for: .youtubeMusic)?.onClick?()
        #expect(selectedEvents == [.appleMusic, .youtubeMusic])
    }

    @Test("LibraryUnauthenticatedGuideView configures logged-out and expired states and triggers login")
    func libraryGuideViewStatesAndAction() {
        let guide = LibraryUnauthenticatedGuideView(frame: NSRect(x: 0, y: 0, width: 360, height: 420))
        var loginTapCount = 0
        guide.onLoginClicked = { loginTapCount += 1 }

        guide.configure(for: .youtubeMusic, isExpired: false)
        #expect(guide.currentProviderID == .youtubeMusic)
        #expect(guide.currentTitleText == "尚未登录 YouTube Music")
        #expect(guide.currentButtonTitle == "立即登录 YouTube Music")

        guide.configure(for: .appleMusic, isExpired: true)
        #expect(guide.currentProviderID == .appleMusic)
        #expect(guide.currentTitleText == "Apple Music 登录状态已过期")
        #expect(guide.currentButtonTitle == "重新登录 Apple Music")

        guide.triggerLoginActionForTesting()
        #expect(loginTapCount == 1)
    }

    @Test("MultiPlatformAccountView updates tab logo colored state and switches active tab")
    func multiPlatformAccountViewTabStates() {
        let view = MultiPlatformAccountView(frame: NSRect(x: 0, y: 0, width: 480, height: 530))
        view.layoutSubtreeIfNeeded()

        // Initially signed out -> all 5 tabs are gray silhouettes
        for pid in ProviderID.canonicalMusicPlatforms {
            #expect(view.isTabLogoColored(for: pid) == false)
        }
        #expect(view.selectedProviderID == .appleMusic)
        #expect(view.appleMusicBodyView.isHidden == false)

        // Authenticated -> tab logo lights up in color
        view.updateTabState(PlatformAccountTabState(
            providerID: .appleMusic,
            isImplemented: true,
            sessionState: .authenticated
        ))
        #expect(view.isTabLogoColored(for: .appleMusic) == true)

        // Expired -> stays colored (with badge)
        view.updateTabState(PlatformAccountTabState(
            providerID: .youtubeMusic,
            isImplemented: true,
            sessionState: .expired(reason: "token_expired")
        ))
        #expect(view.isTabLogoColored(for: .youtubeMusic) == true)
        #expect(view.tabStates[.youtubeMusic]?.showsExpiredBadge == true)

        // Switching to YouTube Music shows YouTube Music body and hides Apple Music body
        view.selectTab(.youtubeMusic)
        #expect(view.selectedProviderID == .youtubeMusic)
        #expect(view.appleMusicBodyView.isHidden == true)
        #expect(view.youtubeMusicBodyView.isHidden == false)

        // Switching to unimplemented tab hides both implemented bodies
        view.selectTab(.neteaseMusic)
        #expect(view.selectedProviderID == .neteaseMusic)
        #expect(view.appleMusicBodyView.isHidden == true)
        #expect(view.youtubeMusicBodyView.isHidden == true)

        // Switching back restores Apple Music body
        view.selectTab(.appleMusic)
        #expect(view.appleMusicBodyView.isHidden == false)
        #expect(view.youtubeMusicBodyView.isHidden == true)
    }

    @Test("LibraryTopBarView dynamically switches between Apple Music 5 tabs and YouTube Music 3 tabs")
    func libraryTopBarDynamicTabs() {
        let topBar = LibraryTopBarView(frame: NSRect(x: 0, y: 0, width: 420, height: 34))
        #expect(topBar.currentTabTitles == ["主页", "新发现", "广播", "资料库", "歌单"])

        topBar.setTabTitles(["首页", "探索", "媒体库"], selectedIndex: 1)
        #expect(topBar.currentTabTitles == ["首页", "探索", "媒体库"])
        #expect(topBar.selectedTabIndex == 1)

        topBar.setTabTitles(["主页", "新发现", "广播", "资料库", "歌单"], selectedIndex: 0)
        #expect(topBar.currentTabTitles == ["主页", "新发现", "广播", "资料库", "歌单"])
        #expect(topBar.selectedTabIndex == 0)
    }

    @Test("Morphing tab capsule expands rightward for secondary tag and BrowseSubTagExpandView toggles cleanly")
    func morphingTabAndSubTagExpandPanel() {
        let topBar = LibraryTopBarView(frame: NSRect(x: 0, y: 0, width: 420, height: 34))
        topBar.setTabTitles(["首页", "探索", "媒体库"], selectedIndex: 0)
        topBar.layoutSubtreeIfNeeded()
        let baseWidth = topBar.activeTabAnchorFrame.width

        topBar.setActiveTabSubTagState(hasSubTags: true, selectedSubTagTitle: nil, isExpanded: false, animated: false)
        topBar.layoutSubtreeIfNeeded()
        let caretWidth = topBar.activeTabAnchorFrame.width
        #expect(caretWidth >= baseWidth)

        topBar.setActiveTabSubTagState(hasSubTags: true, selectedSubTagTitle: "专注", isExpanded: false, animated: false)
        topBar.layoutSubtreeIfNeeded()
        let expandedWidth = topBar.activeTabAnchorFrame.width
        #expect(expandedWidth > caretWidth)

        topBar.setActiveTabSubTagState(hasSubTags: true, selectedSubTagTitle: "休闲放松", isExpanded: false, animated: false)
        topBar.layoutSubtreeIfNeeded()
        let fullRelaxWidth = topBar.activeTabAnchorFrame.width
        let expectedMinTextW = ceil(("休闲放松" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.0, weight: .medium)]).width)
        let expectedMinHomeW = ceil(("首页" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.0, weight: .semibold)]).width)
        #expect(fullRelaxWidth >= expectedMinHomeW + expectedMinTextW + 24)

        topBar.setActiveTabSubTagState(hasSubTags: true, selectedSubTagTitle: nil, isExpanded: false, animated: false)
        topBar.layoutSubtreeIfNeeded()
        #expect(topBar.activeTabAnchorFrame.width <= expandedWidth)

        let host = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 480))
        let expand = BrowseSubTagExpandView(frame: host.bounds)
        host.addSubview(expand)
        let route1 = BrowseRoute(providerID: .youtubeMusic, scope: .catalog(region: "US"), kind: .chip(tabID: "home", browseID: "FEmusic_home", params: "p1", title: "专注"))
        let route2 = BrowseRoute(providerID: .youtubeMusic, scope: .catalog(region: "US"), kind: .chip(tabID: "home", browseID: "FEmusic_home", params: "p2", title: "休闲放松"))
        let chips = [
            BrowseChipModel(id: "c1", title: "专注", route: route1),
            BrowseChipModel(id: "c2", title: "休闲放松", route: route2)
        ]
        expand.configure(tabTitle: "首页", chips: chips, selectedChipID: nil)
        let panelFrame = expand.preferredPanelFrame(in: host.bounds, topY: 46)
        #expect(abs(panelFrame.maxY - (host.bounds.height - 46)) < 0.5)
        expand.setExpanded(true, anchorRect: NSRect(x: 100, y: 10, width: 70, height: 27), topY: 46, animated: false)
        #expect(expand.isExpanded == true)
        #expect(expand.isHidden == false)

        expand.setExpanded(false, anchorRect: NSRect(x: 100, y: 10, width: 70, height: 27), animated: false)
        #expect(expand.isExpanded == false)
        #expect(expand.isHidden == true)

        // Sub-page 3-capsule mode
        topBar.setSubPageMode(true, title: "新曲上线", animated: false)
        #expect(topBar.isSubPageMode == true)
        topBar.setSubPageMode(false, animated: false)
        #expect(topBar.isSubPageMode == false)

        // Full untruncated width for "轻松愉悦" and "排行榜" on standard 396pt bar
        let standardBar = LibraryTopBarView(frame: NSRect(x: 0, y: 0, width: 396, height: 34))
        standardBar.setTabTitles(["首页", "探索", "媒体库"], selectedIndex: 0)
        standardBar.setActiveTabSubTagState(hasSubTags: true, selectedSubTagTitle: "轻松愉悦", isExpanded: false, animated: false)
        standardBar.layoutSubtreeIfNeeded()
        #expect(standardBar.activeTabAnchorFrame.width >= 100)

        standardBar.selectTab(index: 1)
        standardBar.setActiveTabSubTagState(hasSubTags: true, selectedSubTagTitle: "排行榜", isExpanded: false, animated: false)
        standardBar.layoutSubtreeIfNeeded()
        #expect(standardBar.activeTabAnchorFrame.width >= 90)

        // Switching to "媒体库" leaves no trailing empty track gap
        standardBar.selectTab(index: 2)
        standardBar.setActiveTabSubTagState(hasSubTags: true, selectedSubTagTitle: nil, isExpanded: false, animated: false)
        standardBar.layoutSubtreeIfNeeded()
        let tabControlFrame = standardBar.activeTabAnchorFrame
        let rawTotalW = MorphingTabSegmentView(frame: NSRect(x: 0, y: 0, width: 280, height: 27))
        rawTotalW.setTabs(["首页", "探索", "媒体库"], selectedIndex: 2)
        rawTotalW.setSubTagState(hasSubTags: true, selectedTitle: nil, isExpanded: false, animated: false)
        let expectedW = rawTotalW.preferredWidth(maxWidth: 280)
        #expect(expectedW >= tabControlFrame.width)
        #expect(tabControlFrame.width >= 55)

        // Country filter menu button visibility on LibraryContentView
        let contentView = LibraryContentView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        #expect(contentView.isFilterMenuVisible == false)
        contentView.setFilterMenu(title: "日本")
        #expect(contentView.isFilterMenuVisible == true)
        contentView.setFilterMenu(title: nil)
        #expect(contentView.isFilterMenuVisible == false)

        // ChartCountryExpandView morphs to 1/2 content display height
        let countryExpand = ChartCountryExpandView(frame: host.bounds)
        host.addSubview(countryExpand)
        let chartOpts = [
            BrowseFilterOption(id: "ZZ", title: "全球", isSelected: false, route: route1),
            BrowseFilterOption(id: "JP", title: "日本", isSelected: true, route: route2),
            BrowseFilterOption(id: "US", title: "美国", isSelected: false, route: route1)
        ]
        countryExpand.configure(options: chartOpts)
        let contentArea = NSRect(x: 120, y: 0, width: 290, height: 420)
        let expandedRect = countryExpand.preferredExpandedFrame(
            anchorInSelf: NSRect(x: 320, y: 390, width: 76, height: 22),
            contentDisplayRectInSelf: contentArea
        )
        #expect(abs(expandedRect.height - round(contentArea.height * 0.5)) < 1.0)
        countryExpand.setExpanded(
            true,
            anchorInSuperview: NSRect(x: 320, y: 68, width: 76, height: 22),
            contentDisplayRectInSuperview: NSRect(x: 120, y: 60, width: 290, height: 420),
            animated: false
        )
        #expect(countryExpand.isExpanded == true)
        #expect(countryExpand.isHidden == false)
        countryExpand.setExpanded(false, animated: false)
        #expect(countryExpand.isExpanded == false)
        #expect(countryExpand.isHidden == true)
    }

    // MARK: - Helpers

    private func hasNonTransparentPixels(_ image: NSImage, pixelSize: Int) -> Bool {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return false }
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()

        for y in 0..<pixelSize {
            for x in 0..<pixelSize {
                if let px = rep.colorAt(x: x, y: y), px.alphaComponent > 0.1 {
                    return true
                }
            }
        }
        return false
    }
}
