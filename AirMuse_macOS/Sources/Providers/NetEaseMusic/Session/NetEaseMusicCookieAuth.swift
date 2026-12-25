import Foundation

// MARK: - NetEaseMusicCookieAuth

/// Cookie parsing, serialization, authentication detection, and `HTTPCookie` conversion utilities
/// for NetEase Cloud Music (`music.163.com`) web sessions. Strictly pure & `Sendable`.
public enum NetEaseMusicCookieAuth: Sendable {
    public static let dataStoreIdentifier = UUID(uuidString: "9E4A1630-8B2C-4F19-A3E7-5D2B163C8F01")!
    public static let origin = "https://music.163.com"
    public static let interfaceOrigin = "https://interface.music.163.com"
    public static let defaultClientVersion = "music.163.com-web-v1"
    public static let desktopSafariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"

    /// Parses a raw HTTP `Cookie` header (with or without leading `Cookie:`).
    /// Also accepts a bare `MUSIC_U` token value if the user pasted only the token.
    public static func parseCookieHeader(_ raw: String) -> [String: String] {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("cookie:") {
            trimmed = String(trimmed.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty else { return [:] }

        if !trimmed.contains("=") && !trimmed.contains(";") && trimmed.count >= 24 {
            return ["MUSIC_U": trimmed]
        }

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
        return serializeCookieMap(map)
    }

    /// Serializes a cookie dictionary into a deterministic `name=value; ...` header string.
    public static func serializeCookieMap(_ map: [String: String]) -> String {
        map.keys.sorted().compactMap { key in
            guard let val = map[key], !val.isEmpty else { return nil }
            return "\(key)=\(val)"
        }.joined(separator: "; ")
    }

    /// Returns `true` when the cookie map contains a valid `MUSIC_U` user session token.
    public static func hasAuthCookies(in cookieMap: [String: String]) -> Bool {
        guard let musicU = cookieMap["MUSIC_U"]?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return musicU.count >= 16
    }

    /// Extracts the `__csrf` token used in `weapi` query strings and payloads.
    public static func csrfToken(from cookieMap: [String: String]) -> String {
        cookieMap["__csrf"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Extracts `MUSIC_U` if present.
    public static func musicUToken(from cookieMap: [String: String]) -> String? {
        guard let val = cookieMap["MUSIC_U"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              val.count >= 16 else {
            return nil
        }
        return val
    }

    /// Returns a fallback display name when the profile nickname is unavailable.
    public static func fallbackDisplayName(from cookieMap: [String: String]) -> String {
        if let token = musicUToken(from: cookieMap) {
            let tail = String(token.suffix(4))
            return "网易云用户 (\(tail))"
        }
        return "网易云音乐用户"
    }

    /// Filters and serializes `HTTPCookie` objects belonging to `music.163.com` or `.163.com`.
    /// Deduplicates by name, preferring `music.163.com` over `.163.com`.
    public static func serializeCookies(_ cookies: [HTTPCookie]) -> String {
        var chosen: [String: (domainScore: Int, value: String)] = [:]

        for cookie in cookies {
            let domain = cookie.domain.lowercased()
            let score: Int
            if domain == "music.163.com" || domain == ".music.163.com" {
                score = 3
            } else if domain.hasSuffix(".music.163.com") {
                score = 2
            } else if domain == "163.com" || domain == ".163.com" || domain.hasSuffix(".163.com") {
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

    /// Builds persistent secure `.music.163.com` `HTTPCookie` instances from a raw Cookie header
    /// so the isolated `WKWebsiteDataStore` shares manually imported browser credentials.
    public static func makeHTTPCookies(from rawCookieHeader: String) -> [HTTPCookie] {
        let map = parseCookieHeader(rawCookieHeader)
        let expiry = Date().addingTimeInterval(60 * 60 * 24 * 90)
        return map.keys.sorted().compactMap { name in
            guard let value = map[name] else { return nil }
            let props: [HTTPCookiePropertyKey: Any] = [
                .name: name,
                .value: value,
                .domain: ".music.163.com",
                .path: "/",
                .secure: "TRUE",
                .expires: expiry
            ]
            return HTTPCookie(properties: props)
        }
    }
}
