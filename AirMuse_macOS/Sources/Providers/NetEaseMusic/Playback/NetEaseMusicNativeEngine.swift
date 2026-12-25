import AVFoundation
import Foundation
import Domain
import Infrastructure

// MARK: - NetEaseAVPlayerEvent

public enum NetEaseAVPlayerEvent: Sendable, Equatable {
    case stateChanged(PlaybackTransportStatus)
    case positionUpdated(positionSeconds: Double, durationSeconds: Double)
    case trackEnded(positionSeconds: Double, durationSeconds: Double)
    case playbackFailed(message: String)
}

// MARK: - NetEaseAVPlayerHost

/// `@MainActor` wrapper around `AVPlayer` for streaming NetEase Cloud Music CDN audio URLs
/// with zero WebKit overhead, exact time/end observation, and custom `Referer`/`User-Agent` headers.
@MainActor
public final class NetEaseAVPlayerHost {
    private var player: AVPlayer?
    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?

    public private(set) var lastPositionSeconds: Double = 0
    public private(set) var lastDurationSeconds: Double = 0
    public private(set) var hasLoadedItem: Bool = false
    private var isExplicitlyPaused: Bool = false

    public var onEvent: ((NetEaseAVPlayerEvent) -> Void)?

    public init() {}

    deinit {
        // Observers are explicitly torn down via reset() on MainActor.
    }

    public func loadAndPlay(url: URL, startAtSeconds: Double = 0, volume: Float = 1.0) {
        tearDownCurrentItemObservers()

        let headers: [String: String] = [
            "Referer": "\(NetEaseMusicCookieAuth.origin)/",
            "User-Agent": NetEaseMusicCookieAuth.desktopSafariUserAgent
        ]
        let asset = AVURLAsset(
            url: url,
            options: ["AVURLAssetHTTPHeaderFieldsKey": headers]
        )
        let item = AVPlayerItem(asset: asset)

        let avPlayer: AVPlayer
        if let existing = player {
            avPlayer = existing
            avPlayer.replaceCurrentItem(with: item)
        } else {
            avPlayer = AVPlayer(playerItem: item)
            avPlayer.automaticallyWaitsToMinimizeStalling = true
            self.player = avPlayer
            installPlayerObservers(on: avPlayer)
        }

        avPlayer.volume = min(1.0, max(0.0, volume))
        hasLoadedItem = true
        isExplicitlyPaused = false
        lastPositionSeconds = max(0, startAtSeconds)
        lastDurationSeconds = 0

        installItemObservers(on: item)

        if startAtSeconds > 0.5 {
            let target = CMTime(seconds: startAtSeconds, preferredTimescale: 600)
            avPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak item] finished in
                guard finished else { return }
                Task { @MainActor [weak self, weak item] in
                    guard let self, let item,
                          !self.isExplicitlyPaused,
                          self.player?.currentItem === item else { return }
                    self.player?.play()
                }
            }
        } else {
            avPlayer.play()
        }
    }

    public func play() {
        isExplicitlyPaused = false
        player?.play()
    }

    public func pause() {
        isExplicitlyPaused = true
        player?.pause()
    }

    public func stop() {
        isExplicitlyPaused = true
        player?.pause()
        tearDownCurrentItemObservers()
        player?.replaceCurrentItem(with: nil)
        hasLoadedItem = false
        lastPositionSeconds = 0
        lastDurationSeconds = 0
        onEvent?(.stateChanged(.idle))
    }

    public func seek(to seconds: Double) {
        guard let player, seconds.isFinite else { return }
        let clamped = max(0, seconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        lastPositionSeconds = clamped
        onEvent?(.positionUpdated(positionSeconds: clamped, durationSeconds: lastDurationSeconds))
    }

    public func setVolume(_ volume: Float) {
        player?.volume = min(1.0, max(0.0, volume))
    }

    public func reset() {
        tearDownCurrentItemObservers()
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let token = timeObserverToken, let player {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        hasLoadedItem = false
        lastPositionSeconds = 0
        lastDurationSeconds = 0
    }

    // MARK: - Observers

    private func installPlayerObservers(on avPlayer: AVPlayer) {
        timeControlObservation = avPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self, self.hasLoadedItem else { return }
                switch status {
                case .playing:
                    self.onEvent?(.stateChanged(.playing))
                case .paused:
                    if player.currentItem?.status == .failed {
                        return
                    }
                    self.onEvent?(.stateChanged(.paused))
                case .waitingToPlayAtSpecifiedRate:
                    self.onEvent?(.stateChanged(.buffering))
                @unknown default:
                    break
                }
            }
        }

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let item = self.player?.currentItem else { return }
                let pos = time.seconds.isFinite ? max(0, time.seconds) : 0
                let rawDur = item.duration.seconds
                let dur = (rawDur.isFinite && rawDur > 0) ? rawDur : self.lastDurationSeconds
                self.lastPositionSeconds = pos
                if dur > 0 {
                    self.lastDurationSeconds = dur
                }
                self.onEvent?(.positionUpdated(positionSeconds: pos, durationSeconds: dur))
            }
        }
    }

    private func installItemObservers(on item: AVPlayerItem) {
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            let itemStatus = observedItem.status
            let errDesc = observedItem.error?.localizedDescription
            let dur = observedItem.duration.seconds
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch itemStatus {
                case .readyToPlay:
                    if dur.isFinite && dur > 0 {
                        self.lastDurationSeconds = dur
                        self.onEvent?(.positionUpdated(positionSeconds: self.lastPositionSeconds, durationSeconds: dur))
                    }
                case .failed:
                    let msg = errDesc ?? "网易云音频流加载失败"
                    self.onEvent?(.playbackFailed(message: msg))
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let dur = self.lastDurationSeconds > 0 ? self.lastDurationSeconds : self.lastPositionSeconds
                self.onEvent?(.trackEnded(positionSeconds: dur, durationSeconds: dur))
            }
        }

        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] note in
            let errDesc = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            MainActor.assumeIsolated {
                guard let self else { return }
                self.onEvent?(.playbackFailed(message: errDesc ?? "网易云音频流中断"))
            }
        }
    }

    private func tearDownCurrentItemObservers() {
        statusObservation?.invalidate()
        statusObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let failObserver {
            NotificationCenter.default.removeObserver(failObserver)
            self.failObserver = nil
        }
    }
}

// MARK: - Notifications

public extension Notification.Name {
    /// Posted on MainActor when a NetEase VIP 30-second trial clip begins playing.
    static let neteasePlaybackTrialNotice = Notification.Name("M.log.NetEasePlaybackTrialNotice")
}

// MARK: - NetEaseMusicNativeEngine

/// Native `AVPlayer`-backed `PlaybackEngineProtocol` for NetEase Cloud Music.
/// Resolves fresh CDN URLs via `NetEaseMusicWebClient`, handles VIP 30-second trial clips,
/// copyright-unavailable grey tracks, and automatic one-shot URL refresh on expired links.
public actor NetEaseMusicNativeEngine: PlaybackEngineProtocol {
    private let webClient: NetEaseMusicWebClient
    private let playerHost: NetEaseAVPlayerHost

    public private(set) var engineInstanceID: UUID = UUID()
    private var activeSessionContext: SessionContext?
    private var activePlayContext: PlaybackOperationContext?
    private var activeSongID: String?
    private var activePlayableInfo: NetEaseSongPlayableInfo?
    private var activeVolume: Float = 1.0
    private var preferredQuality: NetEaseAudioQuality = NetEaseAudioQuality.persisted
    private var loadTask: Task<Void, Never>?
    private var hasRetriedExpiredURL: Bool = false
    private var continuations: [UUID: AsyncStream<EngineEvent>.Continuation] = [:]

    public init(
        webClient: NetEaseMusicWebClient,
        playerHost: NetEaseAVPlayerHost? = nil
    ) {
        self.webClient = webClient
        if let playerHost {
            self.playerHost = playerHost
        } else {
            self.playerHost = MainActor.assumeIsolated { NetEaseAVPlayerHost() }
        }

        let host = self.playerHost
        Task { @MainActor [weak self] in
            host.onEvent = { [weak self] event in
                Task { await self?.handlePlayerEvent(event) }
            }
        }
    }

    public func setPreferredQuality(_ quality: NetEaseAudioQuality) async {
        preferredQuality = quality
        NetEaseAudioQuality.savePersisted(quality)
        await webClient.invalidatePlayableURLCache()
        AppLogger.shared.log(category: .engine, level: .info, message: "[NetEaseEngine] 切换播放音质: \(quality.detailLabel)")
    }

    public func currentPreferredQuality() -> NetEaseAudioQuality {
        preferredQuality
    }

    /// Pre-resolves the next track's CDN URL using the current preferred quality.
    public func prefetchTrack(songID: String) async {
        let trimmed = songID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await webClient.prefetchSongPlayableURL(songID: trimmed, level: preferredQuality)
    }

    /// Returns the VIP trial chorus start offset in milliseconds for synced lyric alignment, or 0 for full tracks.
    public func currentTrialOffsetMs(forSongID songID: String) -> Int64 {
        guard activeSongID == songID,
              let info = activePlayableInfo,
              info.isTrial,
              let startSec = info.freeTrialStartSec,
              startSec > 0 else {
            return 0
        }
        return Int64(startSec * 1000.0)
    }

    public func events() async -> AsyncStream<EngineEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(32)) { continuation in
            let id = UUID()
            continuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeContinuation(id: id) }
            }
        }
    }

    private func removeContinuation(id: UUID) {
        continuations.removeValue(forKey: id)
    }

    private func broadcast(_ event: EngineEvent) {
        for c in continuations.values {
            c.yield(event)
        }
    }

    public func prepare(sessionContext: SessionContext, deadlineSeconds: TimeInterval) async throws {
        activeSessionContext = sessionContext
        AppLogger.shared.log(category: .engine, level: .info, message: "[NetEaseEngine] 原生音频播放引擎已就绪")
        broadcast(.readinessChanged(engineInstanceID: engineInstanceID, isReady: true, isAuthorized: true))
    }

    public func execute(_ command: EngineCommand, context: PlaybackOperationContext) async throws {
        guard let session = activeSessionContext, session.sessionID == context.sessionID else {
            throw CoreError.staleSession
        }
        guard engineInstanceID == context.engineInstanceID else {
            throw CoreError.staleSession
        }

        switch command {
        case .playItem(let id, _, _):
            loadTask?.cancel()
            activePlayContext = context
            activeSongID = id
            activePlayableInfo = nil
            hasRetriedExpiredURL = false

            AppLogger.shared.log(category: .engine, level: .info, message: "[NetEaseEngine] 解析网易云音频直链并起播: songID=\(id)")
            broadcast(.stateChanged(context: context, status: .buffering))

            loadTask = Task { [weak self] in
                await self?.resolveAndStartTrack(songID: id, context: context, resumePosition: 0)
            }

        case .play:
            let hasItem = await MainActor.run { playerHost.hasLoadedItem }
            if hasItem {
                await MainActor.run { playerHost.play() }
            } else if let songID = activeSongID, let playCtx = activePlayContext {
                let resumePos = await MainActor.run { playerHost.lastPositionSeconds }
                loadTask?.cancel()
                loadTask = Task { [weak self] in
                    await self?.resolveAndStartTrack(songID: songID, context: playCtx, resumePosition: resumePos)
                }
            }

        case .pause:
            await MainActor.run { playerHost.pause() }

        case .stop:
            loadTask?.cancel()
            loadTask = nil
            await MainActor.run { playerHost.stop() }

        case .seek(let seconds):
            await MainActor.run { playerHost.seek(to: seconds) }

        case .setVolume(let volume):
            activeVolume = volume
            await MainActor.run { playerHost.setVolume(volume) }

        case .skipNext, .skipPrevious:
            // Queue advancement is orchestrated by PlaybackCoordinatorV2 via .playItem.
            break
        }
    }

    public func isolateAndReset() async {
        loadTask?.cancel()
        loadTask = nil
        activeSessionContext = nil
        activePlayContext = nil
        activeSongID = nil
        activePlayableInfo = nil
        hasRetriedExpiredURL = false
        engineInstanceID = UUID()
        AppLogger.shared.log(category: .engine, level: .info, message: "[NetEaseEngine] 隔离并重置网易云原生播放引擎")
        await MainActor.run {
            playerHost.reset()
        }
    }

    // MARK: - Track Resolution & Event Translation

    private func resolveAndStartTrack(
        songID: String,
        context: PlaybackOperationContext,
        resumePosition: Double
    ) async {
        do {
            let info = try await webClient.fetchSongPlayableURL(
                songID: songID,
                level: preferredQuality,
                bypassCache: hasRetriedExpiredURL
            )
            guard !Task.isCancelled, activePlayContext == context, activeSongID == songID else { return }

            activePlayableInfo = info
            guard let streamURL = info.url else {
                let reason = (info.fee == 1 || info.fee == 4)
                    ? "该歌曲为黑胶 VIP 或付费专辑曲目，当前账号暂无播放权限"
                    : "该歌曲暂无版权或暂不可播放"
                AppLogger.shared.log(category: .engine, level: .warn, message: "[NetEaseEngine] 曲目不可播: songID=\(songID), fee=\(info.fee)")
                broadcast(.stateChanged(context: context, status: .failed(reason)))
                return
            }

            if info.isTrial {
                let start = Int(info.freeTrialStartSec ?? 0)
                let end = Int(info.freeTrialEndSec ?? 30)
                let clipLen = max(1, end - start)
                AppLogger.shared.log(
                    category: .engine,
                    level: .info,
                    message: "[NetEaseEngine] VIP 试听片段起播: songID=\(songID) (\(start)s–\(end)s, \(info.audioType), \(info.bitrate / 1000)kbps)"
                )
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: .neteasePlaybackTrialNotice,
                        object: nil,
                        userInfo: [
                            "songID": songID,
                            "startSec": start,
                            "endSec": end,
                            "clipLen": clipLen
                        ]
                    )
                }
            } else {
                AppLogger.shared.log(
                    category: .engine,
                    level: .info,
                    message: "[NetEaseEngine] 音频直链就绪: songID=\(songID) (\(info.level)/\(info.audioType), \(info.bitrate / 1000)kbps)"
                )
            }

            let vol = activeVolume
            await MainActor.run {
                playerHost.loadAndPlay(url: streamURL, startAtSeconds: resumePosition, volume: vol)
            }
        } catch {
            guard !Task.isCancelled, activePlayContext == context else { return }
            AppLogger.shared.log(category: .engine, level: .error, message: "[NetEaseEngine] 获取音频直链失败: \(error.localizedDescription)")
            broadcast(.stateChanged(context: context, status: .failed("获取网易云音频地址失败：\(error.localizedDescription)")))
        }
    }

    private func handlePlayerEvent(_ event: NetEaseAVPlayerEvent) {
        guard let ctx = activePlayContext else { return }

        switch event {
        case .stateChanged(let status):
            broadcast(.stateChanged(context: ctx, status: status))

        case .positionUpdated(let pos, let dur):
            let effectiveDur: Double
            if dur > 0 {
                effectiveDur = dur
            } else if let infoDur = activePlayableInfo?.durationMs, infoDur > 0 {
                effectiveDur = Double(infoDur) / 1000.0
            } else {
                effectiveDur = 0
            }
            broadcast(.positionUpdated(context: ctx, positionSeconds: pos, durationSeconds: effectiveDur))

        case .trackEnded(let pos, let dur):
            AppLogger.shared.log(category: .engine, level: .info, message: "[NetEaseEngine] 曲目播放结束 (\(Int(pos))s / \(Int(dur))s)")
            broadcast(.trackEnded(context: ctx, positionSeconds: pos, durationSeconds: dur))

        case .playbackFailed(let message):
            // One-shot automatic URL refresh in case the temporary NetEase CDN link expired.
            if !hasRetriedExpiredURL, let songID = activeSongID {
                hasRetriedExpiredURL = true
                AppLogger.shared.log(category: .engine, level: .warn, message: "[NetEaseEngine] 音频流异常，尝试自动刷新直链: \(message)")
                loadTask?.cancel()
                loadTask = Task { [weak self] in
                    guard let self else { return }
                    let resumePos = await MainActor.run { self.playerHost.lastPositionSeconds }
                    await self.resolveAndStartTrack(songID: songID, context: ctx, resumePosition: resumePos)
                }
            } else {
                AppLogger.shared.log(category: .engine, level: .error, message: "[NetEaseEngine] 播放失败: \(message)")
                broadcast(.stateChanged(context: ctx, status: .failed(message)))
            }
        }
    }
}
