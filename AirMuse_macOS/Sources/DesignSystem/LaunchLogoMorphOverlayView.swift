import AppKit
import QuartzCore

/// Frame-by-frame layout and alpha outputs produced by `LaunchLogoMorphOverlayView`
/// so `PlayerView` can synchronize glass bars, body unroll, controls, and idle track info in lockstep.
public struct LaunchMorphFrameMetrics: Sendable {
    public let topBarFrame: NSRect
    public let bottomBarFrame: NSRect
    public let outerClipRect: NSRect
    public let realBarAlpha: CGFloat
    public let bodyContentAlpha: CGFloat
    public let controlsShowcaseAlpha: CGFloat
    public let idleShowcaseAlpha: CGFloat
}

/// Pure-GPU CoreAnimation overlay driving the 3-element conserved startup morph:
///   Stage 1: LOML (two vertical arms + central 45° diamond) fades & scales in at center
///   Stage 2: LOML arms rotate ±90° and glide into dual bars while diamond morphs into Play triangle ▶ (Music.Log)
///   Stage 3: Music.Log dual bars stretch out into PlayerView top/bottom glass bars as ▶ glides to playPauseButton
@MainActor
public final class LaunchLogoMorphOverlayView: NSView {

    private final class GlassElementLayer {
        let container = CALayer()
        let fillGradient = CAGradientLayer()
        let fillMask = CAShapeLayer()
        let strokeLayer = CAShapeLayer()

        init(fillColors: [CGColor], locations: [NSNumber]) {
            fillGradient.colors = fillColors
            fillGradient.locations = locations
            fillGradient.startPoint = CGPoint(x: 0.12, y: 0.88)
            fillGradient.endPoint = CGPoint(x: 0.88, y: 0.12)
            fillGradient.mask = fillMask

            strokeLayer.fillColor = nil
            strokeLayer.strokeColor = NSColor(white: 1.0, alpha: 0.90).cgColor
            strokeLayer.shadowColor = NSColor(calibratedRed: 0.49, green: 0.83, blue: 0.99, alpha: 1.0).cgColor
            strokeLayer.shadowOffset = .zero
            strokeLayer.shadowOpacity = 0.45

            container.addSublayer(fillGradient)
            container.addSublayer(strokeLayer)
        }

        func layout(bounds: CGRect) {
            container.frame = bounds
            fillGradient.frame = bounds
            fillMask.frame = bounds
            strokeLayer.frame = bounds
        }

        func update(path: CGPath, opacity: Float, lineWidth: CGFloat) {
            container.opacity = opacity
            fillMask.path = path
            strokeLayer.path = path
            strokeLayer.lineWidth = lineWidth
            strokeLayer.shadowRadius = lineWidth * 2.2
        }

        func clear() {
            container.opacity = 0.0
            fillMask.path = nil
            strokeLayer.path = nil
        }
    }

    private let barALayer = GlassElementLayer(
        fillColors: [
            NSColor(white: 1.0, alpha: 0.56).cgColor,
            NSColor(calibratedRed: 0.89, green: 0.91, blue: 0.94, alpha: 0.28).cgColor,
            NSColor(calibratedRed: 0.80, green: 0.84, blue: 0.88, alpha: 0.44).cgColor,
        ],
        locations: [0.0, 0.5, 1.0]
    )

    private let barBLayer = GlassElementLayer(
        fillColors: [
            NSColor(white: 1.0, alpha: 0.56).cgColor,
            NSColor(calibratedRed: 0.89, green: 0.91, blue: 0.94, alpha: 0.28).cgColor,
            NSColor(calibratedRed: 0.80, green: 0.84, blue: 0.88, alpha: 0.44).cgColor,
        ],
        locations: [0.0, 0.5, 1.0]
    )

    private let coreLayer = GlassElementLayer(
        fillColors: [
            NSColor(white: 1.0, alpha: 0.88).cgColor,
            NSColor(calibratedRed: 0.73, green: 0.90, blue: 0.99, alpha: 0.56).cgColor,
            NSColor(calibratedRed: 0.88, green: 0.91, blue: 1.0, alpha: 0.78).cgColor,
        ],
        locations: [0.0, 0.55, 1.0]
    )

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    private func setupLayers() {
        wantsLayer = true
        guard let root = layer else { return }
        root.masksToBounds = false
        root.addSublayer(barALayer.container)
        root.addSublayer(barBLayer.container)
        root.addSublayer(coreLayer.container)
        reset()
    }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        barALayer.layout(bounds: bounds)
        barBLayer.layout(bounds: bounds)
        coreLayer.layout(bounds: bounds)
        CATransaction.commit()
    }

    public func reset() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        barALayer.clear()
        barBLayer.clear()
        coreLayer.clear()
        CATransaction.commit()
    }

    /// Evaluates the morph animation at normalized progress `0.0...1.0` and updates GPU layers.
    @discardableResult
    public func update(
        progress rawProgress: CGFloat,
        style: LaunchIntroStyle,
        bounds: NSRect,
        topBarRect: NSRect,
        bottomBarRect: NSRect,
        playButtonRect: NSRect,
        scale: CGFloat
    ) -> LaunchMorphFrameMetrics {
        let p = min(max(rawProgress, 0.0), 1.0)
        let midX = bounds.midX
        let midY = bounds.midY
        let logoSpan = min(bounds.height * 0.80, 90.0 * scale)
        let capH = topBarRect.height

        let appearEnd: CGFloat
        let morphEnd: CGFloat
        let stage3End: CGFloat
        switch style {
        case .revealControlsThenIdle:
            appearEnd = 0.12
            morphEnd = 0.44
            stage3End = 0.78
        case .directCrossfadeToIdle:
            appearEnd = 0.14
            morphEnd = 0.50
            stage3End = 1.00
        }

        // LOML coordinates (exact normalized ratios from 256x256 reference, AppKit y-up)
        let lomlArmW = logoSpan * (22.0 / 256.0)
        let lomlArmH = logoSpan * (120.0 / 256.0)
        let lomlArmOffsetX = logoSpan * (73.0 / 256.0)
        let lomlDiamondR = logoSpan * (52.0 / 256.0)
        let lomlDiamondCorner = logoSpan * (14.0 / 256.0)

        // Music.Log coordinates
        let mlBarThickness = logoSpan * (26.0 / 256.0)
        let mlBarLength = logoSpan * (152.0 / 256.0)
        let mlBarOffsetY = logoSpan * (66.0 / 256.0)
        let mlTriCenterX = midX + logoSpan * (2.0 / 256.0)
        let mlTriR = logoSpan * (36.0 / 256.0)
        let mlTriCorner = logoSpan * (8.0 / 256.0)

        let lomlCorePts = Self.diamondPoints(cx: midX, cy: midY, radius: lomlDiamondR)
        let mlCorePts = Self.playTrianglePoints(cx: mlTriCenterX, cy: midY, radius: mlTriR)

        let barAPath: CGPath
        let barBPath: CGPath
        let corePath: CGPath
        let barLogoOpacity: Float
        let coreLogoOpacity: Float
        let outTopBar: NSRect
        let outBottomBar: NSRect
        let realBarAlpha: CGFloat
        let bodyContentAlpha: CGFloat
        let controlsShowcaseAlpha: CGFloat
        let idleShowcaseAlpha: CGFloat

        if p < appearEnd {
            // Stage 1: LOML appears cleanly at center
            let a = Self.smoothstep(p / max(0.001, appearEnd))
            let zoom = Self.lerp(0.86, 1.0, a)
            let armW = lomlArmW * zoom
            let armH = lomlArmH * zoom
            let armDX = lomlArmOffsetX * zoom
            barAPath = Self.rotatedRoundedRectPath(
                cx: midX - armDX, cy: midY, width: armW, height: armH, cornerRadius: armW * 0.5, angle: 0
            )
            barBPath = Self.rotatedRoundedRectPath(
                cx: midX + armDX, cy: midY, width: armW, height: armH, cornerRadius: armW * 0.5, angle: 0
            )
            let pts = Self.diamondPoints(cx: midX, cy: midY, radius: lomlDiamondR * zoom)
            corePath = Self.roundedPolygonPath(vertices: pts, cornerRadius: lomlDiamondCorner * zoom)

            barLogoOpacity = Float(a)
            coreLogoOpacity = Float(a)
            outTopBar = NSRect(x: 0, y: midY, width: bounds.width, height: capH)
            outBottomBar = NSRect(x: 0, y: midY - capH, width: bounds.width, height: capH)
            realBarAlpha = 0.0
            bodyContentAlpha = 0.0
            controlsShowcaseAlpha = 0.0
            idleShowcaseAlpha = 0.0
        } else if p < morphEnd {
            // Stage 2: Conserved 3-element morph LOML -> Music.Log
            let rawU = (p - appearEnd) / max(0.001, morphEnd - appearEnd)
            let u = Self.easeInOutCubic(rawU)

            let barW = Self.lerp(lomlArmW, mlBarThickness, u)
            let barH = Self.lerp(lomlArmH, mlBarLength, u)
            let barACX = Self.lerp(midX - lomlArmOffsetX, midX, u)
            let barACY = Self.lerp(midY, midY + mlBarOffsetY, u)
            let barARot = Self.lerp(0.0, .pi * 0.5, u)

            let barBCX = Self.lerp(midX + lomlArmOffsetX, midX, u)
            let barBCY = Self.lerp(midY, midY - mlBarOffsetY, u)
            let barBRot = Self.lerp(0.0, -.pi * 0.5, u)

            barAPath = Self.rotatedRoundedRectPath(
                cx: barACX, cy: barACY, width: barW, height: barH, cornerRadius: barW * 0.5, angle: barARot
            )
            barBPath = Self.rotatedRoundedRectPath(
                cx: barBCX, cy: barBCY, width: barW, height: barH, cornerRadius: barW * 0.5, angle: barBRot
            )

            let pts = Self.interpolatePoints(lomlCorePts, mlCorePts, t: u)
            let cornerR = Self.lerp(lomlDiamondCorner, mlTriCorner, u)
            corePath = Self.roundedPolygonPath(vertices: pts, cornerRadius: cornerR)

            barLogoOpacity = 1.0
            coreLogoOpacity = 1.0
            outTopBar = NSRect(x: 0, y: midY, width: bounds.width, height: capH)
            outBottomBar = NSRect(x: 0, y: midY - capH, width: bounds.width, height: capH)
            realBarAlpha = 0.0
            bodyContentAlpha = 0.0
            controlsShowcaseAlpha = 0.0
            idleShowcaseAlpha = 0.0
        } else if style == .directCrossfadeToIdle || p < stage3End {
            // Stage 3: Music.Log bars expand to Main top/bottom glass bars; Play triangle glides to playPauseButton
            let rawV = (p - morphEnd) / max(0.001, stage3End - morphEnd)
            let v = Self.easeOutCubic(rawV)

            let endBarRadius = min(OriginalDesignTokens.BaseMetrics.glassCornerRadius * scale, capH * 0.5)
            let topVisualW = Self.lerp(mlBarLength, topBarRect.width, v)
            let topVisualH = Self.lerp(mlBarThickness, capH, v)
            let topCX = Self.lerp(midX, topBarRect.midX, v)
            let topCY = Self.lerp(midY + mlBarOffsetY, topBarRect.midY, v)
            let barRadius = Self.lerp(mlBarThickness * 0.5, endBarRadius, v)

            let botVisualW = Self.lerp(mlBarLength, bottomBarRect.width, v)
            let botVisualH = Self.lerp(mlBarThickness, capH, v)
            let botCX = Self.lerp(midX, bottomBarRect.midX, v)
            let botCY = Self.lerp(midY - mlBarOffsetY, bottomBarRect.midY, v)

            barAPath = Self.rotatedRoundedRectPath(
                cx: topCX, cy: topCY, width: topVisualW, height: topVisualH, cornerRadius: barRadius, angle: 0
            )
            barBPath = Self.rotatedRoundedRectPath(
                cx: botCX, cy: botCY, width: botVisualW, height: botVisualH, cornerRadius: barRadius, angle: 0
            )

            let targetPlayR = max(4.0, playButtonRect.height * 0.29)
            let targetPlayPts = Self.playTrianglePoints(
                cx: playButtonRect.midX + playButtonRect.width * 0.02,
                cy: playButtonRect.midY,
                radius: targetPlayR
            )
            let pts = Self.interpolatePoints(mlCorePts, targetPlayPts, t: v)
            let cornerR = Self.lerp(mlTriCorner, max(1.2, targetPlayR * 0.16), v)
            corePath = Self.roundedPolygonPath(vertices: pts, cornerRadius: cornerR)

            // Real glass bars unfold cleanly from the expanding Music.Log bars
            outTopBar = NSRect(x: 0, y: topCY - capH * 0.5, width: bounds.width, height: capH)
            outBottomBar = NSRect(x: 0, y: botCY - capH * 0.5, width: bounds.width, height: capH)

            realBarAlpha = Self.smoothstep((v - 0.52) / 0.40)
            barLogoOpacity = Float(1.0 - Self.smoothstep((v - 0.62) / 0.38))
            bodyContentAlpha = Self.smoothstep((v - 0.22) / 0.68)

            switch style {
            case .revealControlsThenIdle:
                let handoff = Self.smoothstep((v - 0.68) / 0.32)
                coreLogoOpacity = Float(1.0 - handoff)
                controlsShowcaseAlpha = handoff
                idleShowcaseAlpha = 0.0
            case .directCrossfadeToIdle:
                let handoff = Self.smoothstep((v - 0.70) / 0.30)
                coreLogoOpacity = Float(1.0 - handoff)
                controlsShowcaseAlpha = 0.0
                idleShowcaseAlpha = handoff
            }
        } else {
            // Stage 4 (only for revealControlsThenIdle): showcase playback controls briefly, then settle to idle
            let rawW = (p - stage3End) / max(0.001, 1.0 - stage3End)
            barAPath = CGMutablePath()
            barBPath = CGMutablePath()
            corePath = CGMutablePath()
            barLogoOpacity = 0.0
            coreLogoOpacity = 0.0
            outTopBar = topBarRect
            outBottomBar = bottomBarRect
            realBarAlpha = 1.0
            bodyContentAlpha = 1.0

            let holdFraction: CGFloat = 0.42
            if rawW < holdFraction {
                controlsShowcaseAlpha = 1.0
                idleShowcaseAlpha = 0.0
            } else {
                let fade = Self.smoothstep((rawW - holdFraction) / (1.0 - holdFraction))
                controlsShowcaseAlpha = 1.0 - fade
                idleShowcaseAlpha = fade
            }
        }

        let strokeWidth = max(1.0, 1.5 * scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        barALayer.layout(bounds: bounds)
        barBLayer.layout(bounds: bounds)
        coreLayer.layout(bounds: bounds)
        barALayer.update(path: barAPath, opacity: barLogoOpacity, lineWidth: strokeWidth)
        barBLayer.update(path: barBPath, opacity: barLogoOpacity, lineWidth: strokeWidth)
        coreLayer.update(path: corePath, opacity: coreLogoOpacity, lineWidth: strokeWidth)
        CATransaction.commit()

        return LaunchMorphFrameMetrics(
            topBarFrame: outTopBar,
            bottomBarFrame: outBottomBar,
            outerClipRect: bounds,
            realBarAlpha: realBarAlpha,
            bodyContentAlpha: bodyContentAlpha,
            controlsShowcaseAlpha: controlsShowcaseAlpha,
            idleShowcaseAlpha: idleShowcaseAlpha
        )
    }

    // MARK: - Vector Geometry Helpers

    private nonisolated static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    private nonisolated static func smoothstep(_ raw: CGFloat) -> CGFloat {
        let t = min(max(raw, 0.0), 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    private nonisolated static func easeInOutCubic(_ raw: CGFloat) -> CGFloat {
        let t = min(max(raw, 0.0), 1.0)
        return t < 0.5 ? 4.0 * t * t * t : 1.0 - pow(-2.0 * t + 2.0, 3.0) / 2.0
    }

    private nonisolated static func easeOutCubic(_ raw: CGFloat) -> CGFloat {
        let t = min(max(raw, 0.0), 1.0)
        return 1.0 - pow(1.0 - t, 3.0)
    }

    private nonisolated static func diamondPoints(cx: CGFloat, cy: CGFloat, radius: CGFloat) -> [CGPoint] {
        [
            CGPoint(x: cx, y: cy + radius),
            CGPoint(x: cx + radius, y: cy),
            CGPoint(x: cx, y: cy - radius),
            CGPoint(x: cx - radius, y: cy),
        ]
    }

    private nonisolated static func playTrianglePoints(cx: CGFloat, cy: CGFloat, radius: CGFloat) -> [CGPoint] {
        [
            CGPoint(x: cx - radius * 0.65, y: cy + radius * 0.88),
            CGPoint(x: cx + radius * 0.95, y: cy),
            CGPoint(x: cx - radius * 0.65, y: cy - radius * 0.88),
            CGPoint(x: cx - radius * 0.65, y: cy),
        ]
    }

    private nonisolated static func interpolatePoints(_ a: [CGPoint], _ b: [CGPoint], t: CGFloat) -> [CGPoint] {
        zip(a, b).map { p1, p2 in
            CGPoint(x: lerp(p1.x, p2.x, t), y: lerp(p1.y, p2.y, t))
        }
    }

    private nonisolated static func rotatedRoundedRectPath(
        cx: CGFloat,
        cy: CGFloat,
        width: CGFloat,
        height: CGFloat,
        cornerRadius: CGFloat,
        angle: CGFloat
    ) -> CGPath {
        let localRect = CGRect(x: -width * 0.5, y: -height * 0.5, width: width, height: height)
        let cr = min(cornerRadius, min(width, height) * 0.5)
        var transform = CGAffineTransform(translationX: cx, y: cy).rotated(by: angle)
        return CGPath(roundedRect: localRect, cornerWidth: cr, cornerHeight: cr, transform: &transform)
    }

    private nonisolated static func roundedPolygonPath(vertices: [CGPoint], cornerRadius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let count = vertices.count
        guard count >= 3 else { return path }

        for i in 0..<count {
            let prev = vertices[(i - 1 + count) % count]
            let curr = vertices[i]
            let next = vertices[(i + 1) % count]

            let v1 = CGPoint(x: prev.x - curr.x, y: prev.y - curr.y)
            let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
            let l1 = max(hypot(v1.x, v1.y), 1.0)
            let l2 = max(hypot(v2.x, v2.y), 1.0)
            let cr = min(cornerRadius, l1 * 0.42, l2 * 0.42)

            let pIn = CGPoint(x: curr.x + (v1.x / l1) * cr, y: curr.y + (v1.y / l1) * cr)
            let pOut = CGPoint(x: curr.x + (v2.x / l2) * cr, y: curr.y + (v2.y / l2) * cr)

            if i == 0 {
                path.move(to: pIn)
            } else {
                path.addLine(to: pIn)
            }
            path.addQuadCurve(to: pOut, control: curr)
        }

        path.closeSubpath()
        return path
    }
}
