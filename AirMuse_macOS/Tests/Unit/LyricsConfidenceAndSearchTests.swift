import Testing
import Foundation
@testable import Domain
@testable import Playback
@testable import Lyrics

// MARK: - Helpers

private func makeTrack(
    id: String = "track-1",
    providerID: String = "apple_music",
    providerTrackID: String = "123456",
    title: String = "晴天",
    artistName: String = "周杰伦",
    albumTitle: String = "叶惠美",
    durationMs: Int64 = 269_000
) -> MusicTrack {
    MusicTrack(
        id: id,
        title: title,
        artistName: artistName,
        albumTitle: albumTitle,
        durationMs: durationMs,
        providerID: providerID,
        providerTrackID: providerTrackID
    )
}

private func httpResponse(url: URL, status: Int = 200) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
}

private actor RecordingFetcher {
    var requestedURLs: [URL] = []

    func record(_ url: URL) {
        requestedURLs.append(url)
    }

    func count(matching substring: String) -> Int {
        requestedURLs.filter { $0.absoluteString.contains(substring) }.count
    }

    func allURLs() -> [URL] {
        requestedURLs
    }
}

private actor StubLyricsProvider: MusicLyricsProvider {
    let providerID: String
    private(set) var callCount: Int = 0
    private let result: LyricsDocument?

    init(providerID: String, result: LyricsDocument?) {
        self.providerID = providerID
        self.result = result
    }

    func fetchLyrics(for track: MusicTrack) async throws -> LyricsDocument? {
        callCount += 1
        return result
    }

    func getCallCount() -> Int {
        callCount
    }
}

// MARK: - Confidence Scorer Tests

struct LyricsConfidenceAndSearchTests {

    @Test("Exact match scores 100 with 50/30/20 breakdown and ignores album title")
    func exactMatchScores100() {
        let track = makeTrack()
        let breakdown = LyricsConfidenceScorer.score(
            target: track,
            title: "晴天",
            artistName: "周杰伦",
            albumTitle: "叶惠美",
            durationMs: 269_000,
            hasSyncedLyrics: true,
            isInstrumental: false
        )
        #expect(breakdown.durationScore == 50)
        #expect(breakdown.titleScore == 30)
        #expect(breakdown.artistScore == 20)
        #expect(breakdown.penalty == 0)
        #expect(breakdown.totalScore == 100)
        #expect(breakdown.tier == .high)

        // Different album title should NOT change confidence score
        let diffAlbum = LyricsConfidenceScorer.score(
            target: track,
            title: "晴天",
            artistName: "周杰伦",
            albumTitle: "完全不同的专辑名",
            durationMs: 269_000,
            hasSyncedLyrics: true,
            isInstrumental: false
        )
        #expect(diffAlbum == breakdown)
    }

    @Test("Traditional and Simplified Chinese match equivalently")
    func traditionalSimplifiedMatch() {
        let track = makeTrack(title: "晴天", artistName: "周杰伦", albumTitle: "叶惠美")
        let breakdown = LyricsConfidenceScorer.score(
            target: track,
            title: "晴天",
            artistName: "周杰倫",
            albumTitle: "葉惠美",
            durationMs: 269_500,
            hasSyncedLyrics: true,
            isInstrumental: false
        )
        #expect(breakdown.totalScore >= 95)
        #expect(breakdown.tier == .high)
    }

    @Test("Noise tags like Official Video, Topic, and feat. still score high")
    func noiseStrippingPreservesHighConfidence() {
        let track = makeTrack(
            title: "Blinding Lights (Official Video)",
            artistName: "The Weeknd - Topic",
            albumTitle: "After Hours",
            durationMs: 200_000
        )
        let breakdown = LyricsConfidenceScorer.score(
            target: track,
            title: "Blinding Lights",
            artistName: "The Weeknd",
            albumTitle: "After Hours",
            durationMs: 200_500,
            hasSyncedLyrics: true,
            isInstrumental: false
        )
        #expect(breakdown.titleScore >= 28)
        #expect(breakdown.artistScore == 20)
        #expect(breakdown.totalScore >= 95)
        #expect(breakdown.tier == .high)

        let featTrack = makeTrack(
            title: "Peaches (feat. Daniel Caesar & Giveon)",
            artistName: "Justin Bieber",
            albumTitle: "Justice",
            durationMs: 198_000
        )
        let featBreakdown = LyricsConfidenceScorer.score(
            target: featTrack,
            title: "Peaches",
            artistName: "Justin Bieber",
            albumTitle: "Justice",
            durationMs: 198_000,
            hasSyncedLyrics: true,
            isInstrumental: false
        )
        #expect(featBreakdown.titleScore >= 28)
        #expect(featBreakdown.artistScore >= 17)
        #expect(featBreakdown.tier == .high)
    }

    @Test("Live, Remix, Cover, and Instrumental versions are penalized below studio vocal")
    func versionMismatchPenalties() {
        let track = makeTrack(title: "晴天", artistName: "周杰伦", albumTitle: "叶惠美", durationMs: 269_000)
        let studio = LyricsConfidenceScorer.score(
            target: track,
            title: "晴天",
            artistName: "周杰伦",
            albumTitle: "叶惠美",
            durationMs: 269_000,
            hasSyncedLyrics: true,
            isInstrumental: false
        )
        let live = LyricsConfidenceScorer.score(
            target: track,
            title: "晴天 (Live)",
            artistName: "周杰伦",
            albumTitle: "叶惠美",
            durationMs: 269_000,
            hasSyncedLyrics: true,
            isInstrumental: false
        )
        let remix = LyricsConfidenceScorer.score(
            target: track,
            title: "晴天 (DJ Remix)",
            artistName: "周杰伦",
            albumTitle: "叶惠美",
            durationMs: 269_000,
            hasSyncedLyrics: true,
            isInstrumental: false
        )
        let cover = LyricsConfidenceScorer.score(
            target: track,
            title: "晴天 (翻唱)",
            artistName: "周杰伦",
            albumTitle: "叶惠美",
            durationMs: 269_000,
            hasSyncedLyrics: true,
            isInstrumental: false
        )
        let instrumental = LyricsConfidenceScorer.score(
            target: track,
            title: "晴天 (伴奏)",
            artistName: "周杰伦",
            albumTitle: "叶惠美",
            durationMs: 269_000,
            hasSyncedLyrics: true,
            isInstrumental: true
        )

        #expect(studio.totalScore > live.totalScore)
        #expect(live.penalty >= 15)
        #expect(studio.totalScore > remix.totalScore)
        #expect(remix.penalty >= 15)
        #expect(studio.totalScore > cover.totalScore)
        #expect(cover.penalty >= 15)
        #expect(studio.totalScore > instrumental.totalScore)
        #expect(instrumental.penalty >= 25)
    }

    @Test("Wrong artist with identical title receives severe penalty")
    func wrongArtistPenalty() {
        let track = makeTrack(title: "晴天", artistName: "周杰伦", albumTitle: "叶惠美", durationMs: 269_000)
        let right = LyricsConfidenceScorer.score(
            target: track,
            title: "晴天",
            artistName: "周杰伦",
            albumTitle: "叶惠美",
            durationMs: 269_000,
            hasSyncedLyrics: true,
            isInstrumental: false
        )
        let wrong = LyricsConfidenceScorer.score(
            target: track,
            title: "晴天",
            artistName: "完全无关歌手",
            albumTitle: "其他专辑",
            durationMs: 269_000,
            hasSyncedLyrics: true,
            isInstrumental: false
        )
        #expect(wrong.artistScore < 4)
        #expect(wrong.penalty >= 10)
        #expect(right.totalScore - wrong.totalScore >= 25)
    }

    @Test("Duration accuracy curve scales out of 50 and drops monotonically with delta")
    func durationAccuracyCurve() {
        let track = makeTrack(durationMs: 200_000)
        let exact = LyricsConfidenceScorer.score(target: track, title: "晴天", artistName: "周杰伦", albumTitle: "叶惠美", durationMs: 200_000, hasSyncedLyrics: true, isInstrumental: false)
        let close3s = LyricsConfidenceScorer.score(target: track, title: "晴天", artistName: "周杰伦", albumTitle: "叶惠美", durationMs: 202_800, hasSyncedLyrics: true, isInstrumental: false)
        let mid15s = LyricsConfidenceScorer.score(target: track, title: "晴天", artistName: "周杰伦", albumTitle: "叶惠美", durationMs: 215_000, hasSyncedLyrics: true, isInstrumental: false)
        let far50s = LyricsConfidenceScorer.score(target: track, title: "晴天", artistName: "周杰伦", albumTitle: "叶惠美", durationMs: 250_000, hasSyncedLyrics: true, isInstrumental: false)

        #expect(exact.durationScore == 50)
        #expect(close3s.durationScore == 44)
        #expect(mid15s.durationScore == 12)
        #expect(far50s.durationScore == 0)
        #expect(far50s.penalty >= 10)
        #expect(exact.totalScore > close3s.totalScore)
        #expect(close3s.totalScore > mid15s.totalScore)
        #expect(mid15s.totalScore > far50s.totalScore)
    }

    @Test("Untimed lyrics incur no confidence penalty and tie-break after synced")
    func untimedLyricsNotPenalized() {
        let track = makeTrack(title: "晴天", artistName: "周杰伦", albumTitle: "叶惠美", durationMs: 269_000)
        let syncedScore = LyricsConfidenceScorer.score(target: track, title: "晴天", artistName: "周杰伦", albumTitle: "叶惠美", durationMs: 269_000, hasSyncedLyrics: true, isInstrumental: false)
        let untimedScore = LyricsConfidenceScorer.score(target: track, title: "晴天", artistName: "周杰伦", albumTitle: "叶惠美", durationMs: 269_000, hasSyncedLyrics: false, isInstrumental: false)
        #expect(syncedScore == untimedScore)
        #expect(untimedScore.totalScore == 100)

        let cUntimed = LyricsSearchCandidate(source: .lrclib, remoteID: "1", title: "晴天", artistName: "周杰伦", albumTitle: "", durationMs: 269_000, hasSyncedLyrics: false, isInstrumental: false, confidence: untimedScore)
        let cSynced = LyricsSearchCandidate(source: .lrclib, remoteID: "2", title: "晴天", artistName: "周杰伦", albumTitle: "", durationMs: 269_000, hasSyncedLyrics: true, isInstrumental: false, confidence: syncedScore)
        let sorted = LyricsConfidenceScorer.sortCandidates([cUntimed, cSynced], targetDurationMs: 269_000)
        #expect(sorted.first?.id == "lrclib:2")
    }

    // MARK: - Provider Tests (Mocked)

    @Test("searchCandidates returns up to 5 LRCLIB + 5 NetEase sorted by confidence descending")
    func searchCandidatesCapsAt5PerPlatformAndSorts() async throws {
        let track = makeTrack(title: "晴天", artistName: "周杰伦", albumTitle: "叶惠美", durationMs: 269_000)
        let recorder = RecordingFetcher()

        let lrclibItems: [[String: Any]] = (1...8).map { i in
            let isExact = (i == 7)
            return [
                "id": i,
                "trackName": isExact ? "晴天" : "晴天 (Live \(i))",
                "artistName": isExact ? "周杰伦" : "翻唱\(i)",
                "albumName": isExact ? "叶惠美" : "合集\(i)",
                "duration": isExact ? 269.0 : Double(200 + i * 20),
                "instrumental": false,
                "syncedLyrics": "[00:01.00]Line \(i)"
            ]
        }
        let neteaseSongs: [[String: Any]] = (1...6).map { i in
            let isClose = (i == 3)
            return [
                "id": 1000 + i,
                "name": isClose ? "晴天" : "晴天 Remix \(i)",
                "artists": [["name": isClose ? "周杰伦" : "DJ\(i)"]],
                "album": ["name": isClose ? "叶惠美" : "Remix\(i)"],
                "duration": isClose ? 269_500 : 190_000 + i * 10_000
            ]
        }

        let lrclibData = try JSONSerialization.data(withJSONObject: lrclibItems)
        let neteaseData = try JSONSerialization.data(withJSONObject: ["result": ["songs": neteaseSongs]])

        let provider = PublicSyncedLyricsProvider { req in
            let url = req.url!
            await recorder.record(url)
            if url.host == "lrclib.net" {
                return (lrclibData, httpResponse(url: url))
            }
            if url.host == "music.163.com" {
                return (neteaseData, httpResponse(url: url))
            }
            return (Data(), httpResponse(url: url, status: 404))
        }

        let result = await provider.searchCandidates(for: track, limitPerSource: 5)
        #expect(result.lrclibCount == 5)
        #expect(result.neteaseCount == 5)
        #expect(result.candidates.count == 10)

        // Verify strictly non-increasing confidence order
        for pair in zip(result.candidates, result.candidates.dropFirst()) {
            #expect(pair.0.confidenceScore >= pair.1.confidenceScore)
        }

        // Verify the best LRCLIB item (id=7) was retained despite being after index 4
        #expect(result.candidates.first?.id == "lrclib:7")
        #expect(result.candidates.first?.confidenceScore == 100)

        // Verify NetEase request passed limit=5
        let urls = await recorder.allURLs()
        let neURL = urls.first { $0.host == "music.163.com" }
        #expect(neURL?.absoluteString.contains("limit=5") == true)
    }

    @Test("fetchLyrics picks highest valid candidate and falls back when top fails resolution")
    func fetchLyricsFallsBackToSecondCandidate() async throws {
        let track = makeTrack(title: "晴天", artistName: "周杰伦", albumTitle: "叶惠美", durationMs: 269_000)

        let lrclibItems: [[String: Any]] = [
            [
                "id": 10,
                "trackName": "晴天",
                "artistName": "周杰伦",
                "albumName": "叶惠美",
                "duration": 269.0,
                "instrumental": false,
                "syncedLyrics": "" // explicitly unsynced -> penalized and skipped
            ]
        ]
        let neteaseSongs: [[String: Any]] = [
            [
                "id": 2001,
                "name": "晴天",
                "artists": [["name": "周杰伦"]],
                "album": ["name": "叶惠美"],
                "duration": 269_000
            ],
            [
                "id": 2002,
                "name": "晴天",
                "artists": [["name": "周杰伦"]],
                "album": ["name": "其他专辑"],
                "duration": 270_000
            ]
        ]

        let lrclibData = try JSONSerialization.data(withJSONObject: lrclibItems)
        let neteaseSearchData = try JSONSerialization.data(withJSONObject: ["result": ["songs": neteaseSongs]])
        let neteaseLyricEmpty = try JSONSerialization.data(withJSONObject: ["lrc": ["lyric": ""]])
        let neteaseLyricValid = try JSONSerialization.data(withJSONObject: [
            "lrc": ["lyric": "[00:05.00]故事的小黄花\n[00:10.00]从出生那年就飘着"],
            "tlyric": ["lyric": "[00:05.10]Little yellow flower\n[00:10.00]Floating since birth"]
        ])

        let provider = PublicSyncedLyricsProvider { req in
            let url = req.url!
            if url.absoluteString.contains("lrclib.net/api/search") {
                return (lrclibData, httpResponse(url: url))
            }
            if url.absoluteString.contains("music.163.com/api/search") {
                return (neteaseSearchData, httpResponse(url: url))
            }
            if url.absoluteString.contains("id=2001") {
                return (neteaseLyricEmpty, httpResponse(url: url))
            }
            if url.absoluteString.contains("id=2002") {
                return (neteaseLyricValid, httpResponse(url: url))
            }
            return (Data(), httpResponse(url: url, status: 404))
        }

        let doc = try await provider.fetchLyrics(for: track)
        #expect(doc != nil)
        #expect(doc?.matchedCandidateID == "netease:2002")
        #expect(doc?.sourceName == "网易云音乐")
        #expect(doc?.lines.count == 2)
        #expect(doc?.lines.first?.translation == "Little yellow flower")
    }

    @Test("resolveLyrics uses LRCLIB search cache without extra HTTP call")
    func resolveLRCLIBUsesCache() async throws {
        let track = makeTrack(title: "Test", artistName: "Artist", albumTitle: "Album", durationMs: 180_000)
        let recorder = RecordingFetcher()
        let lrclibItems: [[String: Any]] = [
            [
                "id": 99,
                "trackName": "Test",
                "artistName": "Artist",
                "albumName": "Album",
                "duration": 180.0,
                "instrumental": false,
                "syncedLyrics": "[00:01.00]Hello\n[00:05.00]World"
            ]
        ]
        let lrclibData = try JSONSerialization.data(withJSONObject: lrclibItems)
        let emptyNE = try JSONSerialization.data(withJSONObject: ["result": ["songs": []]])

        let provider = PublicSyncedLyricsProvider { req in
            let url = req.url!
            await recorder.record(url)
            if url.host == "lrclib.net" {
                return (lrclibData, httpResponse(url: url))
            }
            return (emptyNE, httpResponse(url: url))
        }

        let search = await provider.searchCandidates(for: track)
        guard let candidate = search.candidates.first else {
            Issue.record("Expected cached LRCLIB candidate")
            return
        }
        let getBefore = await recorder.count(matching: "/api/get/")
        let doc = try await provider.resolveLyrics(for: candidate, trackKey: track.trackKey)
        let getAfter = await recorder.count(matching: "/api/get/")

        #expect(doc?.lines.count == 2)
        #expect(getBefore == 0)
        #expect(getAfter == 0)
    }

    @Test("parseLRC supports multi-timestamp lines, 1-digit minutes, and XML unescaping")
    func parseLRCMultiTimestamp() {
        let raw = """
        [ar:Artist]
        [00:12.00][01:05.50]Chorus &amp; hook
        [1:02.5]Single digit min
        """
        let lines = PublicSyncedLyricsProvider.parseLRC(raw)
        #expect(lines.count == 3)
        #expect(lines[0].timeMs == 12_000)
        #expect(lines[0].text == "Chorus & hook")
        #expect(lines[1].timeMs == 62_500)
        #expect(lines[1].text == "Single digit min")
        #expect(lines[2].timeMs == 65_500)
        #expect(lines[2].text == "Chorus & hook")
    }

    // MARK: - Repository Tests

    @Test("LyricsRepositoryV2 deduplicates providers and short-circuits radio tracks")
    func repositoryDeduplicatesAndSkipsRadio() async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyrics_repo_test_\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = PlaybackStore()
        let repo = LyricsRepositoryV2(store: store, dbURL: tempURL)
        try await repo.open()
        defer { Task { await repo.close() } }

        let stub1 = StubLyricsProvider(providerID: "apple_music", result: nil)
        let stub2 = StubLyricsProvider(providerID: "apple_music", result: nil)
        await repo.register(provider: stub1)
        await repo.register(provider: stub2)

        let normalTrack = makeTrack(id: "song-1", providerTrackID: "song-1")
        await repo.requestLyrics(for: normalTrack)
        try await Task.sleep(for: .milliseconds(150))

        #expect(await stub1.getCallCount() == 1)
        #expect(await stub2.getCallCount() == 0)

        let radioTrack = makeTrack(id: "ra.12345", providerTrackID: "ra.12345", title: "Beats 1")
        await repo.requestLyrics(for: radioTrack)
        try await Task.sleep(for: .milliseconds(150))

        #expect(await stub1.getCallCount() == 1)
        let doc = await store.lyrics
        #expect(doc.statusText == "广播电台（无歌词）")
    }

    @Test("LyricsRepositoryV2 caches search results, respects forceRefresh, and persists applied candidate")
    func repositorySearchCacheAndApplyPersistence() async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyrics_apply_test_\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let recorder = RecordingFetcher()
        let track = makeTrack(id: "t-apply", providerTrackID: "t-apply")

        let lrclibItems: [[String: Any]] = [
            [
                "id": 42,
                "trackName": "晴天",
                "artistName": "周杰伦",
                "albumName": "叶惠美",
                "duration": 269.0,
                "instrumental": false,
                "syncedLyrics": "[00:01.00]Applied lyric line"
            ]
        ]
        let lrclibData = try JSONSerialization.data(withJSONObject: lrclibItems)
        let emptyNE = try JSONSerialization.data(withJSONObject: ["result": ["songs": []]])

        let publicProvider = PublicSyncedLyricsProvider { req in
            let url = req.url!
            await recorder.record(url)
            if url.host == "lrclib.net" {
                return (lrclibData, httpResponse(url: url))
            }
            return (emptyNE, httpResponse(url: url))
        }

        let store = PlaybackStore()
        let repo = LyricsRepositoryV2(store: store, dbURL: tempURL)
        try await repo.open()
        defer { Task { await repo.close() } }
        await repo.register(provider: publicProvider)

        let first = await repo.searchPublicLyrics(for: track)
        let callsAfterFirst = await recorder.count(matching: "lrclib.net/api/search")
        let second = await repo.searchPublicLyrics(for: track)
        let callsAfterSecond = await recorder.count(matching: "lrclib.net/api/search")
        #expect(callsAfterFirst == 1)
        #expect(callsAfterSecond == 1)
        #expect(first == second)

        _ = await repo.searchPublicLyrics(for: track, forceRefresh: true)
        let callsAfterForce = await recorder.count(matching: "lrclib.net/api/search")
        #expect(callsAfterForce == 2)

        guard let candidate = first.candidates.first else {
            Issue.record("Expected candidate")
            return
        }
        let applied = await repo.applyPublicCandidate(candidate, for: track)
        #expect(applied == true)
        let currentDoc = await store.lyrics
        #expect(currentDoc.matchedCandidateID == "lrclib:42")
        #expect(currentDoc.confidenceScore == 100)
        #expect(currentDoc.lines.first?.text == "Applied lyric line")

        // Verify SQLite persistence across subsequent requestLyrics call
        await store.update(lyrics: .empty)
        await repo.requestLyrics(for: track)
        let reloadedDoc = await store.lyrics
        #expect(reloadedDoc.matchedCandidateID == "lrclib:42")
        #expect(reloadedDoc.lines.first?.text == "Applied lyric line")
    }

    @Test("LRCLIB plain-text lyrics resolve with isSynced=false and preserve line order")
    func lrclibPlainLyricsResolve() async throws {
        let track = makeTrack(title: "PlainSong", artistName: "Singer", albumTitle: "", durationMs: 180_000)
        let lrclibItems: [[String: Any]] = [
            [
                "id": 77,
                "trackName": "PlainSong",
                "artistName": "Singer",
                "albumName": "",
                "duration": 180.0,
                "instrumental": false,
                "syncedLyrics": "",
                "plainLyrics": "First line\n\nSecond line\nThird line"
            ]
        ]
        let lrclibData = try JSONSerialization.data(withJSONObject: lrclibItems)
        let emptyNE = try JSONSerialization.data(withJSONObject: ["result": ["songs": []]])

        let provider = PublicSyncedLyricsProvider { req in
            let url = req.url!
            if url.host == "lrclib.net" {
                return (lrclibData, httpResponse(url: url))
            }
            return (emptyNE, httpResponse(url: url))
        }

        let doc = try await provider.fetchLyrics(for: track)
        #expect(doc != nil)
        #expect(doc?.isSynced == false)
        #expect(doc?.lines.map(\.text) == ["First line", "Second line", "Third line"])
        #expect(doc?.activeLine(at: 10_000) == nil)
    }

    @Test("NetEase plain-text lyrics without timestamps resolve with isSynced=false")
    func neteasePlainLyricsResolve() async throws {
        let track = makeTrack(title: "NoTime", artistName: "Artist", albumTitle: "", durationMs: 200_000)
        let emptyLRC = try JSONSerialization.data(withJSONObject: [])
        let neSearch = try JSONSerialization.data(withJSONObject: [
            "result": ["songs": [["id": 555, "name": "NoTime", "artists": [["name": "Artist"]], "duration": 200_000]]]
        ])
        let neLyric = try JSONSerialization.data(withJSONObject: [
            "lrc": ["lyric": "[ti:NoTime]\n[ar:Artist]\nLine one\nLine two"]
        ])

        let provider = PublicSyncedLyricsProvider { req in
            let url = req.url!
            if url.host == "lrclib.net" {
                return (emptyLRC, httpResponse(url: url))
            }
            if url.absoluteString.contains("api/search") {
                return (neSearch, httpResponse(url: url))
            }
            return (neLyric, httpResponse(url: url))
        }

        let doc = try await provider.fetchLyrics(for: track)
        #expect(doc != nil)
        #expect(doc?.isSynced == false)
        #expect(doc?.lines.map(\.text) == ["Line one", "Line two"])
    }

    @Test("LyricsDocument decodes legacy JSON lacking new optional metadata fields")
    func lyricsDocumentLegacyJSONDecode() throws {
        let legacyJSON = """
        {
            "trackKey": "apple_music|123",
            "lines": [],
            "offsetMs": 500,
            "isLoading": false,
            "statusText": "暂无歌词"
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(LyricsDocument.self, from: legacyJSON)
        #expect(decoded.trackKey == "apple_music|123")
        #expect(decoded.offsetMs == 500)
        #expect(decoded.isSynced == true)
        #expect(decoded.sourceName == nil)
        #expect(decoded.matchedCandidateID == nil)
        #expect(decoded.confidenceScore == nil)
    }
}
