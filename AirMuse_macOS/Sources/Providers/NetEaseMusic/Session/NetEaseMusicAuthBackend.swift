import Foundation
import Domain
import Infrastructure

// MARK: - NetEaseMusicAuthBackend

/// Verifies NetEase Cloud Music cookies (`MUSIC_U` / `__csrf`) against
/// `https://music.163.com/weapi/w/nuser/account/get` and extracts account identity & VIP status.
/// Strictly `Sendable` and injectable for offline unit tests.
public struct NetEaseMusicAuthBackend: SessionAuthBackendProtocol, Sendable {
    private let transport: any HTTPTransportProtocol

    public init(transport: any HTTPTransportProtocol = URLSessionHTTPTransport()) {
        self.transport = transport
    }

    public func refreshClientCredential() async throws -> CredentialRecord {
        CredentialRecord(kind: .client, value: NetEaseMusicCookieAuth.defaultClientVersion, updatedAt: Date())
    }

    public func verifyUserToken(_ userToken: String, clientToken: String) async throws -> SessionVerificationResult {
        let cookieMap = NetEaseMusicCookieAuth.parseCookieHeader(userToken)
        guard NetEaseMusicCookieAuth.hasAuthCookies(in: cookieMap) else {
            throw CoreError.userCredentialInvalid
        }

        let normalizedCookie = NetEaseMusicCookieAuth.normalizeCookieHeader(userToken)
        let csrf = NetEaseMusicCookieAuth.csrfToken(from: cookieMap)

        let encrypted: NetEaseMusicCrypto.WeapiPayload
        do {
            encrypted = try NetEaseMusicCrypto.encryptWeapi(jsonObject: ["csrf_token": csrf])
        } catch {
            throw CoreError.transport(statusCode: nil, message: "网易云账号校验参数加密失败")
        }

        let urlString = "\(NetEaseMusicCookieAuth.origin)/weapi/w/nuser/account/get?csrf_token=\(NetEaseMusicCrypto.formEncode(csrf))"
        guard let url = URL(string: urlString) else {
            throw CoreError.transport(statusCode: nil, message: "Invalid NetEase account URL")
        }

        let headers: [String: String] = [
            "Cookie": normalizedCookie,
            "Referer": "\(NetEaseMusicCookieAuth.origin)/",
            "Origin": NetEaseMusicCookieAuth.origin,
            "User-Agent": NetEaseMusicCookieAuth.desktopSafariUserAgent,
            "Content-Type": "application/x-www-form-urlencoded",
            "Accept-Language": "zh-CN,zh;q=0.9"
        ]

        let request = HTTPRequest(
            method: .post,
            url: url,
            headers: headers,
            body: encrypted.formBody,
            policy: RequestPolicy(
                totalDeadlineSeconds: 12.0,
                attemptTimeoutSeconds: 8.0,
                maxRetries: 0,
                priority: .high,
                authScope: .publicCatalog(providerID: ProviderID.neteaseMusic.rawValue, storefront: "CN")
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
            throw CoreError.forbidden("网易云音乐校验返回 HTTP 403")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw CoreError.server(statusCode: response.statusCode, message: "网易云音乐校验 HTTP \(response.statusCode)")
        }

        let profile = try NetEaseMusicWebClient.parseAccountInfo(response.data)
        return SessionVerificationResult(
            isValid: true,
            storefront: "CN",
            accountName: profile.nickname,
            serverAccountID: profile.userID,
            subscriptionState: profile.isVIP ? .active : .unknown
        )
    }
}
