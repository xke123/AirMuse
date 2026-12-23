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

    // 4th Panel (Liquid Glass Visualizer) debug submenu items
    private var visualizerVisibleItem: NSMenuItem?
    private var effectOpticalVUItem: NSMenuItem?
    private var effectMercuryItem: NSMenuItem?
    private var effectDropletsItem: NSMenuItem?
    private var effectLOMLRobotItem: NSMenuItem?
    private var effectStaticCoverItem: NSMenuItem?
    private var robotHeadMotionItems: [(style: VisualizerRobotHeadMotionStyle, item: NSMenuItem)] = []
    private var robotEyeItems: [(style: VisualizerRobotEyeStyle, item: NSMenuItem)] = []
    private var robotArmCountItems: [(count: Int, item: NSMenuItem)] = []
    private var robotIntensityItems: [(percent: Int, item: NSMenuItem)] = []
    private var robotArmWidthItems: [(px: Int, item: NSMenuItem)] = []
    private var robotArmGapItems: [(px: Int, item: NSMenuItem)] = []
    private var robotHeadSizeItems: [(px: Int, item: NSMenuItem)] = []
    private var coverBleedToggleItem: NSMenuItem?
    private var coverOpacityItems: [(percent: Int, item: NSMenuItem)] = []
    private var audioSourceSimItem: NSMenuItem?
    private var audioSourceTapItem: NSMenuItem?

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

        debugMenu.addItem(.separator())

        let visVisible = makeMenuItem(
            title: "声景动效面板（第四面板）",
            action: #selector(toggleVisualizerPanel)
        )
        self.visualizerVisibleItem = visVisible
        debugMenu.addItem(visVisible)

        let effectMenu = NSMenu(title: "Liquid Glass 动效模式")
        effectMenu.delegate = self
        let optVU = makeMenuItem(title: "光学 VU 表（双声道液态浮标）", action: #selector(selectEffectOpticalVU))
        let mercury = makeMenuItem(title: "水银频谱（8段熔融液柱）", action: #selector(selectEffectMercury))
        let droplets = makeMenuItem(title: "三频液滴共振（低/中/高频透镜）", action: #selector(selectEffectDroplets))
        let lomlRobot = makeMenuItem(title: "LOML 机器人频谱（菱形核心 + 机械臂）", action: #selector(selectEffectLOMLRobot))
        let staticCover = makeMenuItem(title: "关闭动效（仅显示连体封面）", action: #selector(selectEffectStaticCover))
        self.effectOpticalVUItem = optVU
        self.effectMercuryItem = mercury
        self.effectDropletsItem = droplets
        self.effectLOMLRobotItem = lomlRobot
        self.effectStaticCoverItem = staticCover
        effectMenu.addItem(optVU)
        effectMenu.addItem(mercury)
        effectMenu.addItem(droplets)
        effectMenu.addItem(lomlRobot)
        effectMenu.addItem(staticCover)
        let effectParent = NSMenuItem(title: "Liquid Glass 动效模式", action: nil, keyEquivalent: "")
        effectParent.submenu = effectMenu
        debugMenu.addItem(effectParent)

        let robotMenu = NSMenu(title: "机器人频谱参数")
        robotMenu.delegate = self

        let motionSubmenu = NSMenu(title: "脑袋律动动画")
        motionSubmenu.delegate = self
        self.robotHeadMotionItems = []
        let motionOptions: [(VisualizerRobotHeadMotionStyle, String, Int)] = [
            (.autoBpm, "自动节奏（按 BPM 切换，默认）", 0),
            (.slowSway, "慢摇舒缓（左右慢晃）", 1),
            (.beatNodPunch, "快歌点头 A：重拍脆点（下沉回弹）", 2),
            (.doubleBounceNod, "快歌点头 B：双拍连点（弹性跳动）", 3),
            (.rockHeadbang, "快歌点头 C：斜角摇滚点（摇头+点头）", 4),
            (.pulseOnly, "纯呼吸脉冲（原地缩放）", 5)
        ]
        for (style, title, tag) in motionOptions {
            let mi = makeMenuItem(title: title, action: #selector(selectRobotHeadMotionStyle(_:)))
            mi.tag = tag
            motionSubmenu.addItem(mi)
            self.robotHeadMotionItems.append((style: style, item: mi))
        }
        let motionParent = NSMenuItem(title: "脑袋律动动画", action: nil, keyEquivalent: "")
        motionParent.submenu = motionSubmenu
        robotMenu.addItem(motionParent)

        let eyeSubmenu = NSMenu(title: "眼睛样式")
        eyeSubmenu.delegate = self
        self.robotEyeItems = []
        let eyeOptions: [(VisualizerRobotEyeStyle, String, Int)] = [
            (.darkGlass, "深色玻璃（默认）", 0),
            (.clearCrystal, "透明晶体", 1),
            (.hidden, "隐藏（原始 Logo）", 2)
        ]
        for (style, title, tag) in eyeOptions {
            let mi = makeMenuItem(title: title, action: #selector(selectRobotEyeStyle(_:)))
            mi.tag = tag
            eyeSubmenu.addItem(mi)
            self.robotEyeItems.append((style: style, item: mi))
        }
        let eyeParent = NSMenuItem(title: "眼睛样式", action: nil, keyEquivalent: "")
        eyeParent.submenu = eyeSubmenu
        robotMenu.addItem(eyeParent)

        let countSubmenu = NSMenu(title: "每侧机械臂")
        countSubmenu.delegate = self
        self.robotArmCountItems = []
        for count in 2...6 {
            let title = count == 5 ? "5 根（默认）" : "\(count) 根"
            let mi = makeMenuItem(title: title, action: #selector(selectRobotArmCount(_:)))
            mi.tag = count
            countSubmenu.addItem(mi)
            self.robotArmCountItems.append((count: count, item: mi))
        }
        let countParent = NSMenuItem(title: "每侧机械臂", action: nil, keyEquivalent: "")
        countParent.submenu = countSubmenu
        robotMenu.addItem(countParent)

        let intensitySubmenu = NSMenu(title: "频谱强度")
        intensitySubmenu.delegate = self
        self.robotIntensityItems = []
        for (percent, label) in [(30, "30%（柔和）"), (55, "55%（适中）"), (80, "80%（较强）"), (100, "100%（默认）")] {
            let mi = makeMenuItem(title: label, action: #selector(selectRobotIntensity(_:)))
            mi.tag = percent
            intensitySubmenu.addItem(mi)
            self.robotIntensityItems.append((percent: percent, item: mi))
        }
        let intensityParent = NSMenuItem(title: "频谱强度", action: nil, keyEquivalent: "")
        intensityParent.submenu = intensitySubmenu
        robotMenu.addItem(intensityParent)

        let widthSubmenu = NSMenu(title: "频谱粗细")
        widthSubmenu.delegate = self
        self.robotArmWidthItems = []
        for (px, label) in [(8, "8 px（细）"), (14, "14 px（适中）"), (22, "22 px（默认）"), (30, "30 px（超粗）")] {
            let mi = makeMenuItem(title: label, action: #selector(selectRobotArmWidth(_:)))
            mi.tag = px
            widthSubmenu.addItem(mi)
            self.robotArmWidthItems.append((px: px, item: mi))
        }
        let widthParent = NSMenuItem(title: "频谱粗细", action: nil, keyEquivalent: "")
        widthParent.submenu = widthSubmenu
        robotMenu.addItem(widthParent)

        let gapSubmenu = NSMenu(title: "机械臂间距")
        gapSubmenu.delegate = self
        self.robotArmGapItems = []
        for (px, label) in [(8, "8 px（紧凑）"), (16, "16 px（适中）"), (24, "24 px（默认）"), (32, "32 px（宽敞）")] {
            let mi = makeMenuItem(title: label, action: #selector(selectRobotArmGap(_:)))
            mi.tag = px
            gapSubmenu.addItem(mi)
            self.robotArmGapItems.append((px: px, item: mi))
        }
        let gapParent = NSMenuItem(title: "机械臂间距", action: nil, keyEquivalent: "")
        gapParent.submenu = gapSubmenu
        robotMenu.addItem(gapParent)

        let headSubmenu = NSMenu(title: "脑袋大小")
        headSubmenu.delegate = self
        self.robotHeadSizeItems = []
        for (px, label) in [(56, "56 px（小）"), (84, "84 px（适中）"), (104, "104 px（默认）"), (120, "120 px（超大）")] {
            let mi = makeMenuItem(title: label, action: #selector(selectRobotHeadSize(_:)))
            mi.tag = px
            headSubmenu.addItem(mi)
            self.robotHeadSizeItems.append((px: px, item: mi))
        }
        let headParent = NSMenuItem(title: "脑袋大小", action: nil, keyEquivalent: "")
        headParent.submenu = headSubmenu
        robotMenu.addItem(headParent)

        let robotParent = NSMenuItem(title: "机器人频谱参数", action: nil, keyEquivalent: "")
        robotParent.submenu = robotMenu
        debugMenu.addItem(robotParent)

        let coverMenu = NSMenu(title: "连体专辑封面透出")
        coverMenu.delegate = self
        let coverBleed = makeMenuItem(title: "启用跨面板连体封面", action: #selector(toggleCoverBleed))
        self.coverBleedToggleItem = coverBleed
        coverMenu.addItem(coverBleed)
        coverMenu.addItem(.separator())
        self.coverOpacityItems = []
        for percent in stride(from: 0, through: 50, by: 5) {
            let title: String
            if percent == 0 {
                title = "透出度：0%（关闭）"
            } else if percent == 35 {
                title = "透出度：35%（默认）"
            } else {
                title = "透出度：\(percent)%"
            }
            let opItem = makeMenuItem(title: title, action: #selector(selectCoverOpacity(_:)))
            opItem.tag = percent
            coverMenu.addItem(opItem)
            self.coverOpacityItems.append((percent: percent, item: opItem))
        }
        let coverParent = NSMenuItem(title: "连体专辑封面透出", action: nil, keyEquivalent: "")
        coverParent.submenu = coverMenu
        debugMenu.addItem(coverParent)

        let audioMenu = NSMenu(title: "动效音频驱动源")
        audioMenu.delegate = self
        let simAudio = makeMenuItem(title: "模拟节拍驱动（无需权限调试）", action: #selector(selectAudioSourceSim))
        let tapAudio = makeMenuItem(title: "真实音频采集（Core Audio Process Tap）", action: #selector(selectAudioSourceTap))
        self.audioSourceSimItem = simAudio
        self.audioSourceTapItem = tapAudio
        audioMenu.addItem(simAudio)
        audioMenu.addItem(tapAudio)
        let audioParent = NSMenuItem(title: "动效音频驱动源", action: nil, keyEquivalent: "")
        audioParent.submenu = audioMenu
        debugMenu.addItem(audioParent)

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

        let visVisible = lifecycleCoordinator?.windowStateSnapshot?.isVisualizerVisible ?? coord.isVisualizerPanelVisible
        visualizerVisibleItem?.state = visVisible ? .on : .off

        effectOpticalVUItem?.state = coord.visualizerEffectMode == .opticalVU ? .on : .off
        effectMercuryItem?.state = coord.visualizerEffectMode == .mercurySpectrum ? .on : .off
        effectDropletsItem?.state = coord.visualizerEffectMode == .triBandDroplets ? .on : .off
        effectLOMLRobotItem?.state = coord.visualizerEffectMode == .lomlRobot ? .on : .off
        effectStaticCoverItem?.state = coord.visualizerEffectMode == .staticCover ? .on : .off

        for entry in robotHeadMotionItems {
            entry.item.state = coord.visualizerRobotHeadMotionStyle == entry.style ? .on : .off
        }
        for entry in robotEyeItems {
            entry.item.state = coord.visualizerRobotEyeStyle == entry.style ? .on : .off
        }
        for entry in robotArmCountItems {
            entry.item.state = coord.visualizerRobotArmCountPerSide == entry.count ? .on : .off
        }
        for entry in robotIntensityItems {
            let target = CGFloat(entry.percent) / 100.0
            entry.item.state = abs(coord.visualizerRobotIntensity - target) < 0.05 ? .on : .off
        }
        for entry in robotArmWidthItems {
            entry.item.state = abs(coord.visualizerRobotArmWidth - CGFloat(entry.px)) < 2.0 ? .on : .off
        }
        for entry in robotArmGapItems {
            entry.item.state = abs(coord.visualizerRobotArmGap - CGFloat(entry.px)) < 2.0 ? .on : .off
        }
        for entry in robotHeadSizeItems {
            entry.item.state = abs(coord.visualizerRobotHeadSize - CGFloat(entry.px)) < 4.0 ? .on : .off
        }

        coverBleedToggleItem?.state = coord.visualizerCoverBleedEnabled ? .on : .off
        for entry in coverOpacityItems {
            let target = CGFloat(entry.percent) / 100.0
            entry.item.state = abs(coord.visualizerCoverOpacity - target) < 0.025 ? .on : .off
        }

        audioSourceSimItem?.state = coord.visualizerAudioSourceMode == .simulatedBeat ? .on : .off
        audioSourceTapItem?.state = coord.visualizerAudioSourceMode == .coreAudioTap ? .on : .off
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

    @objc private func toggleVisualizerPanel() {
        lifecycleCoordinator?.toggleVisualizer()
    }

    @objc private func selectEffectOpticalVU() {
        GlassInteractionCoordinator.shared.visualizerEffectMode = .opticalVU
    }

    @objc private func selectEffectMercury() {
        GlassInteractionCoordinator.shared.visualizerEffectMode = .mercurySpectrum
    }

    @objc private func selectEffectDroplets() {
        GlassInteractionCoordinator.shared.visualizerEffectMode = .triBandDroplets
    }

    @objc private func selectEffectLOMLRobot() {
        GlassInteractionCoordinator.shared.visualizerEffectMode = .lomlRobot
    }

    @objc private func selectEffectStaticCover() {
        GlassInteractionCoordinator.shared.visualizerEffectMode = .staticCover
    }

    @objc private func selectRobotHeadMotionStyle(_ sender: NSMenuItem) {
        switch sender.tag {
        case 1: GlassInteractionCoordinator.shared.visualizerRobotHeadMotionStyle = .slowSway
        case 2: GlassInteractionCoordinator.shared.visualizerRobotHeadMotionStyle = .beatNodPunch
        case 3: GlassInteractionCoordinator.shared.visualizerRobotHeadMotionStyle = .doubleBounceNod
        case 4: GlassInteractionCoordinator.shared.visualizerRobotHeadMotionStyle = .rockHeadbang
        case 5: GlassInteractionCoordinator.shared.visualizerRobotHeadMotionStyle = .pulseOnly
        default: GlassInteractionCoordinator.shared.visualizerRobotHeadMotionStyle = .autoBpm
        }
    }

    @objc private func selectRobotEyeStyle(_ sender: NSMenuItem) {
        switch sender.tag {
        case 1: GlassInteractionCoordinator.shared.visualizerRobotEyeStyle = .clearCrystal
        case 2: GlassInteractionCoordinator.shared.visualizerRobotEyeStyle = .hidden
        default: GlassInteractionCoordinator.shared.visualizerRobotEyeStyle = .darkGlass
        }
    }

    @objc private func selectRobotArmCount(_ sender: NSMenuItem) {
        GlassInteractionCoordinator.shared.visualizerRobotArmCountPerSide = sender.tag
    }

    @objc private func selectRobotIntensity(_ sender: NSMenuItem) {
        GlassInteractionCoordinator.shared.visualizerRobotIntensity = CGFloat(sender.tag) / 100.0
    }

    @objc private func selectRobotArmWidth(_ sender: NSMenuItem) {
        GlassInteractionCoordinator.shared.visualizerRobotArmWidth = CGFloat(sender.tag)
    }

    @objc private func selectRobotArmGap(_ sender: NSMenuItem) {
        GlassInteractionCoordinator.shared.visualizerRobotArmGap = CGFloat(sender.tag)
    }

    @objc private func selectRobotHeadSize(_ sender: NSMenuItem) {
        GlassInteractionCoordinator.shared.visualizerRobotHeadSize = CGFloat(sender.tag)
    }

    @objc private func toggleCoverBleed() {
        GlassInteractionCoordinator.shared.visualizerCoverBleedEnabled.toggle()
    }

    @objc private func selectCoverOpacity(_ sender: NSMenuItem) {
        GlassInteractionCoordinator.shared.visualizerCoverOpacity = CGFloat(sender.tag) / 100.0
    }

    @objc private func selectAudioSourceSim() {
        GlassInteractionCoordinator.shared.visualizerAudioSourceMode = .simulatedBeat
    }

    @objc private func selectAudioSourceTap() {
        GlassInteractionCoordinator.shared.visualizerAudioSourceMode = .coreAudioTap
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
