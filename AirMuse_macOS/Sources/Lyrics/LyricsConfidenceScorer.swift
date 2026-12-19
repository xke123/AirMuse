import Foundation
import Domain

// MARK: - LyricsConfidenceScorer

/// Pure, deterministic confidence scorer for matching public lyrics candidates against a target track.
/// Score range is 0...100:
/// - Duration accuracy: 0...50
/// - Title accuracy:    0...30
/// - Artist accuracy:   0...20
/// - Penalties:         instrumental/version mismatch, severe duration/artist mismatch
public enum LyricsConfidenceScorer: Sendable {

    public enum VersionTag: String, Sendable, CaseIterable, Hashable {
        case live
        case remix
        case instrumental
        case cover
        case acoustic
    }

    // MARK: - Constants

    private static let noisePhrases: [String] = [
        "official music video",
        "official video",
        "official audio",
        "official mv",
        "lyric video",
        "lyrics",
        "single version",
        "album version",
        "remastered",
        "remaster",
        "explicit",
        "clean",
        "audio",
        "mv",
        "4k",
        "hd",
        "hq"
    ]

    private static let versionKeywords: [(VersionTag, [String])] = [
        (.live, ["live", "现场", "演唱会", "concert", "unplugged"]),
        (.remix, ["remix", "dj", "mashup", "bootleg", "club mix", "extended", "speed up", "sped up", "slowed", "reverb"]),
        (.instrumental, ["instrumental", "伴奏", "纯音乐", "karaoke", "off vocal", "minus one", "inst"]),
        (.cover, ["cover", "翻唱"]),
        (.acoustic, ["acoustic", "demo", "piano", "钢琴版", "吉他版", "木吉他"])
    ]

    private static let bracketPattern = #"[\(\[（【《<]([^\)\]）】》>]+)[\)\]）】》>]"#
    private static let featInlinePattern = #"(?i)(?:\s+[-–—]?\s*)?\b(?:feat\.?|ft\.?|featuring)\s+(.+)$"#
    private static let artistSplitPattern = #"(?i)(?:\s*(?:,|&|/|、|×|;|\bfeat\.?\b|\bft\.?\b|\bfeaturing\b|\bwith\b)\s*)+"#

    // MARK: - Public API

    /// Cleans a title/artist pair into search-friendly strings for public lyrics APIs.
    public static func cleanSearchQuery(title: String, artist: String) -> (title: String, artist: String, combined: String) {
        let cleanedTitle = cleanDisplayForQuery(title)
        let cleanedArtist = cleanArtistForQuery(artist)
        let combined = [cleanedTitle, cleanedArtist].filter { !$0.isEmpty }.joined(separator: " ")
        return (cleanedTitle, cleanedArtist, combined)
    }

    public static func normalizeText(_ input: String) -> String {
        var s = input
        if let hw = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) {
            s = hw
        }
        if let simp = s.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) {
            s = simp
        }
        s = s.lowercased()
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func extractVersionTags(from text: String) -> Set<VersionTag> {
        let normalized = normalizeText(text)
        guard !normalized.isEmpty else { return [] }

        var tags = Set<VersionTag>()
        // Collect bracketed contents plus trailing dash segment for accurate detection
        var segments: [String] = []
        if let regex = try? NSRegularExpression(pattern: bracketPattern) {
            let ns = normalized as NSString
            for match in regex.matches(in: normalized, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges >= 2 {
                segments.append(ns.substring(with: match.range(at: 1)))
            }
        }
        let dashParts = normalized.components(separatedBy: CharacterSet(charactersIn: "-–—"))
        if dashParts.count > 1 {
            segments.append(dashParts.dropFirst().joined(separator: " "))
        }
        segments.append(normalized)

        for (tag, keywords) in versionKeywords {
            for kw in keywords {
                if containsKeyword(kw, in: segments) {
                    tags.insert(tag)
                    break
                }
            }
        }
        return tags
    }

    public static func extractCoreTitle(_ title: String) -> (core: String, featuredArtists: [String]) {
        var working = normalizeText(title)
        var featured: [String] = []

        // Extract bracketed feat/noise/version info
        if let regex = try? NSRegularExpression(pattern: bracketPattern) {
            let ns = working as NSString
            let matches = regex.matches(in: working, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() where match.numberOfRanges >= 2 {
                let inner = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
                if let feat = extractFeatured(from: inner) {
                    featured.append(contentsOf: feat)
                    working = (working as NSString).replacingCharacters(in: match.range, with: " ")
                } else if isNoiseOrVersionBracket(inner) {
                    working = (working as NSString).replacingCharacters(in: match.range, with: " ")
                }
            }
        }

        // Extract inline feat. ... at the end
        if let regex = try? NSRegularExpression(pattern: featInlinePattern) {
            let ns = working as NSString
            if let match = regex.firstMatch(in: working, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges >= 2 {
                let featPart = ns.substring(with: match.range(at: 1))
                featured.append(contentsOf: extractArtistTokens(featPart))
                working = ns.replacingCharacters(in: match.range, with: " ")
            }
        }

        // Strip trailing noise phrases after dash separators
        working = stripTrailingNoisePhrases(working)
        let core = stripPunctuation(working)
        return (core, deduplicated(featured))
    }

    public static func extractArtistTokens(_ artist: String) -> [String] {
        var s = normalizeText(artist)
        guard !s.isEmpty else { return [] }
        s = stripArtistNoise(s)
        guard !s.isEmpty else { return [] }

        guard let regex = try? NSRegularExpression(pattern: artistSplitPattern) else {
            let cleaned = stripPunctuation(s)
            return cleaned.isEmpty ? [] : [cleaned]
        }
        let ns = s as NSString
        let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
        var rawParts: [String] = []
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                rawParts.append(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
            }
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length {
            rawParts.append(ns.substring(from: cursor))
        }
        let tokens = rawParts.map { stripPunctuation($0) }.filter { !$0.isEmpty }
        return deduplicated(tokens)
    }

    public static func score(
        target: MusicTrack,
        title: String,
        artistName: String,
        albumTitle: String,
        durationMs: Int64,
        hasSyncedLyrics: Bool?,
        isInstrumental: Bool
    ) -> LyricsConfidenceBreakdown {
        let targetRawTitle = normalizeText(target.title)
        let candRawTitle = normalizeText(title)

        let targetTitleInfo = extractCoreTitle(target.title)
        let candTitleInfo = extractCoreTitle(title)

        // 1. Duration score (0...50)
        let durationScore: Int
        let hasBothDurations = target.durationMs > 0 && durationMs > 0
        let diffSec: Double = hasBothDurations ? abs(Double(target.durationMs - durationMs)) / 1000.0 : 0.0
        if !hasBothDurations {
            durationScore = 25
        } else if diffSec <= 1.0 {
            durationScore = 50
        } else if diffSec <= 2.0 {
            durationScore = 47
        } else if diffSec <= 3.0 {
            durationScore = 44
        } else if diffSec <= 5.0 {
            durationScore = 38
        } else if diffSec <= 8.0 {
            durationScore = 30
        } else if diffSec <= 12.0 {
            durationScore = 22
        } else if diffSec <= 20.0 {
            durationScore = 12
        } else if diffSec <= 30.0 {
            durationScore = 5
        } else {
            durationScore = 0
        }

        // 2. Title score (0...30)
        let titleScore: Int
        if targetTitleInfo.core.isEmpty || candTitleInfo.core.isEmpty {
            titleScore = 0
        } else if targetRawTitle == candRawTitle {
            titleScore = 30
        } else if targetTitleInfo.core == candTitleInfo.core {
            titleScore = 28
        } else if targetTitleInfo.core.contains(candTitleInfo.core) || candTitleInfo.core.contains(targetTitleInfo.core) {
            let minLen = min(targetTitleInfo.core.count, candTitleInfo.core.count)
            let maxLen = max(targetTitleInfo.core.count, candTitleInfo.core.count)
            let ratio = maxLen > 0 ? Double(minLen) / Double(maxLen) : 0
            titleScore = 22 + Int((5.0 * ratio).rounded())
        } else {
            let sim = combinedSimilarity(targetTitleInfo.core, candTitleInfo.core)
            titleScore = Int((sim * 26.0).rounded())
        }

        // 3. Artist score (0...20)
        let targetArtistRaw = stripArtistNoise(normalizeText(target.artistName))
        let candArtistRaw = stripArtistNoise(normalizeText(artistName))
        let targetArtistTokens = extractArtistTokens(target.artistName)
        let candArtistTokens = deduplicated(extractArtistTokens(artistName) + candTitleInfo.featuredArtists)
        let targetArtistAllTokens = deduplicated(targetArtistTokens + targetTitleInfo.featuredArtists)

        let artistScore: Int
        if targetArtistRaw.isEmpty && targetArtistAllTokens.isEmpty {
            artistScore = 10
        } else if candArtistRaw.isEmpty && candArtistTokens.isEmpty {
            artistScore = 0
        } else if !targetArtistRaw.isEmpty && targetArtistRaw == candArtistRaw {
            artistScore = 20
        } else {
            let primaryTarget = targetArtistTokens.first ?? targetArtistAllTokens.first ?? targetArtistRaw
            let primaryExactMatch = candArtistTokens.contains(primaryTarget)
            if primaryExactMatch {
                let matchedCount = targetArtistAllTokens.filter { t in
                    candArtistTokens.contains { c in c == t || combinedSimilarity(t, c) >= 0.85 }
                }.count
                let ratio = targetArtistAllTokens.isEmpty ? 1.0 : Double(matchedCount) / Double(targetArtistAllTokens.count)
                artistScore = 17 + Int((3.0 * ratio).rounded())
            } else {
                var sumBestSim = 0.0
                for t in targetArtistAllTokens {
                    let best = candArtistTokens.map { combinedSimilarity(t, $0) }.max() ?? 0.0
                    sumBestSim += best
                }
                let avgTokenSim = targetArtistAllTokens.isEmpty ? 0.0 : sumBestSim / Double(targetArtistAllTokens.count)
                let fullSim = combinedSimilarity(stripPunctuation(targetArtistRaw), stripPunctuation(candArtistRaw))
                artistScore = Int((max(avgTokenSim, fullSim) * 18.0).rounded())
            }
        }

        // 4. Penalties (do not penalize untimed/plain lyrics; album is not scored)
        var penalty = 0
        let targetTags = extractVersionTags(from: target.title)
        let candTags = extractVersionTags(from: title)

        if (isInstrumental || candTags.contains(.instrumental)) && !targetTags.contains(.instrumental) {
            penalty += 25
        }

        let otherTags: Set<VersionTag> = [.live, .remix, .cover, .acoustic]
        let tagMismatchCount = targetTags.intersection(otherTags).symmetricDifference(candTags.intersection(otherTags)).count
        if tagMismatchCount > 0 {
            penalty += min(25, tagMismatchCount * 15)
        }

        if hasBothDurations && diffSec > 45.0 {
            penalty += 10
        }

        if !targetArtistRaw.isEmpty && !candArtistRaw.isEmpty && artistScore < 4 {
            penalty += 10
        }

        let total = durationScore + titleScore + artistScore - penalty
        return LyricsConfidenceBreakdown(
            totalScore: total,
            durationScore: durationScore,
            titleScore: titleScore,
            artistScore: artistScore,
            penalty: penalty
        )
    }

    /// Deterministically sorts candidates by confidence descending, preferring synced candidates and closer duration.
    public static func sortCandidates(_ candidates: [LyricsSearchCandidate], targetDurationMs: Int64) -> [LyricsSearchCandidate] {
        candidates.sorted { lhs, rhs in
            if lhs.confidenceScore != rhs.confidenceScore {
                return lhs.confidenceScore > rhs.confidenceScore
            }
            let lhsSynced = lhs.hasSyncedLyrics ?? true
            let rhsSynced = rhs.hasSyncedLyrics ?? true
            if lhsSynced != rhsSynced {
                return lhsSynced && !rhsSynced
            }
            if targetDurationMs > 0 && lhs.durationMs > 0 && rhs.durationMs > 0 {
                let lhsDiff = abs(lhs.durationMs - targetDurationMs)
                let rhsDiff = abs(rhs.durationMs - targetDurationMs)
                if lhsDiff != rhsDiff {
                    return lhsDiff < rhsDiff
                }
            }
            if lhs.confidence.durationScore != rhs.confidence.durationScore {
                return lhs.confidence.durationScore > rhs.confidence.durationScore
            }
            if lhs.confidence.titleScore != rhs.confidence.titleScore {
                return lhs.confidence.titleScore > rhs.confidence.titleScore
            }
            if lhs.confidence.artistScore != rhs.confidence.artistScore {
                return lhs.confidence.artistScore > rhs.confidence.artistScore
            }
            return lhs.id < rhs.id
        }
    }

    // MARK: - Similarity Helpers

    public static func combinedSimilarity(_ a: String, _ b: String) -> Double {
        if a.isEmpty || b.isEmpty { return 0.0 }
        if a == b { return 1.0 }
        return max(levenshteinSimilarity(a, b), characterBigramDice(a, b), tokenJaccard(a, b))
    }

    public static func levenshteinSimilarity(_ a: String, _ b: String) -> Double {
        let lhs = Array(a)
        let rhs = Array(b)
        if lhs.isEmpty && rhs.isEmpty { return 1.0 }
        if lhs.isEmpty || rhs.isEmpty { return 0.0 }
        if lhs == rhs { return 1.0 }

        var prev = Array(0...rhs.count)
        var curr = Array(repeating: 0, count: rhs.count + 1)

        for i in 1...lhs.count {
            curr[0] = i
            for j in 1...rhs.count {
                let cost = (lhs[i - 1] == rhs[j - 1]) ? 0 : 1
                curr[j] = min(
                    curr[j - 1] + 1,
                    prev[j] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }
        let dist = prev[rhs.count]
        return max(0.0, 1.0 - Double(dist) / Double(max(lhs.count, rhs.count)))
    }

    public static func characterBigramDice(_ a: String, _ b: String) -> Double {
        let lhs = Array(a.filter { !$0.isWhitespace })
        let rhs = Array(b.filter { !$0.isWhitespace })
        if lhs.isEmpty || rhs.isEmpty { return 0.0 }
        if lhs == rhs { return 1.0 }
        if lhs.count < 2 || rhs.count < 2 {
            let setA = Set(lhs)
            let setB = Set(rhs)
            let inter = setA.intersection(setB).count
            return (2.0 * Double(inter)) / Double(setA.count + setB.count)
        }
        func bigrams(_ chars: [Character]) -> [String: Int] {
            var counts: [String: Int] = [:]
            for i in 0..<(chars.count - 1) {
                let bg = String([chars[i], chars[i + 1]])
                counts[bg, default: 0] += 1
            }
            return counts
        }
        let bA = bigrams(lhs)
        let bB = bigrams(rhs)
        var overlap = 0
        for (bg, countA) in bA {
            if let countB = bB[bg] {
                overlap += min(countA, countB)
            }
        }
        let totalA = max(0, lhs.count - 1)
        let totalB = max(0, rhs.count - 1)
        return (2.0 * Double(overlap)) / Double(totalA + totalB)
    }

    public static func tokenJaccard(_ a: String, _ b: String) -> Double {
        let setA = Set(a.split(whereSeparator: { $0.isWhitespace }).map(String.init))
        let setB = Set(b.split(whereSeparator: { $0.isWhitespace }).map(String.init))
        if setA.isEmpty || setB.isEmpty { return 0.0 }
        let inter = setA.intersection(setB).count
        let union = setA.union(setB).count
        return union > 0 ? Double(inter) / Double(union) : 0.0
    }

    // MARK: - Private Helpers

    private static func cleanDisplayForQuery(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let regex = try? NSRegularExpression(pattern: bracketPattern) {
            let ns = s as NSString
            for match in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() where match.numberOfRanges >= 2 {
                let inner = ns.substring(with: match.range(at: 1))
                let normInner = normalizeText(inner)
                if extractFeatured(from: normInner) != nil || containsNoisePhrase(normInner) {
                    s = (s as NSString).replacingCharacters(in: match.range, with: " ")
                }
            }
        }
        if let regex = try? NSRegularExpression(pattern: featInlinePattern) {
            let ns = s as NSString
            if let match = regex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
                s = ns.replacingCharacters(in: match.range, with: " ")
            }
        }
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanArtistForQuery(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: #"(?i)\s*-\s*topic\s*$"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)\s*vevo\s*$"#, with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripArtistNoise(_ normalized: String) -> String {
        var s = normalized
        s = s.replacingOccurrences(of: #"\s*-\s*topic\s*$"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s*vevo\s*$"#, with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractFeatured(from normalizedInner: String) -> [String]? {
        let pattern = #"^(?:feat\.?|ft\.?|featuring)\s+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = normalizedInner as NSString
        guard let match = regex.firstMatch(in: normalizedInner, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else { return nil }
        return extractArtistTokens(ns.substring(with: match.range(at: 1)))
    }

    private static func containsNoisePhrase(_ normalized: String) -> Bool {
        noisePhrases.contains { phrase in
            if phrase.allSatisfy({ $0.isASCII }) {
                let escaped = NSRegularExpression.escapedPattern(for: phrase)
                let pat = #"(?<![a-z0-9])"# + escaped + #"(?![a-z0-9])"#
                return normalized.range(of: pat, options: .regularExpression) != nil
            }
            return normalized.contains(phrase)
        }
    }

    private static func isNoiseOrVersionBracket(_ normalizedInner: String) -> Bool {
        if containsNoisePhrase(normalizedInner) { return true }
        for (_, keywords) in versionKeywords {
            if containsKeyword(keywords: keywords, in: [normalizedInner]) {
                return true
            }
        }
        return false
    }

    private static func stripTrailingNoisePhrases(_ normalized: String) -> String {
        var s = normalized
        for phrase in noisePhrases {
            let escaped = NSRegularExpression.escapedPattern(for: phrase)
            let pattern = #"(?:\s*[-–—]\s*|\s+)"# + escaped + #"(?:\s+\d{4})?\s*$"#
            s = s.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        // Strip trailing version words only after an explicit dash separator
        let dashVersionPattern = #"\s*[-–—]\s*(?:live|remix|dj|instrumental|伴奏|纯音乐|karaoke|off vocal|cover|翻唱|acoustic|demo|piano|钢琴版|吉他版|木吉他|演唱会|现场)(?:\s+version|\s+ver\.?)?\s*$"#
        s = s.replacingOccurrences(of: dashVersionPattern, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func containsKeyword(_ keyword: String, in segments: [String]) -> Bool {
        containsKeyword(keywords: [keyword], in: segments)
    }

    private static func containsKeyword(keywords: [String], in segments: [String]) -> Bool {
        for segment in segments {
            for kw in keywords {
                if kw.allSatisfy({ $0.isASCII }) {
                    let escaped = NSRegularExpression.escapedPattern(for: kw)
                    let pattern = #"(?<![a-z0-9])"# + escaped + #"(?![a-z0-9])"#
                    if segment.range(of: pattern, options: .regularExpression) != nil {
                        return true
                    }
                } else {
                    if segment.contains(kw) {
                        return true
                    }
                }
            }
        }
        return false
    }

    private static func stripPunctuation(_ input: String) -> String {
        let filtered = input.unicodeScalars.map { scalar -> String in
            if CharacterSet.alphanumerics.contains(scalar) || CharacterSet.whitespaces.contains(scalar) {
                return String(scalar)
            }
            return " "
        }.joined()
        return filtered.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func deduplicated(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in items where !item.isEmpty {
            if seen.insert(item).inserted {
                result.append(item)
            }
        }
        return result
    }
}
