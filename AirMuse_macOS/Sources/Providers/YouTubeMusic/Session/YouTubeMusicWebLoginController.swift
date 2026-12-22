import AppKit
import Foundation
import WebKit
import Domain
import Infrastructure

// MARK: - YouTubeMusicWebLoginController

/// `@MainActor` login coordinator for YouTube Music supporting:
/// 1. Interactive embedded `WKWebView` sign-in on `music.youtube.com` using an isolated persistent `WKWebsiteDataStore`.
/// 2. Manual browser `Cookie` header import fallback when Google blocks embedded WebViews (`disallowed_useragent`).
@MainActor
public final class YouTubeMusicWebLoginController: NSObject {
    public let dataStore: WKWebsiteDataStore
    private let sessionCoordinator: SessionCoordinator
    private var activeAttemptID: UUID?
    private var loginWebView: WKWebView?
    private var cookieObserverInstalled = false
    private var isCapturingCookies = false
    private var lastAttemptedCookieSignature: String?

    public var onGoogleLoginBlocked: ((String) -> Void)?

    public init(dataStore: WKWebsiteDataStore, sessionCoordinator: SessionCoordinator) {
        self.dataStore = dataStore
        self.sessionCoordinator = sessionCoordinator
        super.init()
    }

    public func startLogin() async -> WKWebView {
        tearDownWebView()
        isCapturingCookies = false
        lastAttemptedCookieSignature = nil
        let attemptID = await sessionCoordinator.beginLoginAttempt()
        self.activeAttemptID = attemptID

        if !cookieObserverInstalled {
            dataStore.httpCookieStore.add(self)
            cookieObserverInstalled = true
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 460), configuration: config)
        wv.customUserAgent = YouTubeMusicCookieAuth.desktopSafariUserAgent
        wv.navigationDelegate = self
        self.loginWebView = wv

        if let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&uilel=3&passive=true&continue=https%3A%2F%2Fmusic.youtube.com%2F") {
            wv.load(URLRequest(url: url))
        }
        return wv
    }

    /// Manual fallback: validates, injects into the isolated `WKWebsiteDataStore`,
    /// and verifies a browser-copied `Cookie` header string.
    public func importCookieHeader(_ rawCookieHeader: String) async throws {
        let cookieMap = YouTubeMusicCookieAuth.parseCookieHeader(rawCookieHeader)
        guard YouTubeMusicCookieAuth.sapisidValue(from: cookieMap) != nil else {
            throw CoreError.userCredentialInvalid
        }

        let normalized = YouTubeMusicCookieAuth.normalizeCookieHeader(rawCookieHeader)
        let httpCookies = YouTubeMusicCookieAuth.makeHTTPCookies(from: normalized)
        for cookie in httpCookies {
            await dataStore.httpCookieStore.setCookie(cookie)
        }

        let attemptID = await sessionCoordinator.beginLoginAttempt()
        _ = try await sessionCoordinator.completeLoginAttempt(
            attemptID,
            userToken: normalized,
            clientToken: YouTubeMusicCookieAuth.defaultClientVersion,
            storefrontHint: "GLOBAL"
        )
        AppLogger.shared.log(category: .auth, level: .info, message: "YouTube Music 手动 Cookie 导入验证成功")
    }

    public func cancelLogin() {
        let attempt = activeAttemptID
        activeAttemptID = nil
        isCapturingCookies = false
        lastAttemptedCookieSignature = nil
        tearDownWebView()
        if let attempt {
            Task { await sessionCoordinator.cancelLoginAttempt(attempt) }
        }
    }

    public func clearAllWebData() async {
        tearDownWebView()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await dataStore.dataRecords(ofTypes: types)
        await dataStore.removeData(ofTypes: types, for: records)
    }

    private func tearDownWebView() {
        if let wv = loginWebView {
            wv.stopLoading()
            wv.navigationDelegate = nil
            wv.removeFromSuperview()
        }
        loginWebView = nil
    }

    private func probeCookiesForAuthenticatedSession() {
        guard let attempt = activeAttemptID, !isCapturingCookies else { return }
        isCapturingCookies = true
        dataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.isCapturingCookies = false }
                guard self.activeAttemptID == attempt else { return }

                let serialized = YouTubeMusicCookieAuth.serializeCookies(cookies)
                let map = YouTubeMusicCookieAuth.parseCookieHeader(serialized)
                let hasYouTubeAuth = cookies.contains { cookie in
                    let d = cookie.domain.lowercased()
                    return d.hasSuffix("youtube.com") &&
                        (cookie.name == "SAPISID" || cookie.name == "__Secure-3PAPISID" || cookie.name == "LOGIN_INFO")
                }
                guard hasYouTubeAuth,
                      YouTubeMusicCookieAuth.sapisidValue(from: map) != nil,
                      serialized != self.lastAttemptedCookieSignature else {
                    return
                }

                self.lastAttemptedCookieSignature = serialized
                do {
                    _ = try await self.sessionCoordinator.completeLoginAttempt(
                        attempt,
                        userToken: serialized,
                        clientToken: YouTubeMusicCookieAuth.defaultClientVersion,
                        storefrontHint: "GLOBAL"
                    )
                    self.activeAttemptID = nil
                    self.tearDownWebView()
                    AppLogger.shared.log(category: .auth, level: .info, message: "YouTube Music 网页登录验证成功")
                } catch {
                    AppLogger.shared.log(category: .auth, level: .warn, message: "YouTube Music 网页登录校验失败，等待后续 Cookie 更新重试: \(error.localizedDescription)")
                }
            }
        }
    }
}

// MARK: - WKHTTPCookieStoreObserver

extension YouTubeMusicWebLoginController: WKHTTPCookieStoreObserver {
    public nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor [weak self] in
            self?.probeCookiesForAuthenticatedSession()
        }
    }
}

// MARK: - WKNavigationDelegate

extension YouTubeMusicWebLoginController: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = webView.url else { return }
        if url.absoluteString.lowercased().contains("disallowed_useragent") {
            onGoogleLoginBlocked?("Google 拦截了内嵌浏览器登录，请返回并展开「手动导入浏览器 Cookie」兜底登录。")
            return
        }
        if url.host?.lowercased().contains("music.youtube.com") == true {
            probeCookiesForAuthenticatedSession()
        }
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        AppLogger.shared.log(category: .auth, level: .warn, message: "YouTube Music 登录页加载失败: \(error.localizedDescription)")
    }
}
