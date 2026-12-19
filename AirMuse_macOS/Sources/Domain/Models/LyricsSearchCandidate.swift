import Foundation

// MARK: - PublicLyricsSource

/// Supported third-party public lyrics sources.
public enum PublicLyricsSource: String, Sendable, Codable, CaseIterable {
    case lrclib
    case netease

    public var displayName: String {
        switch self {
        case .lrclib: return "LRCLIB"
        case .netease: return "网易云音乐"
        }
    }

    public var shortLabel: String {
        switch self {
        case .lrclib: return "LRCLIB"
        case .netease: return "网易云"
        }
    }
}

// MARK: - LyricsConfidenceTier

/// Human-readable confidence tier derived from a candidate's total score.
public enum LyricsConfidenceTier: String, Sendable, Codable, Equatable {
    case high
    case medium
    case low

    public var displayName: String {
        switch self {
        case .high: return "高置信"
        case .medium: return "中置信"
        case .low: return "低置信"
        }
    }
}

// MARK: - LyricsConfidenceBreakdown

/// Multi-dimensional confidence score breakdown (total clamped to 0...100):
/// - Duration accuracy: 0...50
/// - Title accuracy:    0...30
/// - Artist accuracy:   0...20
public struct LyricsConfidenceBreakdown: Sendable, Codable, Equatable {
    public let totalScore: Int
    public let durationScore: Int
    public let titleScore: Int
    public let artistScore: Int
    public let penalty: Int

    public var tier: LyricsConfidenceTier {
        if totalScore >= 85 { return .high }
        if totalScore >= 60 { return .medium }
        return .low
    }

    public init(
        totalScore: Int,
        durationScore: Int,
        titleScore: Int,
        artistScore: Int,
        penalty: Int
    ) {
        self.totalScore = min(100, max(0, totalScore))
        self.durationScore = durationScore
        self.titleScore = titleScore
        self.artistScore = artistScore
        self.penalty = max(0, penalty)
    }
}

// MARK: - LyricsSearchCandidate

/// A single candidate song returned by a public lyrics source, annotated with confidence scoring.
public struct LyricsSearchCandidate: Sendable, Identifiable, Codable, Equatable {
    public let id: String
    public let source: PublicLyricsSource
    public let remoteID: String
    public let title: String
    public let artistName: String
    public let albumTitle: String
    public let durationMs: Int64
    /// `true`/`false` for sources that report sync availability upfront (e.g. LRCLIB); `nil` until resolved (e.g. NetEase).
    public let hasSyncedLyrics: Bool?
    public let isInstrumental: Bool
    public let confidence: LyricsConfidenceBreakdown

    public var confidenceScore: Int { confidence.totalScore }

    public init(
        source: PublicLyricsSource,
        remoteID: String,
        title: String,
        artistName: String,
        albumTitle: String,
        durationMs: Int64,
        hasSyncedLyrics: Bool?,
        isInstrumental: Bool,
        confidence: LyricsConfidenceBreakdown
    ) {
        self.id = "\(source.rawValue):\(remoteID)"
        self.source = source
        self.remoteID = remoteID
        self.title = title
        self.artistName = artistName
        self.albumTitle = albumTitle
        self.durationMs = durationMs
        self.hasSyncedLyrics = hasSyncedLyrics
        self.isInstrumental = isInstrumental
        self.confidence = confidence
    }
}

// MARK: - PublicLyricsSearchResult

/// Aggregated public lyrics search result across LRCLIB and NetEase, sorted by confidence descending.
public struct PublicLyricsSearchResult: Sendable, Equatable {
    public let trackKey: String
    public let queryUsed: String
    public let candidates: [LyricsSearchCandidate]
    public let lrclibCount: Int
    public let neteaseCount: Int
    public let errors: [PublicLyricsSource: String]

    public init(
        trackKey: String,
        queryUsed: String,
        candidates: [LyricsSearchCandidate],
        lrclibCount: Int,
        neteaseCount: Int,
        errors: [PublicLyricsSource: String] = [:]
    ) {
        self.trackKey = trackKey
        self.queryUsed = queryUsed
        self.candidates = candidates
        self.lrclibCount = lrclibCount
        self.neteaseCount = neteaseCount
        self.errors = errors
    }

    public static func empty(trackKey: String = "", queryUsed: String = "") -> PublicLyricsSearchResult {
        PublicLyricsSearchResult(
            trackKey: trackKey,
            queryUsed: queryUsed,
            candidates: [],
            lrclibCount: 0,
            neteaseCount: 0,
            errors: [:]
        )
    }
}
