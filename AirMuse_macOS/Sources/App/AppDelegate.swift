import AppKit
import DesignSystem

/// Root application delegate for M.log macOS.
/// Delegates startup, parallel background warm-up, status-bar menu actions, and shutdown to `AppLifecycleCoordinator`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var lifecycleCoordinator: AppLifecycleCoordinator?
    private var statusItem: NSStatusItem?

    private var toggleMiniModeItem: NSMenuItem?

    // Debug submenu items
    private var introRevealItem: NSMenuItem?
    private var introDirectItem: NSMenuItem?
    private var scale10Item: NSMenuItem?
    private var scale12Item: NSMenuItem?
    private var scale15Item: NSMenuItem?
    private var speed10Item: NSMenuItem?
    private var speed12Item: NSMenuItem?
    private var speed15Item: NSMenuItem?
    private var renderOriginalItem: NSMenuItem?
    private var renderEnhancedItem: NSMenuItem?
    private var frostedBarsItem: NSMenuItem?
    private var gesturesItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureApplicationIcon()
        setupStatusItem()

        let coordinator = AppLifecycleCoordinator()
        self.lifecycleCoordinator = coordinator
        coordinator.launch()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        lifecycleCoordinator?.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    private func configureApplicationIcon() {
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let appIcon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = appIcon
        }
    }

    private func setupStatusItem() {
        let appName = BrandLogoRenderer.localizedAppName()
        let isZh = BrandLogoRenderer.isChinesePreferred()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = BrandLogoRenderer.makeMenuBarTemplateImage()
            button.toolTip = appName
        }

        let menu = NSMenu()
        menu.delegate = self

        let showItem = makeMenuItem(
            title: isZh ? "显示\(appName)" : "Show \(appName)",
            action: #selector(activateApp)
        )
        menu.addItem(showItem)

        let miniItem = makeMenuItem(
            title: isZh ? "切换为迷你模式" : "Switch to Mini Mode",
            action: #selector(toggleMiniMode)
        )
        self.toggleMiniModeItem = miniItem
        menu.addItem(miniItem)

        menu.addItem(.separator())

        let debugMenu = NSMenu(title: isZh ? "调试" : "Debug")
        debugMenu.delegate = self

        let introReveal = makeMenuItem(
            title: "启动动画：版本一（播放键亮相后切回歌名）",
            action: #selector(selectIntroReveal)
        )
        let introDirect = makeMenuItem(
            title: "启动动画：版本二（直出交接）",
            action: #selector(selectIntroDirect)
        )
        let introReplay = makeMenuItem(
            title: "重播当前启动动画",
            action: #selector(replayLaunchIntro)
        )
        self.introRevealItem = introReveal
        self.introDirectItem = introDirect
        debugMenu.addItem(introReveal)
        debugMenu.addItem(introDirect)
        debugMenu.addItem(introReplay)

        debugMenu.addItem(.separator())

        let scale10 = makeMenuItem(
            title: "界面缩放：1.0× 原版尺寸 (330×106)",
            action: #selector(selectScale10)
        )
        let scale12 = makeMenuItem(
            title: "界面缩放：1.2× 默认尺寸 (396×127)",
            action: #selector(selectScale12)
        )
        let scale15 = makeMenuItem(
            title: "界面缩放：1.5× 大号尺寸 (495×159)",
            action: #selector(selectScale15)
        )
        self.scale10Item = scale10
        self.scale12Item = scale12
        self.scale15Item = scale15
        debugMenu.addItem(scale10)
        debugMenu.addItem(scale12)
        debugMenu.addItem(scale15)

        debugMenu.addItem(.separator())

        let speed10 = makeMenuItem(
            title: "模式切换总时长：1.0s",
            action: #selector(selectSpeed10)
        )
        let speed12 = makeMenuItem(
            title: "模式切换总时长：1.2s",
            action: #selector(selectSpeed12)
        )
        let speed15 = makeMenuItem(
            title: "模式切换总时长：1.5s",
            action: #selector(selectSpeed15)
        )
        self.speed10Item = speed10
        self.speed12Item = speed12
        self.speed15Item = speed15
        debugMenu.addItem(speed10)
        debugMenu.addItem(speed12)
        debugMenu.addItem(speed15)

        debugMenu.addItem(.separator())

        let renderOriginal = makeMenuItem(
            title: "渲染模式：Original（原版水晶皮肤）",
            action: #selector(selectRenderOriginal)
        )
        let renderEnhanced = makeMenuItem(
            title: "渲染模式：Enhanced（局部 Liquid Glass）",
            action: #selector(selectRenderEnhanced)
        )
        let frostedBars = makeMenuItem(
            title: "玻璃条：磨砂玻璃",
            action: #selector(toggleFrostedBars)
        )
        let gestures = makeMenuItem(
            title: "触控板区域手势",
            action: #selector(toggleTrackpadGestures)
        )
        self.renderOriginalItem = renderOriginal
        self.renderEnhancedItem = renderEnhanced
        self.frostedBarsItem = frostedBars
        self.gesturesItem = gestures
        debugMenu.addItem(renderOriginal)
        debugMenu.addItem(renderEnhanced)
        debugMenu.addItem(frostedBars)
        debugMenu.addItem(gestures)

        let debugParentItem = NSMenuItem(
            title: isZh ? "调试" : "Debug",
            action: nil,
            keyEquivalent: ""
        )
        debugParentItem.submenu = debugMenu
        menu.addItem(debugParentItem)

        menu.addItem(.separator())

        let quitItem = makeMenuItem(
            title: isZh ? "退出\(appName)" : "Quit \(appName)",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
        refreshMenuStates()
    }

    private func makeMenuItem(title: String, action: Selector, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        return item
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshMenuStates()
    }

    private func refreshMenuStates() {
        let isZh = BrandLogoRenderer.isChinesePreferred()
        let isMini = lifecycleCoordinator?.windowStateSnapshot?.formMode == .mini
        if isZh {
            toggleMiniModeItem?.title = isMini ? "切换为普通模式" : "切换为迷你模式"
        } else {
            toggleMiniModeItem?.title = isMini ? "Switch to Normal Mode" : "Switch to Mini Mode"
        }

        let coord = GlassInteractionCoordinator.shared
        introRevealItem?.state = coord.launchIntroStyle == .revealControlsThenIdle ? .on : .off
        introDirectItem?.state = coord.launchIntroStyle == .directCrossfadeToIdle ? .on : .off

        scale10Item?.state = abs(coord.uiScale - OriginalDesignTokens.Scale.original1x) < 0.05 ? .on : .off
        scale12Item?.state = abs(coord.uiScale - OriginalDesignTokens.Scale.compact12x) < 0.05 ? .on : .off
        scale15Item?.state = abs(coord.uiScale - OriginalDesignTokens.Scale.retina15x) < 0.05 ? .on : .off

        speed10Item?.state = abs(coord.modeSequenceTotalDuration - 1.0) < 0.05 ? .on : .off
        speed12Item?.state = abs(coord.modeSequenceTotalDuration - 1.2) < 0.05 ? .on : .off
        speed15Item?.state = abs(coord.modeSequenceTotalDuration - 1.5) < 0.05 ? .on : .off

        renderOriginalItem?.state = coord.renderMode == .original ? .on : .off
        renderEnhancedItem?.state = coord.renderMode == .enhanced ? .on : .off
        frostedBarsItem?.state = coord.useFrostedBarsInNormalMode ? .on : .off
        gesturesItem?.state = coord.enableTrackpadGestures ? .on : .off
    }

    // MARK: - Actions

    @objc private func activateApp() {
        lifecycleCoordinator?.restoreStage()
    }

    @objc private func toggleMiniMode() {
        lifecycleCoordinator?.toggleMiniModeFromStatusBar()
    }

    @objc private func selectIntroReveal() {
        GlassInteractionCoordinator.shared.launchIntroStyle = .revealControlsThenIdle
        lifecycleCoordinator?.replayLaunchIntro()
    }

    @objc private func selectIntroDirect() {
        GlassInteractionCoordinator.shared.launchIntroStyle = .directCrossfadeToIdle
        lifecycleCoordinator?.replayLaunchIntro()
    }

    @objc private func replayLaunchIntro() {
        lifecycleCoordinator?.replayLaunchIntro()
    }

    @objc private func selectScale10() {
        let coord = GlassInteractionCoordinator.shared
        coord.resolutionMode = .original1x
        coord.uiScale = OriginalDesignTokens.Scale.original1x
    }

    @objc private func selectScale12() {
        let coord = GlassInteractionCoordinator.shared
        coord.resolutionMode = .retina4x
        coord.uiScale = OriginalDesignTokens.Scale.compact12x
    }

    @objc private func selectScale15() {
        let coord = GlassInteractionCoordinator.shared
        coord.resolutionMode = .retina4x
        coord.uiScale = OriginalDesignTokens.Scale.retina15x
    }

    @objc private func selectSpeed10() {
        GlassInteractionCoordinator.shared.modeSequenceTotalDuration = 1.0
    }

    @objc private func selectSpeed12() {
        GlassInteractionCoordinator.shared.modeSequenceTotalDuration = 1.2
    }

    @objc private func selectSpeed15() {
        GlassInteractionCoordinator.shared.modeSequenceTotalDuration = 1.5
    }

    @objc private func selectRenderOriginal() {
        GlassInteractionCoordinator.shared.renderMode = .original
    }

    @objc private func selectRenderEnhanced() {
        GlassInteractionCoordinator.shared.renderMode = .enhanced
    }

    @objc private func toggleFrostedBars() {
        GlassInteractionCoordinator.shared.useFrostedBarsInNormalMode.toggle()
    }

    @objc private func toggleTrackpadGestures() {
        GlassInteractionCoordinator.shared.enableTrackpadGestures.toggle()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
