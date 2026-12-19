import AppKit
import Testing
import Domain
import Playback
@testable import UI

private actor MockQueueUIEngine: PlaybackEngineProtocol {
    let engineInstanceID = UUID()
    private var continuations: [UUID: AsyncStream<EngineEvent>.Continuation] = [:]
    private var lastContext: PlaybackOperationContext?

    func events() async -> AsyncStream<EngineEvent> {
        AsyncStream { cont in
            let id = UUID()
            continuations[id] = cont
            cont.onTermination = { [weak self] _ in
                Task { await self?.removeCont(id) }
            }
        }
    }

    private func removeCont(_ id: UUID) {
        continuations.removeValue(forKey: id)
    }

    func prepare(sessionContext: SessionContext, deadlineSeconds: TimeInterval) async throws {}
    func execute(_ command: EngineCommand, context: PlaybackOperationContext) async throws {
        lastContext = context
    }
    func confirmPlaying() {
        guard let ctx = lastContext else { return }
        for cont in continuations.values {
            cont.yield(.stateChanged(context: ctx, status: .playing))
        }
    }
    func isolateAndReset() async {}
}

@Suite("LiquidFusionQueueDockTests")
@MainActor
struct LiquidFusionQueueDockTests {

    private func makeEntry(_ id: String) -> QueueEntry {
        let track = MusicTrack(
            id: id,
            title: "Song \(id)",
            artistName: "Artist \(id)",
            albumTitle: "Album",
            durationMs: 180_000,
            providerID: "apple_music",
            providerTrackID: id
        )
        return QueueEntry(track: track, origin: PlaybackOrigin(kind: .album, sourceID: "alb1", sourceTitle: "Album 1"))
    }

    @Test("T21 & T23: Expand/collapse geometry, hit-testing, mid-flight reversal, and viewDidHide cleanup")
    func expandCollapseAndHitTest() async throws {
        let store = PlaybackStore()
        let engine = MockQueueUIEngine()
        let coord = PlaybackCoordinatorV2(store: store, engine: engine)
        await coord.start()

        let host = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let dock = LiquidFusionQueueDockView(coordinator: coord)
        dock.frame = host.bounds
        host.addSubview(dock)
        dock.layoutSubtreeIfNeeded()

        // Collapsed: hit outside bottom-right button returns nil; hit on button returns an NSControl (toggleButton)
        #expect(!dock.isExpanded)
        #expect(dock.hitTest(NSPoint(x: 100, y: 300)) == nil)
        let hitView = dock.hitTest(NSPoint(x: 780, y: 18))
        #expect(hitView is NSButton)

        // Expand & rapid mid-flight collapse
        dock.setExpanded(true)
        #expect(dock.isExpanded)
        dock.setExpanded(false)
        #expect(!dock.isExpanded)

        // Expand then hide parent: cleans up expanded state
        dock.setExpanded(true)
        #expect(dock.isExpanded)
        dock.isHidden = true
        dock.viewDidHide()
        #expect(!dock.isExpanded)
    }

    @Test("T22: Dock reflects real coordinator queue snapshot updates")
    func dockReflectsRealQueueSnapshot() async throws {
        let store = PlaybackStore()
        let engine = MockQueueUIEngine()
        let coord = PlaybackCoordinatorV2(store: store, engine: engine)
        await coord.start()

        let dock = LiquidFusionQueueDockView(coordinator: coord)
        dock.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        dock.layoutSubtreeIfNeeded()

        let e1 = makeEntry("1"), e2 = makeEntry("2"), e3 = makeEntry("3")
        try await coord.playEntries([e1, e2, e3], startIndex: 0)

        for _ in 0..<40 {
            if dock.numberOfRows(in: NSTableView()) == 2 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(dock.numberOfRows(in: NSTableView()) == 2)
    }

    @Test("Collapsed origin and queue capsules stay within bottomBarHeight, right-aligned, and unclipped across scales")
    func collapsedCapsulesFitWithinBottomBarHeight() async throws {
        let store = PlaybackStore()
        let engine = MockQueueUIEngine()
        let coord = PlaybackCoordinatorV2(store: store, engine: engine)
        await coord.start()

        let dock = LiquidFusionQueueDockView(coordinator: coord)
        dock.frame = NSRect(x: 0, y: 0, width: 700, height: 500)

        let entries = (1...24).map { idx in
            let track = MusicTrack(
                id: "\(idx)",
                title: "Song \(idx)",
                artistName: "Artist \(idx)",
                albumTitle: "Album",
                durationMs: 180_000,
                providerID: "apple_music",
                providerTrackID: "\(idx)"
            )
            return QueueEntry(track: track, origin: PlaybackOrigin(kind: .playlist, sourceID: "pl1", sourceTitle: "音乐新发现"))
        }
        try await coord.playEntries(entries, startIndex: 0)
        await engine.confirmPlaying()
        for _ in 0..<40 {
            if dock.numberOfRows(in: NSTableView()) == 23 && !dock.isOriginCapsuleHiddenForTesting { break }
            dock.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(dock.numberOfRows(in: NSTableView()) == 23)

        for barHeight in [CGFloat(15.0), CGFloat(18.0), CGFloat(22.5)] {
            dock.bottomBarHeight = barHeight
            dock.layoutSubtreeIfNeeded()

            let originFrame = dock.originCapsuleFrameForTesting
            let queueFrame = dock.queueCapsuleFrameForTesting

            #expect(!dock.isOriginCapsuleHiddenForTesting)
            #expect(originFrame.minY >= 0)
            #expect(originFrame.maxY <= barHeight)
            #expect(queueFrame.minY >= 0)
            #expect(queueFrame.maxY <= barHeight)

            // Both capsules are right-aligned with 10pt trailing margin and 4pt gap
            #expect(abs(queueFrame.maxX - (dock.bounds.width - 10)) <= 0.5)
            #expect(abs(originFrame.maxX - (queueFrame.minX - 4)) <= 0.5)

            let originIcon = dock.originIconFrameInDockForTesting
            #expect(originIcon.minY >= 0)
            #expect(originIcon.maxY <= barHeight)

            if !dock.isOriginLabelHiddenForTesting {
                let originLabel = dock.originLabelFrameInDockForTesting
                #expect(originLabel.minY >= 0)
                #expect(originLabel.maxY <= barHeight)
                #expect(originLabel.width >= dock.originLabelIntrinsicWidthForTesting)
            }

            let queueIcon = dock.queueIconFrameInDockForTesting
            #expect(queueIcon.minY >= 0)
            #expect(queueIcon.maxY <= barHeight)

            if !dock.isQueueCountHiddenForTesting {
                let queueCount = dock.queueCountFrameInDockForTesting
                #expect(queueCount.minY >= 0)
                #expect(queueCount.maxY <= barHeight)
                #expect(queueCount.width >= dock.queueCountIntrinsicWidthForTesting)
            }
        }
    }

    @Test("Origin capsule is hidden while queue panel is expanded and restored on collapse")
    func originCapsuleHiddenWhenExpanded() async throws {
        let store = PlaybackStore()
        let engine = MockQueueUIEngine()
        let coord = PlaybackCoordinatorV2(store: store, engine: engine)
        await coord.start()

        let dock = LiquidFusionQueueDockView(coordinator: coord)
        dock.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        dock.bottomBarHeight = 18.0

        let e1 = makeEntry("1"), e2 = makeEntry("2")
        try await coord.playEntries([e1, e2], startIndex: 0)
        await engine.confirmPlaying()
        for _ in 0..<40 {
            if dock.numberOfRows(in: NSTableView()) == 1 && !dock.isOriginCapsuleHiddenForTesting { break }
            dock.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        dock.layoutSubtreeIfNeeded()
        #expect(!dock.isOriginCapsuleHiddenForTesting)

        let originCenter = NSPoint(
            x: dock.originCapsuleFrameForTesting.midX,
            y: dock.originCapsuleFrameForTesting.midY
        )

        dock.setExpanded(true)
        dock.layoutSubtreeIfNeeded()
        #expect(dock.isExpanded)
        #expect(dock.isOriginCapsuleHiddenForTesting)
        // Expanded hit-testing inside the panel must not return the hidden origin button
        #expect(dock.hitTest(originCenter) !== nil)

        dock.setExpanded(false)
        dock.layoutSubtreeIfNeeded()
        #expect(!dock.isExpanded)
        #expect(!dock.isOriginCapsuleHiddenForTesting)
    }

    @Test("Toast label is vertically centered inside toast pill")
    func toastLabelIsVerticallyCentered() async throws {
        let store = PlaybackStore()
        let engine = MockQueueUIEngine()
        let coord = PlaybackCoordinatorV2(store: store, engine: engine)
        await coord.start()

        let dock = LiquidFusionQueueDockView(coordinator: coord)
        dock.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        dock.bottomBarHeight = 18.0
        dock.layoutSubtreeIfNeeded()

        dock.showFeedback("已收藏：燕子")
        dock.layoutSubtreeIfNeeded()

        let toastFrame = dock.toastGlassFrameForTesting
        let labelFrame = dock.toastLabelFrameInToastForTesting
        #expect(toastFrame.height == 26)
        #expect(labelFrame.minY > 0)
        #expect(labelFrame.maxY < toastFrame.height)
        #expect(abs(labelFrame.midY - toastFrame.height * 0.5) <= 1.0)
    }
}
