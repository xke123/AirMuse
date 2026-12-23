import Foundation
import Domain
import Infrastructure

// MARK: - QQMusicWebEngine

/// Core V2 playback engine bridging `PlaybackEngineProtocol` to a lazy `QQMusicWebRuntime`.
public actor QQMusicWebEngine: PlaybackEngineProtocol {
    private let runtime: QQMusicWebRuntime
    private var activeSessionContext: SessionContext?
    private var activePlayContext: PlaybackOperationContext?
    private var continuations: [UUID: AsyncStream<EngineEvent>.Continuation] = [:]

    public init(runtime: QQMusicWebRuntime) {
        self.runtime = runtime
        Task { @MainActor [weak self, weak runtime] in
            guard let runtime else { return }
            runtime.onEvent = { [weak self] event in
                Task { await self?.handleInboundEvent(event) }
            }
            runtime.onProcessTerminated = { [weak self] crashedID in
                Task { await self?.handleProcessTerminated(crashedEngineID: crashedID) }
            }
        }
    }

    public var engineInstanceID: UUID {
        get async {
            await MainActor.run { runtime.engineInstanceID }
        }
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
        AppLogger.shared.log(category: .engine, level: .info, message: "[QQMusicEngine] 准备播放引擎 (timeout=\(Int(deadlineSeconds))s)")
        await MainActor.run {
            runtime.loadIfNeeded()
        }
        try await runtime.waitUntilReady(deadlineSeconds: deadlineSeconds)
        AppLogger.shared.log(category: .engine, level: .info, message: "[QQMusicEngine] 播放引擎已就绪")
    }

    public func execute(_ command: EngineCommand, context: PlaybackOperationContext) async throws {
        guard let session = activeSessionContext, session.sessionID == context.sessionID else {
            throw CoreError.staleSession
        }
        let currentEngineID = await engineInstanceID
        guard currentEngineID == context.engineInstanceID else {
            throw CoreError.staleSession
        }

        switch command {
        case .playItem(let id, let kind, _):
            activePlayContext = context
            AppLogger.shared.log(category: .engine, level: .info, message: "[QQMusicEngine] 开始请求并加载曲目: \(kind) id=\(id)")
            await MainActor.run {
                runtime.navigateToSong(songMid: id)
            }

        case .play:
            _ = try await runtime.callBridgeScript("return window.__mlogQQ ? window.__mlogQQ.play() : { ok: false, error: 'NO_PLAYER' };")

        case .pause:
            _ = try await runtime.callBridgeScript("return window.__mlogQQ ? window.__mlogQQ.pause() : { ok: false, error: 'NO_PLAYER' };")

        case .stop:
            _ = try? await runtime.callBridgeScript("return window.__mlogQQ ? window.__mlogQQ.stop() : { ok: true };")

        case .seek(let seconds):
            _ = try await runtime.callBridgeScript(
                "return window.__mlogQQ ? window.__mlogQQ.seek(seconds) : { ok: false, error: 'NO_PLAYER' };",
                numberArgs: ["seconds": seconds]
            )

        case .setVolume(let volume):
            _ = try? await runtime.callBridgeScript(
                "return window.__mlogQQ ? window.__mlogQQ.setVolume(vol) : { ok: false };",
                numberArgs: ["vol": Double(volume)]
            )

        case .skipNext:
            _ = try await runtime.callBridgeScript("return window.__mlogQQ ? window.__mlogQQ.next() : { ok: false, error: 'NO_NEXT' };")

        case .skipPrevious:
            _ = try await runtime.callBridgeScript("return window.__mlogQQ ? window.__mlogQQ.previous() : { ok: false, error: 'NO_PREV' };")
        }
    }

    public func isolateAndReset() async {
        activeSessionContext = nil
        activePlayContext = nil
        AppLogger.shared.log(category: .engine, level: .info, message: "[QQMusicEngine] 隔离并重置 QQ 音乐播放引擎")
        await MainActor.run {
            runtime.isolateAndReset()
        }
    }

    // MARK: - Event Translation

    private func handleInboundEvent(_ event: QQMusicBridgeInboundEvent) {
        switch event {
        case .ready(let eid):
            broadcast(.readinessChanged(engineInstanceID: eid, isReady: true, isAuthorized: true))

        case .stateChanged(_, let state):
            guard let ctx = activePlayContext else { return }
            let status: PlaybackTransportStatus = switch state {
            case "playing": .playing
            case "paused": .paused
            case "buffering": .buffering
            default: .idle
            }
            AppLogger.shared.log(category: .engine, level: .info, message: "[QQMusicEngine] 播放状态变更: \(state)")
            broadcast(.stateChanged(context: ctx, status: status))

        case .timeUpdate(_, let position, let duration):
            guard let ctx = activePlayContext else { return }
            broadcast(.positionUpdated(context: ctx, positionSeconds: position, durationSeconds: duration))

        case .itemChanged(_, let songMid, let title, let artist, let artworkURL, let duration):
            guard let ctx = activePlayContext else { return }
            AppLogger.shared.log(category: .engine, level: .info, message: "[QQMusicEngine] 当前曲目元数据更新: \(title) - \(artist) (id=\(songMid))")
            broadcast(.itemChanged(
                context: ctx,
                trackID: songMid,
                title: title,
                artist: artist,
                albumTitle: "",
                artworkURL: artworkURL,
                durationSeconds: duration
            ))

        case .trackEnded(_, let position, let duration):
            guard let ctx = activePlayContext else { return }
            AppLogger.shared.log(category: .engine, level: .info, message: "[QQMusicEngine] 曲目播放结束 (\(Int(position))s / \(Int(duration))s)")
            broadcast(.trackEnded(context: ctx, positionSeconds: position, durationSeconds: duration))

        case .error(_, let message):
            guard let ctx = activePlayContext else { return }
            AppLogger.shared.log(category: .engine, level: .error, message: "[QQMusicEngine] 播放错误: \(message)")
            broadcast(.stateChanged(context: ctx, status: .failed(message)))
        }
    }

    private func handleProcessTerminated(crashedEngineID: UUID) {
        AppLogger.shared.log(category: .engine, level: .error, message: "[QQMusicEngine] WebContent 进程崩溃")
        broadcast(.crashed(engineInstanceID: crashedEngineID, reason: "QQ Music WebContent process terminated"))
    }
}
