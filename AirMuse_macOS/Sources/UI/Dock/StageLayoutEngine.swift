import CoreGraphics
import Foundation
import DesignSystem

// MARK: - StagePlacement

public enum StagePlacement: String, Sendable, Equatable {
    case top
    case bottom
    case left
    case right
}

// MARK: - LyricsRelativeAnchor

public enum HorizontalAnchor: String, Sendable, Equatable {
    case left
    case center
    case right
    case leadingOfPlayer   // anchors lyrics.maxX relative to player.minX
    case trailingOfPlayer  // anchors lyrics.minX relative to player.maxX
}

public enum VerticalAnchor: String, Sendable, Equatable {
    case top    // anchors lyrics.maxY relative to player.minY (lyrics below player)
    case bottom // anchors lyrics.minY relative to player.maxY (lyrics above player)
}

/// Edge/alignment-anchored relative position of the lyrics panel relative to the main/mini player.
/// Preserves alignment and prevents overlap across height/width changes (e.g. Full ↔ Mini lyrics, Normal ↔ Mini player).
public struct LyricsRelativeAnchor: Sendable, Equatable {
    public var horizontal: HorizontalAnchor
    public var vertical: VerticalAnchor
    public var dx: CGFloat
    public var dy: CGFloat

    public init(horizontal: HorizontalAnchor, vertical: VerticalAnchor, dx: CGFloat, dy: CGFloat) {
        self.horizontal = horizontal
        self.vertical = vertical
        self.dx = dx
        self.dy = dy
    }

    public func scaled(by factor: CGFloat) -> LyricsRelativeAnchor {
        LyricsRelativeAnchor(horizontal: horizontal, vertical: vertical, dx: dx * factor, dy: dy * factor)
    }

    public func resolveRect(size: CGSize, relativeTo playerRect: CGRect) -> CGRect {
        let x: CGFloat
        switch horizontal {
        case .left:
            x = playerRect.minX + dx
        case .center:
            x = playerRect.midX + dx - size.width * 0.5
        case .right:
            x = playerRect.maxX + dx - size.width
        case .leadingOfPlayer:
            x = (playerRect.minX + dx) - size.width
        case .trailingOfPlayer:
            x = playerRect.maxX + dx
        }
        let y: CGFloat
        switch vertical {
        case .top:
            y = (playerRect.minY + dy) - size.height
        case .bottom:
            y = playerRect.maxY + dy
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    public static func capture(lyricsRect: CGRect, relativeTo playerRect: CGRect) -> LyricsRelativeAnchor {
        let vertical: VerticalAnchor
        let dy: CGFloat
        if lyricsRect.minY >= playerRect.maxY - 1.0 {
            vertical = .bottom
            dy = lyricsRect.minY - playerRect.maxY
        } else if lyricsRect.maxY <= playerRect.minY + 1.0 {
            vertical = .top
            dy = lyricsRect.maxY - playerRect.minY
        } else {
            // Side-by-side: anchor bottom relative to player.maxY so top edges stay aligned when player expands downward
            vertical = .bottom
            dy = lyricsRect.minY - playerRect.maxY
        }

        let horizontal: HorizontalAnchor
        let dx: CGFloat
        if lyricsRect.minX >= playerRect.maxX - 1.0 {
            horizontal = .trailingOfPlayer
            dx = lyricsRect.minX - playerRect.maxX
        } else if lyricsRect.maxX <= playerRect.minX + 1.0 {
            horizontal = .leadingOfPlayer
            dx = lyricsRect.maxX - playerRect.minX
        } else {
            let leftDist = abs(lyricsRect.minX - playerRect.minX)
            let centerDist = abs(lyricsRect.midX - playerRect.midX)
            let rightDist = abs(lyricsRect.maxX - playerRect.maxX)

            if leftDist <= centerDist && leftDist <= rightDist {
                horizontal = .left
                dx = lyricsRect.minX - playerRect.minX
            } else if rightDist <= centerDist {
                horizontal = .right
                dx = lyricsRect.maxX - playerRect.maxX
            } else {
                horizontal = .center
                dx = lyricsRect.midX - playerRect.midX
            }
        }

        return LyricsRelativeAnchor(horizontal: horizontal, vertical: vertical, dx: dx, dy: dy)
    }
}

// MARK: - StageLayoutInput

public struct StageLayoutInput: Sendable, Equatable {
    public var uiScale: CGFloat
    public var playerScreenOrigin: CGPoint
    public var playerSize: CGSize
    public var visualizerSize: CGSize
    public var lyricsSize: CGSize
    public var librarySize: CGSize
    public var isMiniMode: Bool
    public var isVisualizerVisible: Bool
    public var isLyricsVisible: Bool
    public var isLibraryVisible: Bool
    public var visualizerPlacement: StagePlacement
    public var lyricsPlacement: StagePlacement
    public var libraryPlacement: StagePlacement
    public var customVisualizerOffset: CGPoint?
    public var customLyricsOffset: CGPoint?
    public var customLyricsAnchor: LyricsRelativeAnchor?
    public var customLibraryOffset: CGPoint?
    public var activeDragVisualizerOrigin: CGPoint?
    public var activeDragLyricsOrigin: CGPoint?
    public var activeDragLibraryOrigin: CGPoint?

    public init(
        uiScale: CGFloat,
        playerScreenOrigin: CGPoint,
        playerSize: CGSize,
        lyricsSize: CGSize,
        librarySize: CGSize,
        isMiniMode: Bool,
        isLyricsVisible: Bool,
        isLibraryVisible: Bool,
        lyricsPlacement: StagePlacement = .bottom,
        libraryPlacement: StagePlacement = .right,
        customLyricsOffset: CGPoint? = nil,
        customLyricsAnchor: LyricsRelativeAnchor? = nil,
        customLibraryOffset: CGPoint? = nil,
        activeDragLyricsOrigin: CGPoint? = nil,
        activeDragLibraryOrigin: CGPoint? = nil,
        visualizerSize: CGSize = .zero,
        isVisualizerVisible: Bool = false,
        visualizerPlacement: StagePlacement = .bottom,
        customVisualizerOffset: CGPoint? = nil,
        activeDragVisualizerOrigin: CGPoint? = nil
    ) {
        self.uiScale = uiScale
        self.playerScreenOrigin = playerScreenOrigin
        self.playerSize = playerSize
        self.visualizerSize = visualizerSize
        self.lyricsSize = lyricsSize
        self.librarySize = librarySize
        self.isMiniMode = isMiniMode
        self.isVisualizerVisible = isVisualizerVisible
        self.isLyricsVisible = isLyricsVisible
        self.isLibraryVisible = isLibraryVisible
        self.visualizerPlacement = visualizerPlacement
        self.lyricsPlacement = lyricsPlacement
        self.libraryPlacement = libraryPlacement
        self.customVisualizerOffset = customVisualizerOffset
        self.customLyricsOffset = customLyricsOffset
        self.customLyricsAnchor = customLyricsAnchor
        self.customLibraryOffset = customLibraryOffset
        self.activeDragVisualizerOrigin = activeDragVisualizerOrigin
        self.activeDragLyricsOrigin = activeDragLyricsOrigin
        self.activeDragLibraryOrigin = activeDragLibraryOrigin
    }
}

// MARK: - StageLayoutOutput

public struct StageLayoutOutput: Sendable, Equatable {
    /// Host window frame in screen coordinates.
    public var hostFrame: CGRect
    /// Player slot frame in host-local coordinates.
    public var playerFrame: CGRect
    /// Visualizer (4th panel) module frame in host-local coordinates (`.zero` if hidden).
    public var visualizerFrame: CGRect
    /// Lyrics module frame in host-local coordinates (`.zero` if hidden).
    public var lyricsFrame: CGRect
    /// Library module frame in host-local coordinates (`.zero` if hidden).
    public var libraryFrame: CGRect
    /// Active hit-testable module frames in host-local coordinates (excludes hidden modules and empty gaps).
    public var interactiveHitFrames: [CGRect]

    public init(
        hostFrame: CGRect,
        playerFrame: CGRect,
        lyricsFrame: CGRect,
        libraryFrame: CGRect,
        interactiveHitFrames: [CGRect],
        visualizerFrame: CGRect = .zero
    ) {
        self.hostFrame = hostFrame
        self.playerFrame = playerFrame
        self.visualizerFrame = visualizerFrame
        self.lyricsFrame = lyricsFrame
        self.libraryFrame = libraryFrame
        self.interactiveHitFrames = interactiveHitFrames
    }
}

// MARK: - SnapResult

public struct StageSnapResult: Sendable, Equatable {
    public var snappedOffset: CGPoint?
    public var targetScreenRect: CGRect?
    public var didSnap: Bool
}

// MARK: - StageLayoutEngine

/// Pure geometry solver for UnifiedStageController (A02 / M02 / M11 / M12 / M13 / M14 / M25).
/// Computes stage frames, anchor-preserved mode transitions, multi-screen clamping,
/// magnetic snap targets with hysteresis, and strict hit-test masks.
public enum StageLayoutEngine {

    public static func solve(_ input: StageLayoutInput) -> StageLayoutOutput {
        let playerLocal = CGRect(origin: .zero, size: input.playerSize)
        var rects: [CGRect] = [playerLocal]

        var visualizerLocal = CGRect.zero
        if input.isVisualizerVisible && input.visualizerSize.width > 1 && input.visualizerSize.height > 1 {
            if let dragOrigin = input.activeDragVisualizerOrigin {
                let rel = CGPoint(
                    x: dragOrigin.x - input.playerScreenOrigin.x,
                    y: dragOrigin.y - input.playerScreenOrigin.y
                )
                visualizerLocal = CGRect(origin: rel, size: input.visualizerSize)
            } else if let custom = input.customVisualizerOffset {
                visualizerLocal = CGRect(origin: custom, size: input.visualizerSize)
            } else {
                visualizerLocal = place(size: input.visualizerSize, relativeTo: playerLocal, side: input.visualizerPlacement)
            }
            rects.append(visualizerLocal)
        }

        var lyricsLocal = CGRect.zero
        if input.isLyricsVisible {
            if let dragOrigin = input.activeDragLyricsOrigin {
                let rel = CGPoint(
                    x: dragOrigin.x - input.playerScreenOrigin.x,
                    y: dragOrigin.y - input.playerScreenOrigin.y
                )
                lyricsLocal = CGRect(origin: rel, size: input.lyricsSize)
            } else if let anchor = input.customLyricsAnchor {
                lyricsLocal = anchor.resolveRect(size: input.lyricsSize, relativeTo: playerLocal)
            } else if let custom = input.customLyricsOffset {
                lyricsLocal = CGRect(origin: custom, size: input.lyricsSize)
            } else {
                // When the 4th panel is visible at the default bottom slot, Lyrics docks directly below it.
                let anchor: CGRect
                if visualizerLocal != .zero && input.customVisualizerOffset == nil && input.activeDragVisualizerOrigin == nil && input.lyricsPlacement == input.visualizerPlacement {
                    anchor = visualizerLocal
                } else {
                    anchor = playerLocal
                }
                lyricsLocal = place(size: input.lyricsSize, relativeTo: anchor, side: input.lyricsPlacement)
            }
            rects.append(lyricsLocal)
        }

        var libraryLocal = CGRect.zero
        if input.isLibraryVisible {
            if let dragOrigin = input.activeDragLibraryOrigin {
                let rel = CGPoint(
                    x: dragOrigin.x - input.playerScreenOrigin.x,
                    y: dragOrigin.y - input.playerScreenOrigin.y
                )
                libraryLocal = CGRect(origin: rel, size: input.librarySize)
            } else if let custom = input.customLibraryOffset {
                libraryLocal = CGRect(origin: custom, size: input.librarySize)
            } else {
                var anchor = playerLocal
                if input.isLyricsVisible && input.libraryPlacement == input.lyricsPlacement {
                    anchor = lyricsLocal
                } else if visualizerLocal != .zero && input.libraryPlacement == input.visualizerPlacement {
                    anchor = visualizerLocal
                }
                libraryLocal = place(size: input.librarySize, relativeTo: anchor, side: input.libraryPlacement)
            }
            rects.append(libraryLocal)
        }

        let unionRect = rects.dropFirst().reduce(rects[0]) { $0.union($1) }
        let shiftX = -unionRect.minX
        let shiftY = -unionRect.minY

        let finalPlayer = playerLocal.offsetBy(dx: shiftX, dy: shiftY)
        let finalVisualizer = visualizerLocal != .zero ? visualizerLocal.offsetBy(dx: shiftX, dy: shiftY) : .zero
        let finalLyrics = input.isLyricsVisible ? lyricsLocal.offsetBy(dx: shiftX, dy: shiftY) : .zero
        let finalLibrary = input.isLibraryVisible ? libraryLocal.offsetBy(dx: shiftX, dy: shiftY) : .zero

        let hostOrigin = CGPoint(
            x: input.playerScreenOrigin.x + unionRect.minX,
            y: input.playerScreenOrigin.y + unionRect.minY
        )
        let hostFrame = CGRect(origin: hostOrigin, size: unionRect.size)

        var hitFrames: [CGRect] = [finalPlayer]
        if finalVisualizer != .zero { hitFrames.append(finalVisualizer) }
        if input.isLyricsVisible { hitFrames.append(finalLyrics) }
        if input.isLibraryVisible { hitFrames.append(finalLibrary) }

        return StageLayoutOutput(
            hostFrame: hostFrame,
            playerFrame: finalPlayer,
            lyricsFrame: finalLyrics,
            libraryFrame: finalLibrary,
            interactiveHitFrames: hitFrames,
            visualizerFrame: finalVisualizer
        )
    }

    public static func place(size: CGSize, relativeTo anchor: CGRect, side: StagePlacement) -> CGRect {
        switch side {
        case .bottom:
            return CGRect(x: anchor.minX, y: anchor.minY - size.height, width: size.width, height: size.height)
        case .top:
            return CGRect(x: anchor.minX, y: anchor.maxY, width: size.width, height: size.height)
        case .right:
            return CGRect(x: anchor.maxX, y: anchor.maxY - size.height, width: size.width, height: size.height)
        case .left:
            return CGRect(x: anchor.minX - size.width, y: anchor.maxY - size.height, width: size.width, height: size.height)
        }
    }

    /// Computes a new player screen origin that preserves the top-center anchor across height transitions
    /// (e.g. Normal ↔ Mini), clamping within the active screen's visible frame if the expanded body
    /// would extend below or past screen edges.
    public static func anchoredOriginForHeightChange(
        currentOrigin: CGPoint,
        oldSize: CGSize,
        newSize: CGSize,
        visibleFrames: [CGRect]
    ) -> CGPoint {
        let topY = currentOrigin.y + oldSize.height
        let midX = currentOrigin.x + oldSize.width * 0.5
        let rawOrigin = CGPoint(
            x: midX - newSize.width * 0.5,
            y: topY - newSize.height
        )
        return clampOrigin(rawOrigin, size: newSize, visibleFrames: visibleFrames)
    }

    /// Returns the authoritative screen `visibleFrame` for `rect` (preferring the screen containing its center,
    /// then largest intersection area, then nearest screen).
    public static func primaryScreenVisibleFrame(
        for rect: CGRect,
        visibleFrames: [CGRect]
    ) -> CGRect? {
        guard !visibleFrames.isEmpty else { return nil }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        if let containing = visibleFrames.first(where: { $0.contains(center) }) {
            return containing
        }
        var bestFrame: CGRect?
        var bestArea: CGFloat = 0
        for vf in visibleFrames {
            let inter = vf.intersection(rect)
            if !inter.isNull {
                let area = inter.width * inter.height
                if area > bestArea {
                    bestArea = area
                    bestFrame = vf
                }
            }
        }
        if let bestFrame {
            return bestFrame
        }
        return visibleFrames.min(by: { a, b in
            hypot(a.midX - center.x, a.midY - center.y) < hypot(b.midX - center.x, b.midY - center.y)
        }) ?? visibleFrames[0]
    }

    /// Clamps `origin` for a rect of `size` to the best-matching screen `visibleFrame`
    /// (supports multi-screen, mixed scales, and negative coordinates).
    public static func clampOrigin(
        _ origin: CGPoint,
        size: CGSize,
        visibleFrames: [CGRect]
    ) -> CGPoint {
        let rect = CGRect(origin: origin, size: size)
        guard let targetVF = primaryScreenVisibleFrame(for: rect, visibleFrames: visibleFrames) else {
            return origin
        }

        let maxX = max(targetVF.minX, targetVF.maxX - size.width)
        let maxY = max(targetVF.minY, targetVF.maxY - size.height)
        return CGPoint(
            x: min(max(origin.x, targetVF.minX), maxX),
            y: min(max(origin.y, targetVF.minY), maxY)
        )
    }

    /// Chooses adaptive placement for Library in Mini mode based on available space around the player.
    public static func adaptiveLibraryPlacementForMiniMode(
        playerRect: CGRect,
        librarySize: CGSize,
        visibleFrame: CGRect
    ) -> StagePlacement {
        let topSpace = visibleFrame.maxY - playerRect.maxY
        let bottomSpace = playerRect.minY - visibleFrame.minY
        let rightSpace = visibleFrame.maxX - playerRect.maxX
        let leftSpace = playerRect.minX - visibleFrame.minX

        if topSpace >= librarySize.height { return .top }
        if bottomSpace >= librarySize.height { return .bottom }
        if rightSpace >= librarySize.width { return .right }
        if leftSpace >= librarySize.width { return .left }

        let candidates: [(StagePlacement, CGFloat)] = [
            (.top, topSpace - librarySize.height),
            (.bottom, bottomSpace - librarySize.height),
            (.right, rightSpace - librarySize.width),
            (.left, leftSpace - librarySize.width),
        ]
        return candidates.max(by: { $0.1 < $1.1 })?.0 ?? .bottom
    }

    /// Computes the magnetic snap candidate for a dragged module with enter/exit hysteresis
    /// and strict non-overlap against the player and any other visible module.
    public static func computeSnap(
        movedSize: CGSize,
        droppedOrigin: CGPoint,
        playerScreenRect: CGRect,
        otherModuleScreenRect: CGRect?,
        uiScale: CGFloat,
        wasAlreadySnapped: Bool,
        visibleFrames: [CGRect] = []
    ) -> StageSnapResult {
        let droppedRect = CGRect(origin: droppedOrigin, size: movedSize)
        var targets: [CGRect] = [playerScreenRect]
        if let other = otherModuleScreenRect {
            targets.append(other)
        }

        let enterThreshold = MotionTokens.Thresholds.snapEnterDistance * uiScale
        let alignThreshold = enterThreshold + (wasAlreadySnapped ? MotionTokens.Thresholds.snapExitHysteresis * uiScale : 0)

        var bestRect: CGRect?
        var bestDist = CGFloat.greatestFiniteMagnitude

        for target in targets {
            let candidates = candidateSnapRects(
                for: movedSize,
                droppedRect: droppedRect,
                against: target,
                alignThreshold: alignThreshold
            )
            for cand in candidates {
                if cand.insetBy(dx: 1.0, dy: 1.0).intersects(playerScreenRect) { continue }
                if let other = otherModuleScreenRect, cand.insetBy(dx: 1.0, dy: 1.0).intersects(other) { continue }

                // Reject candidates that push off the authoritative screen(s)
                if visibleFrames.count == 1, let mainVF = visibleFrames.first {
                    let staysOnMainScreen = cand.minX >= mainVF.minX - 1.0
                        && cand.maxX <= mainVF.maxX + 1.0
                        && cand.minY >= mainVF.minY - 1.0
                        && cand.maxY <= mainVF.maxY + 1.0
                    if !staysOnMainScreen { continue }
                } else if !visibleFrames.isEmpty {
                    let onAnyScreen = visibleFrames.contains { $0.intersects(cand.insetBy(dx: 8.0, dy: 8.0)) }
                    if !onAnyScreen { continue }
                }

                let dist = hypot(cand.midX - droppedRect.midX, cand.midY - droppedRect.midY)
                if dist < bestDist {
                    bestDist = dist
                    bestRect = cand
                }
            }
        }

        guard let snapped = bestRect else {
            return StageSnapResult(snappedOffset: nil, targetScreenRect: nil, didSnap: false)
        }
        let offset = CGPoint(
            x: snapped.minX - playerScreenRect.minX,
            y: snapped.minY - playerScreenRect.minY
        )
        return StageSnapResult(snappedOffset: offset, targetScreenRect: snapped, didSnap: true)
    }

    /// Generates strictly flush-aligned edge-touching candidates (left, right, bottom, top of `target`):
    /// - Left & Right: strictly top-aligned (`maxY`) or bottom-aligned (`minY`)
    /// - Bottom & Top: strictly left-aligned (`minX`) or right-aligned (`maxX`)
    public static func candidateSnapRects(
        for size: CGSize,
        droppedRect: CGRect,
        against target: CGRect,
        alignThreshold: CGFloat
    ) -> [CGRect] {
        _ = droppedRect
        _ = alignThreshold
        var results: [CGRect] = []

        // 1. Left & Right of target -> strictly top-aligned or bottom-aligned
        let topAlignedY = target.maxY - size.height
        let bottomAlignedY = target.minY
        results.append(CGRect(x: target.minX - size.width, y: topAlignedY, width: size.width, height: size.height))
        results.append(CGRect(x: target.maxX, y: topAlignedY, width: size.width, height: size.height))
        if abs(bottomAlignedY - topAlignedY) > 0.5 {
            results.append(CGRect(x: target.minX - size.width, y: bottomAlignedY, width: size.width, height: size.height))
            results.append(CGRect(x: target.maxX, y: bottomAlignedY, width: size.width, height: size.height))
        }

        // 2. Bottom & Top of target -> strictly left-aligned or right-aligned
        let leftAlignedX = target.minX
        let rightAlignedX = target.maxX - size.width
        results.append(CGRect(x: leftAlignedX, y: target.minY - size.height, width: size.width, height: size.height))
        results.append(CGRect(x: leftAlignedX, y: target.maxY, width: size.width, height: size.height))
        if abs(rightAlignedX - leftAlignedX) > 0.5 {
            results.append(CGRect(x: rightAlignedX, y: target.minY - size.height, width: size.width, height: size.height))
            results.append(CGRect(x: rightAlignedX, y: target.maxY, width: size.width, height: size.height))
        }

        return results
    }

    /// Returns true if a host-local point lies within any active interactive module frame.
    public static func isHitPoint(_ localPoint: CGPoint, in output: StageLayoutOutput) -> Bool {
        output.interactiveHitFrames.contains { $0.contains(localPoint) }
    }
}
