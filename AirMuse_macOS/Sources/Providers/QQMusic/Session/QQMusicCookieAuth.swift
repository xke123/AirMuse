import Foundation

// MARK: - QQMusicCookieAuth

/// Cookie parsing, serialization, authentication detection, and `HTTPCookie` conversion utilities
/// for QQ Music (`y.qq.com`) web sessions. Strictly pure & `Sendable`.
public enum QQMusicCookieAuth: Sendable {
    public static let dataStoreIdentifier = UUID(uuidString: "7C4E91A0-3B6D-4F2A-9D8E-1A5C7E3B9F42")!
    public static let origin = "https://y.qq.com"
    public static let defaultClientVersion = "y.qq.com-web-v1"
    public static let desktopSafariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"

    private static let sessionKeyNames = ["qqmusic_key", "qm_keyst", "p_skey"]
    private static let identityKeyNames = ["uin", "qqmusic_uin", "wxuin", "euin", "psrf_qqopenid", "psrf_qqunionid", "o_cookie"]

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

    /// Returns `true` when the cookie map contains valid QQ Music session credentials.
    public static func hasAuthCookies(in cookieMap: [String: String]) -> Bool {
        let hasSessionKey = sessionKeyNames.contains { key in
            guard let val = cookieMap[key]?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
            return !val.isEmpty && val != "0"
        }
        let hasIdentity = extractAccountID(from: cookieMap) != nil
        return hasSessionKey && hasIdentity
    }

    /// Extracts a normalized account identifier (e.g. QQ uin / WeChat uin / euin) from cookies.
    public static func extractAccountID(from cookieMap: [String: String]) -> String? {
        for key in identityKeyNames {
            guard var raw = cookieMap[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else {
                continue
            }
            // Strip leading "o" prefix on QQ uin cookies such as "o0123456789"
            if (key == "uin" || key == "o_cookie"), raw.hasPrefix("o") {
                raw = String(raw.dropFirst())
                while raw.hasPrefix("0") && raw.count > 1 {
                    raw.removeFirst()
                }
            }
            if raw == "0" || raw.isEmpty { continue }
            return raw
        }
        return nil
    }

    /// Extracts the active QQ Music session key (`qm_keyst` -> `qqmusic_key` -> `p_skey`).
    public static func sessionKey(from cookieMap: [String: String]) -> String? {
        for key in ["qm_keyst", "qqmusic_key", "p_skey"] {
            guard let val = cookieMap[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !val.isEmpty, val != "0" else {
                continue
            }
            return val
        }
        return nil
    }

    /// Computes QQ Music's DJB/hash33 `g_tk` token from a session key.
    public static func hash33(for value: String, seed: Int64 = 5381) -> Int {
        var h = seed
        for codeUnit in value.utf16 {
            h = h &+ (h << 5) &+ Int64(codeUnit)
        }
        return Int(h & 0x7fffffff)
    }

    /// Computes `g_tk` / `g_tk_new_20200303` from a parsed cookie dictionary.
    public static func gTK(from cookieMap: [String: String]) -> Int {
        guard let key = sessionKey(from: cookieMap) else { return 5381 }
        return hash33(for: key)
    }

    /// Returns `"1"` for WeChat login and `"2"` for QQ login.
    public static func tmeLoginType(from cookieMap: [String: String]) -> String {
        if let wxuin = cookieMap["wxuin"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !wxuin.isEmpty, wxuin != "0" {
            return "1"
        }
        if let key = sessionKey(from: cookieMap), key.hasPrefix("W_X") {
            return "1"
        }
        return "2"
    }

    /// Returns the encrypted UIN (`euin`) cookie if present.
    public static func encryptUin(from cookieMap: [String: String]) -> String? {
        guard let val = cookieMap["euin"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !val.isEmpty, val != "0" else {
            return nil
        }
        return val
    }

    /// Returns a concise display name for the logged-in QQ Music account.
    public static func displayName(from cookieMap: [String: String]) -> String {
        if let wxuin = cookieMap["wxuin"], !wxuin.isEmpty, wxuin != "0" {
            let tail = String(wxuin.suffix(4))
            return "微信用户 (\(tail))"
        }
        if let uin = extractAccountID(from: cookieMap) {
            let tail = uin.count > 4 ? String(uin.suffix(4)) : uin
            return "QQ 用户 (\(tail))"
        }
        return "QQ 音乐用户"
    }

    /// Filters and serializes `HTTPCookie` objects belonging to `y.qq.com` or `qq.com`.
    /// Deduplicates by name, preferring `y.qq.com` over `.qq.com`.
    public static func serializeCookies(_ cookies: [HTTPCookie]) -> String {
        var chosen: [String: (domainScore: Int, value: String)] = [:]

        for cookie in cookies {
            let domain = cookie.domain.lowercased()
            let score: Int
            if domain == "y.qq.com" || domain == ".y.qq.com" {
                score = 3
            } else if domain.hasSuffix(".y.qq.com") {
                score = 2
            } else if domain == "qq.com" || domain.hasSuffix(".qq.com") {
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

    /// Builds persistent secure `.qq.com` `HTTPCookie` instances from a raw Cookie header
    /// so the isolated `WKWebsiteDataStore` can share manually imported browser credentials.
    public static func makeHTTPCookies(from rawCookieHeader: String) -> [HTTPCookie] {
        let map = parseCookieHeader(rawCookieHeader)
        let expiry = Date().addingTimeInterval(60 * 60 * 24 * 90)
        return map.keys.sorted().compactMap { name in
            guard let value = map[name] else { return nil }
            let props: [HTTPCookiePropertyKey: Any] = [
                .name: name,
                .value: value,
                .domain: ".qq.com",
                .path: "/",
                .secure: "TRUE",
                .expires: expiry
            ]
            return HTTPCookie(properties: props)
        }
    }
}
