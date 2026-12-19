import AppKit
import Domain

// MARK: - PlatformLogoRenderer

/// Renders crisp CoreGraphics/AppKit vector brand logos and monochrome template icons
/// for the 5 canonical music platforms without external bitmap dependencies.
@MainActor
public enum PlatformLogoRenderer {

    /// Returns a badge logo suitable for account center tabs and unauthenticated guide headers.
    /// - Parameters:
    ///   - providerID: The platform identifier.
    ///   - size: Square point dimension of the rendered `NSImage`.
    ///   - colored: When `true`, renders the full-color brand badge with white mark.
    ///              When `false`, renders a monochrome gray silhouette mark.
    public static func makeTabLogo(for providerID: ProviderID, size: CGFloat = 28, colored: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let rect = NSRect(x: 0, y: 0, width: size, height: size)
            let cornerRadius = round(size * 0.24)
            let badgePath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

            if colored {
                ctx.saveGState()
                ctx.addPath(badgePath)
                ctx.clip()
                drawBrandBackground(for: providerID, in: rect, ctx: ctx)
                ctx.restoreGState()

                ctx.saveGState()
                ctx.addPath(badgePath)
                ctx.setStrokeColor(NSColor(white: 1.0, alpha: 0.18).cgColor)
                ctx.setLineWidth(max(0.5, size * 0.02))
                ctx.strokePath()
                ctx.restoreGState()

                drawPlatformGlyph(for: providerID, in: rect, color: .white, ctx: ctx)
            } else {
                ctx.saveGState()
                ctx.addPath(badgePath)
                ctx.setFillColor(NSColor(white: 1.0, alpha: 0.07).cgColor)
                ctx.fillPath()
                ctx.addPath(badgePath)
                ctx.setStrokeColor(NSColor(white: 1.0, alpha: 0.12).cgColor)
                ctx.setLineWidth(max(0.5, size * 0.02))
                ctx.strokePath()
                ctx.restoreGState()

                drawPlatformGlyph(for: providerID, in: rect, color: NSColor(white: 0.62, alpha: 1.0), ctx: ctx)
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = providerID.displayName
        return image
    }

    /// Returns a monochrome template glyph (`isTemplate = true`) suitable for compact glass bar buttons.
    public static func makeGlassBarIcon(for providerID: ProviderID, pointSize: CGFloat = 10) -> NSImage {
        let canvas = max(10, ceil(pointSize * 1.35))
        let image = NSImage(size: NSSize(width: canvas, height: canvas), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let rect = NSRect(x: 0, y: 0, width: canvas, height: canvas)
            drawPlatformGlyph(for: providerID, in: rect, color: .black, glyphScale: 0.90, ctx: ctx)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = providerID.displayName
        return image
    }

    /// Returns the primary brand accent color for a platform.
    public static func brandColor(for providerID: ProviderID) -> NSColor {
        switch providerID {
        case .appleMusic:
            NSColor(srgbRed: 250.0 / 255.0, green: 35.0 / 255.0, blue: 59.0 / 255.0, alpha: 1.0)
        case .spotify:
            NSColor(srgbRed: 29.0 / 255.0, green: 185.0 / 255.0, blue: 84.0 / 255.0, alpha: 1.0)
        case .youtubeMusic:
            NSColor(srgbRed: 255.0 / 255.0, green: 0.0 / 255.0, blue: 51.0 / 255.0, alpha: 1.0)
        case .qqMusic:
            NSColor(srgbRed: 49.0 / 255.0, green: 194.0 / 255.0, blue: 124.0 / 255.0, alpha: 1.0)
        case .neteaseMusic:
            NSColor(srgbRed: 230.0 / 255.0, green: 0.0 / 255.0, blue: 38.0 / 255.0, alpha: 1.0)
        default:
            NSColor(white: 0.45, alpha: 1.0)
        }
    }

    // MARK: - Background Gradient

    private static func drawBrandBackground(for providerID: ProviderID, in rect: NSRect, ctx: CGContext) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let colors: [CGColor] = switch providerID {
        case .appleMusic:
            [
                NSColor(srgbRed: 251.0 / 255.0, green: 92.0 / 255.0, blue: 116.0 / 255.0, alpha: 1.0).cgColor,
                NSColor(srgbRed: 250.0 / 255.0, green: 35.0 / 255.0, blue: 59.0 / 255.0, alpha: 1.0).cgColor
            ]
        case .spotify:
            [
                NSColor(srgbRed: 35.0 / 255.0, green: 210.0 / 255.0, blue: 96.0 / 255.0, alpha: 1.0).cgColor,
                NSColor(srgbRed: 23.0 / 255.0, green: 168.0 / 255.0, blue: 74.0 / 255.0, alpha: 1.0).cgColor
            ]
        case .youtubeMusic:
            [
                NSColor(srgbRed: 255.0 / 255.0, green: 36.0 / 255.0, blue: 76.0 / 255.0, alpha: 1.0).cgColor,
                NSColor(srgbRed: 218.0 / 255.0, green: 0.0 / 255.0, blue: 42.0 / 255.0, alpha: 1.0).cgColor
            ]
        case .qqMusic:
            [
                NSColor(srgbRed: 58.0 / 255.0, green: 212.0 / 255.0, blue: 138.0 / 255.0, alpha: 1.0).cgColor,
                NSColor(srgbRed: 35.0 / 255.0, green: 173.0 / 255.0, blue: 108.0 / 255.0, alpha: 1.0).cgColor
            ]
        case .neteaseMusic:
            [
                NSColor(srgbRed: 242.0 / 255.0, green: 32.0 / 255.0, blue: 62.0 / 255.0, alpha: 1.0).cgColor,
                NSColor(srgbRed: 204.0 / 255.0, green: 0.0 / 255.0, blue: 32.0 / 255.0, alpha: 1.0).cgColor
            ]
        default:
            [
                NSColor(white: 0.42, alpha: 1.0).cgColor,
                NSColor(white: 0.30, alpha: 1.0).cgColor
            ]
        }

        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.minX, y: rect.minY),
                end: CGPoint(x: rect.maxX, y: rect.maxY),
                options: []
            )
        } else {
            ctx.setFillColor(brandColor(for: providerID).cgColor)
            ctx.fill(rect)
        }
    }

    // MARK: - Vector Glyphs (normalized inside 0..100 box)

    private static func drawPlatformGlyph(
        for providerID: ProviderID,
        in rect: NSRect,
        color: NSColor,
        glyphScale: CGFloat = 0.62,
        ctx: CGContext
    ) {
        let side = min(rect.width, rect.height) * glyphScale
        let originX = rect.midX - side * 0.5
        let originY = rect.midY - side * 0.5
        let glyphRect = NSRect(x: originX, y: originY, width: side, height: side)

        switch providerID {
        case .appleMusic:
            drawAppleLogoGlyph(in: glyphRect, color: color)
        case .spotify:
            drawSpotifyGlyph(in: glyphRect, color: color, ctx: ctx)
        case .youtubeMusic:
            drawYouTubeMusicGlyph(in: glyphRect, color: color, ctx: ctx)
        case .qqMusic:
            drawQQMusicGlyph(in: glyphRect, color: color, ctx: ctx)
        case .neteaseMusic:
            drawNetEaseMusicGlyph(in: glyphRect, color: color, ctx: ctx)
        default:
            drawFallbackMusicNoteGlyph(in: glyphRect, color: color)
        }
    }

    private static func drawAppleLogoGlyph(in rect: NSRect, color: NSColor) {
        let cfg = NSImage.SymbolConfiguration(pointSize: rect.height * 0.96, weight: .bold)
        if let sym = NSImage(systemSymbolName: "apple.logo", accessibilityDescription: "Apple Music")?
            .withSymbolConfiguration(cfg) {
            let tinted = tintImage(sym, color: color)
            let symSize = tinted.size
            let fitScale = min(rect.width / max(1, symSize.width), rect.height / max(1, symSize.height))
            let drawW = symSize.width * fitScale
            let drawH = symSize.height * fitScale
            let drawRect = NSRect(
                x: rect.midX - drawW * 0.5,
                y: rect.midY - drawH * 0.5,
                width: drawW,
                height: drawH
            )
            tinted.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
        } else {
            drawFallbackMusicNoteGlyph(in: rect, color: color)
        }
    }

    private static func drawSpotifyGlyph(in rect: NSRect, color: NSColor, ctx: CGContext) {
        // Three gently curved upward-tilted acoustic wave arcs (classic Spotify mark)
        let s = rect.width / 100.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }

        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineCap(.round)

        // Top (widest) wave
        ctx.setLineWidth(max(1.2, 11.5 * s))
        ctx.move(to: pt(12, 30))
        ctx.addQuadCurve(to: pt(88, 37), control: pt(52, 16))
        ctx.strokePath()

        // Middle wave
        ctx.setLineWidth(max(1.1, 10.0 * s))
        ctx.move(to: pt(19, 53))
        ctx.addQuadCurve(to: pt(81, 59), control: pt(52, 41))
        ctx.strokePath()

        // Bottom (shortest) wave
        ctx.setLineWidth(max(1.0, 8.8 * s))
        ctx.move(to: pt(26, 74))
        ctx.addQuadCurve(to: pt(74, 78), control: pt(51, 65))
        ctx.strokePath()

        ctx.restoreGState()
    }

    private static func drawYouTubeMusicGlyph(in rect: NSRect, color: NSColor, ctx: CGContext) {
        // Outer circle + inner concentric ring + centered play triangle
        let s = rect.width / 100.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }

        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)

        // Outer ring
        ctx.setLineWidth(max(1.1, 8.5 * s))
        let outerRect = CGRect(x: rect.minX + 6 * s, y: rect.minY + 6 * s, width: 88 * s, height: 88 * s)
        ctx.strokeEllipse(in: outerRect)

        // Inner subtle ring (clear at tab size, still clean at small glass bar size)
        ctx.setLineWidth(max(0.8, 5.5 * s))
        let innerRect = CGRect(x: rect.minX + 21 * s, y: rect.minY + 21 * s, width: 58 * s, height: 58 * s)
        ctx.strokeEllipse(in: innerRect)

        // Play triangle
        ctx.beginPath()
        ctx.move(to: pt(41, 34))
        ctx.addLine(to: pt(68, 50))
        ctx.addLine(to: pt(41, 66))
        ctx.closePath()
        ctx.fillPath()

        ctx.restoreGState()
    }

    private static func drawQQMusicGlyph(in rect: NSRect, color: NSColor, ctx: CGContext) {
        // Stylized single angled eighth note inspired by QQ Music's emblem
        let s = rect.width / 100.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }

        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Note head (tilted oval)
        ctx.saveGState()
        let headCenter = pt(37, 74)
        ctx.translateBy(x: headCenter.x, y: headCenter.y)
        ctx.rotate(by: -0.30)
        let headRect = CGRect(x: -20 * s, y: -14 * s, width: 40 * s, height: 28 * s)
        ctx.fillEllipse(in: headRect)
        ctx.restoreGState()

        // Vertical stem
        ctx.setLineWidth(max(1.4, 13.0 * s))
        ctx.move(to: pt(52, 70))
        ctx.addLine(to: pt(52, 16))
        ctx.strokePath()

        // Curved flag sweeping to the right
        ctx.setLineWidth(max(1.3, 12.5 * s))
        ctx.move(to: pt(52, 18))
        ctx.addCurve(to: pt(80, 42), control1: pt(68, 18), control2: pt(80, 27))
        ctx.strokePath()

        ctx.restoreGState()
    }

    private static func drawNetEaseMusicGlyph(in rect: NSRect, color: NSColor, ctx: CGContext) {
        // Stylized vinyl swirl note emblem inspired by NetEase Cloud Music
        let s = rect.width / 100.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }

        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Open outer vinyl arc
        ctx.setLineWidth(max(1.2, 9.5 * s))
        let outerCenter = pt(49, 54)
        ctx.addArc(
            center: outerCenter,
            radius: 34 * s,
            startAngle: -1.15,
            endAngle: 3.45,
            clockwise: false
        )
        ctx.strokePath()

        // Inner swirl curling from center up into the top loop
        ctx.setLineWidth(max(1.1, 8.8 * s))
        ctx.move(to: pt(48, 54))
        ctx.addArc(
            center: pt(49, 54),
            radius: 15 * s,
            startAngle: 0.25,
            endAngle: 4.55,
            clockwise: false
        )
        ctx.strokePath()

        // Rising stem connecting inner swirl upward to the curved hook
        ctx.beginPath()
        ctx.move(to: pt(52, 39))
        ctx.addCurve(to: pt(60, 14), control1: pt(50, 26), control2: pt(53, 15))
        ctx.addCurve(to: pt(76, 22), control1: pt(67, 13), control2: pt(73, 16))
        ctx.strokePath()

        ctx.restoreGState()
    }

    private static func drawFallbackMusicNoteGlyph(in rect: NSRect, color: NSColor) {
        let cfg = NSImage.SymbolConfiguration(pointSize: rect.height * 0.85, weight: .semibold)
        if let sym = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg) {
            let tinted = tintImage(sym, color: color)
            tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
        }
    }

    private static func tintImage(_ image: NSImage, color: NSColor) -> NSImage {
        let out = NSImage(size: image.size)
        out.lockFocus()
        let rect = NSRect(origin: .zero, size: image.size)
        image.draw(in: rect)
        color.set()
        rect.fill(using: .sourceAtop)
        out.unlockFocus()
        out.isTemplate = false
        return out
    }
}
