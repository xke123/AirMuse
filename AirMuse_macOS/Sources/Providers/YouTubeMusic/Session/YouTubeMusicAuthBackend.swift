import Foundation
import Domain
import Infrastructure

// MARK: - YouTubeMusicAuthBackend

/// Verifies YouTube Music browser cookies via the `WEB_REMIX` `account/account_menu` endpoint
/// using `SAPISIDHASH` authorization. Strictly `Sendable` and injectable for offline unit tests.
public struct YouTubeMusicAuthBackend: SessionAuthBackendProtocol, Sendable {
    private let transport: any HTTPTransportProtocol

    public init(transport: any HTTPTransportProtocol = URLSessionHTTPTransport()) {
        self.transport = transport
    }

    public func refreshClientCredential() async throws -> CredentialRecord {
        CredentialRecord(kind: .client, value: YouTubeMusicCookieAuth.defaultClientVersion, updatedAt: Date())
    }

    public func verifyUserToken(_ userToken: String, clientToken: String) async throws -> SessionVerificationResult {
        let cookieMap = YouTubeMusicCookieAuth.parseCookieHeader(userToken)
        guard let sapisid = YouTubeMusicCookieAuth.sapisidValue(from: cookieMap) else {
            throw CoreError.userCredentialInvalid
        }

        let normalizedCookie = YouTubeMusicCookieAuth.normalizeCookieHeader(userToken)
        let clientVersion = clientToken.isEmpty ? YouTubeMusicCookieAuth.defaultClientVersion : clientToken
        let authHeader = YouTubeMusicCookieAuth.buildSapisidHash(sapisid: sapisid)

        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/account/account_menu?prettyPrint=false") else {
            throw CoreError.transport(statusCode: nil, message: "Invalid YouTube Music account_menu URL")
        }

        let bodyDict: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": clientVersion,
                    "hl": "zh-CN",
                    "gl": "US"
                ]
            ]
        ]
        let bodyData = try? JSONSerialization.data(withJSONObject: bodyDict)

        let headers: [String: String] = [
            "Cookie": normalizedCookie,
            "Authorization": authHeader,
            "Origin": YouTubeMusicCookieAuth.origin,
            "Referer": "\(YouTubeMusicCookieAuth.origin)/",
            "X-Origin": YouTubeMusicCookieAuth.origin,
            "X-Goog-AuthUser": "0",
            "Content-Type": "application/json",
            "User-Agent": YouTubeMusicCookieAuth.desktopSafariUserAgent
        ]

        let request = HTTPRequest(
            method: .post,
            url: url,
            headers: headers,
            body: bodyData,
            policy: RequestPolicy(
                totalDeadlineSeconds: 12.0,
                attemptTimeoutSeconds: 8.0,
                maxRetries: 0,
                priority: .high,
                authScope: .publicCatalog(providerID: ProviderID.youtubeMusic.rawValue, storefront: "GLOBAL")
            )
        )

        let response: HTTPResponse
        do {
            response = try await transport.send(request, timeoutSeconds: 8.0)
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
            throw CoreError.forbidden("YouTube Music 账户校验返回 HTTP 403")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw CoreError.server(statusCode: response.statusCode, message: "YouTube Music account verification HTTP \(response.statusCode)")
        }

        guard (try? JSONSerialization.jsonObject(with: response.data) as? [String: Any]) != nil else {
            throw CoreError.transport(statusCode: response.statusCode, message: "YouTube Music 账户校验返回了非 JSON 响应")
        }

        guard let parsed = Self.parseAccountMenuResponse(data: response.data) else {
            throw CoreError.userCredentialInvalid
        }

        return SessionVerificationResult(
            isValid: true,
            storefront: parsed.region ?? "GLOBAL",
            accountName: parsed.accountName,
            serverAccountID: parsed.handle,
            subscriptionState: parsed.isPremium ? .active : .unknown
        )
    }

    // MARK: - Response Parsing

    public struct ParsedAccountMenu: Sendable, Equatable {
        public let accountName: String
        public let handle: String?
        public let region: String?
        public let isPremium: Bool

        public init(accountName: String, handle: String? = nil, region: String? = nil, isPremium: Bool = false) {
            self.accountName = accountName
            self.handle = handle
            self.region = region
            self.isPremium = isPremium
        }
    }

    /// Extracts the signed-in account name, handle, and optional Premium indicator from
    /// an InnerTube `account/account_menu` JSON payload. Returns `nil` when unauthenticated.
    public static func parseAccountMenuResponse(data: Data) -> ParsedAccountMenu? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        // Navigate actions[0].openPopupAction.popup.multiPageMenuRenderer.header.activeAccountHeaderRenderer
        guard let header = findActiveAccountHeader(in: root) else {
            return nil
        }

        let name = extractText(from: header["accountName"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        let handle = extractText(from: header["channelHandle"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName: String
        if let name, !name.isEmpty {
            resolvedName = name
        } else if let handle, !handle.isEmpty {
            resolvedName = handle
        } else {
            resolvedName = "YouTube Music 用户"
        }

        let isPremium = detectPremiumBadge(in: header) || detectPremiumMenuText(in: root)
        let region = ((root["responseContext"] as? [String: Any])?["serviceTrackingParams"] as? [[String: Any]])
            .flatMap { extractRegion(from: $0) }

        return ParsedAccountMenu(accountName: resolvedName, handle: handle, region: region, isPremium: isPremium)
    }

    private static func findActiveAccountHeader(in root: [String: Any]) -> [String: Any]? {
        guard let actions = root["actions"] as? [[String: Any]] else { return nil }
        for action in actions {
            guard let openPopup = action["openPopupAction"] as? [String: Any],
                  let popup = openPopup["popup"] as? [String: Any],
                  let menu = popup["multiPageMenuRenderer"] as? [String: Any],
                  let headerWrapper = menu["header"] as? [String: Any],
                  let activeHeader = headerWrapper["activeAccountHeaderRenderer"] as? [String: Any] else {
                continue
            }
            return activeHeader
        }
        return nil
    }

    private static func extractText(from node: Any?) -> String? {
        guard let dict = node as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String {
            return simple
        }
        if let runs = dict["runs"] as? [[String: Any]] {
            let combined = runs.compactMap { $0["text"] as? String }.joined()
            return combined.isEmpty ? nil : combined
        }
        return nil
    }

    private static func detectPremiumBadge(in header: [String: Any]) -> Bool {
        if let badges = header["accountBadges"] as? [[String: Any]] {
            for badge in badges {
                let raw = String(describing: badge).lowercased()
                if raw.contains("premium") { return true }
            }
        }
        return false
    }

    private static func detectPremiumMenuText(in root: [String: Any]) -> Bool {
        guard let raw = try? JSONSerialization.data(withJSONObject: root),
              let str = String(data: raw, encoding: .utf8)?.lowercased() else {
            return false
        }
        return str.contains("music premium") && !str.contains("get music premium") && !str.contains("获取 music premium")
    }

    private static func extractRegion(from trackingParams: [[String: Any]]) -> String? {
        for entry in trackingParams {
            guard let params = entry["params"] as? [[String: Any]] else { continue }
            for param in params {
                if (param["key"] as? String) == "gl",
                   let value = param["value"] as? String,
                   !value.isEmpty {
                    return value.uppercased()
                }
            }
        }
        return nil
    }
}
