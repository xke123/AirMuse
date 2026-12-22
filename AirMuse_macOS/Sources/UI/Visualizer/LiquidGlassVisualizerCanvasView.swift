import AppKit
import QuartzCore
import DesignSystem

// MARK: - LiquidGlassVisualizerCanvasView

/// Non-flipped Liquid Glass visualizer canvas powered by a single `NSGlassEffectContainerView`
/// and a pre-allocated pool of reusable `NSGlassEffectView` elements (zero per-frame view creation).
///
/// Supports 3 Liquid Glass dynamic modes + static cover mode, with idle-zero-wakeup and
/// automatic fallback for `Original` skin or Reduce Transparency / Reduce Motion accessibility modes.
@MainActor
public final class LiquidGlassVisualizerCanvasView: NSView {

    private static let poolSize = 10

    private let glassContainer = NSGlassEffectContainerView(frame: .zero)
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
        NotificationCenter.default.removeObserver(self)
    }

    private func setupLayersAndPool() {
        wantsLayer = true
        layer?.masksToBounds = true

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

        refreshAppearanceAndDriver()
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
        updateStaticReticleGeometry()
        applyCurrentFrameToViews()
    }

    @objc private func handleConfigChange() {
        if GlassInteractionCoordinator.shared.visualizerAudioSourceMode == .coreAudioTap {
            tapSource.resetAvailability()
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
    }

    private func applyStaticRestPose() {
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

        var specs: [(rect: CGRect, radius: CGFloat, tint: NSColor?)] = []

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

            specs.append((CGRect(x: padX, y: topY, width: lW, height: barH), barH * 0.5, warmTint))
            specs.append((CGRect(x: padX, y: botY, width: rW, height: barH), barH * 0.5, warmTint))
            specs.append((CGRect(x: peakLX, y: topY + (barH - peakSize) * 0.5, width: peakSize, height: peakSize), peakSize * 0.5, peakTint))
            specs.append((CGRect(x: peakRX, y: botY + (barH - peakSize) * 0.5, width: peakSize, height: peakSize), peakSize * 0.5, peakTint))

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
                specs.append((CGRect(x: x, y: y, width: colW, height: barH), colW * 0.5, tint))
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
                specs.append((CGRect(x: clampedX, y: clampedY, width: d, height: d), r, tint))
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
                    glass.frame = spec.rect
                    glass.cornerRadius = spec.radius
                    glass.tintColor = spec.tint
                    fallback.isHidden = true
                } else {
                    glass.isHidden = true
                    fallback.isHidden = false
                    fallback.frame = spec.rect
                    fallback.cornerRadius = spec.radius
                    fallback.backgroundColor = (spec.tint ?? NSColor(white: 1.0, alpha: 0.16))
                        .withAlphaComponent(0.22).cgColor
                }
            } else {
                glass.isHidden = true
                fallback.isHidden = true
            }
        }
        CATransaction.commit()
    }
}
