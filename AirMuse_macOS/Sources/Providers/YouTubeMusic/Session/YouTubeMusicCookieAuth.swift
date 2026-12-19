import Foundation
import CryptoKit

// MARK: - YouTubeMusicCookieAuth

/// Cookie parsing, SAPISIDHASH signing, serialization, and WKHTTPCookie conversion utilities
/// for YouTube Music (`WEB_REMIX`) sessions. Strictly pure & `Sendable`.
public enum YouTubeMusicCookieAuth: Sendable {
    public static let dataStoreIdentifier = UUID(uuidString: "9B7E3C12-4F5A-4E8B-8A1D-2C6F9E0B7A31")!
    public static let origin = "https://music.youtube.com"
    public static let defaultClientVersion = "1.20250101.01.00"
    public static let desktopSafariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"

    private static let sapisidKeys = ["__Secure-3PAPISID", "SAPISID", "APISID"]

    /// Parses a raw HTTP `Cookie` header (with or without leading `Cookie:`).
    public static func parseCookieHeader(_ raw: String) -> [String: String] {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("cookie:") {
            trimmed = String(trimmed.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty else { return [:] }

        var result: [String: String] = [:]
        for part in trimmed.split(separator: ";") {
            let pair = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eqIndex = pair.firstIndex(of: "=") else { continue }
            let name = pair[..<eqIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = pair[pair.index(after: eqIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !value.isEmpty else { continue }
            result[name] = value
        }
        return result
    }

    /// Returns a normalized, sorted `name=value; ...` header string from raw input.
    public static func normalizeCookieHeader(_ raw: String) -> String {
        let map = parseCookieHeader(raw)
        return map.keys.sorted().compactMap { key in
            map[key].map { "\(key)=\($0)" }
        }.joined(separator: "; ")
    }

    /// Extracts the preferred `SAPISID` secret used to sign InnerTube `WEB_REMIX` requests.
    public static func sapisidValue(from cookieMap: [String: String]) -> String? {
        for key in sapisidKeys {
            if let value = cookieMap[key], !value.isEmpty {
                return value
            }
        }
        return nil
    }

    /// Computes Google's `SAPISIDHASH <timestamp>_<sha1>` Authorization header value.
    public static func buildSapisidHash(
        sapisid: String,
        origin: String = YouTubeMusicCookieAuth.origin,
        timestamp: Int = Int(Date().timeIntervalSince1970)
    ) -> String {
        let payload = "\(timestamp) \(sapisid) \(origin)"
        let digest = Insecure.SHA1.hash(data: Data(payload.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "SAPISIDHASH \(timestamp)_\(hex)"
    }

    /// Filters and serializes `HTTPCookie` objects belonging to `youtube.com` or `google.com`.
    /// Deduplicates by name, preferring `music.youtube.com` / `.youtube.com` over `.google.com`.
    public static func serializeCookies(_ cookies: [HTTPCookie]) -> String {
        var chosen: [String: (domainScore: Int, value: String)] = [:]

        for cookie in cookies {
            let domain = cookie.domain.lowercased()
            let score: Int
            if domain == "music.youtube.com" || domain == ".music.youtube.com" {
                score = 3
            } else if domain.hasSuffix("youtube.com") {
                score = 2
            } else if domain.hasSuffix("google.com") {
                score = 1
            } else {
                continue
            }
            guard !cookie.name.isEmpty, !cookie.value.isEmpty else { continue }
            if let existing = chosen[cookie.name], existing.domainScore > score {
                continue
            }
            chosen[cookie.name] = (score, cookie.value)
        }

        return chosen.keys.sorted().compactMap { name in
            chosen[name].map { "\(name)=\($0.value)" }
        }.joined(separator: "; ")
    }

    /// Builds persistent secure `.youtube.com` `HTTPCookie` instances from a raw Cookie header
    /// so an embedded `WKWebsiteDataStore` can share manually imported browser credentials.
    public static func makeHTTPCookies(from rawCookieHeader: String) -> [HTTPCookie] {
        let map = parseCookieHeader(rawCookieHeader)
        let expiry = Date().addingTimeInterval(60 * 60 * 24 * 180)
        return map.keys.sorted().compactMap { name in
            guard let value = map[name] else { return nil }
            let props: [HTTPCookiePropertyKey: Any] = [
                .name: name,
                .value: value,
                .domain: ".youtube.com",
                .path: "/",
                .secure: "TRUE",
                .expires: expiry
            ]
            return HTTPCookie(properties: props)
        }
    }
}
