import AppKit
import Foundation
import WebKit
import Domain
import Infrastructure

// MARK: - NetEaseMusicWebLoginController

/// `@MainActor` login coordinator for NetEase Cloud Music (`music.163.com`) supporting:
/// 1. Interactive embedded `WKWebView` sign-in on `music.163.com` (official QR / phone login)
///    using an isolated persistent `WKWebsiteDataStore`.
/// 2. Manual browser `Cookie` / `MUSIC_U` import fallback.
@MainActor
public final class NetEaseMusicWebLoginController: NSObject {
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

        // Auto-open the official NetEase login modal when landing on music.163.com while logged out.
        let autoOpenLoginJS = """
        (function() {
            if (window.__mlogNetEaseLoginAutoTriggered) return;
            window.__mlogNetEaseLoginAutoTriggered = true;
            var attempts = 0;
            var timer = setInterval(function() {
                attempts++;
                if (attempts > 16) { clearInterval(timer); return; }
                var btn = document.querySelector('a[data-action="login"], .m-tophead a.link, a.s-fc3');
                if (btn && btn.textContent && btn.textContent.trim() === '登录') {
                    clearInterval(timer);
                    setTimeout(function() { btn.click(); }, 350);
                }
            }, 500);
        })();
        """
        let userScript = WKUserScript(source: autoOpenLoginJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        config.userContentController.addUserScript(userScript)

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 460), configuration: config)
        wv.customUserAgent = NetEaseMusicCookieAuth.desktopSafariUserAgent
        wv.navigationDelegate = self
        wv.uiDelegate = self
        self.loginWebView = wv

        if let url = URL(string: "\(NetEaseMusicCookieAuth.origin)/") {
            wv.load(URLRequest(url: url))
        }
        return wv
    }

    /// Manual fallback: validates, injects into the isolated `WKWebsiteDataStore`,
    /// and verifies a browser-copied `Cookie` header or bare `MUSIC_U` token.
    public func importCookieHeader(_ rawCookieHeader: String) async throws {
        let cookieMap = NetEaseMusicCookieAuth.parseCookieHeader(rawCookieHeader)
        guard NetEaseMusicCookieAuth.hasAuthCookies(in: cookieMap) else {
            throw CoreError.userCredentialInvalid
        }

        let normalized = NetEaseMusicCookieAuth.normalizeCookieHeader(rawCookieHeader)
        let httpCookies = NetEaseMusicCookieAuth.makeHTTPCookies(from: normalized)
        for cookie in httpCookies {
            await dataStore.httpCookieStore.setCookie(cookie)
        }

        let attemptID = await sessionCoordinator.beginLoginAttempt()
        _ = try await sessionCoordinator.completeLoginAttempt(
            attemptID,
            userToken: normalized,
            clientToken: NetEaseMusicCookieAuth.defaultClientVersion,
            storefrontHint: "CN"
        )
        AppLogger.shared.log(category: .auth, level: .info, message: "网易云音乐手动 Cookie 导入验证成功")
    }

    public func cancelLogin() {
        let attempt = activeAttemptID
        activeAttemptID = nil
        isCapturingCookies = false
        lastAttemptedCookieSignature = nil
        removeCookieObserverIfNeeded()
        tearDownWebView()
        if let attempt {
            Task { await sessionCoordinator.cancelLoginAttempt(attempt) }
        }
    }

    public func clearAllWebData() async {
        removeCookieObserverIfNeeded()
        tearDownWebView()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await dataStore.dataRecords(ofTypes: types)
        await dataStore.removeData(ofTypes: types, for: records)
    }

    private func removeCookieObserverIfNeeded() {
        guard cookieObserverInstalled else { return }
        dataStore.httpCookieStore.remove(self)
        cookieObserverInstalled = false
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

                let serialized = NetEaseMusicCookieAuth.serializeCookies(cookies)
                let map = NetEaseMusicCookieAuth.parseCookieHeader(serialized)
                guard NetEaseMusicCookieAuth.hasAuthCookies(in: map),
                      serialized != self.lastAttemptedCookieSignature else {
                    return
                }

                self.lastAttemptedCookieSignature = serialized
                do {
                    _ = try await self.sessionCoordinator.completeLoginAttempt(
                        attempt,
                        userToken: serialized,
                        clientToken: NetEaseMusicCookieAuth.defaultClientVersion,
                        storefrontHint: "CN"
                    )
                    self.activeAttemptID = nil
                    self.removeCookieObserverIfNeeded()
                    self.tearDownWebView()
                    AppLogger.shared.log(category: .auth, level: .info, message: "网易云音乐网页登录验证成功")
                } catch {
                    AppLogger.shared.log(category: .auth, level: .warn, message: "网易云音乐网页登录校验失败，等待后续 Cookie 更新重试: \(error.localizedDescription)")
                }
            }
        }
    }
}

// MARK: - WKHTTPCookieStoreObserver

extension NetEaseMusicWebLoginController: WKHTTPCookieStoreObserver {
    public nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor [weak self] in
            self?.probeCookiesForAuthenticatedSession()
        }
    }
}

// MARK: - WKNavigationDelegate

extension NetEaseMusicWebLoginController: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = webView.url else { return }
        if url.host?.lowercased().contains("163.com") == true {
            probeCookiesForAuthenticatedSession()
        }
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        AppLogger.shared.log(category: .auth, level: .warn, message: "网易云音乐登录页加载失败: \(error.localizedDescription)")
    }
}

// MARK: - WKUIDelegate

extension NetEaseMusicWebLoginController: WKUIDelegate {
    /// Keep NetEase OAuth / QR popups inside the embedded login WebView.
    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil,
           let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            webView.load(navigationAction.request)
        }
        return nil
    }
}
