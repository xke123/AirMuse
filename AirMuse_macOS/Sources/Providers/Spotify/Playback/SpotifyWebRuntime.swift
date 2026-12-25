import AppKit
import Foundation
import WebKit
import Domain
import Infrastructure

// MARK: - SpotifyBridgeInboundEvent

public enum SpotifyBridgeInboundEvent: Sendable, Equatable {
    case ready(engineInstanceID: UUID, deviceID: String)
    case notReady(engineInstanceID: UUID, deviceID: String)
    case stateChanged(engineInstanceID: UUID, isPlaying: Bool, position: Double, duration: Double, trackID: String, title: String, artist: String, album: String, artworkURL: String)
    case trackEnded(engineInstanceID: UUID, position: Double, duration: Double)
    case error(engineInstanceID: UUID, message: String)
}

// MARK: - SpotifyWebRuntime

/// Lazy `@MainActor` host for the official Spotify Web Playback SDK inside a hidden `WKWebView`.
/// Uses `https://open.spotify.com` as the base URL so macOS FairPlay EME operates inside a secure context.
@MainActor
public final class SpotifyWebRuntime: NSObject {
    public static let messageHandlerName = "mlogSpotifyBridge"

    public let dataStore: WKWebsiteDataStore
    public private(set) var engineInstanceID: UUID = UUID()
    public private(set) var webView: WKWebView?
    public private(set) var deviceID: String?
    public private(set) var isReady: Bool = false

    private weak var hostContainerView: NSView?
    private var readyWaiters: [CheckedContinuation<Void, Error>] = []
    private let tokenProvider: @Sendable () async -> String?

    public var onEvent: ((SpotifyBridgeInboundEvent) -> Void)?
    public var onProcessTerminated: ((UUID) -> Void)?

    public init(
        dataStore: WKWebsiteDataStore,
        tokenProvider: @escaping @Sendable () async -> String?
    ) {
        self.dataStore = dataStore
        self.tokenProvider = tokenProvider
        super.init()
    }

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

        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.userContentController.add(self, name: Self.messageHandlerName)

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 100, height: 100), configuration: config)
        wv.navigationDelegate = self
        self.webView = wv

        if let host = hostContainerView {
            wv.alphaValue = 0.01
            host.addSubview(wv, positioned: .below, relativeTo: nil)
        }
        return wv
    }

    public func loadIfNeeded() async throws {
        if isReady && deviceID != nil { return }
        guard let token = await tokenProvider(), !token.isEmpty else {
            throw CoreError.userCredentialInvalid
        }
        let wv = ensureWebView()
        let html = Self.buildHostHTML(engineInstanceID: engineInstanceID, initialToken: token)
        wv.loadHTMLString(html, baseURL: URL(string: SpotifyAuthConfig.webOrigin))
    }

    public func waitUntilReady(deadlineSeconds: TimeInterval) async throws {
        if isReady && deviceID != nil { return }
        let timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0.2, deadlineSeconds)))
            self?.failReadyWaiters(with: CoreError.timeout)
        }
        defer { timeoutTask.cancel() }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            if isReady && deviceID != nil {
                cont.resume()
            } else {
                readyWaiters.append(cont)
            }
        }
    }

    public func pushAccessToken(_ token: String) {
        guard let wv = webView else { return }
        let escaped = Self.jsStringLiteral(token)
        wv.evaluateJavaScript("window.__mlogSpotifyToken = \(escaped);")
    }

    public func callControl(_ script: String, numberArgs: [String: Double] = [:]) async throws {
        let wv = ensureWebView()
        var args: [String: Any] = [:]
        for (k, v) in numberArgs { args[k] = v }
        _ = try await wv.callAsyncJavaScript(script, arguments: args, in: nil, contentWorld: .page)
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
        deviceID = nil
        engineInstanceID = UUID()
        isReady = false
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

    private static func jsStringLiteral(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let json = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return json
    }

    private static func buildHostHTML(engineInstanceID: UUID, initialToken: String) -> String {
        let tokenLiteral = jsStringLiteral(initialToken)
        return """
        <!DOCTYPE html>
        <html>
        <head><meta charset="utf-8" /></head>
        <body>
        <script>
        (function() {
            'use strict';
            const EID = '\(engineInstanceID.uuidString)';
            const HANDLER = '\(messageHandlerName)';
            window.__mlogSpotifyToken = \(tokenLiteral);
            let player = null;
            let lastTrackID = '';
            let lastWasPlaying = false;
            let lastPosition = 0;
            let lastDuration = 0;
            let pollTimer = null;

            function post(type, payload) {
                try {
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers[HANDLER]) {
                        window.webkit.messageHandlers[HANDLER].postMessage(Object.assign({ type: type, engineInstanceID: EID }, payload || {}));
                    }
                } catch(e) {}
            }

            window.__mlogSpotifyControl = {
                resume: function() { return player ? player.resume() : null; },
                pause: function() { return player ? player.pause() : null; },
                togglePlay: function() { return player ? player.togglePlay() : null; },
                next: function() { return player ? player.nextTrack() : null; },
                previous: function() { return player ? player.previousTrack() : null; },
                seek: function(ms) { return player ? player.seek(Math.max(0, Math.floor(ms))) : null; },
                setVolume: function(vol) { return player ? player.setVolume(Math.min(1, Math.max(0, vol))) : null; }
            };

            function emitState(state) {
                if (!state) return;
                const track = state.track_window && state.track_window.current_track;
                const isPlaying = !state.paused;
                const posSec = (state.position || 0) / 1000.0;
                const durSec = (state.duration || 0) / 1000.0;
                const tid = track ? (track.id || '') : '';
                const title = track ? (track.name || '') : '';
                const artist = (track && track.artists) ? track.artists.map(function(a){ return a.name; }).join(', ') : '';
                const album = (track && track.album) ? (track.album.name || '') : '';
                const artwork = (track && track.album && track.album.images && track.album.images.length > 0) ? track.album.images[0].url : '';

                if (lastWasPlaying && state.paused && state.position === 0 && lastDuration > 5 && lastPosition > lastDuration - 3 && tid === lastTrackID) {
                    post('trackEnded', { position: lastDuration, duration: lastDuration });
                }

                lastTrackID = tid;
                lastWasPlaying = isPlaying;
                lastPosition = posSec;
                lastDuration = durSec;

                post('stateChanged', {
                    isPlaying: isPlaying,
                    position: posSec,
                    duration: durSec,
                    trackID: tid,
                    title: title,
                    artist: artist,
                    album: album,
                    artworkURL: artwork
                });
            }

            window.onSpotifyWebPlaybackSDKReady = function() {
                player = new Spotify.Player({
                    name: 'M.log (Mac)',
                    getOAuthToken: function(cb) {
                        if (window.__mlogSpotifyToken) {
                            cb(window.__mlogSpotifyToken);
                        }
                    },
                    volume: 0.8
                });

                player.addListener('ready', function(data) {
                    post('ready', { deviceID: data.device_id });
                });
                player.addListener('not_ready', function(data) {
                    post('notReady', { deviceID: data.device_id });
                });
                player.addListener('player_state_changed', emitState);
                player.addListener('initialization_error', function(e) {
                    post('error', { message: '初始化失败：' + (e.message || e) });
                });
                player.addListener('authentication_error', function(e) {
                    post('error', { message: '鉴权失败：' + (e.message || e) });
                });
                player.addListener('account_error', function(e) {
                    post('error', { message: '需要 Spotify Premium 才能在应用内播放：' + (e.message || e) });
                });
                player.addListener('playback_error', function(e) {
                    post('error', { message: '播放出错：' + (e.message || e) });
                });

                player.connect();

                if (pollTimer) clearInterval(pollTimer);
                pollTimer = setInterval(function() {
                    if (player && lastWasPlaying) {
                        player.getCurrentState().then(emitState).catch(function(){});
                    }
                }, 800);
            };
        })();
        </script>
        <script src="https://sdk.scdn.co/spotify-player.js"></script>
        </body>
        </html>
        """
    }
}

// MARK: - WKScriptMessageHandler

extension SpotifyWebRuntime: WKScriptMessageHandler {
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
            let devID = dict["deviceID"] as? String ?? ""
            self.deviceID = devID
            self.isReady = !devID.isEmpty
            if self.isReady {
                resumeReadyWaiters()
            }
            onEvent?(.ready(engineInstanceID: eid, deviceID: devID))

        case "notReady":
            let devID = dict["deviceID"] as? String ?? ""
            if self.deviceID == devID {
                self.isReady = false
            }
            onEvent?(.notReady(engineInstanceID: eid, deviceID: devID))

        case "stateChanged":
            onEvent?(.stateChanged(
                engineInstanceID: eid,
                isPlaying: dict["isPlaying"] as? Bool ?? false,
                position: dict["position"] as? Double ?? 0,
                duration: dict["duration"] as? Double ?? 0,
                trackID: dict["trackID"] as? String ?? "",
                title: dict["title"] as? String ?? "",
                artist: dict["artist"] as? String ?? "",
                album: dict["album"] as? String ?? "",
                artworkURL: dict["artworkURL"] as? String ?? ""
            ))

        case "trackEnded":
            onEvent?(.trackEnded(
                engineInstanceID: eid,
                position: dict["position"] as? Double ?? 0,
                duration: dict["duration"] as? Double ?? 0
            ))

        case "error":
            let msg = dict["message"] as? String ?? "Unknown Spotify SDK error"
            onEvent?(.error(engineInstanceID: eid, message: msg))
            if !isReady {
                failReadyWaiters(with: CoreError.engineUnavailable(msg))
            }
        default:
            break
        }
    }
}

// MARK: - WKNavigationDelegate

extension SpotifyWebRuntime: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        failReadyWaiters(with: error)
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let crashedID = engineInstanceID
        isReady = false
        deviceID = nil
        onProcessTerminated?(crashedID)
    }
}
