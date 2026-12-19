import Testing
import AppKit
@testable import Domain
@testable import UI

@Suite("Lyrics Search Results Panel UI Tests", .serialized)
@MainActor
struct LyricsSearchResultsPanelTests {

    private func makeCandidate(
        source: PublicLyricsSource,
        remoteID: String,
        title: String,
        score: Int
    ) -> LyricsSearchCandidate {
        let breakdown = LyricsConfidenceBreakdown(
            totalScore: score,
            durationScore: min(50, score / 2),
            titleScore: min(30, score * 3 / 10),
            artistScore: min(20, score / 5),
            penalty: 0
        )
        return LyricsSearchCandidate(
            source: source,
            remoteID: remoteID,
            title: title,
            artistName: "周杰伦",
            albumTitle: "叶惠美",
            durationMs: 269_000,
            hasSyncedLyrics: source == .lrclib ? true : nil,
            isInstrumental: false,
            confidence: breakdown
        )
    }

    @Test("Panel renders candidates in order, displays loading/empty/error states, and triggers selection")
    func panelRenderingAndSelection() {
        let panel = LyricsSearchResultsPanelView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        panel.layoutSubtreeIfNeeded()

        panel.setLoading(true)
        #expect(panel.isLoading == true)

        let c1 = makeCandidate(source: .lrclib, remoteID: "1", title: "晴天", score: 96)
        let c2 = makeCandidate(source: .netease, remoteID: "2", title: "晴天 (Live)", score: 72)
        let result = PublicLyricsSearchResult(
            trackKey: "k1",
            queryUsed: "晴天 周杰伦",
            candidates: [c1, c2],
            lrclibCount: 1,
            neteaseCount: 1
        )
        panel.updateResults(result, activeCandidateID: c1.id)
        #expect(panel.isLoading == false)
        #expect(panel.displayedCandidates.count == 2)
        #expect(panel.displayedCandidates[0].confidenceScore == 96)
        #expect(panel.displayedCandidates[1].confidenceScore == 72)
        #expect(panel.activeCandidateID == c1.id)

        var selectedID: String?
        panel.onSelectCandidate = { selectedID = $0.id }

        // Find the second candidate row inside scrollView and trigger selection
        let rows = findRows(in: panel)
        #expect(rows.count == 2)
        rows[1].triggerSelect()
        #expect(selectedID == c2.id)
        #expect(panel.applyingCandidateID == c2.id)

        panel.showErrorBanner("该候选暂无可用同步歌词")
        #expect(panel.errorBannerText == "该候选暂无可用同步歌词")

        panel.clear()
        #expect(panel.displayedCandidates.isEmpty)
        #expect(panel.errorBannerText == nil)
    }

    @Test("LyricsView toggles search panel, hides in mini mode, and closes on successful apply")
    func lyricsViewSearchPanelLifecycle() {
        let view = LyricsView(frame: NSRect(x: 0, y: 0, width: 396, height: 340))
        view.layoutSubtreeIfNeeded()

        let doc = LyricsDocument(
            trackKey: "apple_music|999",
            lines: [LyricsLine(timeMs: 1000, text: "Test line")],
            statusText: "歌词同步中",
            sourceName: "LRCLIB",
            matchedCandidateID: "lrclib:1",
            confidenceScore: 95
        )
        view.updateLyrics(doc)

        var searchRequestCount = 0
        view.onRequestSearchCandidates = { _, _ in
            searchRequestCount += 1
        }

        #expect(view.isSearchPanelVisible == false)
        #expect(view.searchResultsPanel.isHidden == true)

        view.toggleSearchPanel()
        view.layoutSubtreeIfNeeded()
        #expect(view.isSearchPanelVisible == true)
        #expect(view.searchResultsPanel.isHidden == false)
        #expect(searchRequestCount == 1)

        // Applying succeeds -> panel closes
        view.finishApplyingCandidate(success: true)
        #expect(view.isSearchPanelVisible == false)
        #expect(view.searchResultsPanel.isHidden == true)

        // Re-open then switch to mini mode -> panel hides automatically
        view.setSearchPanelVisible(true)
        #expect(view.isSearchPanelVisible == true)
        view.setMiniMode(true)
        view.layoutSubtreeIfNeeded()
        #expect(view.isSearchPanelVisible == false)
        #expect(view.searchResultsPanel.isHidden == true)
    }

    @Test("LyricsView displays plain-text untimed lyrics without time highlighting")
    func lyricsViewDisplaysPlainTextLyrics() {
        let view = LyricsView(frame: NSRect(x: 0, y: 0, width: 396, height: 340))
        view.layoutSubtreeIfNeeded()

        let plainDoc = LyricsDocument(
            trackKey: "apple_music|plain",
            lines: [
                LyricsLine(timeMs: 0, text: "First static line"),
                LyricsLine(timeMs: 0, text: "Second static line")
            ],
            statusText: "纯文本歌词（无时间轴）",
            isSynced: false,
            sourceName: "LRCLIB",
            matchedCandidateID: "lrclib:77",
            confidenceScore: 98
        )
        view.updateLyrics(plainDoc)
        view.updatePlaybackPosition(ms: 60_000)
        #expect(view.activeLineIndex == -1)
        #expect(view.currentMiniLyricText == "纯文本歌词（无时间轴）")
    }

    private func findRows(in view: NSView) -> [LyricsCandidateRowView] {
        var found: [LyricsCandidateRowView] = []
        for sub in view.subviews {
            if let row = sub as? LyricsCandidateRowView {
                found.append(row)
            } else {
                found.append(contentsOf: findRows(in: sub))
            }
        }
        return found
    }
}
