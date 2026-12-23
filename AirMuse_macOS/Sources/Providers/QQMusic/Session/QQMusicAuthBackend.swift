import Foundation
import Domain
import Infrastructure

// MARK: - QQMusicAuthBackend

/// Verifies QQ Music browser cookies against `https://y.qq.com/` and extracts account identity.
/// Strictly `Sendable` and injectable for offline unit tests.
public struct QQMusicAuthBackend: SessionAuthBackendProtocol, Sendable {
    private let transport: any HTTPTransportProtocol

    public init(transport: any HTTPTransportProtocol = URLSessionHTTPTransport()) {
        self.transport = transport
    }

    public func refreshClientCredential() async throws -> CredentialRecord {
        CredentialRecord(kind: .client, value: QQMusicCookieAuth.defaultClientVersion, updatedAt: Date())
    }

    public func verifyUserToken(_ userToken: String, clientToken: String) async throws -> SessionVerificationResult {
        let cookieMap = QQMusicCookieAuth.parseCookieHeader(userToken)
        guard QQMusicCookieAuth.hasAuthCookies(in: cookieMap),
              let accountID = QQMusicCookieAuth.extractAccountID(from: cookieMap) else {
            throw CoreError.userCredentialInvalid
        }

        let normalizedCookie = QQMusicCookieAuth.normalizeCookieHeader(userToken)
        guard let url = URL(string: "\(QQMusicCookieAuth.origin)/") else {
            throw CoreError.transport(statusCode: nil, message: "Invalid QQ Music origin URL")
        }

        let headers: [String: String] = [
            "Cookie": normalizedCookie,
            "Referer": "\(QQMusicCookieAuth.origin)/",
            "User-Agent": QQMusicCookieAuth.desktopSafariUserAgent,
            "Accept-Language": "zh-CN,zh;q=0.9"
        ]

        let request = HTTPRequest(
            method: .get,
            url: url,
            headers: headers,
            policy: RequestPolicy(
                totalDeadlineSeconds: 12.0,
                attemptTimeoutSeconds: 8.0,
                maxRetries: 0,
                priority: .high,
                authScope: .publicCatalog(providerID: ProviderID.qqMusic.rawValue, storefront: "CN")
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
            throw CoreError.forbidden("QQ 音乐校验返回 HTTP 403")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw CoreError.server(statusCode: response.statusCode, message: "QQ 音乐校验 HTTP \(response.statusCode)")
        }

        let displayName = QQMusicCookieAuth.displayName(from: cookieMap)
        return SessionVerificationResult(
            isValid: true,
            storefront: "CN",
            accountName: displayName,
            serverAccountID: accountID,
            subscriptionState: .unknown
        )
    }
}
