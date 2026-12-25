import Foundation
import Domain
import Infrastructure

// MARK: - SpotifyAuthBackend

/// Verifies Spotify OAuth Bearer tokens against `GET https://api.spotify.com/v1/me`.
/// `clientToken` carries the user-supplied Spotify Developer Client ID; `userToken` carries the access token.
public struct SpotifyAuthBackend: SessionAuthBackendProtocol, Sendable {
    private let transport: any HTTPTransportProtocol

    public init(transport: any HTTPTransportProtocol = URLSessionHTTPTransport()) {
        self.transport = transport
    }

    public func refreshClientCredential() async throws -> CredentialRecord {
        let clientID = SpotifyAuthConfig.loadClientID()
        guard !clientID.isEmpty else {
            throw CoreError.forbidden("请先在 Spotify 账号页填写你的 Developer Client ID")
        }
        return CredentialRecord(kind: .client, value: clientID, updatedAt: Date())
    }

    public func verifyUserToken(_ userToken: String, clientToken: String) async throws -> SessionVerificationResult {
        let accessToken = userToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accessToken.isEmpty else {
            throw CoreError.userCredentialInvalid
        }
        guard let url = URL(string: "\(SpotifyAuthConfig.apiBaseURL)/me") else {
            throw CoreError.transport(statusCode: nil, message: "Invalid Spotify /v1/me URL")
        }

        let request = HTTPRequest(
            method: .get,
            url: url,
            headers: [
                "Authorization": "Bearer \(accessToken)",
                "Accept": "application/json"
            ],
            policy: RequestPolicy(
                totalDeadlineSeconds: 12.0,
                attemptTimeoutSeconds: 8.0,
                maxRetries: 0,
                priority: .high,
                authScope: .publicCatalog(providerID: ProviderID.spotify.rawValue, storefront: "GLOBAL")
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
            throw CoreError.forbidden("Spotify 账户校验返回 HTTP 403（请确认该账号已加入开发者应用白名单）")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw CoreError.server(statusCode: response.statusCode, message: "Spotify /v1/me HTTP \(response.statusCode)")
        }

        guard let parsed = Self.parseMeResponse(data: response.data) else {
            throw CoreError.transport(statusCode: response.statusCode, message: "Spotify 账户信息解析失败")
        }

        return SessionVerificationResult(
            isValid: true,
            storefront: parsed.country ?? "GLOBAL",
            accountName: parsed.displayName,
            serverAccountID: parsed.id,
            subscriptionState: parsed.isPremium ? .active : .inactive
        )
    }

    public struct ParsedProfile: Sendable, Equatable {
        public let id: String
        public let displayName: String
        public let country: String?
        public let isPremium: Bool
    }

    public static func parseMeResponse(data: Data) -> ParsedProfile? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = root["id"] as? String, !id.isEmpty else {
            return nil
        }
        let rawName = (root["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = (rawName?.isEmpty == false) ? rawName! : id
        let country = (root["country"] as? String)?.uppercased()
        let product = (root["product"] as? String)?.lowercased()
        let isPremium = (product == "premium")
        return ParsedProfile(id: id, displayName: displayName, country: country, isPremium: isPremium)
    }
}
