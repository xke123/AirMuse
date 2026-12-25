import Foundation
import Domain
import Infrastructure

// MARK: - NetEaseMusicLyricsProvider

/// Direct official lyrics provider for NetEase Cloud Music tracks.
/// Fetches synced LRC lyrics and Chinese translations (`tlyric`) directly by NetEase song ID,
/// skipping fuzzy search matching for NetEase tracks while returning `nil` for other platforms.
public actor NetEaseMusicLyricsProvider: MusicLyricsProvider {
    public nonisolated let providerID: String = ProviderID.neteaseMusic.rawValue

    private let webClient: NetEaseMusicWebClient
    private var cache: [String: LyricsDocument] = [:]
    private var cacheOrder: [String] = []
    private let maxCacheEntries: Int = 128

    private static let lrcTagRegex = try? NSRegularExpression(pattern: #"^\[(\d{1,3}):(\d{2}(?:\.\d+)?)\]"#)
    private static let plainHeaderRegex = try? NSRegularExpression(pattern: #"^\[(?:ti|ar|al|by|offset|re|ve):.*\]$"#, options: [.caseInsensitive])
    private static let inlineTagRegex = try? NSRegularExpression(pattern: #"\[\d{1,3}:\d{2}(?:\.\d+)?\]"#)

    public init(webClient: NetEaseMusicWebClient) {
        self.webClient = webClient
    }

    public func fetchLyrics(for track: MusicTrack) async throws -> LyricsDocument? {
        guard track.providerID == ProviderID.neteaseMusic.rawValue else {
            return nil
        }

        let songID = track.providerTrackID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? track.id.trimmingCharacters(in: .whitespacesAndNewlines)
            : track.providerTrackID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !songID.isEmpty else { return nil }

        if var cached = cache[songID] {
            cached.trackKey = track.trackKey
            return cached
        }

        let data = try await webClient.fetchSongLyricsData(songID: songID)
        guard let doc = Self.parseLyricsDocument(data, trackKey: track.trackKey, songID: songID) else {
            return nil
        }

        storeInCache(doc, forKey: songID)
        AppLogger.shared.log(
            category: .lyrics,
            level: .info,
            message: "[NetEaseLyrics] 精准拉取原曲歌词成功: songID=\(songID), lines=\(doc.lines.count), synced=\(doc.isSynced)"
        )
        return doc
    }

    private func storeInCache(_ doc: LyricsDocument, forKey songID: String) {
        if cache[songID] == nil {
            cacheOrder.append(songID)
        }
        cache[songID] = doc
        while cacheOrder.count > maxCacheEntries {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
    }

    // MARK: - Pure Parser (Testable)

    public static func parseLyricsDocument(
        _ data: Data,
        trackKey: String,
        songID: String
    ) -> LyricsDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let nolyric = root["nolyric"] as? Bool, nolyric {
            return LyricsDocument(
                trackKey: trackKey,
                lines: [LyricsLine(timeMs: 0, text: "纯音乐，请欣赏")],
                statusText: "纯音乐",
                isSynced: false,
                sourceName: "网易云音乐",
                matchedCandidateID: "netease:\(songID)",
                confidenceScore: 100
            )
        }

        guard let lrcObj = root["lrc"] as? [String: Any],
              let rawLrc = lrcObj["lyric"] as? String,
              !rawLrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        var syncedLines = parseLRC(rawLrc)
        if !syncedLines.isEmpty {
            if let tlyricObj = root["tlyric"] as? [String: Any],
               let rawTrans = tlyricObj["lyric"] as? String,
               !rawTrans.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let transLines = parseLRC(rawTrans)
                for tLine in transLines {
                    if let idx = syncedLines.firstIndex(where: { abs($0.timeMs - tLine.timeMs) < 500 }) {
                        syncedLines[idx].translation = tLine.text
                    }
                }
            }

            return LyricsDocument(
                trackKey: trackKey,
                lines: syncedLines,
                statusText: "歌词同步中",
                isSynced: true,
                sourceName: "网易云音乐",
                matchedCandidateID: "netease:\(songID)",
                confidenceScore: 100
            )
        }

        let plainLines = parsePlainLyrics(rawLrc)
        guard !plainLines.isEmpty else { return nil }
        return LyricsDocument(
            trackKey: trackKey,
            lines: plainLines,
            statusText: "纯文本歌词（无时间轴）",
            isSynced: false,
            sourceName: "网易云音乐",
            matchedCandidateID: "netease:\(songID)",
            confidenceScore: 100
        )
    }

    public static func parseLRC(_ raw: String) -> [LyricsLine] {
        var lines: [LyricsLine] = []
        guard let tagRegex = lrcTagRegex else {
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

        return lines.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.timeMs != rhs.element.timeMs {
                    return lhs.element.timeMs < rhs.element.timeMs
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    public static func parsePlainLyrics(_ raw: String) -> [LyricsLine] {
        var lines: [LyricsLine] = []

        for rawLine in raw.components(separatedBy: .newlines) {
            var trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let headerRegex = plainHeaderRegex,
               headerRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)) != nil {
                continue
            }
            if let inlineRegex = inlineTagRegex {
                let ns = trimmed as NSString
                trimmed = inlineRegex.stringByReplacingMatches(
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
