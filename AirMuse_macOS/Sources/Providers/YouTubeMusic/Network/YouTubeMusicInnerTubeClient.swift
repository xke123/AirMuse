import Foundation
import Domain
import Infrastructure

// MARK: - YouTubeMusicInnerTubeClient

/// Actor-isolated client for YouTube Music (`WEB_REMIX`) InnerTube API endpoints.
/// Uses the authenticated user's isolated cookie header signed with `SAPISIDHASH`.
public actor YouTubeMusicInnerTubeClient {
    private let transport: any HTTPTransportProtocol
    private let credentialProvider: @Sendable () async -> (cookieHeader: String, storefront: String)?

    public init(
        transport: any HTTPTransportProtocol = URLSessionHTTPTransport(),
        credentialProvider: @escaping @Sendable () async -> (cookieHeader: String, storefront: String)?
    ) {
        self.transport = transport
        self.credentialProvider = credentialProvider
    }

    public func browse(
        browseId: String,
        params: String? = nil,
        formData: [String: Any]? = nil,
        glOverride: String? = nil
    ) async throws -> Data {
        var body: [String: Any] = ["browseId": browseId]
        if let params, !params.isEmpty {
            body["params"] = params
        }
        if let formData, !formData.isEmpty {
            body["formData"] = formData
        }
        return try await post(endpoint: "browse", queryItems: [], body: body, glOverride: glOverride)
    }

    public func browseContinuation(_ token: String) async throws -> Data {
        let items = [
            URLQueryItem(name: "ctoken", value: token),
            URLQueryItem(name: "continuation", value: token),
            URLQueryItem(name: "type", value: "next")
        ]
        return try await post(endpoint: "browse", queryItems: items, body: ["continuation": token])
    }

    public func search(query: String, params: String? = nil) async throws -> Data {
        var body: [String: Any] = ["query": query]
        if let params, !params.isEmpty {
            body["params"] = params
        }
        return try await post(endpoint: "search", queryItems: [], body: body)
    }

    public func searchContinuation(_ token: String) async throws -> Data {
        let items = [
            URLQueryItem(name: "ctoken", value: token),
            URLQueryItem(name: "continuation", value: token),
            URLQueryItem(name: "type", value: "next")
        ]
        return try await post(endpoint: "search", queryItems: items, body: ["continuation": token])
    }

    // MARK: - Core POST

    private func post(endpoint: String, queryItems: [URLQueryItem], body: [String: Any], glOverride: String? = nil) async throws -> Data {
        guard let creds = await credentialProvider(), !creds.cookieHeader.isEmpty else {
            throw CoreError.userCredentialInvalid
        }
        let cookieMap = YouTubeMusicCookieAuth.parseCookieHeader(creds.cookieHeader)
        guard let sapisid = YouTubeMusicCookieAuth.sapisidValue(from: cookieMap) else {
            throw CoreError.userCredentialInvalid
        }

        let normalizedCookie = YouTubeMusicCookieAuth.normalizeCookieHeader(creds.cookieHeader)
        let authHeader = YouTubeMusicCookieAuth.buildSapisidHash(sapisid: sapisid)
        let region = Self.resolveRegion(glOverride ?? creds.storefront)

        var comps = URLComponents(string: "\(YouTubeMusicCookieAuth.origin)/youtubei/v1/\(endpoint)")
        var q = queryItems
        q.append(URLQueryItem(name: "prettyPrint", value: "false"))
        comps?.queryItems = q
        guard let url = comps?.url else {
            throw CoreError.transport(statusCode: nil, message: "Invalid YouTube Music InnerTube URL for \(endpoint)")
        }

        var payload = body
        payload["context"] = [
            "client": [
                "clientName": "WEB_REMIX",
                "clientVersion": YouTubeMusicCookieAuth.defaultClientVersion,
                "hl": "zh-CN",
                "gl": region
            ]
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: payload)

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
                totalDeadlineSeconds: 16.0,
                attemptTimeoutSeconds: 12.0,
                maxRetries: 1,
                priority: .normal,
                authScope: .publicCatalog(providerID: ProviderID.youtubeMusic.rawValue, storefront: region)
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

        if response.statusCode == 401 || response.statusCode == 403 {
            throw CoreError.userCredentialInvalid
        }
        guard (200..<300).contains(response.statusCode) else {
            throw CoreError.server(statusCode: response.statusCode, message: "YouTube Music InnerTube HTTP \(response.statusCode)")
        }
        return response.data
    }

    private static func resolveRegion(_ storefront: String) -> String {
        let trimmed = storefront.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if trimmed.isEmpty || trimmed == "GLOBAL" || trimmed == "UNKNOWN" {
            return "US"
        }
        return trimmed
    }
}
