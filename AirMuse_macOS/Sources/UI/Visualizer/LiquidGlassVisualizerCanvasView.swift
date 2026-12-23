import AppKit
import QuartzCore
import DesignSystem

// MARK: - LiquidGlassVisualizerCanvasView

/// Non-flipped Liquid Glass visualizer canvas powered by a single `NSGlassEffectContainerView`
/// and a pre-allocated pool of reusable `NSGlassEffectView` elements (zero per-frame view creation).
///
/// Supports 4 Liquid Glass dynamic modes + static cover mode, with idle-zero-wakeup and
/// automatic fallback for `Original` skin or Reduce Transparency / Reduce Motion accessibility modes.
@MainActor
public final class LiquidGlassVisualizerCanvasView: NSView {

    private static let poolSize = 12

    private let robotAuraLayer = CAGradientLayer()
    private let glassContainer = NSGlassEffectContainerView(frame: .zero)
    private let robotHeadGlassView = NSGlassEffectView(frame: .zero)
    private let robotHeadView = LOMLRobotHeadView(frame: .zero)
    private var glassPool: [NSGlassEffectView] = []
    private var fallbackLayerPool: [CALayer] = []
    private let reticleLayer = CAShapeLayer()
    private let leftChannelLabel = CATextLayer()
    private let rightChannelLabel = CATextLayer()
    private let statusBadgeLabel = CATextLayer()

    private let simulatedSource = SimulatedBeatAudioSource()
    private let tapSource = CoreAudioTapSpectrumSource()
    private var isPlaying: Bool = false
    private var driverSubID: UUID?
    private var elapsedTime: Double = 0

    // Smoothed physics state (critically-damped exponential smoothing + peak hold)
    private var smoothLeft: CGFloat = 0
    private var smoothRight: CGFloat = 0
    private var peakLeft: CGFloat = 0
    private var peakRight: CGFloat = 0
    private var smoothBands: [CGFloat] = Array(repeating: 0, count: 8)
    private var smoothBass: CGFloat = 0
    private var smoothMid: CGFloat = 0
    private var smoothTreble: CGFloat = 0
    private var ambientTintColor: NSColor?

    // LOML Robot mode animation & BPM tracking state
    private var robotDeployed: CGFloat = 0
    private var robotPulse: CGFloat = 0
    private var prevSmoothBass: CGFloat = 0
    private var robotHeadOffsetX: CGFloat = 0
    private var robotHeadBobY: CGFloat = 0
    private var robotHeadTiltDeg: CGFloat = 0
    private var robotNodEyeY: CGFloat = 0
    private var robotClock: Double = 0
    private var robotBlink: CGFloat = 1.0
    private var robotEyeOpacity: CGFloat = 1.0
    private var robotGeomWidth: CGFloat = 22.0
    private var robotGeomGap: CGFloat = 24.0
    private var robotGeomSize: CGFloat = 104.0
    private var robotArmHeights: [CGFloat] = Array(repeating: 0, count: 12)
    private var robotGazeX: CGFloat = 0
    private var robotGazeY: CGFloat = 0
    private var robotGazeTargetX: CGFloat = 0
    private var robotGazeTargetY: CGFloat = 0
    private var robotMouseInsideApp: Bool = false
    private var mouseMonitor: Any?
    private var gazeTrackingArea: NSTrackingArea?

    // Real-time beat & BPM estimator
    private var beatEnergyAvg: CGFloat = 0.08
    private var lastBeatTime: Double = -10.0
    private var beatIntervals: [Double] = []
    private var estimatedBPM: Double = 104.0
    private var beatPhase: Double = 0.0
    private var swayPhase: Double = 0.0
    private var beatCount: Int = 0
    private var beatHitImpulse: CGFloat = 0.0

    public override var isFlipped: Bool { false }
    public override var mouseDownCanMoveWindow: Bool { false }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayersAndPool()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayersAndPool()
    }

    isolated deinit {
        stopDriver()
        tapSource.stop()
        if let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
        }
        NotificationCenter.default.removeObserver(self)
    }

    private func setupLayersAndPool() {
        wantsLayer = true
        layer?.masksToBounds = true

        // Soft neutral white aura behind the colorless LOML robot head & arms
        robotAuraLayer.type = .radial
        robotAuraLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        robotAuraLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        robotAuraLayer.locations = [0.0, 0.55, 1.0]
        robotAuraLayer.isHidden = true
        layer?.addSublayer(robotAuraLayer)

        // Subtle etched reticle layer (visible in Optical VU mode)
        reticleLayer.fillColor = nil
        reticleLayer.strokeColor = NSColor(white: 1.0, alpha: 0.16).cgColor
        reticleLayer.lineWidth = 0.75
        reticleLayer.isHidden = true
        layer?.addSublayer(reticleLayer)

        configureMicroLabel(leftChannelLabel, text: "L")
        configureMicroLabel(rightChannelLabel, text: "R")
        configureMicroLabel(statusBadgeLabel, text: "")
        statusBadgeLabel.alignmentMode = .right
        layer?.addSublayer(leftChannelLabel)
        layer?.addSublayer(rightChannelLabel)
        layer?.addSublayer(statusBadgeLabel)

        // Fallback CALayer pool for Original skin / Reduce Transparency
        for _ in 0..<Self.poolSize {
            let l = CALayer()
            l.backgroundColor = NSColor(white: 1.0, alpha: 0.14).cgColor
            l.borderColor = NSColor(white: 1.0, alpha: 0.34).cgColor
            l.borderWidth = 0.75
            l.isHidden = true
            layer?.addSublayer(l)
            fallbackLayerPool.append(l)
        }

        // Native macOS 26 Liquid Glass container + reusable NSGlassEffectView pool
        glassContainer.spacing = 6.0
        addSubview(glassContainer)

        for _ in 0..<Self.poolSize {
            let v = NSGlassEffectView(frame: .zero)
            v.style = .clear
            v.isHidden = true
            glassContainer.addSubview(v)
            glassPool.append(v)
        }

        // Native macOS 26 Liquid Glass rounded-square head rotated 45° into the LOML diamond (colorless)
        robotHeadGlassView.style = .clear
        robotHeadGlassView.tintColor = nil
        robotHeadGlassView.isHidden = true
        addSubview(robotHeadGlassView)

        robotHeadView.isHidden = true
        addSubview(robotHeadView)

        let initCoord = GlassInteractionCoordinator.shared
        robotGeomWidth = initCoord.visualizerRobotArmWidth
        robotGeomGap = initCoord.visualizerRobotArmGap
        robotGeomSize = initCoord.visualizerRobotHeadSize
        robotEyeOpacity = initCoord.visualizerRobotEyeStyle == .hidden ? 0.0 : 1.0

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleConfigChange),
            name: GlassInteractionCoordinator.modeDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleConfigChange),
            name: MotionAccessibility.preferencesDidChangeNotification,
            object: nil
        )

        tapSource.onStatusChanged = { [weak self] _ in
            self?.updateStatusBadge()
        }

        mouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .mouseEntered, .mouseExited]
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleAppMouseActivity()
            }
            return event
        }

        refreshAppearanceAndDriver()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = gazeTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        gazeTrackingArea = area
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        handleAppMouseActivity()
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        handleAppMouseActivity()
    }

    private func handleAppMouseActivity() {
        let coord = GlassInteractionCoordinator.shared
        guard coord.visualizerEffectMode == .lomlRobot,
              !isHidden,
              window != nil,
              !MotionCoordinator.shared.isReduceMotionEnabled else { return }

        updateRobotMouseGazeTarget()
        if abs(robotGazeTargetX - robotGazeX) > 0.2 || abs(robotGazeTargetY - robotGazeY) > 0.2 {
            startDriverIfNeeded()
        }
    }

    private func updateRobotMouseGazeTarget() {
        guard let win = window, bounds.width > 12, bounds.height > 12 else {
            robotMouseInsideApp = false
            robotGazeTargetX = 0
            robotGazeTargetY = 0
            return
        }
        let screenPt = NSEvent.mouseLocation
        let insideApp = NSApp.windows.contains { w in
            w.isVisible && !w.isMiniaturized && w.alphaValue > 0.01 && w.frame.contains(screenPt)
        }
        robotMouseInsideApp = insideApp
        if insideApp {
            let winPt = win.convertPoint(fromScreen: screenPt)
            let localPt = convert(winPt, from: nil)
            let dx = localPt.x - (bounds.midX + robotHeadOffsetX)
            let dy = localPt.y - (bounds.midY + robotHeadBobY)
            robotGazeTargetX = 24.0 * tanh(dx / 150.0)
            robotGazeTargetY = 20.0 * tanh(dy / 110.0)
        } else {
            robotGazeTargetX = 0
            robotGazeTargetY = 0
        }
    }

    private func configureMicroLabel(_ label: CATextLayer, text: String) {
        label.string = text
        label.font = NSFont.monospacedSystemFont(ofSize: 9.0, weight: .semibold)
        label.fontSize = 9.0
        label.foregroundColor = NSColor(white: 1.0, alpha: 0.42).cgColor
        label.alignmentMode = .left
        label.isHidden = true
    }

    public func setPlaying(_ playing: Bool) {
        guard isPlaying != playing else { return }
        isPlaying = playing
        simulatedSource.setPlaying(playing)
        if !playing {
            tapSource.stop()
        } else {
            beatIntervals.removeAll()
            lastBeatTime = robotClock - 0.6
        }
        refreshAppearanceAndDriver()
    }

    public func updateAmbientTintColor(_ color: NSColor?) {
        ambientTintColor = color
        applyCurrentFrameToViews()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshAppearanceAndDriver()
    }

    public override func viewDidHide() {
        super.viewDidHide()
        stopDriver()
        tapSource.stop()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        refreshAppearanceAndDriver()
    }

    public override func layout() {
        super.layout()
        glassContainer.frame = bounds
        robotHeadView.frame = bounds
        updateStaticReticleGeometry()
        applyCurrentFrameToViews()
    }

    @objc private func handleConfigChange() {
        let coord = GlassInteractionCoordinator.shared
        if coord.visualizerAudioSourceMode == .coreAudioTap {
            tapSource.resetAvailability()
        }
        if !isPlaying {
            robotGeomWidth = coord.visualizerRobotArmWidth
            robotGeomGap = coord.visualizerRobotArmGap
            robotGeomSize = coord.visualizerRobotHeadSize
            robotEyeOpacity = coord.visualizerRobotEyeStyle == .hidden ? 0.0 : 1.0
        }
        refreshAppearanceAndDriver()
    }

    public func refreshAppearanceAndDriver() {
        let coord = GlassInteractionCoordinator.shared
        let s = coord.uiScale
        let mode = coord.visualizerEffectMode
        let reduceMotion = MotionCoordinator.shared.isReduceMotionEnabled

        switch mode {
        case .opticalVU:
            glassContainer.spacing = 7.0 * s
        case .mercurySpectrum:
            glassContainer.spacing = 4.0 * s
        case .triBandDroplets:
            glassContainer.spacing = 12.0 * s
        case .lomlRobot:
            glassContainer.spacing = 0.0
        case .staticCover:
            glassContainer.spacing = 6.0 * s
        }

        let canAnimate = !isHidden
            && window != nil
            && mode != .staticCover
            && !reduceMotion
            && (isPlaying || hasResidualEnergy())

        let wantsTap = coord.visualizerAudioSourceMode == .coreAudioTap
            && isPlaying
            && !isHidden
            && window != nil
            && mode != .staticCover
            && !reduceMotion

        if wantsTap {
            tapSource.setPlaying(true)
        } else {
            tapSource.stop()
        }

        updateStatusBadge()

        updateStaticReticleGeometry()

        if canAnimate {
            startDriverIfNeeded()
        } else {
            stopDriver()
            if mode == .staticCover || reduceMotion {
                applyStaticRestPose()
            } else {
                applyCurrentFrameToViews()
            }
        }
    }

    private func updateStatusBadge() {
        let coord = GlassInteractionCoordinator.shared
        let showBadge = coord.visualizerAudioSourceMode == .coreAudioTap
            && tapSource.status == .unavailable
            && coord.visualizerEffectMode != .staticCover
        if showBadge {
            statusBadgeLabel.string = "需音频权限"
            statusBadgeLabel.isHidden = false
        } else {
            statusBadgeLabel.isHidden = true
        }
    }

    private func hasResidualEnergy() -> Bool {
        if smoothLeft > 0.005 || smoothRight > 0.005 || peakLeft > 0.005 || peakRight > 0.005 {
            return true
        }
        if GlassInteractionCoordinator.shared.visualizerEffectMode == .lomlRobot {
            if robotDeployed > 0.005
                || robotPulse > 0.002
                || abs(robotHeadOffsetX) > 0.08
                || abs(robotHeadBobY) > 0.08
                || abs(robotHeadTiltDeg) > 0.05
                || abs(robotNodEyeY) > 0.15
                || abs(robotGazeTargetX - robotGazeX) > 0.15
                || abs(robotGazeTargetY - robotGazeY) > 0.15 {
                return true
            }
        }
        return smoothBands.contains { $0 > 0.005 }
    }

    private func startDriverIfNeeded() {
        guard driverSubID == nil else { return }
        driverSubID = MotionCoordinator.shared.displayDriver.start { [weak self] dt, _ in
            guard let self else { return false }
            let coord = GlassInteractionCoordinator.shared
            guard !self.isHidden,
                  self.window != nil,
                  coord.visualizerEffectMode != .staticCover,
                  !MotionCoordinator.shared.isReduceMotionEnabled else {
                self.driverSubID = nil
                return false
            }

            self.stepSimulation(dt: dt)
            self.applyCurrentFrameToViews()

            if !self.isPlaying && !self.hasResidualEnergy() {
                self.driverSubID = nil
                return false
            }
            return true
        }
    }

    private func stopDriver() {
        if let id = driverSubID {
            MotionCoordinator.shared.displayDriver.stop(id: id)
            driverSubID = nil
        }
    }

    private func stepSimulation(dt: TimeInterval) {
        let clampedDt = min(max(dt, 0.001), 0.05)
        elapsedTime += clampedDt
        let coord = GlassInteractionCoordinator.shared
        let frame: AudioSpectrumFrame
        if coord.visualizerAudioSourceMode == .coreAudioTap {
            if tapSource.status == .unavailable && isPlaying {
                frame = simulatedSource.sample(dt: clampedDt)
            } else {
                frame = tapSource.sample(dt: clampedDt)
            }
        } else {
            frame = simulatedSource.sample(dt: clampedDt)
        }

        let attack = CGFloat(min(1.0, clampedDt * 18.0))
        let release = CGFloat(min(1.0, clampedDt * 6.5))

        let tL = CGFloat(frame.leftLevel)
        let tR = CGFloat(frame.rightLevel)
        smoothLeft += (tL - smoothLeft) * (tL > smoothLeft ? attack : release)
        smoothRight += (tR - smoothRight) * (tR > smoothRight ? attack : release)

        let peakDecay = CGFloat(clampedDt * 0.42)
        peakLeft = max(smoothLeft, max(0, peakLeft - peakDecay))
        peakRight = max(smoothRight, max(0, peakRight - peakDecay))

        for i in 0..<8 {
            let target = i < frame.bands.count ? CGFloat(frame.bands[i]) : 0
            let k = target > smoothBands[i] ? attack : release
            smoothBands[i] += (target - smoothBands[i]) * k
        }

        let tBass = CGFloat(frame.bass)
        let tMid = CGFloat(frame.mid)
        let tTreble = CGFloat(frame.treble)
        smoothBass += (tBass - smoothBass) * (tBass > smoothBass ? attack : release)
        smoothMid += (tMid - smoothMid) * (tMid > smoothMid ? attack : release)
        smoothTreble += (tTreble - smoothTreble) * (tTreble > smoothTreble ? attack : release)

        if coord.visualizerEffectMode == .lomlRobot {
            stepRobotPhysics(dt: clampedDt, coord: coord)
        }
    }

    private func stepRobotPhysics(dt: TimeInterval, coord: GlassInteractionCoordinator) {
        let dtCG = CGFloat(dt)
        let smooth = 1.0 - exp(-dtCG * 10.0)
        let pulseAttack = 1.0 - exp(-dtCG * 22.0)
        let pulseRelease = 1.0 - exp(-dtCG * 9.5)
        let gazeSmooth = 1.0 - exp(-dtCG * 16.0)
        let intensity = coord.visualizerRobotIntensity
        let s = coord.uiScale

        let targetDeploy: CGFloat = isPlaying ? CGFloat(coord.visualizerRobotArmCountPerSide - 1) : 0.0
        let diff = targetDeploy - robotDeployed
        if abs(diff) > 0.0001 {
            let step = min(abs(diff), dtCG * 3.1)
            robotDeployed += (diff > 0 ? step : -step)
        } else {
            robotDeployed = targetDeploy
        }

        robotClock += dt
        let bassKick = max(0.0, smoothBass - prevSmoothBass)
        prevSmoothBass = smoothBass

        // 1. Real-time beat onset & BPM estimator
        let rhythmEnergy = smoothBass * 0.72 + smoothMid * 0.28
        let avgSmooth = 1.0 - exp(-dtCG * 1.6)
        beatEnergyAvg += (rhythmEnergy - beatEnergyAvg) * avgSmooth

        if isPlaying {
            let minInterval = 0.28
            let elapsedSinceBeat = robotClock - lastBeatTime
            if elapsedSinceBeat >= minInterval
                && rhythmEnergy > max(0.16, beatEnergyAvg * 1.22)
                && bassKick > 0.024 {
                lastBeatTime = robotClock
                beatCount += 1
                beatHitImpulse = min(1.0, 0.62 + rhythmEnergy * 0.45 + bassKick * 1.8)

                if elapsedSinceBeat >= 0.30 && elapsedSinceBeat <= 1.15 {
                    beatIntervals.append(elapsedSinceBeat)
                    if beatIntervals.count > 8 {
                        beatIntervals.removeFirst()
                    }
                    if beatIntervals.count >= 3 {
                        let sorted = beatIntervals.sorted()
                        let median = sorted[sorted.count / 2]
                        var bpm = 60.0 / max(0.25, median)
                        while bpm < 65.0 { bpm *= 2.0 }
                        while bpm > 168.0 { bpm *= 0.5 }
                        estimatedBPM += (bpm - estimatedBPM) * 0.22
                    }
                }
                // Gently phase-lock continuous beat oscillator to detected beat
                if beatPhase > 0.5 {
                    beatPhase = (beatPhase + (1.0 - beatPhase) * 0.45).truncatingRemainder(dividingBy: 1.0)
                } else {
                    beatPhase *= 0.55
                }
            }
            let beatsPerSec = estimatedBPM / 60.0
            beatPhase = (beatPhase + dt * beatsPerSec).truncatingRemainder(dividingBy: 1.0)
            swayPhase = (swayPhase + dt * beatsPerSec * 0.5).truncatingRemainder(dividingBy: 1.0)
        }
        beatHitImpulse *= exp(-dtCG * 7.8)

        // 2. Beat scale pulse
        let targetPulse: CGFloat = isPlaying
            ? min(0.22, (smoothBass * 0.12 + bassKick * 0.42 + beatHitImpulse * 0.06 + smoothMid * 0.03) * intensity)
            : 0.0
        let pulseRate = targetPulse > robotPulse ? pulseAttack : pulseRelease
        robotPulse += (targetPulse - robotPulse) * pulseRate

        // 3. BPM & preset-driven head choreography (offsetX, bobY, tiltDeg, nodEyeY)
        var targetOffsetX: CGFloat = 0.0
        var targetBobY: CGFloat = 0.0
        var targetTiltDeg: CGFloat = 0.0
        var targetNodEyeY: CGFloat = 0.0

        if isPlaying {
            let energyDrive = min(1.15, max(0.35, 0.38 + rhythmEnergy * 0.95)) * intensity
            let swayAngle = CGFloat(swayPhase * 2.0 * .pi)
            let beatAngle = CGFloat(beatPhase * 2.0 * .pi)

            // Component A: Slow tempo gentle pendulum sway
            let slowTilt = sin(swayAngle) * 11.5 * energyDrive
            let slowOffsetX = sin(swayAngle) * 5.2 * s * energyDrive
            let slowBobY = cos(swayAngle * 2.0) * 2.8 * s * energyDrive
            let slowEyeY = cos(swayAngle * 2.0) * 3.5 * energyDrive

            // Component B: Fast nod A — punchy downward kick drop + elastic rebound
            let punchCurve = sin(beatAngle)
            let punchDrop = -(beatHitImpulse * 9.5 + max(0.0, -punchCurve) * 3.2) * s * energyDrive
            let punchRebound = max(0.0, punchCurve) * 2.8 * s * energyDrive
            let punchBobY = punchDrop + punchRebound
            let punchTilt = (smoothRight - smoothLeft) * 4.5 * intensity
            let punchEyeY = -(beatHitImpulse * 16.0 + max(0.0, -punchCurve) * 5.0) * energyDrive

            // Component C: Fast nod B — upbeat double-bounce nod (on-beat + half-beat)
            let primaryDip = pow(max(0.0, cos(beatAngle)), 2.0)
            let halfDip = pow(max(0.0, cos(beatAngle - .pi)), 3.0)
            let doubleBobY = (-(primaryDip * 8.2 + halfDip * 4.6 + beatHitImpulse * 3.5) + 3.2) * s * energyDrive
            let doubleTilt = sin(swayAngle) * 3.8 * energyDrive
            let doubleEyeY = -(primaryDip * 13.0 + halfDip * 7.0) * energyDrive

            // Component D: Fast nod C — alternating diagonal rock headbang (left nod / right nod)
            let altSign: CGFloat = (beatCount % 2 == 0) ? 1.0 : -1.0
            let rockBobY = (-(beatHitImpulse * 8.8 + pow(max(0.0, cos(beatAngle)), 2.0) * 3.5) + 2.6) * s * energyDrive
            let rockTilt = (altSign * (4.5 + beatHitImpulse * 6.5) + sin(swayAngle) * 3.5) * energyDrive
            let rockOffsetX = altSign * (2.4 + beatHitImpulse * 2.8) * s * energyDrive
            let rockEyeY = -(beatHitImpulse * 14.0 + 3.0) * energyDrive

            switch coord.visualizerRobotHeadMotionStyle {
            case .autoBpm:
                // Smoothly crossfade: <=92 BPM -> slow sway, >=120 BPM -> fast nod (and rock accent at >=128 BPM)
                let fastMix = CGFloat(min(1.0, max(0.0, (estimatedBPM - 92.0) / 28.0)))
                let rockMix = CGFloat(min(1.0, max(0.0, (estimatedBPM - 126.0) / 22.0))) * 0.65
                let fastBob = punchBobY * (1.0 - rockMix) + rockBobY * rockMix
                let fastTilt = punchTilt * (1.0 - rockMix) + rockTilt * rockMix
                let fastOffX = rockOffsetX * rockMix
                let fastEye = punchEyeY * (1.0 - rockMix) + rockEyeY * rockMix

                targetOffsetX = slowOffsetX * (1.0 - fastMix) + fastOffX * fastMix
                targetBobY = slowBobY * (1.0 - fastMix) + fastBob * fastMix
                targetTiltDeg = slowTilt * (1.0 - fastMix) + fastTilt * fastMix
                targetNodEyeY = slowEyeY * (1.0 - fastMix) + fastEye * fastMix

            case .slowSway:
                targetOffsetX = slowOffsetX
                targetBobY = slowBobY
                targetTiltDeg = slowTilt
                targetNodEyeY = slowEyeY

            case .beatNodPunch:
                targetOffsetX = 0.0
                targetBobY = punchBobY
                targetTiltDeg = punchTilt
                targetNodEyeY = punchEyeY

            case .doubleBounceNod:
                targetOffsetX = 0.0
                targetBobY = doubleBobY
                targetTiltDeg = doubleTilt
                targetNodEyeY = doubleEyeY

            case .rockHeadbang:
                targetOffsetX = rockOffsetX
                targetBobY = rockBobY
                targetTiltDeg = rockTilt
                targetNodEyeY = rockEyeY

            case .pulseOnly:
                targetOffsetX = 0.0
                targetBobY = 0.0
                targetTiltDeg = 0.0
                targetNodEyeY = 0.0
            }
        }

        let posSmooth = 1.0 - exp(-dtCG * 14.0)
        let tiltSmooth = 1.0 - exp(-dtCG * 11.0)
        robotHeadOffsetX += (max(-10.0 * s, min(10.0 * s, targetOffsetX)) - robotHeadOffsetX) * posSmooth
        robotHeadBobY += (max(-12.0 * s, min(10.0 * s, targetBobY)) - robotHeadBobY) * posSmooth
        robotHeadTiltDeg += (max(-15.0, min(15.0, targetTiltDeg)) - robotHeadTiltDeg) * tiltSmooth
        robotNodEyeY += (max(-20.0, min(12.0, targetNodEyeY)) - robotNodEyeY) * posSmooth

        robotGeomWidth += (coord.visualizerRobotArmWidth - robotGeomWidth) * smooth
        robotGeomGap += (coord.visualizerRobotArmGap - robotGeomGap) * smooth
        robotGeomSize += (coord.visualizerRobotHeadSize - robotGeomSize) * smooth

        updateRobotMouseGazeTarget()
        let desiredGazeX: CGFloat
        let desiredGazeY: CGFloat
        if robotMouseInsideApp {
            desiredGazeX = robotGazeTargetX
            desiredGazeY = robotGazeTargetY
        } else if isPlaying {
            let shape = min(1.0, max(0.0, robotDeployed))
            let expand = shape * shape * (3.0 - 2.0 * shape)
            desiredGazeX = CGFloat(5.0 * sin(elapsedTime * 1.25)) * expand
            desiredGazeY = 0.0
        } else {
            desiredGazeX = 0.0
            desiredGazeY = 0.0
        }
        robotGazeX += (desiredGazeX - robotGazeX) * gazeSmooth
        robotGazeY += (desiredGazeY - robotGazeY) * gazeSmooth

        let blinkCycle = (robotClock + 1.4).truncatingRemainder(dividingBy: 4.8)
        let blinkDelta = (blinkCycle - 0.15) / 0.075
        let blinkTarget = CGFloat(1.0 - 0.94 * exp(-(blinkDelta * blinkDelta)))
        let blinkSmooth = 1.0 - exp(-dtCG * 32.0)
        robotBlink += (blinkTarget - robotBlink) * blinkSmooth

        let targetEyeOpacity: CGFloat = coord.visualizerRobotEyeStyle == .hidden ? 0.0 : 1.0
        robotEyeOpacity += (targetEyeOpacity - robotEyeOpacity) * smooth
    }

    private func applyStaticRestPose() {
        let coord = GlassInteractionCoordinator.shared
        let resting: CGFloat = isPlaying ? 0.32 : 0.08
        smoothLeft = resting
        smoothRight = resting * 0.88
        peakLeft = resting
        peakRight = resting * 0.88
        for i in 0..<8 {
            let arc = 0.14 + 0.20 * sin(CGFloat(i + 1) / 9.0 * .pi)
            smoothBands[i] = isPlaying ? arc : 0.08
        }
        smoothBass = resting
        smoothMid = resting * 0.85
        smoothTreble = resting * 0.72
        prevSmoothBass = resting
        robotDeployed = isPlaying ? CGFloat(coord.visualizerRobotArmCountPerSide - 1) : 0.0
        robotPulse = 0.0
        robotHeadOffsetX = 0.0
        robotHeadBobY = 0.0
        robotHeadTiltDeg = 0.0
        robotNodEyeY = 0.0
        beatHitImpulse = 0.0
        robotGazeX = 0.0
        robotGazeY = 0.0
        robotGazeTargetX = 0.0
        robotGazeTargetY = 0.0
        robotBlink = 1.0
        robotGeomWidth = coord.visualizerRobotArmWidth
        robotGeomGap = coord.visualizerRobotArmGap
        robotGeomSize = coord.visualizerRobotHeadSize
        robotEyeOpacity = coord.visualizerRobotEyeStyle == .hidden ? 0.0 : 1.0
        applyCurrentFrameToViews()
    }

    private func updateStaticReticleGeometry() {
        let coord = GlassInteractionCoordinator.shared
        let s = coord.uiScale
        let mode = coord.visualizerEffectMode
        let backingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0

        let w = bounds.width
        let h = bounds.height
        guard w > 20, h > 20 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        statusBadgeLabel.contentsScale = backingScale
        statusBadgeLabel.fontSize = 8.0 * s
        statusBadgeLabel.frame = CGRect(x: w - 96.0 * s, y: 4.0 * s, width: 88.0 * s, height: 11.0 * s)

        if mode == .opticalVU {
            let padX = 24.0 * s
            let trackW = max(20.0, w - padX - 16.0 * s)
            let topTrackY = h * 0.66
            let botTrackY = h * 0.34

            let path = CGMutablePath()
            let ticks = 11
            for i in 0..<ticks {
                let frac = CGFloat(i) / CGFloat(ticks - 1)
                let x = padX + trackW * frac
                let tickH: CGFloat = (i % 5 == 0) ? 5.5 * s : 3.0 * s
                path.move(to: CGPoint(x: x, y: h * 0.5 - tickH * 0.5))
                path.addLine(to: CGPoint(x: x, y: h * 0.5 + tickH * 0.5))
            }
            reticleLayer.frame = bounds
            reticleLayer.path = path
            reticleLayer.isHidden = false

            leftChannelLabel.contentsScale = backingScale
            rightChannelLabel.contentsScale = backingScale
            leftChannelLabel.fontSize = 8.5 * s
            rightChannelLabel.fontSize = 8.5 * s
            leftChannelLabel.frame = CGRect(x: 10.0 * s, y: topTrackY - 5.5 * s, width: 12.0 * s, height: 11.0 * s)
            rightChannelLabel.frame = CGRect(x: 10.0 * s, y: botTrackY - 5.5 * s, width: 12.0 * s, height: 11.0 * s)
            leftChannelLabel.isHidden = false
            rightChannelLabel.isHidden = false
        } else {
            reticleLayer.isHidden = true
            leftChannelLabel.isHidden = true
            rightChannelLabel.isHidden = true
        }

        CATransaction.commit()
    }

    private func applyCurrentFrameToViews() {
        let coord = GlassInteractionCoordinator.shared
        let s = coord.uiScale
        let mode = coord.visualizerEffectMode
        let useNativeGlass = coord.isEnhancedMode && !MotionCoordinator.shared.isReduceTransparencyEnabled

        let w = bounds.width
        let h = bounds.height
        guard w > 12, h > 12 else { return }

        var specs: [(rect: CGRect, radius: CGFloat, tint: NSColor?, alpha: CGFloat)] = []

        if mode != .lomlRobot {
            robotHeadView.isHidden = true
            robotHeadGlassView.isHidden = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            robotAuraLayer.isHidden = true
            CATransaction.commit()
        }

        switch mode {
        case .staticCover:
            specs = []

        case .opticalVU:
            let padX = 24.0 * s
            let rightPad = 16.0 * s
            let trackW = max(24.0, w - padX - rightPad)
            let barH = min(22.0 * s, h * 0.24)
            let topY = h * 0.66 - barH * 0.5
            let botY = h * 0.34 - barH * 0.5
            let minBarW = max(14.0 * s, barH)

            let lW = minBarW + (trackW - minBarW) * min(1.0, max(0.0, smoothLeft))
            let rW = minBarW + (trackW - minBarW) * min(1.0, max(0.0, smoothRight))
            let peakSize = barH * 0.72
            let peakLX = padX + min(trackW - peakSize, max(minBarW * 0.5, trackW * peakLeft - peakSize * 0.5))
            let peakRX = padX + min(trackW - peakSize, max(minBarW * 0.5, trackW * peakRight - peakSize * 0.5))

            let warmTint = ambientTintColor?.withAlphaComponent(0.16)
            let peakTint = NSColor(srgbRed: 130 / 255.0, green: 215 / 255.0, blue: 1.0, alpha: 0.26)

            specs.append((CGRect(x: padX, y: topY, width: lW, height: barH), barH * 0.5, warmTint, 1.0))
            specs.append((CGRect(x: padX, y: botY, width: rW, height: barH), barH * 0.5, warmTint, 1.0))
            specs.append((CGRect(x: peakLX, y: topY + (barH - peakSize) * 0.5, width: peakSize, height: peakSize), peakSize * 0.5, peakTint, 1.0))
            specs.append((CGRect(x: peakRX, y: botY + (barH - peakSize) * 0.5, width: peakSize, height: peakSize), peakSize * 0.5, peakTint, 1.0))

        case .mercurySpectrum:
            let count = 8
            let padX = 16.0 * s
            let padY = 12.0 * s
            let gap = 6.0 * s
            let availW = max(40.0, w - padX * 2.0)
            let colW = max(12.0 * s, (availW - gap * CGFloat(count - 1)) / CGFloat(count))
            let maxH = max(18.0 * s, h - padY * 2.0)
            let minH = min(colW, 14.0 * s)

            for i in 0..<count {
                let energy = min(1.0, max(0.0, smoothBands[i]))
                let barH = minH + (maxH - minH) * energy
                let x = padX + CGFloat(i) * (colW + gap)
                let y = (h - barH) * 0.5
                let tint = ambientTintColor?.withAlphaComponent(0.10 + energy * 0.16)
                specs.append((CGRect(x: x, y: y, width: colW, height: barH), colW * 0.5, tint, 1.0))
            }

        case .triBandDroplets:
            let cx = w * 0.5
            let cy = h * 0.5
            let t = CGFloat(elapsedTime)

            // Bass pulls the 8 surrounding frequency droplets inward on strong beats to encourage Liquid Glass merging
            let spread = 1.0 - smoothBass * 0.34
            let primaryTint = ambientTintColor?.withAlphaComponent(0.22)
            let midTint = ambientTintColor?.withAlphaComponent(0.18)
            let cyanTint = NSColor(srgbRed: 130 / 255.0, green: 215 / 255.0, blue: 1.0, alpha: 0.22)

            // 1 center bass core + 8 frequency-band droplets (total 9 spheres)
            let coreR = (20.0 + 16.0 * smoothBass) * s
            let coreX = cx + sin(t * 0.80) * 10.0 * s
            let coreY = cy + cos(t * 0.62) * 6.0 * s

            var droplets: [(CGFloat, CGFloat, CGFloat, NSColor?)] = [
                (coreX, coreY, coreR, primaryTint)
            ]

            // 8 surrounding droplets mapped 1:1 to the 8 real-time FFT frequency bands (sub-bass -> air)
            // Arranged symmetrically around the core with staggered vertical orbits and speeds
            let ringLayout: [(dx: CGFloat, dy: CGFloat, baseR: CGFloat, gainR: CGFloat, speedX: CGFloat, speedY: CGFloat, ampX: CGFloat, ampY: CGFloat, phase: CGFloat, tint: NSColor?)] = [
                // Band 0 (Sub-bass) & Band 1 (Bass): inner left/right
                (-46.0, -14.0, 14.5, 13.5, 1.05, 0.90, 11.0, 12.0, 0.2, primaryTint),
                ( 46.0,  14.0, 14.0, 13.0, 1.12, 0.95, 11.0, 12.0, 1.5, primaryTint),
                // Band 2 (Low-mid) & Band 3 (Mid / Vocals): upper/lower mid-left & mid-right
                (-74.0,  22.0, 12.5, 12.0, 1.32, 1.18, 12.0, 14.0, 2.4, midTint),
                ( 74.0, -22.0, 12.5, 12.0, 1.38, 1.24, 12.0, 14.0, 3.6, midTint),
                // Band 4 (Upper-mid) & Band 5 (Presence): outer-mid left & right
                (-104.0, -18.0, 10.5, 10.5, 1.62, 1.48, 10.0, 15.0, 0.9, midTint),
                ( 104.0,  18.0, 10.0, 10.5, 1.70, 1.54, 10.0, 15.0, 4.3, cyanTint),
                // Band 6 (Brilliance) & Band 7 (Air): outer nimble treble satellites
                (-126.0,  16.0,  8.5,  9.0, 1.98, 1.82,  9.0, 16.0, 5.1, cyanTint),
                ( 126.0, -16.0,  8.0,  8.5, 2.12, 1.92,  9.0, 16.0, 2.8, cyanTint)
            ]

            for i in 0..<8 {
                let cfg = ringLayout[i]
                let energy = min(1.0, max(0.0, smoothBands[i]))
                let r = (cfg.baseR + cfg.gainR * energy) * s
                let x = cx + (cfg.dx * s * spread) + sin(t * cfg.speedX + cfg.phase) * cfg.ampX * s
                let y = cy + (cfg.dy * s * spread) + cos(t * cfg.speedY + cfg.phase) * cfg.ampY * s
                droplets.append((x, y, r, cfg.tint))
            }

            for (x, y, r, tint) in droplets {
                let d = r * 2.0
                let clampedX = min(max(x - r, 4.0 * s), max(4.0 * s, w - d - 4.0 * s))
                let clampedY = min(max(y - r, 4.0 * s), max(4.0 * s, h - d - 4.0 * s))
                specs.append((CGRect(x: clampedX, y: clampedY, width: d, height: d), r, tint, 1.0))
            }

        case .lomlRobot:
            let cx = w * 0.5
            let cy = h * 0.5
            let headCx = cx + robotHeadOffsetX
            let headCy = cy + robotHeadBobY
            let armCount = coord.visualizerRobotArmCountPerSide
            let intensity = coord.visualizerRobotIntensity
            let shape = min(1.0, max(0.0, robotDeployed))
            let expand = shape * shape * (3.0 - 2.0 * shape)

            // Scale nominal web-stage metrics proportionally to our panel
            let stageScale = max(0.25, min(w / 520.0, h / 220.0))
            let unit = min(0.24, (h * 0.62) / 480.0)
            let idleHeight = 480.0 * unit

            let floorDeploy = floor(robotDeployed)
            let partial = robotDeployed - floorDeploy
            let currentCount = 1.0 + floorDeploy + partial * partial * (3.0 - 2.0 * partial)

            // Compute layout fit from unpulsed baseHeadScale so beat pulses visibly breathe instead of getting canceled by fitY
            let desiredScale = (robotGeomSize * stageScale) / 376.4
            let baseHeadScale = unit + (desiredScale - unit) * expand
            let rawW = (88.0 * unit) + (robotGeomWidth * stageScale - 88.0 * unit) * expand
            let rawGap = (40.0 * unit) + (robotGeomGap * stageScale - 40.0 * unit) * expand
            let rawHeadGap = (40.0 * unit) + (max(8.0 * stageScale, robotGeomGap * stageScale) - 40.0 * unit) * expand
            let strokePad: CGFloat = 1.1
            let rawExtent = (208.0 + 3.25) * baseHeadScale + rawHeadGap + currentCount * rawW + (currentCount - 1.0) * rawGap + strokePad

            let fitX = (w * 0.5 - 12.0 * s) / max(1.0, rawExtent)
            let fitY = (h * 0.36) / max(1.0, (208.0 + 3.25) * baseHeadScale)
            let fit = min(1.0, max(0.1, min(fitX, fitY)))

            let pulseMultiplier = 1.0 + robotPulse * (0.35 + 0.65 * expand)
            let scale = baseHeadScale * fit * pulseMultiplier
            let barW = max(3.0, rawW * fit)
            let barGap = rawGap * fit
            let headGap = rawHeadGap * fit
            let headBound = (208.0 + 3.25) * scale
            let firstX = headBound + headGap + barW * 0.5

            // Subtle neutral white aura behind the colorless Liquid Glass diamond
            let auraRx = (68.0 + expand * 20.0 + robotPulse * 30.0) * stageScale * 1.4
            let auraRy = (46.0 + expand * 14.0 + robotPulse * 20.0) * stageScale * 1.4
            let auraAlpha = min(0.24, 0.06 + expand * 0.04 + robotPulse * 0.35)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            robotAuraLayer.isHidden = false
            robotAuraLayer.frame = CGRect(x: headCx - auraRx, y: headCy - auraRy, width: auraRx * 2.0, height: auraRy * 2.0)
            robotAuraLayer.colors = [
                NSColor(white: 1.0, alpha: auraAlpha).cgColor,
                NSColor(white: 1.0, alpha: auraAlpha * 0.35).cgColor,
                NSColor(white: 1.0, alpha: 0.0).cgColor
            ]
            CATransaction.commit()

            // Native colorless Liquid Glass head: rounded square rotated 45° (+ dynamic rhythm tilt)
            if useNativeGlass {
                let squareSide = 294.16 * scale
                robotHeadGlassView.isHidden = false
                robotHeadGlassView.frameCenterRotation = 0
                robotHeadGlassView.frame = CGRect(
                    x: headCx - squareSide * 0.5,
                    y: headCy - squareSide * 0.5,
                    width: squareSide,
                    height: squareSide
                )
                robotHeadGlassView.cornerRadius = 56.0 * scale
                robotHeadGlassView.tintColor = nil
                robotHeadGlassView.frameCenterRotation = 45.0 + robotHeadTiltDeg
            } else {
                robotHeadGlassView.isHidden = true
            }

            robotHeadView.isHidden = false
            robotHeadView.frame = bounds
            robotHeadView.drawsFallbackDiamond = !useNativeGlass
            robotHeadView.headCenter = CGPoint(x: headCx, y: headCy)
            robotHeadView.headScale = scale
            robotHeadView.headTiltDeg = robotHeadTiltDeg
            robotHeadView.eyeStyle = coord.visualizerRobotEyeStyle
            robotHeadView.eyeOpacity = robotEyeOpacity
            robotHeadView.blink = max(0.09, robotBlink)
            robotHeadView.gazeX = robotGazeX
            robotHeadView.gazeY = max(-26.0, min(22.0, robotGazeY + robotNodEyeY))
            robotHeadView.needsDisplay = true

            let maxArmH = max(barW + 4.0, h * 0.72)
            let minArmH = max(barW + 2.0, 14.0 * stageScale)
            let stereoDiff = (smoothLeft - smoothRight) * 0.18

            func robotBandEnergy(index: Int, side: CGFloat) -> CGFloat {
                let frac = armCount > 1 ? CGFloat(index) / CGFloat(armCount - 1) : 0.0
                let bandPos = frac * 7.0
                let idx0 = min(7, max(0, Int(floor(bandPos))))
                let idx1 = min(7, idx0 + 1)
                let lerpT = bandPos - CGFloat(idx0)
                let baseBand = smoothBands[idx0] + (smoothBands[idx1] - smoothBands[idx0]) * lerpT
                let sideBias = side < 0 ? (1.0 + stereoDiff) : (1.0 - stereoDiff)
                return min(1.0, max(0.0, baseBand * sideBias * intensity))
            }

            for i in 0..<armCount {
                let step: CGFloat = i == 0 ? 1.0 : min(1.0, max(0.0, robotDeployed - CGFloat(i - 1)))
                let motion = step * step * (3.0 - 2.0 * step)
                let active: CGFloat = i == 0 ? 1.0 : min(1.0, max(0.0, step / 0.28))
                guard active > 0.002 else { continue }
                let slot: CGFloat = i == 0 ? 0.0 : CGFloat(i - 1) + motion

                for (sideIdx, side) in [CGFloat(-1.0), CGFloat(1.0)].enumerated() {
                    let poolIdx = i * 2 + sideIdx
                    let e = robotBandEnergy(index: i, side: side)
                    let parentE = robotBandEnergy(index: max(0, i - 1), side: side)
                    let blended = i == 0 ? e : (parentE + (e - parentE) * motion)
                    let targetH = (idleHeight * fit) + (minArmH + blended * (maxArmH - minArmH) - idleHeight * fit) * expand
                    let currentH: CGFloat
                    if robotArmHeights[poolIdx] <= 0.1 || !isPlaying {
                        currentH = targetH
                    } else {
                        currentH = robotArmHeights[poolIdx] + (targetH - robotArmHeights[poolIdx]) * 0.35
                    }
                    robotArmHeights[poolIdx] = currentH

                    let pos = side * (firstX + slot * (barW + barGap))
                    let x = cx + pos - barW * 0.5
                    let y = cy - currentH * 0.5
                    // Colorless pure clear Liquid Glass for the mechanical arms
                    specs.append((CGRect(x: x, y: y, width: barW, height: currentH), barW * 0.5, nil, active))
                }
            }
        }

        glassContainer.isHidden = !useNativeGlass || specs.isEmpty

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in 0..<Self.poolSize {
            let glass = glassPool[i]
            let fallback = fallbackLayerPool[i]
            if i < specs.count {
                let spec = specs[i]
                if useNativeGlass {
                    glass.isHidden = false
                    glass.alphaValue = spec.alpha
                    glass.frame = spec.rect
                    glass.cornerRadius = spec.radius
                    glass.tintColor = spec.tint
                    fallback.isHidden = true
                } else {
                    glass.isHidden = true
                    fallback.isHidden = false
                    fallback.opacity = Float(spec.alpha)
                    fallback.frame = spec.rect
                    fallback.cornerRadius = spec.radius
                    fallback.backgroundColor = (spec.tint ?? NSColor(white: 1.0, alpha: 0.16))
                        .withAlphaComponent(0.22).cgColor
                }
            } else {
                glass.isHidden = true
                glass.alphaValue = 1.0
                fallback.isHidden = true
                fallback.opacity = 1.0
            }
        }
        CATransaction.commit()
    }
}

// MARK: - LOMLRobotHeadView

/// Overlay renderer for the LOML robot eyes (drawn crisply atop the native colorless Liquid Glass diamond)
/// plus a neutral colorless vector diamond fallback when Liquid Glass is disabled or Reduce Transparency is active.
@MainActor
private final class LOMLRobotHeadView: NSView {

    var drawsFallbackDiamond: Bool = false
    var headCenter: CGPoint = .zero
    var headScale: CGFloat = 0.2
    var headTiltDeg: CGFloat = 0.0
    var eyeStyle: VisualizerRobotEyeStyle = .darkGlass
    var eyeOpacity: CGFloat = 1.0
    var blink: CGFloat = 1.0
    var gazeX: CGFloat = 0.0
    var gazeY: CGFloat = 0.0

    override var isFlipped: Bool { false }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private static let diamondPath: CGPath = {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: -39.60, y: 168.40))
        p.addQuadCurve(to: CGPoint(x: 39.60, y: 168.40), control: CGPoint(x: 0, y: 208))
        p.addLine(to: CGPoint(x: 168.40, y: 39.60))
        p.addQuadCurve(to: CGPoint(x: 168.40, y: -39.60), control: CGPoint(x: 208, y: 0))
        p.addLine(to: CGPoint(x: 39.60, y: -168.40))
        p.addQuadCurve(to: CGPoint(x: -39.60, y: -168.40), control: CGPoint(x: 0, y: -208))
        p.addLine(to: CGPoint(x: -168.40, y: -39.60))
        p.addQuadCurve(to: CGPoint(x: -168.40, y: 39.60), control: CGPoint(x: -208, y: 0))
        p.closeSubpath()
        return p
    }()

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, headScale > 0.01 else { return }
        let cs = CGColorSpaceCreateDeviceRGB()

        ctx.saveGState()
        ctx.translateBy(x: headCenter.x, y: headCenter.y)
        if abs(headTiltDeg) > 0.001 {
            ctx.rotate(by: headTiltDeg * .pi / 180.0)
        }
        ctx.scaleBy(x: headScale, y: headScale)

        // Neutral colorless fallback vector diamond when native Liquid Glass is unavailable
        if drawsFallbackDiamond {
            ctx.saveGState()
            ctx.addPath(Self.diamondPath)
            ctx.clip()
            let coreColors = [
                NSColor(white: 1.00, alpha: 0.48).cgColor,
                NSColor(white: 0.96, alpha: 0.22).cgColor,
                NSColor(white: 0.92, alpha: 0.10).cgColor,
                NSColor(white: 1.00, alpha: 0.34).cgColor
            ] as CFArray
            if let coreGrad = CGGradient(colorsSpace: cs, colors: coreColors, locations: [0.0, 0.28, 0.62, 1.0]) {
                ctx.drawLinearGradient(
                    coreGrad,
                    start: CGPoint(x: -208, y: 208),
                    end: CGPoint(x: 208, y: -208),
                    options: []
                )
            }
            ctx.restoreGState()

            ctx.saveGState()
            ctx.addPath(Self.diamondPath)
            ctx.setLineWidth(6.5)
            ctx.setLineJoin(.round)
            ctx.replacePathWithStrokedPath()
            ctx.clip()
            let rimColors = [
                NSColor(white: 1.00, alpha: 0.85).cgColor,
                NSColor(white: 0.96, alpha: 0.32).cgColor,
                NSColor(white: 0.90, alpha: 0.16).cgColor,
                NSColor(white: 1.00, alpha: 0.72).cgColor
            ] as CFArray
            if let rimGrad = CGGradient(colorsSpace: cs, colors: rimColors, locations: [0.0, 0.26, 0.60, 1.0]) {
                ctx.drawLinearGradient(
                    rimGrad,
                    start: CGPoint(x: -208, y: 208),
                    end: CGPoint(x: 208, y: -208),
                    options: []
                )
            }
            ctx.restoreGState()

            ctx.saveGState()
            ctx.scaleBy(x: 0.918, y: 0.918)
            ctx.addPath(Self.diamondPath)
            ctx.setLineWidth(5.0)
            ctx.replacePathWithStrokedPath()
            ctx.clip()
            let shineColors = [
                NSColor(white: 1.00, alpha: 0.44).cgColor,
                NSColor(white: 1.00, alpha: 0.06).cgColor,
                NSColor(white: 1.00, alpha: 0.00).cgColor,
                NSColor(white: 1.00, alpha: 0.16).cgColor
            ] as CFArray
            if let shineGrad = CGGradient(colorsSpace: cs, colors: shineColors, locations: [0.0, 0.36, 0.65, 1.0]) {
                ctx.drawLinearGradient(
                    shineGrad,
                    start: CGPoint(x: -208, y: 208),
                    end: CGPoint(x: 166, y: -208),
                    options: []
                )
            }
            ctx.restoreGState()
        }

        // Inset robot eyes (keep eye colors intact; tracked to mouse + nod parallax)
        if eyeOpacity > 0.005 {
            ctx.saveGState()
            ctx.setAlpha(eyeOpacity)
            ctx.translateBy(x: gazeX, y: 8.0 + gazeY)
            ctx.scaleBy(x: 1.0, y: max(0.09, blink))
            for eyeX in [CGFloat(-53.0), CGFloat(53.0)] {
                drawEye(in: ctx, cs: cs, offsetX: eyeX)
            }
            ctx.restoreGState()
        }

        ctx.restoreGState()
    }

    private func drawEye(in ctx: CGContext, cs: CGColorSpace, offsetX: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: offsetX, y: 0)

        // Drop shadow pill
        let shadowPath = CGPath(roundedRect: CGRect(x: -28, y: -47, width: 56, height: 86), cornerWidth: 28, cornerHeight: 28, transform: nil)
        ctx.setFillColor(NSColor(srgbRed: 0.078, green: 0.173, blue: 0.251, alpha: 0.28).cgColor)
        ctx.addPath(shadowPath)
        ctx.fillPath()

        // Lens pill
        let lensRect = CGRect(x: -26, y: -43, width: 52, height: 86)
        let lensPath = CGPath(roundedRect: lensRect, cornerWidth: 26, cornerHeight: 26, transform: nil)
        ctx.saveGState()
        ctx.addPath(lensPath)
        ctx.clip()
        let lensColors: CFArray
        let lensLocations: [CGFloat]
        let lensEnd: CGPoint
        if eyeStyle == .clearCrystal {
            lensColors = [
                NSColor(srgbRed: 0.965, green: 0.988, blue: 1.000, alpha: 0.96).cgColor,
                NSColor(srgbRed: 0.808, green: 0.918, blue: 1.000, alpha: 0.74).cgColor,
                NSColor(srgbRed: 0.373, green: 0.604, blue: 0.749, alpha: 0.38).cgColor,
                NSColor(srgbRed: 0.788, green: 0.937, blue: 1.000, alpha: 0.90).cgColor
            ] as CFArray
            lensLocations = [0.0, 0.25, 0.60, 1.0]
            lensEnd = CGPoint(x: 26, y: -43)
        } else {
            lensColors = [
                NSColor(srgbRed: 0.349, green: 0.435, blue: 0.522, alpha: 0.95).cgColor,
                NSColor(srgbRed: 0.149, green: 0.247, blue: 0.341, alpha: 0.98).cgColor,
                NSColor(srgbRed: 0.035, green: 0.086, blue: 0.145, alpha: 0.99).cgColor,
                NSColor(srgbRed: 0.463, green: 0.624, blue: 0.749, alpha: 0.90).cgColor
            ] as CFArray
            lensLocations = [0.0, 0.28, 0.65, 1.0]
            lensEnd = CGPoint(x: 17, y: -43)
        }
        if let lensGrad = CGGradient(colorsSpace: cs, colors: lensColors, locations: lensLocations) {
            ctx.drawLinearGradient(lensGrad, start: CGPoint(x: -26, y: 43), end: lensEnd, options: [])
        }
        ctx.restoreGState()

        // Lens rim stroke
        ctx.addPath(lensPath)
        ctx.setStrokeColor(NSColor(srgbRed: 0.90, green: 0.96, blue: 1.00, alpha: 0.65).cgColor)
        ctx.setLineWidth(4.0)
        ctx.strokePath()

        // Upper-left specular highlight arc
        ctx.setLineCap(.round)
        ctx.setStrokeColor(NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.90).cgColor)
        ctx.setLineWidth(5.0)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: -15, y: 18))
        ctx.addQuadCurve(to: CGPoint(x: 1, y: 33), control: CGPoint(x: -15, y: 32))
        ctx.strokePath()

        // Lower-right cyan bounce highlight arc
        ctx.setStrokeColor(NSColor(srgbRed: 0.718, green: 0.914, blue: 1.0, alpha: 0.75).cgColor)
        ctx.setLineWidth(4.0)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 1, y: -32))
        ctx.addQuadCurve(to: CGPoint(x: 17, y: -17), control: CGPoint(x: 15, y: -29))
        ctx.strokePath()

        ctx.restoreGState()
    }
}
