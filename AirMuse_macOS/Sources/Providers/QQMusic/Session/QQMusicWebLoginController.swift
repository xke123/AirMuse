import AppKit
import Foundation
import WebKit
import Domain
import Infrastructure

// MARK: - QQMusicWebLoginController

/// `@MainActor` login coordinator for QQ Music supporting:
/// 1. Interactive embedded `WKWebView` sign-in on `y.qq.com` (QQ / WeChat QR login) using an isolated persistent `WKWebsiteDataStore`.
/// 2. Manual browser `Cookie` header import fallback.
@MainActor
public final class QQMusicWebLoginController: NSObject {
    public let dataStore: WKWebsiteDataStore
    private let sessionCoordinator: SessionCoordinator
    private var activeAttemptID: UUID?
    private var loginWebView: WKWebView?
    private var cookieObserverInstalled = false
    private var isCapturingCookies = false
    private var lastAttemptedCookieSignature: String?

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
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        // Auto-open the QQ / WeChat login modal when landing on y.qq.com while logged out
        let autoOpenLoginJS = """
        (function() {
            if (window.__mlogQQLoginAutoTriggered) return;
            window.__mlogQQLoginAutoTriggered = true;
            var attempts = 0;
            var timer = setInterval(function() {
                attempts++;
                if (attempts > 16) { clearInterval(timer); return; }
                var btn = document.querySelector('.top_login__link, a.js_login, [class*="login_btn"], a[title="登录"]');
                if (btn && btn.textContent && btn.textContent.indexOf('登录') !== -1) {
                    clearInterval(timer);
                    setTimeout(function() { btn.click(); }, 350);
                }
            }, 500);
        })();
        """
        let userScript = WKUserScript(source: autoOpenLoginJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        config.userContentController.addUserScript(userScript)

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 460), configuration: config)
        wv.customUserAgent = QQMusicCookieAuth.desktopSafariUserAgent
        wv.navigationDelegate = self
        wv.uiDelegate = self
        self.loginWebView = wv

        if let url = URL(string: "\(QQMusicCookieAuth.origin)/") {
            wv.load(URLRequest(url: url))
        }
        return wv
    }

    /// Manual fallback: validates, injects into the isolated `WKWebsiteDataStore`,
    /// and verifies a browser-copied `Cookie` header string.
    public func importCookieHeader(_ rawCookieHeader: String) async throws {
        let cookieMap = QQMusicCookieAuth.parseCookieHeader(rawCookieHeader)
        guard QQMusicCookieAuth.hasAuthCookies(in: cookieMap) else {
            throw CoreError.userCredentialInvalid
        }

        let normalized = QQMusicCookieAuth.normalizeCookieHeader(rawCookieHeader)
        let httpCookies = QQMusicCookieAuth.makeHTTPCookies(from: normalized)
        for cookie in httpCookies {
            await dataStore.httpCookieStore.setCookie(cookie)
        }

        let attemptID = await sessionCoordinator.beginLoginAttempt()
        _ = try await sessionCoordinator.completeLoginAttempt(
            attemptID,
            userToken: normalized,
            clientToken: QQMusicCookieAuth.defaultClientVersion,
            storefrontHint: "CN"
        )
        AppLogger.shared.log(category: .auth, level: .info, message: "QQ 音乐手动 Cookie 导入验证成功")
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
            wv.uiDelegate = nil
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

                let serialized = QQMusicCookieAuth.serializeCookies(cookies)
                let map = QQMusicCookieAuth.parseCookieHeader(serialized)
                guard QQMusicCookieAuth.hasAuthCookies(in: map),
                      serialized != self.lastAttemptedCookieSignature else {
                    return
                }

                self.lastAttemptedCookieSignature = serialized
                do {
                    _ = try await self.sessionCoordinator.completeLoginAttempt(
                        attempt,
                        userToken: serialized,
                        clientToken: QQMusicCookieAuth.defaultClientVersion,
                        storefrontHint: "CN"
                    )
                    self.activeAttemptID = nil
                    self.tearDownWebView()
                    AppLogger.shared.log(category: .auth, level: .info, message: "QQ 音乐网页登录验证成功")
                } catch {
                    AppLogger.shared.log(category: .auth, level: .warn, message: "QQ 音乐网页登录校验失败，等待后续 Cookie 更新重试: \(error.localizedDescription)")
                }
            }
        }
    }
}

// MARK: - WKHTTPCookieStoreObserver

extension QQMusicWebLoginController: WKHTTPCookieStoreObserver {
    public nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor [weak self] in
            self?.probeCookiesForAuthenticatedSession()
        }
    }
}

// MARK: - WKNavigationDelegate

extension QQMusicWebLoginController: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = webView.url else { return }
        if url.host?.lowercased().contains("qq.com") == true {
            probeCookiesForAuthenticatedSession()
        }
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        AppLogger.shared.log(category: .auth, level: .warn, message: "QQ 音乐登录页加载失败: \(error.localizedDescription)")
    }
}

// MARK: - WKUIDelegate

extension QQMusicWebLoginController: WKUIDelegate {
    /// Keep Tencent OAuth / WeChat QR popups inside the embedded login WebView.
    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }
}
