import Foundation
import Domain
import Infrastructure

// MARK: - NetEaseAccountProfile

public struct NetEaseAccountProfile: Sendable, Equatable {
    public let userID: String
    public let nickname: String
    public let avatarURL: String?
    public let vipType: Int

    public var isVIP: Bool { vipType > 0 }

    public init(userID: String, nickname: String, avatarURL: String? = nil, vipType: Int = 0) {
        self.userID = userID
        self.nickname = nickname
        self.avatarURL = avatarURL
        self.vipType = vipType
    }
}

// MARK: - NetEaseAudioQuality

public enum NetEaseAudioQuality: String, Sendable, CaseIterable {
    case standard = "standard"
    case higher = "higher"
    case exhigh = "exhigh"
    case lossless = "lossless"
    case hires = "hires"

    public static let userDefaultsKey = "M.log.NetEaseAudioQuality"

    public var displayTitle: String {
        switch self {
        case .standard: return "标准"
        case .higher: return "较高"
        case .exhigh: return "极高"
        case .lossless: return "无损"
        case .hires: return "Hi-Res"
        }
    }

    public var detailLabel: String {
        switch self {
        case .standard: return "标准 (128kbps)"
        case .higher: return "较高 (192kbps)"
        case .exhigh: return "极高 (320kbps)"
        case .lossless: return "无损 (FLAC)"
        case .hires: return "Hi-Res (高解析)"
        }
    }

    public static var persisted: NetEaseAudioQuality {
        if let raw = UserDefaults.standard.string(forKey: userDefaultsKey),
           let quality = NetEaseAudioQuality(rawValue: raw) {
            return quality
        }
        return .exhigh
    }

    public static func savePersisted(_ quality: NetEaseAudioQuality) {
        UserDefaults.standard.set(quality.rawValue, forKey: userDefaultsKey)
    }
}

// MARK: - NetEaseSongPlayableInfo

public struct NetEaseSongPlayableInfo: Sendable, Equatable {
    public let songID: String
    public let url: URL?
    public let bitrate: Int
    public let sizeBytes: Int64
    public let audioType: String
    public let level: String
    public let durationMs: Int64
    public let freeTrialStartSec: Double?
    public let freeTrialEndSec: Double?
    public let fee: Int

    public var isTrial: Bool {
        if let start = freeTrialStartSec, let end = freeTrialEndSec, end > start {
            return true
        }
        return false
    }

    public var isPlayable: Bool {
        url != nil
    }

    public init(
        songID: String,
        url: URL?,
        bitrate: Int = 0,
        sizeBytes: Int64 = 0,
        audioType: String = "",
        level: String = "",
        durationMs: Int64 = 0,
        freeTrialStartSec: Double? = nil,
        freeTrialEndSec: Double? = nil,
        fee: Int = 0
    ) {
        self.songID = songID
        self.url = url
        self.bitrate = bitrate
        self.sizeBytes = sizeBytes
        self.audioType = audioType
        self.level = level
        self.durationMs = durationMs
        self.freeTrialStartSec = freeTrialStartSec
        self.freeTrialEndSec = freeTrialEndSec
        self.fee = fee
    }
}

// MARK: - NetEaseMusicWebClient

/// Lightweight encrypted HTTP client for NetEase Cloud Music (`music.163.com` `weapi` & `eapi`).
/// Handles automatic anonymous guest cookie acquisition (`MUSIC_A`) when unauthenticated,
/// user session cookie injection (`MUSIC_U` + `__csrf`), account verification, and playable URL resolution.
public actor NetEaseMusicWebClient {
    public typealias CookieProvider = @Sendable () async -> String?

    private let transport: any HTTPTransportProtocol
    private let cookieProvider: CookieProvider

    private var lastRawCookie: String?
    private var lastCookieMap: [String: String] = [:]
    var cachedUserID: String?
    var cachedLikedSongIDs: Set<String> = []
    var likedSongsCacheFetchedAt: Date?
    var cachedCollectedAlbumIDs: Set<String> = []
    var collectedAlbumsCacheFetchedAt: Date?
    var cachedCollectedPlaylistIDs: Set<String> = []
    var collectedPlaylistsCacheFetchedAt: Date?
    var cachedFollowedArtistIDs: Set<String> = []
    var followedArtistsCacheFetchedAt: Date?
    let userCollectionCacheTTL: TimeInterval = 10 * 60

    private var cachedGuestCookieHeader: String?
    private var guestCookieFetchedAt: Date?
    private var guestCookieTask: Task<String?, Never>?

    private struct CachedPlayableEntry {
        let info: NetEaseSongPlayableInfo
        let fetchedAt: Date
    }
    private var cachedPlayableURLs: [String: CachedPlayableEntry] = [:]
    private let playableURLCacheTTL: TimeInterval = 8 * 60

    private struct CachedPlaylistDetailEntry {
        let meta: NetEaseMusicParser.PlaylistDetailMeta
        let fetchedAt: Date
    }
    private var cachedPlaylistDetails: [String: CachedPlaylistDetailEntry] = [:]
    private let playlistDetailCacheTTL: TimeInterval = 3 * 60

    public init(
        transport: any HTTPTransportProtocol = URLSessionHTTPTransport(),
        cookieProvider: @escaping CookieProvider
    ) {
        self.transport = transport
        self.cookieProvider = cookieProvider
    }

    // MARK: - Validation & Session Helpers

    public static func parseNumericID(_ raw: String, label: String) throws -> Int64 {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let numericID = Int64(trimmed) else {
            throw CoreError.transport(statusCode: nil, message: "无效的网易云\(label) ID: \(raw)")
        }
        return numericID
    }

    func isCacheFresh(_ fetchedAt: Date?, ttl: TimeInterval) -> Bool {
        guard let fetchedAt else { return false }
        return Date().timeIntervalSince(fetchedAt) < ttl
    }

    private func resetSessionCaches() {
        cachedUserID = nil
        invalidateUserCollectionCaches()
        cachedPlayableURLs.removeAll()
        cachedPlaylistDetails.removeAll()
    }

    public func invalidateUserCollectionCaches() {
        cachedLikedSongIDs.removeAll()
        likedSongsCacheFetchedAt = nil
        cachedCollectedAlbumIDs.removeAll()
        collectedAlbumsCacheFetchedAt = nil
        cachedCollectedPlaylistIDs.removeAll()
        collectedPlaylistsCacheFetchedAt = nil
        cachedFollowedArtistIDs.removeAll()
        followedArtistsCacheFetchedAt = nil
    }

    public func invalidatePlayableURLCache() {
        cachedPlayableURLs.removeAll()
    }

    public func invalidatePlaylistDetailCache(playlistID: String? = nil) {
        if let playlistID {
            cachedPlaylistDetails.removeValue(forKey: playlistID)
        } else {
            cachedPlaylistDetails.removeAll()
        }
    }

    /// Fetches and caches parsed playlist metadata (`PlaylistDetailMeta`) for 3 minutes
    /// so scrolling paginated playlists avoids re-downloading the full playlist detail on every page.
    public func fetchCachedPlaylistDetailMeta(
        playlistID: String,
        forceRefresh: Bool = false
    ) async throws -> NetEaseMusicParser.PlaylistDetailMeta {
        let trimmed = playlistID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !forceRefresh,
           let cached = cachedPlaylistDetails[trimmed],
           isCacheFresh(cached.fetchedAt, ttl: playlistDetailCacheTTL) {
            return cached.meta
        }
        let detailData = try await fetchPlaylistDetailData(playlistID: trimmed)
        let meta = NetEaseMusicParser.parsePlaylistDetailMeta(detailData)
        cachedPlaylistDetails[trimmed] = CachedPlaylistDetailEntry(meta: meta, fetchedAt: Date())
        if cachedPlaylistDetails.count > 16,
           let oldestKey = cachedPlaylistDetails.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key {
            cachedPlaylistDetails.removeValue(forKey: oldestKey)
        }
        return meta
    }

    func currentCookieMap() async -> [String: String] {
        guard let raw = await cookieProvider(), !raw.isEmpty else {
            lastRawCookie = nil
            lastCookieMap = [:]
            resetSessionCaches()
            return [:]
        }
        if lastRawCookie == raw {
            return lastCookieMap
        }
        let parsed = NetEaseMusicCookieAuth.parseCookieHeader(raw)
        lastRawCookie = raw
        lastCookieMap = parsed
        resetSessionCaches()
        return parsed
    }

    public func hasAuthenticatedSession() async -> Bool {
        let map = await currentCookieMap()
        return NetEaseMusicCookieAuth.hasAuthCookies(in: map)
    }

    // MARK: - Account & Playable URL APIs

    /// Fetches the authenticated user's profile (`userId`, `nickname`, `avatarUrl`, `vipType`).
    public func fetchAccountInfo() async throws -> NetEaseAccountProfile {
        let data = try await postWeapi(
            weapiPath: "/weapi/w/nuser/account/get",
            payload: [:],
            allowAnonymousFallback: false
        )
        return try Self.parseAccountInfo(data)
    }

    /// Resolves the live CDN playback URL and trial/VIP metadata for a NetEase song ID.
    public func fetchSongPlayableURL(
        songID: String,
        level: NetEaseAudioQuality = .exhigh,
        bypassCache: Bool = false
    ) async throws -> NetEaseSongPlayableInfo {
        let numericID = try Self.parseNumericID(songID, label: "歌曲")
        let trimmed = String(numericID)

        let cacheKey = "\(trimmed)|\(level.rawValue)"
        if !bypassCache, let entry = cachedPlayableURLs[cacheKey],
           Date().timeIntervalSince(entry.fetchedAt) < playableURLCacheTTL {
            return entry.info
        }

        let payload: [String: Any] = [
            "ids": "[\(numericID)]",
            "level": level.rawValue,
            "encodeType": "aac"
        ]

        let data = try await postWeapi(
            weapiPath: "/weapi/song/enhance/player/url/v1",
            payload: payload,
            allowAnonymousFallback: true
        )
        if let info = Self.parseSongPlayableInfo(data, expectedSongID: trimmed), info.isPlayable {
            storePlayableCache(info, forKey: cacheKey)
            return info
        }

        // Fallback to eapi endpoint when weapi returns an empty URL (e.g. quality/region edge case).
        let eapiPayload: [String: Any] = [
            "ids": "[\(numericID)]",
            "level": level.rawValue,
            "encodeType": "aac",
            "header": "{\"os\":\"pc\"}"
        ]
        if let eapiData = try? await postEapi(
            apiPath: "/api/song/enhance/player/url/v1",
            payload: eapiPayload,
            allowAnonymousFallback: true
        ), let info = Self.parseSongPlayableInfo(eapiData, expectedSongID: trimmed) {
            if info.isPlayable {
                storePlayableCache(info, forKey: cacheKey)
            }
            return info
        }

        return Self.parseSongPlayableInfo(data, expectedSongID: trimmed)
            ?? NetEaseSongPlayableInfo(songID: trimmed, url: nil)
    }

    /// Pre-resolves and caches the playable CDN URL for the next queued track.
    public func prefetchSongPlayableURL(songID: String, level: NetEaseAudioQuality) async {
        let trimmed = songID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Int64(trimmed) != nil else { return }
        let cacheKey = "\(trimmed)|\(level.rawValue)"
        if let entry = cachedPlayableURLs[cacheKey],
           Date().timeIntervalSince(entry.fetchedAt) < playableURLCacheTTL {
            return
        }
        _ = try? await fetchSongPlayableURL(songID: trimmed, level: level, bypassCache: false)
    }

    private func storePlayableCache(_ info: NetEaseSongPlayableInfo, forKey key: String) {
        cachedPlayableURLs[key] = CachedPlayableEntry(info: info, fetchedAt: Date())
        if cachedPlayableURLs.count > 64,
           let oldestKey = cachedPlayableURLs.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key {
            cachedPlayableURLs.removeValue(forKey: oldestKey)
        }
    }

    /// Fetches synced lyrics and translations (`lrc` / `tlyric`) for a NetEase song ID via `/weapi/song/lyric`.
    public func fetchSongLyricsData(songID: String) async throws -> Data {
        let numericID = try Self.parseNumericID(songID, label: "歌曲")
        let payload: [String: Any] = [
            "id": numericID,
            "lv": -1,
            "tv": -1,
            "rv": -1,
            "os": "pc"
        ]
        return try await postWeapi(
            weapiPath: "/weapi/song/lyric",
            payload: payload,
            allowAnonymousFallback: true
        )
    }

    // MARK: - Parsers (Pure & Testable)

    public static func parseAccountInfo(_ data: Data) throws -> NetEaseAccountProfile {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CoreError.transport(statusCode: nil, message: "无法解析网易云账号信息响应")
        }
        if let code = root["code"] as? Int, code != 200 {
            if code == 301 || code == 401 {
                throw CoreError.userCredentialInvalid
            }
            throw CoreError.server(statusCode: code, message: "网易云账号接口返回错误码 \(code)")
        }

        let account = root["account"] as? [String: Any]
        let profile = root["profile"] as? [String: Any]

        let idVal = profile?["userId"] ?? account?["id"]
        let userID: String
        if let intID = idVal as? Int64 {
            userID = String(intID)
        } else if let intID = idVal as? Int {
            userID = String(intID)
        } else if let strID = idVal as? String, !strID.isEmpty {
            userID = strID
        } else {
            throw CoreError.userCredentialInvalid
        }

        let anonimous = (account?["anonimousUser"] as? Bool) ?? false
        if anonimous || userID == "0" {
            throw CoreError.userCredentialInvalid
        }

        let nickname = (profile?["nickname"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let avatarURL = profile?["avatarUrl"] as? String
        let vipType = (profile?["vipType"] as? Int) ?? (account?["vipType"] as? Int) ?? 0

        return NetEaseAccountProfile(
            userID: userID,
            nickname: (nickname?.isEmpty == false) ? nickname! : "网易云用户 \(userID)",
            avatarURL: avatarURL,
            vipType: vipType
        )
    }

    public static func parseSongPlayableInfo(_ data: Data, expectedSongID: String) -> NetEaseSongPlayableInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]],
              let item = list.first else {
            return nil
        }

        let idStr: String
        if let intID = item["id"] as? Int64 {
            idStr = String(intID)
        } else if let intID = item["id"] as? Int {
            idStr = String(intID)
        } else if let str = item["id"] as? String, !str.isEmpty {
            idStr = str
        } else {
            idStr = expectedSongID
        }

        var rawURL = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if rawURL.hasPrefix("http://") {
            rawURL = "https://" + rawURL.dropFirst("http://".count)
        }
        let parsedURL = rawURL.isEmpty ? nil : URL(string: rawURL)

        let bitrate = (item["br"] as? Int) ?? 0
        let sizeBytes: Int64
        if let s64 = item["size"] as? Int64 {
            sizeBytes = s64
        } else if let sInt = item["size"] as? Int {
            sizeBytes = Int64(sInt)
        } else {
            sizeBytes = 0
        }
        let audioType = (item["type"] as? String) ?? ""
        let level = (item["level"] as? String) ?? ""
        let durationMs: Int64
        if let d64 = item["time"] as? Int64 {
            durationMs = d64
        } else if let dInt = item["time"] as? Int {
            durationMs = Int64(dInt)
        } else {
            durationMs = 0
        }
        let fee = (item["fee"] as? Int) ?? 0

        var trialStart: Double?
        var trialEnd: Double?
        if let trial = item["freeTrialInfo"] as? [String: Any] {
            if let s = trial["start"] as? Double {
                trialStart = s
            } else if let s = trial["start"] as? Int {
                trialStart = Double(s)
            }
            if let e = trial["end"] as? Double {
                trialEnd = e
            } else if let e = trial["end"] as? Int {
                trialEnd = Double(e)
            }
        }

        return NetEaseSongPlayableInfo(
            songID: idStr,
            url: parsedURL,
            bitrate: bitrate,
            sizeBytes: sizeBytes,
            audioType: audioType,
            level: level,
            durationMs: durationMs,
            freeTrialStartSec: trialStart,
            freeTrialEndSec: trialEnd,
            fee: fee
        )
    }

    // MARK: - Low-Level Encrypted Transport

    private func resolvedCookieContext(allowAnonymousFallback: Bool) async -> (header: String, map: [String: String]) {
        var cookieMap = await currentCookieMap()
        if !NetEaseMusicCookieAuth.hasAuthCookies(in: cookieMap) && allowAnonymousFallback {
            if let guestCookie = await ensureGuestCookieIfNeeded() {
                let guestMap = NetEaseMusicCookieAuth.parseCookieHeader(guestCookie)
                for (k, v) in guestMap where cookieMap[k] == nil {
                    cookieMap[k] = v
                }
            }
        }
        var cookieHeader = NetEaseMusicCookieAuth.serializeCookieMap(cookieMap)
        if !cookieHeader.contains("os=") {
            cookieHeader = cookieHeader.isEmpty ? "os=pc; appver=3.0.18" : "\(cookieHeader); os=pc; appver=3.0.18"
        }
        return (cookieHeader, cookieMap)
    }

    private static func inspectBusinessStatusCode(
        _ data: Data,
        path: String,
        requiresAuth: Bool
    ) throws {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = root["code"] as? Int,
              code != 200 else {
            return
        }
        if requiresAuth && (code == 301 || code == 401) {
            throw CoreError.userCredentialInvalid
        }
        if code == -460 {
            AppLogger.shared.log(
                category: .network,
                level: .warn,
                message: "[NetEaseWebClient] 接口触发网易云风控限流 (code=-460): \(path)"
            )
        }
    }

    public func postWeapi(
        weapiPath: String,
        payload: [String: Any],
        allowAnonymousFallback: Bool = true
    ) async throws -> Data {
        let ctx = await resolvedCookieContext(allowAnonymousFallback: allowAnonymousFallback)
        let csrf = NetEaseMusicCookieAuth.csrfToken(from: ctx.map)
        var bodyPayload = payload
        if bodyPayload["csrf_token"] == nil {
            bodyPayload["csrf_token"] = csrf
        }

        let encrypted = try NetEaseMusicCrypto.encryptWeapi(jsonObject: bodyPayload)
        let separator = weapiPath.contains("?") ? "&" : "?"
        let urlString = "\(NetEaseMusicCookieAuth.origin)\(weapiPath)\(separator)csrf_token=\(NetEaseMusicCrypto.formEncode(csrf))"

        let data = try await sendEncryptedFormRequest(
            urlString: urlString,
            body: encrypted.formBody,
            cookieHeader: ctx.header,
            referer: "\(NetEaseMusicCookieAuth.origin)/",
            failureLabel: "网易云 weapi 请求失败"
        )
        try Self.inspectBusinessStatusCode(data, path: weapiPath, requiresAuth: !allowAnonymousFallback)
        return data
    }

    public func postEapi(
        apiPath: String,
        payload: [String: Any],
        allowAnonymousFallback: Bool = true
    ) async throws -> Data {
        let ctx = await resolvedCookieContext(allowAnonymousFallback: allowAnonymousFallback)
        let encrypted = try NetEaseMusicCrypto.encryptEapi(apiPath: apiPath, jsonObject: payload)
        let eapiPath = apiPath.hasPrefix("/api/")
            ? "/eapi/" + apiPath.dropFirst("/api/".count)
            : apiPath
        let urlString = "\(NetEaseMusicCookieAuth.interfaceOrigin)\(eapiPath)"

        let data = try await sendEncryptedFormRequest(
            urlString: urlString,
            body: encrypted.formBody,
            cookieHeader: ctx.header,
            referer: "\(NetEaseMusicCookieAuth.origin)/",
            failureLabel: "网易云 eapi 请求失败"
        )
        try Self.inspectBusinessStatusCode(data, path: apiPath, requiresAuth: !allowAnonymousFallback)
        return data
    }

    private func ensureGuestCookieIfNeeded() async -> String? {
        if let cached = cachedGuestCookieHeader,
           let fetchedAt = guestCookieFetchedAt,
           Date().timeIntervalSince(fetchedAt) < 3600 {
            return cached
        }
        if let inFlight = guestCookieTask {
            return await inFlight.value
        }

        let transportRef = self.transport
        let task = Task<String?, Never> {
            let deviceID = UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased()
            let username = NetEaseMusicCrypto.encodeAnonymousUsername(deviceID: deviceID)
            guard let encrypted = try? NetEaseMusicCrypto.encryptWeapi(jsonObject: [
                "username": username,
                "csrf_token": ""
            ]) else {
                return nil
            }
            guard let url = URL(string: "\(NetEaseMusicCookieAuth.origin)/weapi/register/anonimous") else {
                return nil
            }
            let headers: [String: String] = [
                "User-Agent": NetEaseMusicCookieAuth.desktopSafariUserAgent,
                "Referer": "\(NetEaseMusicCookieAuth.origin)/",
                "Origin": NetEaseMusicCookieAuth.origin,
                "Content-Type": "application/x-www-form-urlencoded",
                "Accept-Language": "zh-CN,zh;q=0.9"
            ]
            let req = HTTPRequest(
                method: .post,
                url: url,
                headers: headers,
                body: encrypted.formBody,
                policy: RequestPolicy(
                    totalDeadlineSeconds: 10.0,
                    attemptTimeoutSeconds: 8.0,
                    maxRetries: 0,
                    priority: .normal,
                    authScope: .publicCatalog(providerID: ProviderID.neteaseMusic.rawValue, storefront: "CN")
                )
            )
            guard let resp = try? await transportRef.send(req, timeoutSeconds: 8.0),
                  (200..<300).contains(resp.statusCode) else {
                return nil
            }
            var cookiePairs: [String: String] = [:]
            for (key, value) in resp.headers where key.lowercased() == "set-cookie" {
                for segment in value.components(separatedBy: ",") {
                    let firstPart = segment.split(separator: ";").first.map(String.init) ?? ""
                    let trimmed = firstPart.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let eq = trimmed.firstIndex(of: "=") else { continue }
                    let name = String(trimmed[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let val = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty && !val.isEmpty {
                        cookiePairs[name] = val
                    }
                }
            }
            guard !cookiePairs.isEmpty else { return nil }
            return NetEaseMusicCookieAuth.serializeCookieMap(cookiePairs)
        }

        guestCookieTask = task
        let result = await task.value
        guestCookieTask = nil
        if let result {
            cachedGuestCookieHeader = result
            guestCookieFetchedAt = Date()
        }
        return result
    }

    private func sendEncryptedFormRequest(
        urlString: String,
        body: Data,
        cookieHeader: String,
        referer: String,
        failureLabel: String
    ) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw CoreError.transport(statusCode: nil, message: "Invalid NetEase URL: \(urlString)")
        }

        var headers: [String: String] = [
            "User-Agent": NetEaseMusicCookieAuth.desktopSafariUserAgent,
            "Accept-Language": "zh-CN,zh;q=0.9",
            "Referer": referer,
            "Origin": NetEaseMusicCookieAuth.origin,
            "Content-Type": "application/x-www-form-urlencoded"
        ]
        if !cookieHeader.isEmpty {
            headers["Cookie"] = cookieHeader
        }

        let request = HTTPRequest(
            method: .post,
            url: url,
            headers: headers,
            body: body,
            policy: RequestPolicy(
                totalDeadlineSeconds: 18.0,
                attemptTimeoutSeconds: 12.0,
                maxRetries: 1,
                priority: .normal,
                authScope: .publicCatalog(providerID: ProviderID.neteaseMusic.rawValue, storefront: "CN")
            )
        )

        let response: HTTPResponse
        do {
            response = try await transport.send(request, timeoutSeconds: 12.0)
        } catch let err as URLError {
            if err.code == .notConnectedToInternet || err.code == .networkConnectionLost {
                throw CoreError.offline
            }
            if err.code == .timedOut {
                throw CoreError.timeout
            }
            throw CoreError.transport(statusCode: nil, message: err.localizedDescription)
        }

        if response.statusCode == 401 {
            throw CoreError.userCredentialInvalid
        }
        if response.statusCode == 403 {
            throw CoreError.forbidden("\(failureLabel) (HTTP 403)")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw CoreError.server(statusCode: response.statusCode, message: "\(failureLabel) (HTTP \(response.statusCode))")
        }

        return response.data
    }
}
