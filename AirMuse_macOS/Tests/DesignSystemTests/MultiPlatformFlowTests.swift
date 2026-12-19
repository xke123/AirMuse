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
