import Foundation
import Domain
import Infrastructure

// MARK: - PublicSyncedLyricsProvider

/// Generic third-party synced lyrics provider (LRCLIB + NetEase).
/// Searches up to 5 candidates from each platform concurrently, scores them via
/// `LyricsConfidenceScorer`, sorts merged results by confidence descending, and
/// supports resolving any specific candidate with in-memory caching.
public actor PublicSyncedLyricsProvider: MusicLyricsProvider {
    public typealias DataFetcher = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public let providerID: String = "public_lyrics"

    private let dataFetcher: DataFetcher
    private var lrclibSyncedCache: [String: String] = [:]
    private var lrclibPlainCache: [String: String] = [:]
    private var neteaseDocumentCache: [String: LyricsDocument] = [:]

    public init(dataFetcher: @escaping DataFetcher = { try await URLSession.shared.data(for: $0) }) {
        self.dataFetcher = dataFetcher
    }

    // MARK: - MusicLyricsProvider

    public func fetchLyrics(for track: MusicTrack) async throws -> LyricsDocument? {
        let search = await searchCandidates(for: track, customQuery: nil, limitPerSource: 5)
        var plainFallback: LyricsDocument? = nil

        // Pass 1: Prefer synced lyrics from top-ranked candidates.
        for candidate in search.candidates {
            guard !Task.isCancelled else { return nil }
            if candidate.confidenceScore < 35 { continue }
            if candidate.hasSyncedLyrics == false { continue }
            if let doc = try await resolveLyrics(for: candidate, trackKey: track.trackKey),
               !doc.lines.isEmpty {
                if doc.isSynced {
                    return doc
                } else if plainFallback == nil {
                    plainFallback = doc
                }
            }
        }

        // Pass 2: Fall back to plain-text (untimed) lyrics when no synced lyrics exist.
        if let plainFallback {
            return plainFallback
        }
        for candidate in search.candidates {
            guard !Task.isCancelled else { return nil }
            if candidate.confidenceScore < 50 || candidate.isInstrumental { continue }
            if candidate.hasSyncedLyrics == false,
               let doc = try await resolveLyrics(for: candidate, trackKey: track.trackKey),
               !doc.lines.isEmpty {
                return doc
            }
        }
        return nil
    }

    // MARK: - Candidate Search

    public func searchCandidates(
        for track: MusicTrack,
        customQuery: String? = nil,
        limitPerSource: Int = 5
    ) async -> PublicLyricsSearchResult {
        let safeLimit = max(1, limitPerSource)
        let trimmedCustom = customQuery?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCustomQuery = !(trimmedCustom?.isEmpty ?? true)
        let cleaned = LyricsConfidenceScorer.cleanSearchQuery(title: track.title, artist: track.artistName)
        let effectiveQuery: String
        if let trimmedCustom, !trimmedCustom.isEmpty {
            effectiveQuery = trimmedCustom
        } else {
            effectiveQuery = cleaned.combined.isEmpty ? track.title : cleaned.combined
        }

        guard !effectiveQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .empty(trackKey: track.trackKey, queryUsed: "")
        }

        async let lrclibOutcome = searchLRCLIB(
            track: track,
            customQuery: hasCustomQuery ? trimmedCustom : nil,
            cleanedTitle: cleaned.title,
            cleanedArtist: cleaned.artist,
            limit: safeLimit
        )
        async let neteaseOutcome = searchNetEase(
            track: track,
            query: effectiveQuery,
            limit: safeLimit
        )

        let (lrclibCandidates, lrclibError) = await lrclibOutcome
        let (neteaseCandidates, neteaseError) = await neteaseOutcome

        var errors: [PublicLyricsSource: String] = [:]
        if let lrclibError { errors[.lrclib] = lrclibError }
        if let neteaseError { errors[.netease] = neteaseError }

        let merged = LyricsConfidenceScorer.sortCandidates(
            lrclibCandidates + neteaseCandidates,
            targetDurationMs: track.durationMs
        )

        AppLogger.shared.log(
            category: .lyrics,
            level: .info,
            message: "公共歌词检索完成: query='\(effectiveQuery)' LRCLIB=\(lrclibCandidates.count) 网易云=\(neteaseCandidates.count)"
        )

        return PublicLyricsSearchResult(
            trackKey: track.trackKey,
            queryUsed: effectiveQuery,
            candidates: merged,
            lrclibCount: lrclibCandidates.count,
            neteaseCount: neteaseCandidates.count,
            errors: errors
        )
    }

    // MARK: - Candidate Resolution

    public func resolveLyrics(
        for candidate: LyricsSearchCandidate,
        trackKey: String
    ) async throws -> LyricsDocument? {
        switch candidate.source {
        case .lrclib:
            return await resolveLRCLIBLyrics(candidate: candidate, trackKey: trackKey)
        case .netease:
            return await resolveNetEaseLyrics(candidate: candidate, trackKey: trackKey)
        }
    }

    // MARK: - LRCLIB

    private func searchLRCLIB(
        track: MusicTrack,
        customQuery: String?,
        cleanedTitle: String,
        cleanedArtist: String,
        limit: Int
    ) async -> ([LyricsSearchCandidate], String?) {
        var queryItems: [URLQueryItem] = []
        if let customQuery, !customQuery.isEmpty {
            queryItems.append(URLQueryItem(name: "q", value: customQuery))
        } else {
            let titleForQuery = cleanedTitle.isEmpty ? track.title : cleanedTitle
            queryItems.append(URLQueryItem(name: "track_name", value: titleForQuery))
            if !cleanedArtist.isEmpty {
                queryItems.append(URLQueryItem(name: "artist_name", value: cleanedArtist))
            }
        }

        var (items, err) = await executeLRCLIBSearch(queryItems: queryItems)

        // Fallback to combined free-text query if structured lookup returned empty.
        if items.isEmpty && err == nil && customQuery == nil && !cleanedArtist.isEmpty {
            let titleForQuery = cleanedTitle.isEmpty ? track.title : cleanedTitle
            let combined = "\(titleForQuery) \(cleanedArtist)"
            (items, err) = await executeLRCLIBSearch(queryItems: [URLQueryItem(name: "q", value: combined)])
        }

        if let err {
            return ([], err)
        }

        var scored: [LyricsSearchCandidate] = []
        for obj in items {
            let rawID: String
            if let intID = obj["id"] as? Int {
                rawID = String(intID)
            } else if let strID = obj["id"] as? String {
                rawID = strID
            } else {
                continue
            }

            let title = (obj["trackName"] as? String) ?? (obj["name"] as? String) ?? ""
            guard !title.isEmpty else { continue }
            let artist = (obj["artistName"] as? String) ?? ""
            let album = (obj["albumName"] as? String) ?? ""
            let durationSec: Double
            if let d = obj["duration"] as? Double {
                durationSec = d
            } else if let i = obj["duration"] as? Int {
                durationSec = Double(i)
            } else {
                durationSec = 0
            }
            let durationMs = durationSec > 0 ? Int64((durationSec * 1000.0).rounded()) : 0
            let isInstrumental = (obj["instrumental"] as? Bool) ?? false
            let syncedLyrics = obj["syncedLyrics"] as? String
            let plainLyrics = obj["plainLyrics"] as? String
            let hasSynced = !(syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let hasPlain = !(plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

            let breakdown = LyricsConfidenceScorer.score(
                target: track,
                title: title,
                artistName: artist,
                albumTitle: album,
                durationMs: durationMs,
                hasSyncedLyrics: hasSynced,
                isInstrumental: isInstrumental
            )
            let candidate = LyricsSearchCandidate(
                source: .lrclib,
                remoteID: rawID,
                title: title,
                artistName: artist,
                albumTitle: album,
                durationMs: durationMs,
                hasSyncedLyrics: hasSynced,
                isInstrumental: isInstrumental,
                confidence: breakdown
            )
            if hasSynced, let syncedLyrics {
                lrclibSyncedCache[candidate.id] = syncedLyrics
            }
            if hasPlain, let plainLyrics {
                lrclibPlainCache[candidate.id] = plainLyrics
            }
            scored.append(candidate)
        }

        let top = Array(
            LyricsConfidenceScorer.sortCandidates(scored, targetDurationMs: track.durationMs)
                .prefix(limit)
        )
        return (top, nil)
    }

    private func executeLRCLIBSearch(queryItems: [URLQueryItem]) async -> ([[String: Any]], String?) {
        var comps = URLComponents(string: "https://lrclib.net/api/search")
        comps?.queryItems = queryItems
        guard let url = comps?.url else {
            return ([], "无效的 LRCLIB 请求地址")
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 5.0
        req.setValue("M.log/2.0 (macOS)", forHTTPHeaderField: "User-Agent")

        AppLogger.shared.log(category: .network, level: .debug, message: "发起 LRCLIB 候选检索: \(url.absoluteString)")
        do {
            let (data, resp) = try await dataFetcher(req)
            guard let http = resp as? HTTPURLResponse else {
                return ([], "LRCLIB 响应格式异常")
            }
            guard http.statusCode == 200 else {
                return ([], "LRCLIB 返回 HTTP \(http.statusCode)")
            }
            guard let array = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                return ([], nil)
            }
            return (array, nil)
        } catch {
            return ([], error.localizedDescription)
        }
    }

    private func resolveLRCLIBLyrics(candidate: LyricsSearchCandidate, trackKey: String) async -> LyricsDocument? {
        var rawSynced = lrclibSyncedCache[candidate.id]
        var rawPlain = lrclibPlainCache[candidate.id]

        if rawSynced == nil && rawPlain == nil {
            guard let url = URL(string: "https://lrclib.net/api/get/\(candidate.remoteID)") else {
                return nil
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 5.0
            req.setValue("M.log/2.0 (macOS)", forHTTPHeaderField: "User-Agent")

            guard let (data, resp) = try? await dataFetcher(req),
                  let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            if let synced = json["syncedLyrics"] as? String,
               !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lrclibSyncedCache[candidate.id] = synced
                rawSynced = synced
            }
            if let plain = json["plainLyrics"] as? String,
               !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lrclibPlainCache[candidate.id] = plain
                rawPlain = plain
            }
        }

        if let rawSynced {
            let lines = Self.parseLRC(rawSynced)
            if !lines.isEmpty {
                return LyricsDocument(
                    trackKey: trackKey,
                    lines: lines,
                    statusText: "歌词同步中",
                    isSynced: true,
                    sourceName: candidate.source.displayName,
                    matchedCandidateID: candidate.id,
                    confidenceScore: candidate.confidenceScore
                )
            }
        }

        if let rawPlain {
            let lines = Self.parsePlainLyrics(rawPlain)
            if !lines.isEmpty {
                return LyricsDocument(
                    trackKey: trackKey,
                    lines: lines,
                    statusText: "纯文本歌词（无时间轴）",
                    isSynced: false,
                    sourceName: candidate.source.displayName,
                    matchedCandidateID: candidate.id,
                    confidenceScore: candidate.confidenceScore
                )
            }
        }
        return nil
    }

    // MARK: - NetEase

    private func searchNetEase(
        track: MusicTrack,
        query: String,
        limit: Int
    ) async -> ([LyricsSearchCandidate], String?) {
        var comps = URLComponents(string: "https://music.163.com/api/search/get/web")
        comps?.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        guard let url = comps?.url else {
            return ([], "无效的网易云请求地址")
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 5.0
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        AppLogger.shared.log(category: .network, level: .debug, message: "发起网易云候选检索: \(url.absoluteString)")
        do {
            let (data, resp) = try await dataFetcher(req)
            guard let http = resp as? HTTPURLResponse else {
                return ([], "网易云响应格式异常")
            }
            guard http.statusCode == 200 else {
                return ([], "网易云返回 HTTP \(http.statusCode)")
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]] else {
                return ([], nil)
            }

            var scored: [LyricsSearchCandidate] = []
            for song in songs.prefix(limit) {
                let rawID: String
                if let intID = song["id"] as? Int {
                    rawID = String(intID)
                } else if let strID = song["id"] as? String {
                    rawID = strID
                } else {
                    continue
                }
                let title = (song["name"] as? String) ?? ""
                guard !title.isEmpty else { continue }

                let artistNames: String
                if let artists = song["artists"] as? [[String: Any]] {
                    artistNames = artists.compactMap { $0["name"] as? String }.joined(separator: ", ")
                } else if let artists = song["ar"] as? [[String: Any]] {
                    artistNames = artists.compactMap { $0["name"] as? String }.joined(separator: ", ")
                } else {
                    artistNames = ""
                }

                let albumName: String
                if let album = song["album"] as? [String: Any] {
                    albumName = (album["name"] as? String) ?? ""
                } else if let album = song["al"] as? [String: Any] {
                    albumName = (album["name"] as? String) ?? ""
                } else {
                    albumName = ""
                }

                let durationMs: Int64
                if let d = song["duration"] as? Int {
                    durationMs = Int64(d)
                } else if let d = song["duration"] as? Int64 {
                    durationMs = d
                } else if let d = song["dt"] as? Int {
                    durationMs = Int64(d)
                } else {
                    durationMs = 0
                }

                let breakdown = LyricsConfidenceScorer.score(
                    target: track,
                    title: title,
                    artistName: artistNames,
                    albumTitle: albumName,
                    durationMs: durationMs,
                    hasSyncedLyrics: nil,
                    isInstrumental: false
                )
                scored.append(
                    LyricsSearchCandidate(
                        source: .netease,
                        remoteID: rawID,
                        title: title,
                        artistName: artistNames,
                        albumTitle: albumName,
                        durationMs: durationMs,
                        hasSyncedLyrics: nil,
                        isInstrumental: false,
                        confidence: breakdown
                    )
                )
            }

            let sorted = LyricsConfidenceScorer.sortCandidates(scored, targetDurationMs: track.durationMs)
            return (sorted, nil)
        } catch {
            return ([], error.localizedDescription)
        }
    }

    private func resolveNetEaseLyrics(candidate: LyricsSearchCandidate, trackKey: String) async -> LyricsDocument? {
        if var cached = neteaseDocumentCache[candidate.id] {
            cached.trackKey = trackKey
            cached.matchedCandidateID = candidate.id
            cached.confidenceScore = candidate.confidenceScore
            return cached
        }

        let lyricURLStr = "https://music.163.com/api/song/lyric?id=\(candidate.remoteID)&lv=1&tv=1"
        guard let lyricURL = URL(string: lyricURLStr) else { return nil }

        var lyricReq = URLRequest(url: lyricURL)
        lyricReq.timeoutInterval = 5.0
        lyricReq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        lyricReq.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        guard let (lData, lResp) = try? await dataFetcher(lyricReq),
              let lHttp = lResp as? HTTPURLResponse, lHttp.statusCode == 200,
              let lJson = try? JSONSerialization.jsonObject(with: lData) as? [String: Any],
              let lrcObj = lJson["lrc"] as? [String: Any],
              let lyricText = lrcObj["lyric"] as? String, !lyricText.isEmpty else {
            return nil
        }

        let lines = Self.parseLRC(lyricText)
        let doc: LyricsDocument
        if !lines.isEmpty {
            var syncedLines = lines
            if let tlyricObj = lJson["tlyric"] as? [String: Any],
               let tlyricText = tlyricObj["lyric"] as? String, !tlyricText.isEmpty {
                let tLines = Self.parseLRC(tlyricText)
                for tLine in tLines {
                    if let idx = syncedLines.firstIndex(where: { abs($0.timeMs - tLine.timeMs) < 500 }) {
                        syncedLines[idx].translation = tLine.text
                    }
                }
            }
            doc = LyricsDocument(
                trackKey: trackKey,
                lines: syncedLines,
                statusText: "歌词同步中",
                isSynced: true,
                sourceName: candidate.source.displayName,
                matchedCandidateID: candidate.id,
                confidenceScore: candidate.confidenceScore
            )
        } else {
            let plainLines = Self.parsePlainLyrics(lyricText)
            guard !plainLines.isEmpty else { return nil }
            doc = LyricsDocument(
                trackKey: trackKey,
                lines: plainLines,
                statusText: "纯文本歌词（无时间轴）",
                isSynced: false,
                sourceName: candidate.source.displayName,
                matchedCandidateID: candidate.id,
                confidenceScore: candidate.confidenceScore
            )
        }
        neteaseDocumentCache[candidate.id] = doc
        return doc
    }

    // MARK: - LRC Parser

    /// Parses LRC text supporting single or multiple leading timestamps per line,
    /// e.g. `[00:12.34][01:20.56]Chorus`, 1-to-3 digit minutes, and XML entity unescaping.
    public static func parseLRC(_ raw: String) -> [LyricsLine] {
        var lines: [LyricsLine] = []
        guard let tagRegex = try? NSRegularExpression(pattern: #"^\[(\d{1,3}):(\d{2}(?:\.\d+)?)\]"#) else {
            return lines
        }

        for line in raw.components(separatedBy: .newlines) {
            var remaining = line.trimmingCharacters(in: .whitespacesAndNewlines)
            var timestamps: [Int64] = []

            while !remaining.isEmpty {
                let ns = remaining as NSString
                guard let match = tagRegex.firstMatch(in: remaining, range: NSRange(location: 0, length: ns.length)),
                      match.numberOfRanges >= 3 else {
                    break
                }
                let minVal = Double(ns.substring(with: match.range(at: 1))) ?? 0
                let secVal = Double(ns.substring(with: match.range(at: 2))) ?? 0
                let ms = Int64(((minVal * 60.0 + secVal) * 1000.0).rounded())
                timestamps.append(ms)
                remaining = ns.substring(from: match.range.length)
            }

            guard !timestamps.isEmpty else { continue }
            let text = unescapeXMLEntities(remaining.trimmingCharacters(in: .whitespaces))
            guard !text.isEmpty else { continue }

            for ms in timestamps {
                lines.append(LyricsLine(timeMs: ms, text: text))
            }
        }

        // Stable sort by timestamp
        return lines.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.timeMs != rhs.element.timeMs {
                    return lhs.element.timeMs < rhs.element.timeMs
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// Parses plain-text (untimed) lyrics into ordered `LyricsLine` values with `timeMs = 0`.
    /// Strips LRC header metadata lines (`[ti:...]`, `[ar:...]`, etc.) and any stray inline timestamp tags.
    public static func parsePlainLyrics(_ raw: String) -> [LyricsLine] {
        var lines: [LyricsLine] = []
        let headerRegex = try? NSRegularExpression(pattern: #"^\[(?:ti|ar|al|by|offset|re|ve):.*\]$"#, options: [.caseInsensitive])
        let inlineTagRegex = try? NSRegularExpression(pattern: #"\[\d{1,3}:\d{2}(?:\.\d+)?\]"#)

        for rawLine in raw.components(separatedBy: .newlines) {
            var trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let headerRegex,
               headerRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)) != nil {
                continue
            }
            if let inlineTagRegex {
                let ns = trimmed as NSString
                trimmed = inlineTagRegex.stringByReplacingMatches(
                    in: trimmed,
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: ""
                ).trimmingCharacters(in: .whitespaces)
            }
            let text = unescapeXMLEntities(trimmed)
            if !text.isEmpty {
                lines.append(LyricsLine(timeMs: 0, text: text))
            }
        }
        return lines
    }

    private static func unescapeXMLEntities(_ str: String) -> String {
        str.replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}
