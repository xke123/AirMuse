import AppKit
import Foundation
import WebKit
import Domain
import Infrastructure

// MARK: - QQMusicBridgeInboundEvent

public enum QQMusicBridgeInboundEvent: Sendable, Equatable {
    case ready(engineInstanceID: UUID)
    case stateChanged(engineInstanceID: UUID, state: String)
    case timeUpdate(engineInstanceID: UUID, position: Double, duration: Double)
    case itemChanged(engineInstanceID: UUID, songMid: String, title: String, artist: String, artworkURL: String, duration: Double)
    case trackEnded(engineInstanceID: UUID, position: Double, duration: Double)
    case error(engineInstanceID: UUID, message: String)
}

// MARK: - QQMusicWebRuntime

/// Lazy `@MainActor` host for QQ Music playback inside a hidden `WKWebView`.
/// QQ Music's web player (`y.qq.com/n/ryqq_v2/player`) streams `.m4a` chunks via `fetch()`
/// and decodes/plays them via Web Audio API (`AudioContext`) rather than `<audio>.src`.
/// This runtime intercepts `window.open`, auto-dismisses the autoplay confirmation modal,
/// monitors `AudioContext` + player DOM state/clock, and bridges transport controls.
@MainActor
public final class QQMusicWebRuntime: NSObject {
    public static let messageHandlerName = "mlogQQBridge"

    public let dataStore: WKWebsiteDataStore
    public private(set) var engineInstanceID: UUID = UUID()
    public private(set) var webView: WKWebView?
    public private(set) var isReady: Bool = false
    public private(set) var isNavigating: Bool = false
    public private(set) var activeSongMid: String = ""

    private weak var hostContainerView: NSView?
    private var readyWaiters: [CheckedContinuation<Void, Error>] = []

    public var onEvent: ((QQMusicBridgeInboundEvent) -> Void)?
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
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        // 1. Inject early at document start to observe Audio, AudioContext, and window.open.
        let hookJS = Self.buildAudioHookScript(engineInstanceID: instanceID)
        let hookScript = WKUserScript(source: hookJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        config.userContentController.addUserScript(hookScript)

        // 2. Inject main playback bridge at document end.
        let bridgeJS = Self.buildBridgeScript(engineInstanceID: instanceID)
        let bridgeScript = WKUserScript(source: bridgeJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        config.userContentController.addUserScript(bridgeScript)

        config.userContentController.add(self, name: Self.messageHandlerName)

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 100, height: 100), configuration: config)
        wv.customUserAgent = QQMusicCookieAuth.desktopSafariUserAgent
        wv.navigationDelegate = self
        wv.uiDelegate = self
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
        if let url = URL(string: "\(QQMusicCookieAuth.origin)/n/ryqq_v2/player") {
            AppLogger.shared.log(category: .engine, level: .info, message: "[QQMusicWeb] 预热隐藏播放器页面: \(url.path)")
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

    /// Navigates to `y.qq.com/n/ryqq_v2/songDetail/{songMid}` so the bridge waits for React hydration,
    /// clicks the official Play button, and transitions into `/n/ryqq_v2/player`.
    public func navigateToSong(songMid: String) {
        let wv = ensureWebView()
        activeSongMid = songMid
        guard let url = URL(string: "\(QQMusicCookieAuth.origin)/n/ryqq_v2/songDetail/\(songMid)") else { return }
        AppLogger.shared.log(category: .engine, level: .info, message: "[QQMusicWeb] 导航至歌曲详情页准备起播: songMid=\(songMid)")
        isNavigating = true
        wv.load(URLRequest(url: url))
    }

    public func isolateAndReset() {
        failReadyWaiters(with: CoreError.cancelled)
        if let wv = webView {
            wv.stopLoading()
            wv.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageHandlerName)
            wv.navigationDelegate = nil
            wv.uiDelegate = nil
            wv.removeFromSuperview()
        }
        webView = nil
        engineInstanceID = UUID()
        isReady = false
        isNavigating = false
        activeSongMid = ""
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

    // MARK: - Early Audio, AudioContext & Window.open Hook (`atDocumentStart`)

    private static func buildAudioHookScript(engineInstanceID: UUID) -> String {
        """
        (function() {
            'use strict';
            if (window.__mlogQQHookInstalled) return;
            window.__mlogQQHookInstalled = true;

            const EID = '\(engineInstanceID.uuidString)';
            const HANDLER = '\(messageHandlerName)';

            window.__mlogQQCapturedAudios = [];
            window.__mlogQQAudioContexts = [];
            window.__mlogQQWindowOpenCount = 0;

            function postDiag(msg) {
                try {
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers[HANDLER]) {
                        window.webkit.messageHandlers[HANDLER].postMessage({
                            type: 'diag',
                            engineInstanceID: EID,
                            message: String(msg)
                        });
                    }
                } catch(e) {}
            }

            window.addEventListener('error', function(ev) {
                postDiag('JS error: ' + (ev && ev.message ? ev.message : String(ev)));
            });
            window.addEventListener('unhandledrejection', function(ev) {
                const r = ev && ev.reason;
                postDiag('JS unhandledrejection: ' + (r && r.message ? r.message : String(r)));
            });

            window.__mlogQQTrackAudio = function(el) {
                if (!el) return;
                if (window.__mlogQQCapturedAudios.indexOf(el) === -1) {
                    window.__mlogQQCapturedAudios.push(el);
                    if (window.__mlogQQCapturedAudios.length > 12) {
                        window.__mlogQQCapturedAudios.shift();
                    }
                }
                if (typeof window.__mlogQQOnAudioCaptured === 'function') {
                    try { window.__mlogQQOnAudioCaptured(el); } catch(e) {}
                }
            };

            // Track Web Audio API AudioContext instances (QQ Music streams m4a chunks into Web Audio)
            function wrapAudioContext(name) {
                const OrigCtx = window[name];
                if (typeof OrigCtx !== 'function') return;
                const Wrapped = function() {
                    const ctx = new (Function.prototype.bind.apply(OrigCtx, [null].concat(Array.prototype.slice.call(arguments))))();
                    if (window.__mlogQQAudioContexts.indexOf(ctx) === -1) {
                        window.__mlogQQAudioContexts.push(ctx);
                        postDiag('捕获到 ' + name + ' (state=' + ctx.state + ')');
                        try {
                            ctx.addEventListener('statechange', function() {
                                postDiag(name + ' 状态变更: ' + ctx.state);
                            });
                        } catch(e) {}
                    }
                    return ctx;
                };
                Wrapped.prototype = OrigCtx.prototype;
                window[name] = Wrapped;
            }
            wrapAudioContext('AudioContext');
            wrapAudioContext('webkitAudioContext');

            // Hook `new Audio(...)`
            const OrigAudio = window.Audio;
            if (typeof OrigAudio === 'function') {
                window.Audio = function(src) {
                    const inst = (src !== undefined) ? new OrigAudio(src) : new OrigAudio();
                    window.__mlogQQTrackAudio(inst);
                    return inst;
                };
                window.Audio.prototype = OrigAudio.prototype;
            }

            // Hook `document.createElement('audio')`
            const origCreateElement = Document.prototype.createElement;
            if (typeof origCreateElement === 'function') {
                Document.prototype.createElement = function(tagName, options) {
                    const el = origCreateElement.call(this, tagName, options);
                    if (typeof tagName === 'string' && tagName.toLowerCase() === 'audio') {
                        window.__mlogQQTrackAudio(el);
                    }
                    return el;
                };
            }

            // Hook `HTMLMediaElement.prototype.play`
            const origPlay = HTMLMediaElement.prototype.play;
            if (typeof origPlay === 'function') {
                HTMLMediaElement.prototype.play = function() {
                    if (this && this.tagName && this.tagName.toLowerCase() === 'audio') {
                        window.__mlogQQTrackAudio(this);
                    }
                    return origPlay.apply(this, arguments);
                };
            }

            // Observe `window.open`
            const origOpen = window.open;
            if (typeof origOpen === 'function') {
                window.open = function(url, target, features) {
                    window.__mlogQQWindowOpenCount++;
                    postDiag('window.open intercepted: url=' + String(url || '') + ' target=' + String(target || ''));
                    return origOpen.apply(this, arguments);
                };
            }
        })();
        """
    }

    // MARK: - Main Playback Bridge (`atDocumentEnd`)

    private static func buildBridgeScript(engineInstanceID: UUID) -> String {
        """
        (function() {
            'use strict';
            if (window.__mlogQQInstalled) return;
            window.__mlogQQInstalled = true;
            const EID = '\(engineInstanceID.uuidString)';
            const HANDLER = '\(messageHandlerName)';

            function post(type, payload) {
                try {
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers[HANDLER]) {
                        window.webkit.messageHandlers[HANDLER].postMessage(Object.assign({ type: type, engineInstanceID: EID }, payload || {}));
                    }
                } catch(e) {}
            }

            function diag(msg) {
                post('diag', { message: String(msg) });
            }

            function isSongDetailPage() {
                return window.location.pathname.indexOf('/songDetail/') !== -1;
            }

            function isPlayerPage() {
                return window.location.pathname.indexOf('/player') !== -1;
            }

            function getAllAudios() {
                const list = [];
                const domAudios = document.querySelectorAll('audio');
                for (let i = 0; i < domAudios.length; i++) {
                    if (list.indexOf(domAudios[i]) === -1) list.push(domAudios[i]);
                }
                const captured = window.__mlogQQCapturedAudios || [];
                for (let i = 0; i < captured.length; i++) {
                    if (captured[i] && list.indexOf(captured[i]) === -1) list.push(captured[i]);
                }
                return list;
            }

            function getActiveAudioWithSrc() {
                const all = getAllAudios();
                for (let i = all.length - 1; i >= 0; i--) {
                    if (!all[i].paused && (all[i].currentSrc || all[i].src)) return all[i];
                }
                for (let i = all.length - 1; i >= 0; i--) {
                    if (all[i].currentSrc || all[i].src) return all[i];
                }
                return null;
            }

            function isPlayerDOMPlaying() {
                return !!document.querySelector('.btn_big_play--pause');
            }

            function parseClockToSeconds(str) {
                if (!str) return 0;
                const parts = str.trim().split(':').map(function(p) { return parseInt(p, 10); });
                if (parts.some(isNaN)) return 0;
                if (parts.length === 2) return parts[0] * 60 + parts[1];
                if (parts.length === 3) return parts[0] * 3600 + parts[1] * 60 + parts[2];
                return 0;
            }

            function parsePlayerDOMTime() {
                const timeEl = document.querySelector('.player_music__time');
                if (!timeEl) return { position: 0, duration: 0 };
                const txt = (timeEl.textContent || '').trim();
                const segs = txt.split('/');
                if (segs.length < 2) return { position: 0, duration: 0 };
                return {
                    position: parseClockToSeconds(segs[0]),
                    duration: parseClockToSeconds(segs[1])
                };
            }

            function readCurrentMeta(audioEl) {
                try {
                    const ms = navigator.mediaSession && navigator.mediaSession.metadata;
                    const titleEl = document.querySelector('.player_music__info a[href*="songDetail"], .player_music__info a[title], .songlist__songname_txt a');
                    const artistEl = document.querySelector('.player_music__info a[href*="singerDetail"], .player_music__info .playlist__author');
                    const title = (ms && ms.title) || (titleEl && titleEl.textContent ? titleEl.textContent.trim() : '');
                    const artist = (ms && ms.artist) || (artistEl && artistEl.textContent ? artistEl.textContent.trim() : '');
                    const artwork = (ms && ms.artwork && ms.artwork.length > 0) ? ms.artwork[ms.artwork.length - 1].src : '';
                    let duration = (audioEl && isFinite(audioEl.duration) && audioEl.duration > 0) ? audioEl.duration : 0;
                    if (duration <= 0) {
                        duration = parsePlayerDOMTime().duration;
                    }
                    return { songMid: '', title: title, artist: artist, artwork: artwork, duration: duration };
                } catch(e) {
                    return { songMid: '', title: '', artist: '', artwork: '', duration: 0 };
                }
            }

            function resumeSuspendedAudioContexts() {
                const ctxs = window.__mlogQQAudioContexts || [];
                for (let i = 0; i < ctxs.length; i++) {
                    if (ctxs[i] && ctxs[i].state === 'suspended' && typeof ctxs[i].resume === 'function') {
                        ctxs[i].resume().catch(function(){});
                    }
                }
            }

            const boundAudios = new WeakSet();
            let lastMetaKey = '';
            let lastTrackKey = '';
            let lastEmittedState = '';
            let lastDOMPos = 0;
            let lastDOMDur = 0;
            let lastEndedAt = 0;
            let shouldAutoPlay = isPlayerPage();
            let pageMountedAt = Date.now();
            let detailClickCount = 0;
            let detailFallbackScheduled = false;
            let initialStorageSig = '';
            let playerPlayClickCount = 0;
            let lastPlayerClickAt = 0;
            let lastPopupClickAt = 0;

            function snapshotStorage() {
                try {
                    const parts = [];
                    for (let i = 0; i < localStorage.length; i++) {
                        const k = localStorage.key(i);
                        const v = localStorage.getItem(k) || '';
                        parts.push(k + ':' + v.length + ':' + v.slice(0, 24));
                    }
                    parts.sort();
                    return parts.join('|');
                } catch(e) {
                    return '';
                }
            }
            initialStorageSig = snapshotStorage();

            function isReactHydrated(el) {
                let cur = el;
                for (let depth = 0; depth < 5 && cur; depth++) {
                    try {
                        const keys = Object.keys(cur);
                        for (let i = 0; i < keys.length; i++) {
                            const k = keys[i];
                            if (k.indexOf('__reactProps$') === 0 ||
                                k.indexOf('__reactFiber$') === 0 ||
                                k.indexOf('__reactEventHandlers$') === 0) {
                                return true;
                            }
                        }
                    } catch(e) {}
                    cur = cur.parentElement;
                }
                return false;
            }

            function findSongDetailPlayButton() {
                const direct = document.querySelector('a.mod_btn_green, button.mod_btn_green, [class*="mod_btn_green"]');
                if (direct) {
                    const txt = (direct.textContent || '').trim();
                    if (txt.indexOf('播放') !== -1 && txt.indexOf('客户端') === -1) {
                        return direct;
                    }
                }
                const candidates = document.querySelectorAll('a, button');
                for (let i = 0; i < candidates.length; i++) {
                    const el = candidates[i];
                    const txt = (el.textContent || '').trim();
                    if (txt === '播放' || (txt.indexOf('播放') === 0 && txt.indexOf('MV') === -1 && txt.indexOf('客户端') === -1 && txt.indexOf('下载') === -1)) {
                        return el;
                    }
                }
                return null;
            }

            function triggerSongDetailPlayIfNeeded() {
                if (!isSongDetailPage()) return;
                if (window.__mlogQQWindowOpenCount > 0) return;
                if (detailClickCount >= 6) return;

                const btn = findSongDetailPlayButton();
                if (!btn) return;

                const hydrated = isReactHydrated(btn);
                const elapsed = Date.now() - pageMountedAt;
                if (!hydrated && elapsed < 2500) {
                    return;
                }

                detailClickCount++;
                shouldAutoPlay = true;
                diag('songDetail 点击播放按钮 (第 ' + detailClickCount + ' 次, hydrated=' + hydrated + ', elapsed=' + elapsed + 'ms)');
                try {
                    btn.click();
                } catch(e) {
                    diag('songDetail 点击播放按钮异常: ' + e.message);
                }

                const nowSig = snapshotStorage();
                const storageChanged = (nowSig !== initialStorageSig);
                if ((storageChanged || detailClickCount >= 3) && !detailFallbackScheduled) {
                    detailFallbackScheduled = true;
                    setTimeout(function() {
                        if (isSongDetailPage() && window.__mlogQQWindowOpenCount === 0) {
                            diag('songDetail 未触发 window.open，直接跳转到 /n/ryqq_v2/player');
                            window.location.href = '/n/ryqq_v2/player';
                        }
                    }, 1200);
                }
            }

            function clickPlayerPopupPlayIfNeeded() {
                if (!isPlayerPage()) return false;
                const now = Date.now();
                if (now - lastPopupClickAt < 1000) return false;
                const candidates = document.querySelectorAll('a, button, [role="button"]');
                for (let i = 0; i < candidates.length; i++) {
                    const el = candidates[i];
                    const txt = (el.textContent || '').replace(/\\s+/g, '').trim();
                    if (txt === '开始播放' || txt === '继续播放' || txt === '立即播放') {
                        const st = window.getComputedStyle(el);
                        if (st && st.display !== 'none' && st.visibility !== 'hidden' && st.opacity !== '0') {
                            lastPopupClickAt = now;
                            diag('检测到播放器提示弹窗，自动点击: ' + txt);
                            resumeSuspendedAudioContexts();
                            try { el.click(); } catch(e) {}
                            return true;
                        }
                    }
                }
                return false;
            }

            function emitMetaIfChanged(audioEl) {
                const m = readCurrentMeta(audioEl);
                const key = m.title + '|' + m.artist + '|' + Math.round(m.duration);
                if (m.title && key !== lastMetaKey) {
                    lastMetaKey = key;
                    lastTrackKey = m.title + '|' + m.artist;
                    post('itemChanged', m);
                }
            }

            function emitStateIfChanged(st) {
                if (lastEmittedState !== st) {
                    lastEmittedState = st;
                    post('stateChanged', { state: st });
                }
            }

            function syncDOMPlaybackState() {
                if (!isPlayerPage()) return;
                // If an HTMLAudioElement with a real src is active, its native events handle state/time.
                const activeAudio = getActiveAudioWithSrc();
                if (activeAudio) return;

                const domPlaying = isPlayerDOMPlaying();
                const t = parsePlayerDOMTime();

                if (domPlaying) {
                    resumeSuspendedAudioContexts();

                    // Detect seamless auto-advance inside QQ Music's own web queue
                    // (DOM play button stays in "pause" state so the ended transition is missed).
                    const now = Date.now();
                    if (lastEmittedState === 'playing' && now - lastEndedAt > 4000) {
                        const m = readCurrentMeta(null);
                        const trackKey = m.title ? (m.title + '|' + m.artist) : '';
                        const clockRolledBackNearEnd = (lastDOMDur > 15 && lastDOMPos >= lastDOMDur - 4 && t.duration > 0 && t.position < 5);
                        const trackChangedWhilePlaying = (lastTrackKey !== '' && trackKey !== '' && trackKey !== lastTrackKey && lastDOMPos > 3 && now - pageMountedAt > 3000);
                        if (clockRolledBackNearEnd || trackChangedWhilePlaying) {
                            lastEndedAt = now;
                            const endedPos = lastDOMPos;
                            const endedDur = lastDOMDur;
                            lastDOMPos = t.position;
                            lastDOMDur = t.duration;
                            lastEmittedState = 'idle';
                            if (m.title) {
                                lastMetaKey = m.title + '|' + m.artist + '|' + Math.round(m.duration);
                                lastTrackKey = trackKey;
                            }
                            diag('检测到网页播放器自动切歌，触发 trackEnded (reason=' + (clockRolledBackNearEnd ? 'clock' : 'meta') + ', prevPos=' + endedPos + '/' + endedDur + ')');
                            post('trackEnded', { position: endedPos, duration: endedDur });
                            return;
                        }
                    }

                    emitMetaIfChanged(null);
                    emitStateIfChanged('playing');
                    if (t.duration > 0) {
                        lastDOMPos = t.position;
                        lastDOMDur = t.duration;
                        post('timeUpdate', { position: t.position, duration: t.duration });
                    }
                } else if (lastEmittedState === 'playing') {
                    if (lastDOMDur > 0 && lastDOMPos >= lastDOMDur - 2) {
                        const now = Date.now();
                        if (now - lastEndedAt > 4000) {
                            lastEndedAt = now;
                            lastEmittedState = 'idle';
                            post('trackEnded', { position: lastDOMPos, duration: lastDOMDur });
                        }
                    } else {
                        emitStateIfChanged('paused');
                    }
                }
            }

            function tryAutoPlay() {
                if (!shouldAutoPlay || !isPlayerPage()) return;

                // Always dismiss the "由于您的浏览器设置，音乐无法自动播放" modal first
                if (clickPlayerPopupPlayIfNeeded()) {
                    return;
                }

                // If QQ Music player is ALREADY playing (Web Audio or HTMLAudio), do NOT click anything!
                if (isPlayerDOMPlaying()) {
                    resumeSuspendedAudioContexts();
                    return;
                }

                const activeAudio = getActiveAudioWithSrc();
                if (activeAudio && activeAudio.paused) {
                    activeAudio.play().catch(function(){});
                    return;
                }

                if (playerPlayClickCount < 3) {
                    const now = Date.now();
                    if (now - pageMountedAt < 1200) return;
                    if (now - lastPlayerClickAt < 1800) return;
                    const playBtn = document.querySelector('.btn_big_play:not(.btn_big_play--pause)');
                    if (playBtn && isReactHydrated(playBtn)) {
                        lastPlayerClickAt = now;
                        playerPlayClickCount++;
                        diag('player 页点击主播放按钮 (第 ' + playerPlayClickCount + ' 次)');
                        resumeSuspendedAudioContexts();
                        try { playBtn.click(); } catch(e) {}
                    }
                }
            }

            function bindSingleAudio(a) {
                if (!a || boundAudios.has(a)) return;
                boundAudios.add(a);

                a.addEventListener('loadedmetadata', function() {
                    if (a.currentSrc || a.src) tryAutoPlay();
                });
                a.addEventListener('canplay', function() {
                    if (a.currentSrc || a.src) tryAutoPlay();
                });
                a.addEventListener('playing', function() {
                    if (!(a.currentSrc || a.src)) return;
                    emitMetaIfChanged(a);
                    emitStateIfChanged('playing');
                });
                a.addEventListener('pause', function() {
                    if (!(a.currentSrc || a.src)) return;
                    emitStateIfChanged('paused');
                });
                a.addEventListener('waiting', function() {
                    if (!(a.currentSrc || a.src)) return;
                    emitStateIfChanged('buffering');
                });
                a.addEventListener('timeupdate', function() {
                    if (!(a.currentSrc || a.src)) return;
                    emitMetaIfChanged(a);
                    if (!a.paused) emitStateIfChanged('playing');
                    post('timeUpdate', {
                        position: isFinite(a.currentTime) ? a.currentTime : 0,
                        duration: isFinite(a.duration) ? a.duration : 0
                    });
                });
                a.addEventListener('ended', function() {
                    if (!(a.currentSrc || a.src)) return;
                    post('trackEnded', {
                        position: isFinite(a.currentTime) ? a.currentTime : 0,
                        duration: isFinite(a.duration) ? a.duration : 0
                    });
                });
                a.addEventListener('error', function() {
                    if (!(a.currentSrc || a.src)) return;
                    const code = a.error ? a.error.code : 0;
                    post('error', { message: 'QQ 音乐网页音频播放失败（错误码 ' + code + '）' });
                });
            }

            function bindAllAudios() {
                const all = getAllAudios();
                for (let i = 0; i < all.length; i++) {
                    bindSingleAudio(all[i]);
                }
            }

            window.__mlogQQOnAudioCaptured = function(el) {
                bindSingleAudio(el);
            };

            function clickSliderAtRatio(selector, ratio) {
                const el = document.querySelector(selector);
                if (!el) return false;
                const rect = el.getBoundingClientRect();
                if (!rect || rect.width <= 0) return false;
                const clamped = Math.min(1, Math.max(0, ratio));
                const clientX = rect.left + rect.width * clamped;
                const clientY = rect.top + rect.height / 2;
                const opts = { bubbles: true, cancelable: true, clientX: clientX, clientY: clientY };
                el.dispatchEvent(new MouseEvent('mousedown', opts));
                el.dispatchEvent(new MouseEvent('mouseup', opts));
                el.dispatchEvent(new MouseEvent('click', opts));
                return true;
            }

            window.__mlogQQ = {
                play: function() {
                    shouldAutoPlay = true;
                    resumeSuspendedAudioContexts();
                    if (clickPlayerPopupPlayIfNeeded()) return { ok: true };
                    if (isPlayerDOMPlaying()) return { ok: true };
                    const a = getActiveAudioWithSrc();
                    if (a) { a.play().catch(function(){}); return { ok: true }; }
                    const btn = document.querySelector('.btn_big_play:not(.btn_big_play--pause)');
                    if (btn) { btn.click(); return { ok: true }; }
                    return { ok: false, error: 'NO_PLAYER' };
                },
                pause: function() {
                    shouldAutoPlay = false;
                    const a = getActiveAudioWithSrc();
                    if (a) { a.pause(); return { ok: true }; }
                    const btn = document.querySelector('.btn_big_play--pause');
                    if (btn) { btn.click(); return { ok: true }; }
                    return { ok: false, error: 'NO_PLAYER' };
                },
                stop: function() {
                    shouldAutoPlay = false;
                    const a = getActiveAudioWithSrc();
                    if (a) {
                        a.pause();
                        try { a.currentTime = 0; } catch(e) {}
                        return { ok: true };
                    }
                    const btn = document.querySelector('.btn_big_play--pause');
                    if (btn) { btn.click(); }
                    return { ok: true };
                },
                seek: function(seconds) {
                    const a = getActiveAudioWithSrc();
                    if (a && isFinite(seconds)) {
                        a.currentTime = Math.max(0, seconds);
                        return { ok: true };
                    }
                    const t = parsePlayerDOMTime();
                    if (t.duration > 0 && isFinite(seconds)) {
                        const ok = clickSliderAtRatio('.player_progress__inner', seconds / t.duration)
                            || clickSliderAtRatio('.player_progress', seconds / t.duration);
                        return ok ? { ok: true } : { ok: false, error: 'NO_SLIDER' };
                    }
                    return { ok: false, error: 'NO_PLAYER' };
                },
                setVolume: function(vol) {
                    const clamped = Math.min(1, Math.max(0, vol));
                    const a = getActiveAudioWithSrc();
                    if (a) {
                        a.volume = clamped;
                        return { ok: true };
                    }
                    clickSliderAtRatio('.player_voice__inner', clamped)
                        || clickSliderAtRatio('.player_progress__inner--voice', clamped);
                    return { ok: true };
                },
                next: function() {
                    const btn = document.querySelector('.btn_big_next, a[title*="下一首"]');
                    if (btn) { btn.click(); return { ok: true }; }
                    return { ok: false, error: 'NO_NEXT' };
                },
                previous: function() {
                    const btn = document.querySelector('.btn_big_prev, a[title*="上一首"]');
                    if (btn) { btn.click(); return { ok: true }; }
                    return { ok: false, error: 'NO_PREV' };
                }
            };

            diag('bridge 已注入: path=' + window.location.pathname);

            setInterval(function() {
                triggerSongDetailPlayIfNeeded();
                bindAllAudios();
                if (isPlayerPage()) {
                    tryAutoPlay();
                    syncDOMPlaybackState();
                }
            }, 400);

            bindAllAudios();
            triggerSongDetailPlayIfNeeded();
            post('ready', {});
        })();
        """
    }
}

// MARK: - WKScriptMessageHandler

extension QQMusicWebRuntime: WKScriptMessageHandler {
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
        case "diag":
            if let msg = dict["message"] as? String, !msg.isEmpty {
                AppLogger.shared.log(category: .engine, level: .info, message: "[QQMusicWeb] \(msg)")
            }
        case "ready":
            isReady = true
            resumeReadyWaiters()
            onEvent?(.ready(engineInstanceID: eid))
        case "stateChanged":
            let state = dict["state"] as? String ?? "idle"
            onEvent?(.stateChanged(engineInstanceID: eid, state: state))
        case "timeUpdate":
            let pos = dict["position"] as? Double ?? 0
            let dur = dict["duration"] as? Double ?? 0
            onEvent?(.timeUpdate(engineInstanceID: eid, position: pos, duration: dur))
        case "itemChanged":
            let reportedMid = (dict["songMid"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeSongMid
            onEvent?(.itemChanged(
                engineInstanceID: eid,
                songMid: reportedMid,
                title: dict["title"] as? String ?? "",
                artist: dict["artist"] as? String ?? "",
                artworkURL: dict["artwork"] as? String ?? "",
                duration: dict["duration"] as? Double ?? 0
            ))
        case "trackEnded":
            onEvent?(.trackEnded(
                engineInstanceID: eid,
                position: dict["position"] as? Double ?? 0,
                duration: dict["duration"] as? Double ?? 0
            ))
        case "error":
            onEvent?(.error(engineInstanceID: eid, message: dict["message"] as? String ?? "QQ 音乐播放错误"))
        default:
            break
        }
    }
}

// MARK: - WKNavigationDelegate

extension QQMusicWebRuntime: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isNavigating = false
        let path = webView.url?.path ?? "(nil)"
        AppLogger.shared.log(category: .engine, level: .info, message: "[QQMusicWeb] 页面加载完成: \(path)")
        if !isReady, webView.url?.host?.lowercased().contains("y.qq.com") == true {
            isReady = true
            resumeReadyWaiters()
            onEvent?(.ready(engineInstanceID: engineInstanceID))
        }
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        isNavigating = false
        AppLogger.shared.log(category: .engine, level: .warn, message: "[QQMusicWeb] 页面加载失败: \(error.localizedDescription)")
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        isNavigating = false
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
            return
        }
        AppLogger.shared.log(category: .engine, level: .warn, message: "[QQMusicWeb] 页面临时导航失败: \(error.localizedDescription)")
        failReadyWaiters(with: error)
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let crashedID = engineInstanceID
        isReady = false
        isNavigating = false
        AppLogger.shared.log(category: .engine, level: .error, message: "[QQMusicWeb] WebContent 进程意外终止")
        onProcessTerminated?(crashedID)
    }
}

// MARK: - WKUIDelegate

extension QQMusicWebRuntime: WKUIDelegate {
    /// Intercepts `window.open('/n/ryqq_v2/player', ...)` triggered by clicking Play on `songDetail`
    /// and loads the player directly inside our single hidden WebView.
    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let targetURL = navigationAction.request.url?.absoluteString ?? "(nil)"
        AppLogger.shared.log(category: .engine, level: .info, message: "[QQMusicWeb] WKUIDelegate 拦截弹窗请求: \(targetURL)")
        if navigationAction.targetFrame == nil,
           let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            webView.load(navigationAction.request)
        }
        return nil
    }
}
