import AppKit
import Testing
@testable import DesignSystem

@Suite("BrandLogoRenderer")
@MainActor
struct BrandLogoRendererTests {

    @Test("Menu bar template image renders crisp Music.Log vector with transparent background")
    func menuBarTemplateImageRendersCleanly() throws {
        let image = BrandLogoRenderer.makeMenuBarTemplateImage()
        #expect(image.size == NSSize(width: 18, height: 18))
        #expect(image.isTemplate)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 36,
            pixelsHigh: 36,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            Issue.record("Failed to allocate NSBitmapImageRep")
            return
        }

        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()

        let corner = try #require(rep.colorAt(x: 0, y: 0))
        #expect(corner.alphaComponent == 0)

        var opaqueCount = 0
        for y in 0..<36 {
            for x in 0..<36 {
                if let px = rep.colorAt(x: x, y: y), px.alphaComponent > 0.1 {
                    opaqueCount += 1
                }
            }
        }
        #expect(opaqueCount > 0)
        #expect(opaqueCount < 36 * 36)
    }

    @Test("LOML template image renders crisp 3-element mark with transparent background")
    func lomlTemplateImageRendersCleanly() throws {
        let image = BrandLogoRenderer.makeLOMLTemplateImage()
        #expect(image.size == NSSize(width: 64, height: 64))
        #expect(image.isTemplate)
        #expect(image.accessibilityDescription == "LOML")

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 64,
            pixelsHigh: 64,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            Issue.record("Failed to allocate NSBitmapImageRep")
            return
        }

        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()

        let corner = try #require(rep.colorAt(x: 0, y: 0))
        #expect(corner.alphaComponent == 0)

        let center = try #require(rep.colorAt(x: 32, y: 32))
        #expect(center.alphaComponent > 0.9)

        let leftArm = try #require(rep.colorAt(x: 13, y: 32))
        #expect(leftArm.alphaComponent > 0.9)

        let rightArm = try #require(rep.colorAt(x: 50, y: 32))
        #expect(rightArm.alphaComponent > 0.9)

        var opaqueCount = 0
        for y in 0..<64 {
            for x in 0..<64 {
                if let px = rep.colorAt(x: x, y: y), px.alphaComponent > 0.1 {
                    opaqueCount += 1
                }
            }
        }
        #expect(opaqueCount > 0)
        #expect(opaqueCount < 64 * 64)
    }

    @Test("LaunchLogoMorphOverlayView evaluates revealControlsThenIdle & directCrossfadeToIdle stage curves")
    func launchLogoMorphOverlayEvaluatesBothVariants() {
        let overlay = LaunchLogoMorphOverlayView(frame: NSRect(x: 0, y: 0, width: 396, height: 127))
        let bounds = overlay.bounds
        let topBar = NSRect(x: 0, y: 103, width: 396, height: 24)
        let bottomBar = NSRect(x: 0, y: 0, width: 396, height: 24)
        let playRect = NSRect(x: 196, y: 58, width: 33.6, height: 33.6)

        // Reveal variant: Stage 4 (p=0.83) shows controlsShowcaseAlpha=1.0, p=1.0 settles idleShowcaseAlpha=1.0
        let s1 = overlay.update(progress: 0.06, style: .revealControlsThenIdle, bounds: bounds, topBarRect: topBar, bottomBarRect: bottomBar, playButtonRect: playRect, scale: 1.2)
        #expect(s1.realBarAlpha == 0.0)
        #expect(s1.bodyContentAlpha == 0.0)

        let s4Hold = overlay.update(progress: 0.83, style: .revealControlsThenIdle, bounds: bounds, topBarRect: topBar, bottomBarRect: bottomBar, playButtonRect: playRect, scale: 1.2)
        #expect(s4Hold.realBarAlpha == 1.0)
        #expect(s4Hold.controlsShowcaseAlpha == 1.0)
        #expect(s4Hold.idleShowcaseAlpha == 0.0)

        let s4End = overlay.update(progress: 1.0, style: .revealControlsThenIdle, bounds: bounds, topBarRect: topBar, bottomBarRect: bottomBar, playButtonRect: playRect, scale: 1.2)
        #expect(s4End.controlsShowcaseAlpha == 0.0)
        #expect(s4End.idleShowcaseAlpha == 1.0)

        // Direct variant: skips controls showcase and crossfades directly to idle
        let dMid = overlay.update(progress: 0.90, style: .directCrossfadeToIdle, bounds: bounds, topBarRect: topBar, bottomBarRect: bottomBar, playButtonRect: playRect, scale: 1.2)
        #expect(dMid.controlsShowcaseAlpha == 0.0)
        #expect(dMid.idleShowcaseAlpha > 0.0)

        let dEnd = overlay.update(progress: 1.0, style: .directCrossfadeToIdle, bounds: bounds, topBarRect: topBar, bottomBarRect: bottomBar, playButtonRect: playRect, scale: 1.2)
        #expect(dEnd.controlsShowcaseAlpha == 0.0)
        #expect(dEnd.idleShowcaseAlpha == 1.0)
        #expect(dEnd.topBarFrame == topBar)
        #expect(dEnd.bottomBarFrame == bottomBar)
    }

    @Test("Localized app name switches between 乐志 (Chinese) and Music.log (English/other)")
    func localizedAppNameMatchesSystemLanguage() {
        #expect(BrandLogoRenderer.localizedAppName(preferredLanguages: ["zh-Hans-CN"]) == "乐志")
        #expect(BrandLogoRenderer.localizedAppName(preferredLanguages: ["zh-Hant-TW"]) == "乐志")
        #expect(BrandLogoRenderer.localizedAppName(preferredLanguages: ["zh-HK"]) == "乐志")
        #expect(BrandLogoRenderer.localizedAppName(preferredLanguages: ["en-US"]) == "Music.log")
        #expect(BrandLogoRenderer.localizedAppName(preferredLanguages: ["en"]) == "Music.log")
        #expect(BrandLogoRenderer.localizedAppName(preferredLanguages: ["ja-JP"]) == "Music.log")
        #expect(BrandLogoRenderer.localizedAppName(preferredLanguages: []) == "Music.log")
    }
}
