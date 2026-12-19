import AppKit
import Foundation
import WebKit
import Domain
import Infrastructure

// MARK: - YouTubeMusicBridgeInboundEvent

public enum YouTubeMusicBridgeInboundEvent: Sendable, Equatable {
    case ready(engineInstanceID: UUID)
    case stateChanged(engineInstanceID: UUID, state: String, isAdPlaying: Bool)
    case timeUpdate(engineInstanceID: UUID, position: Double, duration: Double, isAdPlaying: Bool)
    case itemChanged(engineInstanceID: UUID, videoID: String, title: String, artist: String, artworkURL: String, duration: Double)
    case trackEnded(engineInstanceID: UUID, position: Double, duration: Double, isAdPlaying: Bool)
    case error(engineInstanceID: UUID, message: String)
}

// MARK: - YouTubeMusicWebRuntime

/// Lazy `@MainActor` host for YouTube Music playback inside a hidden `WKWebView`.
/// `attach(to:)` stores only a weak container reference — no `WKWebView` is allocated
/// until the first playback `prepare()` call triggers `ensureWebView()`.
@MainActor
public final class YouTubeMusicWebRuntime: NSObject {
    public static let messageHandlerName = "mlogYTMBridge"

    public let dataStore: WKWebsiteDataStore
    public private(set) var engineInstanceID: UUID = UUID()
    public private(set) var webView: WKWebView?
    public private(set) var isReady: Bool = false
    public private(set) var isNavigating: Bool = false

    private weak var hostContainerView: NSView?
    private var readyWaiters: [CheckedContinuation<Void, Error>] = []

    public var onEvent: ((YouTubeMusicBridgeInboundEvent) -> Void)?
    public var onProcessTerminated: ((UUID) -> Void)?

    public init(dataStore: WKWebsiteDataStore) {
        self.dataStore = dataStore
        super.init()
    }

    /// Stores the keep-alive host container lazily without allocating a WebView.
    public func attach(to parentView: NSView) {
        self.hostContainerView = parentView
        if let wv = webView, wv.superview !== parentView {
            wv.removeFromSuperview()
            wv.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
            wv.alphaValue = 0.01
            parentView.addSubview(wv, positioned: .below, relativeTo: nil)
        }
    }

    @discardableResult
    public func ensureWebView() -> WKWebView {
        if let existing = webView {
            return existing
        }

        let instanceID = engineInstanceID
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let bridgeJS = Self.buildBridgeScript(engineInstanceID: instanceID)
        let userScript = WKUserScript(source: bridgeJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        config.userContentController.addUserScript(userScript)
        config.userContentController.add(self, name: Self.messageHandlerName)

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 100, height: 100), configuration: config)
        wv.customUserAgent = YouTubeMusicCookieAuth.desktopSafariUserAgent
        wv.navigationDelegate = self
        self.webView = wv

        if let host = hostContainerView {
            wv.alphaValue = 0.01
            host.addSubview(wv, positioned: .below, relativeTo: nil)
        }
        return wv
    }

    public func loadIfNeeded() {
        let wv = ensureWebView()
        guard !isNavigating, wv.url == nil else { return }
        isNavigating = true
        if let url = URL(string: YouTubeMusicCookieAuth.origin) {
            wv.load(URLRequest(url: url))
        }
    }

    public func waitUntilReady(deadlineSeconds: TimeInterval) async throws {
        if isReady { return }
        let timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0.2, deadlineSeconds)))
            self?.failReadyWaiters(with: CoreError.timeout)
        }
        defer { timeoutTask.cancel() }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            if isReady {
                cont.resume()
            } else {
                readyWaiters.append(cont)
            }
        }
    }

    public struct BridgeResult: Sendable, Equatable {
        public let ok: Bool
        public let error: String?

        public init(ok: Bool = false, error: String? = nil) {
            self.ok = ok
            self.error = error
        }
    }

    public func callBridgeScript(
        _ script: String,
        stringArgs: [String: String] = [:],
        numberArgs: [String: Double] = [:]
    ) async throws -> BridgeResult {
        let wv = ensureWebView()
        var args: [String: Any] = [:]
        for (k, v) in stringArgs { args[k] = v }
        for (k, v) in numberArgs { args[k] = v }
        let raw = try await wv.callAsyncJavaScript(script, arguments: args, in: nil, contentWorld: .page)
        if let b = raw as? Bool {
            return BridgeResult(ok: b)
        }
        if let dict = raw as? [String: Any] {
            return BridgeResult(ok: dict["ok"] as? Bool ?? false, error: dict["error"] as? String)
        }
        return BridgeResult(ok: true)
    }

    public func navigateToWatch(videoID: String) {
        let wv = ensureWebView()
        var comps = URLComponents(string: "\(YouTubeMusicCookieAuth.origin)/watch")
        comps?.queryItems = [URLQueryItem(name: "v", value: videoID)]
        guard let url = comps?.url else { return }
        isNavigating = true
        wv.load(URLRequest(url: url))
    }

    public func isolateAndReset() {
        failReadyWaiters(with: CoreError.cancelled)
        if let wv = webView {
            wv.stopLoading()
            wv.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageHandlerName)
            wv.navigationDelegate = nil
            wv.removeFromSuperview()
        }
        webView = nil
        engineInstanceID = UUID()
        isReady = false
        isNavigating = false
    }

    private func resumeReadyWaiters() {
        let waiters = readyWaiters
        readyWaiters.removeAll()
        for w in waiters { w.resume() }
    }

    private func failReadyWaiters(with error: Error) {
        let waiters = readyWaiters
        readyWaiters.removeAll()
        for w in waiters { w.resume(throwing: error) }
    }

    private static func buildBridgeScript(engineInstanceID: UUID) -> String {
        """
        (function() {
            'use strict';
            if (window.__mlogYTMInstalled) return;
            window.__mlogYTMInstalled = true;
            const EID = '\(engineInstanceID.uuidString)';
            const HANDLER = '\(messageHandlerName)';

            function post(type, payload) {
                try {
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers[HANDLER]) {
                        window.webkit.messageHandlers[HANDLER].postMessage(Object.assign({ type: type, engineInstanceID: EID }, payload || {}));
                    }
                } catch(e) {}
            }

            function isAdShowing() {
                try {
                    const player = document.querySelector('#movie_player');
                    if (player && (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting'))) {
                        return true;
                    }
                    return !!document.querySelector('.ytp-ad-player-overlay, .ad-showing');
                } catch(e) {
                    return false;
                }
            }

            function getVideo() {
                return document.querySelector('video');
            }

            function readCurrentMeta() {
                try {
                    const ms = navigator.mediaSession && navigator.mediaSession.metadata;
                    const params = new URLSearchParams(window.location.search);
                    const videoID = params.get('v') || '';
                    const title = (ms && ms.title) || (document.querySelector('.title.ytmusic-player-bar')?.textContent?.trim()) || '';
                    const artist = (ms && ms.artist) || (document.querySelector('.byline.ytmusic-player-bar')?.textContent?.trim()) || '';
                    const artwork = (ms && ms.artwork && ms.artwork.length > 0) ? ms.artwork[ms.artwork.length - 1].src : '';
                    const v = getVideo();
                    const duration = (v && isFinite(v.duration)) ? v.duration : 0;
                    return { videoID, title, artist, artwork, duration };
                } catch(e) {
                    return { videoID: '', title: '', artist: '', artwork: '', duration: 0 };
                }
            }

            let boundVideo = null;
            let lastMetaKey = '';
            let lastAudioToggleVideoID = '';
            let shouldAutoPlay = window.location.pathname.startsWith('/watch');

            function currentVideoID() {
                try {
                    return new URLSearchParams(window.location.search).get('v') || '';
                } catch(e) {
                    return '';
                }
            }

            // Prefer YouTube Music's official Song (audio-only) stream when available;
            // for video-only items, clamp video quality to lowest ('tiny') while keeping full audio.
            function enforceAudioOnlyMode() {
                try {
                    const vid = currentVideoID();
                    if (vid && vid !== lastAudioToggleVideoID) {
                        const songBtn = document.querySelector('ytmusic-av-toggle .song-button, ytmusic-av-toggle button[aria-label*="Song"], ytmusic-av-toggle button[aria-label*="歌曲"]');
                        if (songBtn) {
                            const isSelected = songBtn.getAttribute('aria-pressed') === 'true'
                                || songBtn.getAttribute('aria-selected') === 'true'
                                || songBtn.hasAttribute('active')
                                || songBtn.classList.contains('selected');
                            if (!isSelected) {
                                lastAudioToggleVideoID = vid;
                                songBtn.click();
                            } else {
                                lastAudioToggleVideoID = vid;
                            }
                        }
                    }
                    const player = document.querySelector('#movie_player');
                    if (player) {
                        if (typeof player.setPlaybackQualityRange === 'function') {
                            player.setPlaybackQualityRange('tiny', 'tiny');
                        }
                        if (typeof player.setPlaybackQuality === 'function') {
                            player.setPlaybackQuality('tiny');
                        }
                    }
                } catch(e) {}
            }

            function tryAutoPlay(v) {
                if (shouldAutoPlay && v && v.paused) {
                    v.play().catch(function(){});
                }
            }

            function bindVideoEvents() {
                const v = getVideo();
                if (!v || v === boundVideo) return;
                boundVideo = v;

                enforceAudioOnlyMode();

                const sendMetaIfChanged = function() {
                    if (isAdShowing()) return;
                    const m = readCurrentMeta();
                    const key = m.videoID + '|' + m.title + '|' + m.artist;
                    if (m.title && key !== lastMetaKey) {
                        lastMetaKey = key;
                        post('itemChanged', m);
                    }
                };

                v.addEventListener('loadedmetadata', function() {
                    enforceAudioOnlyMode();
                    tryAutoPlay(v);
                });
                v.addEventListener('canplay', function() { tryAutoPlay(v); });
                if (v.readyState >= 2) { tryAutoPlay(v); }

                v.addEventListener('playing', function() {
                    enforceAudioOnlyMode();
                    sendMetaIfChanged();
                    post('stateChanged', { state: 'playing', isAdPlaying: isAdShowing() });
                });
                v.addEventListener('pause', function() {
                    post('stateChanged', { state: 'paused', isAdPlaying: isAdShowing() });
                });
                v.addEventListener('waiting', function() {
                    post('stateChanged', { state: 'buffering', isAdPlaying: isAdShowing() });
                });
                v.addEventListener('timeupdate', function() {
                    sendMetaIfChanged();
                    post('timeUpdate', {
                        position: isFinite(v.currentTime) ? v.currentTime : 0,
                        duration: isFinite(v.duration) ? v.duration : 0,
                        isAdPlaying: isAdShowing()
                    });
                });
                v.addEventListener('ended', function() {
                    post('trackEnded', {
                        position: isFinite(v.currentTime) ? v.currentTime : 0,
                        duration: isFinite(v.duration) ? v.duration : 0,
                        isAdPlaying: isAdShowing()
                    });
                });
                v.addEventListener('error', function() {
                    post('error', { message: 'HTML5 video playback error' });
                });
            }

            window.__mlogYTM = {
                play: function() {
                    shouldAutoPlay = true;
                    const v = getVideo();
                    if (v) { v.play().catch(function(){}); return { ok: true }; }
                    const btn = document.querySelector('#play-pause-button, .play-pause-button');
                    if (btn) { btn.click(); return { ok: true }; }
                    return { ok: false, error: 'NO_PLAYER' };
                },
                pause: function() {
                    shouldAutoPlay = false;
                    const v = getVideo();
                    if (v) { v.pause(); return { ok: true }; }
                    return { ok: false, error: 'NO_PLAYER' };
                },
                stop: function() {
                    shouldAutoPlay = false;
                    const v = getVideo();
                    if (v) {
                        v.pause();
                        try { v.currentTime = 0; } catch(e) {}
                        return { ok: true };
                    }
                    return { ok: true };
                },
                seek: function(seconds) {
                    if (isAdShowing()) return { ok: false, error: 'AD_PLAYING' };
                    const v = getVideo();
                    if (v && isFinite(seconds)) {
                        v.currentTime = Math.max(0, seconds);
                        return { ok: true };
                    }
                    return { ok: false, error: 'NO_PLAYER' };
                },
                setVolume: function(vol) {
                    const v = getVideo();
                    if (v) {
                        v.volume = Math.min(1, Math.max(0, vol));
                        return { ok: true };
                    }
                    return { ok: false, error: 'NO_PLAYER' };
                },
                next: function() {
                    const btn = document.querySelector('.next-button');
                    if (btn) { btn.click(); return { ok: true }; }
                    return { ok: false, error: 'NO_NEXT' };
                },
                previous: function() {
                    const btn = document.querySelector('.previous-button');
                    if (btn) { btn.click(); return { ok: true }; }
                    return { ok: false, error: 'NO_PREV' };
                }
            };

            setInterval(function() {
                bindVideoEvents();
                enforceAudioOnlyMode();
            }, 1000);
            bindVideoEvents();
            post('ready', {});
        })();
        """
    }
}

// MARK: - WKScriptMessageHandler

extension YouTubeMusicWebRuntime: WKScriptMessageHandler {
    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.messageHandlerName,
              let dict = message.body as? [String: Any],
              let type = dict["type"] as? String,
              let eidStr = dict["engineInstanceID"] as? String,
              let eid = UUID(uuidString: eidStr),
              eid == engineInstanceID else {
            return
        }

        switch type {
        case "ready":
            isReady = true
            resumeReadyWaiters()
            onEvent?(.ready(engineInstanceID: eid))
        case "stateChanged":
            let state = dict["state"] as? String ?? "idle"
            let isAd = dict["isAdPlaying"] as? Bool ?? false
            onEvent?(.stateChanged(engineInstanceID: eid, state: state, isAdPlaying: isAd))
        case "timeUpdate":
            let pos = dict["position"] as? Double ?? 0
            let dur = dict["duration"] as? Double ?? 0
            let isAd = dict["isAdPlaying"] as? Bool ?? false
            onEvent?(.timeUpdate(engineInstanceID: eid, position: pos, duration: dur, isAdPlaying: isAd))
        case "itemChanged":
            onEvent?(.itemChanged(
                engineInstanceID: eid,
                videoID: dict["videoID"] as? String ?? "",
                title: dict["title"] as? String ?? "",
                artist: dict["artist"] as? String ?? "",
                artworkURL: dict["artwork"] as? String ?? "",
                duration: dict["duration"] as? Double ?? 0
            ))
        case "trackEnded":
            onEvent?(.trackEnded(
                engineInstanceID: eid,
                position: dict["position"] as? Double ?? 0,
                duration: dict["duration"] as? Double ?? 0,
                isAdPlaying: dict["isAdPlaying"] as? Bool ?? false
            ))
        case "error":
            onEvent?(.error(engineInstanceID: eid, message: dict["message"] as? String ?? "Unknown YTM error"))
        default:
            break
        }
    }
}

// MARK: - WKNavigationDelegate

extension YouTubeMusicWebRuntime: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isNavigating = false
        if !isReady, webView.url?.host?.lowercased().contains("music.youtube.com") == true {
            isReady = true
            resumeReadyWaiters()
            onEvent?(.ready(engineInstanceID: engineInstanceID))
        }
        if webView.url?.path.hasPrefix("/watch") == true {
            webView.evaluateJavaScript("window.__mlogYTM && window.__mlogYTM.play();")
        }
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        isNavigating = false
        failReadyWaiters(with: error)
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let crashedID = engineInstanceID
        isReady = false
        isNavigating = false
        onProcessTerminated?(crashedID)
    }
}
