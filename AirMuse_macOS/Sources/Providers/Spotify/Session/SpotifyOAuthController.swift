import AppKit
import CryptoKit
import Foundation
import Network
import WebKit
import Domain
import Infrastructure

// MARK: - SpotifyOAuthController

/// `@MainActor` OAuth 2.0 PKCE controller for Spotify using a local loopback HTTP listener
/// and the user's system browser. Persists refresh tokens in `CredentialVault` under a
/// dedicated vault namespace (`spotify_refresh`) so access tokens refresh automatically across launches.
@MainActor
public final class SpotifyOAuthController {
    private static let refreshVaultNamespace = "spotify_refresh"

    public let dataStore: WKWebsiteDataStore
    private let sessionCoordinator: SessionCoordinator
    private let vault: CredentialVault
    private let transport: any HTTPTransportProtocol

    private var listener: NWListener?
    private var activeAttemptID: UUID?
    private var activeVerifier: String?
    private var activeState: String?
    private var activeClientID: String?

    private var cachedAccessToken: String?
    private var cachedAccessTokenExpiry: Date?

    public var onStatusMessage: ((String, Bool) -> Void)?

    public init(
        dataStore: WKWebsiteDataStore,
        sessionCoordinator: SessionCoordinator,
        vault: CredentialVault,
        transport: any HTTPTransportProtocol = URLSessionHTTPTransport()
    ) {
        self.dataStore = dataStore
        self.sessionCoordinator = sessionCoordinator
        self.vault = vault
        self.transport = transport
    }

    public func currentClientID() -> String {
        SpotifyAuthConfig.loadClientID()
    }

    public func saveClientID(_ clientID: String) {
        SpotifyAuthConfig.saveClientID(clientID)
    }

    /// Starts the PKCE browser authorization flow using the saved Spotify Developer Client ID.
    public func startLogin() async throws {
        let clientID = SpotifyAuthConfig.loadClientID()
        guard !clientID.isEmpty else {
            AppLogger.shared.log(category: .auth, level: .warn, message: "Spotify 授权未启动：尚未填写 Developer Client ID")
            throw CoreError.forbidden("请先填写你的 Spotify Developer Client ID 并保存")
        }

        AppLogger.shared.log(category: .auth, level: .info, message: "开始 Spotify OAuth PKCE 授权流程，监听回调端口 \(SpotifyAuthConfig.loopbackPort)")
        stopListener()
        let attemptID = await sessionCoordinator.beginLoginAttempt()
        let verifier = Self.generateCodeVerifier()
        let challenge = Self.generateCodeChallenge(for: verifier)
        let state = Self.generateRandomState()

        self.activeAttemptID = attemptID
        self.activeVerifier = verifier
        self.activeState = state
        self.activeClientID = clientID

        try startLoopbackListener()

        var comps = URLComponents(string: SpotifyAuthConfig.authorizeURL)!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: SpotifyAuthConfig.redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "scope", value: SpotifyAuthConfig.scopes.joined(separator: " "))
        ]
        guard let url = comps.url else {
            cancelLogin()
            AppLogger.shared.log(category: .auth, level: .error, message: "Spotify 授权地址构造失败")
            throw CoreError.transport(statusCode: nil, message: "无法构造 Spotify 授权地址")
        }
        let opened = NSWorkspace.shared.open(url)
        if opened {
            AppLogger.shared.log(category: .auth, level: .info, message: "已调用系统浏览器打开 Spotify 授权页面")
            onStatusMessage?("已在浏览器打开 Spotify 授权页面，请完成登录…", false)
        } else {
            AppLogger.shared.log(category: .auth, level: .error, message: "系统浏览器打开 Spotify 授权页面失败")
            cancelLogin()
            throw CoreError.transport(statusCode: nil, message: "无法打开系统浏览器进行 Spotify 授权")
        }
    }

    public func cancelLogin() {
        stopListener()
        let attempt = activeAttemptID
        activeAttemptID = nil
        activeVerifier = nil
        activeState = nil
        activeClientID = nil
        if let attempt {
            Task { await sessionCoordinator.cancelLoginAttempt(attempt) }
        }
    }

    /// Returns a valid Spotify access token, automatically refreshing via refresh token if needed.
    public func validAccessToken(forceRefresh: Bool = false) async -> String? {
        if !forceRefresh,
           let token = cachedAccessToken,
           let expiry = cachedAccessTokenExpiry,
           expiry.timeIntervalSinceNow > 60 {
            return token
        }

        let clientID = SpotifyAuthConfig.loadClientID()
        let accountID = await sessionCoordinator.snapshot.context?.accountID
        if !clientID.isEmpty,
           let refreshRec = try? await vault.load(
               providerID: Self.refreshVaultNamespace,
               accountID: accountID,
               kind: .user
           ),
           !refreshRec.value.isEmpty {
            if let refreshed = try? await refreshAccessToken(refreshToken: refreshRec.value, clientID: clientID, accountID: accountID) {
                return refreshed
            }
        }

        if !forceRefresh,
           let ctx = await sessionCoordinator.snapshot.context,
           let rec = try? await vault.load(providerID: ctx.providerID, accountID: ctx.accountID, kind: .user),
           !rec.value.isEmpty {
            return rec.value
        }
        return nil
    }

    public func clearAllData() async {
        stopListener()
        cachedAccessToken = nil
        cachedAccessTokenExpiry = nil
        let accountID = await sessionCoordinator.snapshot.context?.accountID
        try? await vault.delete(providerID: Self.refreshVaultNamespace, accountID: accountID, kind: .user)
        try? await vault.delete(providerID: Self.refreshVaultNamespace, accountID: nil, kind: .user)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await dataStore.dataRecords(ofTypes: types)
        await dataStore.removeData(ofTypes: types, for: records)
    }

    // MARK: - Loopback HTTP Listener

    private func startLoopbackListener() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: NWEndpoint.Port(rawValue: SpotifyAuthConfig.loopbackPort)!
        )
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in
                self?.handleIncomingConnection(connection)
            }
        }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                Task { @MainActor [weak self] in
                    AppLogger.shared.log(category: .auth, level: .error, message: "Spotify 本地回调端口 \(SpotifyAuthConfig.loopbackPort) 启动失败: \(error.localizedDescription)")
                    self?.onStatusMessage?("本地回调端口启动失败：\(error.localizedDescription)", true)
                    self?.cancelLogin()
                }
            } else if case .ready = state {
                Task { @MainActor in
                    AppLogger.shared.log(category: .auth, level: .info, message: "Spotify 本地回调监听已就绪: \(SpotifyAuthConfig.redirectURI)")
                }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    private func stopListener() {
        listener?.cancel()
        listener = nil
    }

    private func handleIncomingConnection(_ connection: NWConnection) {
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            Task { @MainActor [weak self] in
                guard let self else {
                    connection.cancel()
                    return
                }
                guard let data, let raw = String(data: data, encoding: .utf8),
                      let firstLine = raw.split(separator: "\r\n").first else {
                    self.sendHTTPResponse(connection, status: "400 Bad Request", html: Self.resultHTML(title: "回调无效", message: "未收到有效的授权回调参数。"))
                    return
                }
                let parts = firstLine.split(separator: " ")
                guard parts.count >= 2 else {
                    self.sendHTTPResponse(connection, status: "400 Bad Request", html: Self.resultHTML(title: "回调无效", message: "请求格式异常。"))
                    return
                }
                let pathAndQuery = String(parts[1])
                var comps = URLComponents()
                comps.scheme = "http"
                comps.host = "127.0.0.1"
                comps.port = Int(SpotifyAuthConfig.loopbackPort)
                let split = pathAndQuery.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
                comps.path = String(split[0])
                if split.count == 2 {
                    comps.percentEncodedQuery = String(split[1])
                }
                guard comps.path == "/callback" else {
                    self.sendHTTPResponse(connection, status: "404 Not Found", html: Self.resultHTML(title: "未找到路径", message: "请返回乐志重新发起登录。"))
                    return
                }

                let items = comps.queryItems ?? []
                if let errorMsg = items.first(where: { $0.name == "error" })?.value {
                    self.sendHTTPResponse(connection, status: "200 OK", html: Self.resultHTML(title: "授权已取消", message: "Spotify 返回：\(errorMsg)。你可以关闭此标签页。"))
                    self.onStatusMessage?("Spotify 授权已取消（\(errorMsg)）", true)
                    self.cancelLogin()
                    return
                }
                guard let code = items.first(where: { $0.name == "code" })?.value,
                      let returnedState = items.first(where: { $0.name == "state" })?.value,
                      returnedState == self.activeState,
                      let verifier = self.activeVerifier,
                      let clientID = self.activeClientID,
                      let attemptID = self.activeAttemptID else {
                    self.sendHTTPResponse(connection, status: "400 Bad Request", html: Self.resultHTML(title: "校验失败", message: "状态参数不匹配，请返回乐志重试。"))
                    self.onStatusMessage?("Spotify 回调校验失败，请重试", true)
                    self.cancelLogin()
                    return
                }

                self.sendHTTPResponse(connection, status: "200 OK", html: Self.resultHTML(title: "授权成功", message: "你可以关闭此浏览器标签页，返回乐志查看登录状态。"))
                self.stopListener()
                self.activeAttemptID = nil
                self.activeVerifier = nil
                self.activeState = nil
                self.activeClientID = nil

                do {
                    try await self.completeCodeExchange(
                        code: code,
                        verifier: verifier,
                        clientID: clientID,
                        attemptID: attemptID
                    )
                    self.onStatusMessage?("Spotify 登录验证成功", false)
                } catch {
                    await self.sessionCoordinator.cancelLoginAttempt(attemptID)
                    self.onStatusMessage?("Spotify 令牌交换失败：\(error.localizedDescription)", true)
                }
            }
        }
    }

    private func sendHTTPResponse(_ connection: NWConnection, status: String, html: String) {
        let body = Data(html.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - Token Exchange & Refresh

    private func completeCodeExchange(
        code: String,
        verifier: String,
        clientID: String,
        attemptID: UUID
    ) async throws {
        let tokenResp = try await requestToken(params: [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": SpotifyAuthConfig.redirectURI,
            "client_id": clientID,
            "code_verifier": verifier
        ])
        cachedAccessToken = tokenResp.accessToken
        cachedAccessTokenExpiry = Date().addingTimeInterval(TimeInterval(max(60, tokenResp.expiresIn)))

        let sessionCtx = try await sessionCoordinator.completeLoginAttempt(
            attemptID,
            userToken: tokenResp.accessToken,
            clientToken: clientID,
            storefrontHint: "GLOBAL"
        )
        if let refreshToken = tokenResp.refreshToken, !refreshToken.isEmpty {
            let record = CredentialRecord(kind: .user, value: refreshToken, updatedAt: Date())
            try? await vault.save(record, providerID: Self.refreshVaultNamespace, accountID: sessionCtx.accountID)
            try? await vault.save(record, providerID: Self.refreshVaultNamespace, accountID: nil)
        }
        AppLogger.shared.log(category: .auth, level: .info, message: "Spotify OAuth PKCE 登录验证成功")
    }

    private func refreshAccessToken(refreshToken: String, clientID: String, accountID: String?) async throws -> String {
        let tokenResp = try await requestToken(params: [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": clientID
        ])
        cachedAccessToken = tokenResp.accessToken
        cachedAccessTokenExpiry = Date().addingTimeInterval(TimeInterval(max(60, tokenResp.expiresIn)))

        let userRecord = CredentialRecord(kind: .user, value: tokenResp.accessToken, updatedAt: Date())
        try? await vault.save(userRecord, providerID: ProviderID.spotify.rawValue, accountID: accountID)
        if let rotated = tokenResp.refreshToken, !rotated.isEmpty {
            let refreshRec = CredentialRecord(kind: .user, value: rotated, updatedAt: Date())
            try? await vault.save(refreshRec, providerID: Self.refreshVaultNamespace, accountID: accountID)
            try? await vault.save(refreshRec, providerID: Self.refreshVaultNamespace, accountID: nil)
        }
        return tokenResp.accessToken
    }

    private struct TokenResponse: Sendable {
        let accessToken: String
        let refreshToken: String?
        let expiresIn: Int
    }

    private func requestToken(params: [String: String]) async throws -> TokenResponse {
        guard let url = URL(string: SpotifyAuthConfig.tokenURL) else {
            throw CoreError.transport(statusCode: nil, message: "Invalid Spotify token URL")
        }
        var comps = URLComponents()
        comps.queryItems = params.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name: $0.key, value: $0.value) }
        let body = Data((comps.percentEncodedQuery ?? "").utf8)

        let req = HTTPRequest(
            method: .post,
            url: url,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Accept": "application/json"
            ],
            body: body,
            policy: RequestPolicy(
                totalDeadlineSeconds: 12.0,
                attemptTimeoutSeconds: 8.0,
                maxRetries: 0,
                priority: .high,
                authScope: .publicCatalog(providerID: ProviderID.spotify.rawValue, storefront: "GLOBAL")
            )
        )
        let response = try await transport.send(req, timeoutSeconds: 8.0)
        guard (200..<300).contains(response.statusCode),
              let json = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let accessToken = json["access_token"] as? String, !accessToken.isEmpty else {
            let errText = String(data: response.data, encoding: .utf8) ?? "HTTP \(response.statusCode)"
            throw CoreError.transport(statusCode: response.statusCode, message: "Spotify token exchange failed: \(errText)")
        }
        return TokenResponse(
            accessToken: accessToken,
            refreshToken: json["refresh_token"] as? String,
            expiresIn: (json["expires_in"] as? Int) ?? 3600
        )
    }

    // MARK: - PKCE Helpers

    private static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    private static func generateCodeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    private static func generateRandomState() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func resultHTML(title: String, message: String) -> String {
        """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8" />
        <title>M.log · Spotify 授权</title>
        <style>
        body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #121212; color: #f5f5f5; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; }
        .card { background: #1d1d1f; border: 1px solid rgba(255,255,255,0.12); border-radius: 16px; padding: 32px 36px; max-width: 420px; text-align: center; }
        h1 { font-size: 20px; margin: 0 0 10px; color: #1ed760; }
        p { font-size: 14px; color: #c7c7cc; line-height: 1.6; margin: 0; }
        </style>
        </head>
        <body><div class="card"><h1>\(title)</h1><p>\(message)</p></div></body>
        </html>
        """
    }
}
