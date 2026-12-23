import AppKit

/// Renders crisp vector template brand icons for **Music.Log** without external bitmap dependencies.
@MainActor
public enum BrandLogoRenderer {

    // Exact 1024x1024 Music.Log geometry from `icon/logo_glyph.svg`:
    //   barA: (208, 196, 608, 104), rx=52
    //   barB: (208, 724, 608, 104), rx=52
    //   core: play_tri_pts(520, 512, 144), cornerRadius=32
    private nonisolated static let cropOrigin: CGFloat = 140.0
    private nonisolated static let cropSpan: CGFloat = 744.0

    /// Returns `true` when the system's top preferred language is Chinese (`zh-*`).
    public nonisolated static func isChinesePreferred(preferredLanguages: [String] = Locale.preferredLanguages) -> Bool {
        preferredLanguages.first?.lowercased().hasPrefix("zh") == true
    }

    /// Returns the localized app display name based on system language (`乐志` for Chinese, `Music.log` otherwise).
    public nonisolated static func localizedAppName(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        isChinesePreferred(preferredLanguages: preferredLanguages) ? "乐志" : "Music.log"
    }

    /// Builds a monochrome macOS menu bar template `NSImage` for the Music.Log 3-element mark.
    public static func makeMenuBarTemplateImage(pointSize: CGFloat = 18.0) -> NSImage {
        makeMusicLogTemplateImage(pointSize: pointSize, origin: cropOrigin, span: cropSpan)
    }

    /// Builds a monochrome template `NSImage` for the Music.Log 3-element app mark with balanced square padding.
    public static func makeAppLogoTemplateImage(pointSize: CGFloat = 64.0) -> NSImage {
        makeMusicLogTemplateImage(pointSize: pointSize, origin: 0.0, span: 1024.0)
    }

    private static func makeMusicLogTemplateImage(pointSize: CGFloat, origin: CGFloat, span: CGFloat) -> NSImage {
        let size = NSSize(width: pointSize, height: pointSize)
        let image = NSImage(size: size, flipped: true) { _ in
            let scale = pointSize / span
            func mapPoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: (x - origin) * scale, y: (y - origin) * scale)
            }
            func mapRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
                NSRect(
                    x: (x - origin) * scale,
                    y: (y - origin) * scale,
                    width: w * scale,
                    height: h * scale
                )
            }

            NSColor.black.setFill()

            let rx = 52.0 * scale
            let topBar = NSBezierPath(roundedRect: mapRect(208, 196, 608, 104), xRadius: rx, yRadius: rx)
            topBar.fill()

            let bottomBar = NSBezierPath(roundedRect: mapRect(208, 724, 608, 104), xRadius: rx, yRadius: rx)
            bottomBar.fill()

            let cx: CGFloat = 520.0
            let cy: CGFloat = 512.0
            let radius: CGFloat = 144.0
            let vertices: [CGPoint] = [
                mapPoint(cx - radius * 0.65, cy - radius * 0.88),
                mapPoint(cx + radius * 0.95, cy),
                mapPoint(cx - radius * 0.65, cy + radius * 0.88),
                mapPoint(cx - radius * 0.65, cy),
            ]
            let corePath = roundedPolygonPath(vertices: vertices, cornerRadius: 32.0 * scale)
            if let cgContext = NSGraphicsContext.current?.cgContext {
                cgContext.saveGState()
                cgContext.addPath(corePath)
                cgContext.fillPath()
                cgContext.restoreGState()
            }

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = localizedAppName()
        return image
    }

    // Exact 1024x1024 LOML geometry from `icon/loml/logo_glyph.svg`:
    //   barA: (176, 272, 88, 480), rx=44
    //   barB: (760, 272, 88, 480), rx=44
    //   centerCore: 45° rotated diamond centered at (512, 512), r=208, cornerRadius=56
    /// Builds a monochrome template `NSImage` for the LOML 3-element mark with balanced square padding.
    public static func makeLOMLTemplateImage(pointSize: CGFloat = 64.0) -> NSImage {
        let size = NSSize(width: pointSize, height: pointSize)
        let image = NSImage(size: size, flipped: true) { _ in
            let scale = pointSize / 1024.0
            func mapPoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x * scale, y: y * scale)
            }
            func mapRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
                NSRect(x: x * scale, y: y * scale, width: w * scale, height: h * scale)
            }

            NSColor.black.setFill()

            let rx = 44.0 * scale
            let leftBar = NSBezierPath(roundedRect: mapRect(176, 272, 88, 480), xRadius: rx, yRadius: rx)
            leftBar.fill()

            let rightBar = NSBezierPath(roundedRect: mapRect(760, 272, 88, 480), xRadius: rx, yRadius: rx)
            rightBar.fill()

            let cx: CGFloat = 512.0
            let cy: CGFloat = 512.0
            let radius: CGFloat = 208.0
            let vertices: [CGPoint] = [
                mapPoint(cx, cy - radius),
                mapPoint(cx + radius, cy),
                mapPoint(cx, cy + radius),
                mapPoint(cx - radius, cy),
            ]
            let corePath = roundedPolygonPath(vertices: vertices, cornerRadius: 56.0 * scale)
            if let cgContext = NSGraphicsContext.current?.cgContext {
                cgContext.saveGState()
                cgContext.addPath(corePath)
                cgContext.fillPath()
                cgContext.restoreGState()
            }

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "LOML"
        return image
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
