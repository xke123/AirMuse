import Foundation
import Domain
import Infrastructure

// MARK: - YouTubeMusicWebEngine

/// Core V2 playback engine bridging `PlaybackEngineProtocol` to a lazy `YouTubeMusicWebRuntime`.
/// Suppresses `trackEnded` and position updates during ads so lyrics/progress stay accurate.
public actor YouTubeMusicWebEngine: PlaybackEngineProtocol {
    private let runtime: YouTubeMusicWebRuntime
    private var activeSessionContext: SessionContext?
    private var activePlayContext: PlaybackOperationContext?
    private var continuations: [UUID: AsyncStream<EngineEvent>.Continuation] = [:]

    public init(runtime: YouTubeMusicWebRuntime) {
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
        await MainActor.run {
            runtime.loadIfNeeded()
        }
        try await runtime.waitUntilReady(deadlineSeconds: deadlineSeconds)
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
        case .playItem(let id, _, _):
            activePlayContext = context
            await MainActor.run {
                runtime.navigateToWatch(videoID: id)
            }
            _ = try? await runtime.callBridgeScript("return window.__mlogYTM ? window.__mlogYTM.play() : { ok: true };")

        case .play:
            _ = try await runtime.callBridgeScript("return window.__mlogYTM ? window.__mlogYTM.play() : { ok: false, error: 'NO_PLAYER' };")

        case .pause:
            _ = try await runtime.callBridgeScript("return window.__mlogYTM ? window.__mlogYTM.pause() : { ok: false, error: 'NO_PLAYER' };")

        case .stop:
            _ = try? await runtime.callBridgeScript("return window.__mlogYTM ? window.__mlogYTM.stop() : { ok: true };")

        case .seek(let seconds):
            let res = try await runtime.callBridgeScript(
                "return window.__mlogYTM ? window.__mlogYTM.seek(seconds) : { ok: false, error: 'NO_PLAYER' };",
                numberArgs: ["seconds": seconds]
            )
            if !res.ok && res.error == "AD_PLAYING" {
                throw CoreError.unsupported("广告播放期间暂不支持拖动进度")
            }

        case .setVolume(let volume):
            _ = try? await runtime.callBridgeScript(
                "return window.__mlogYTM ? window.__mlogYTM.setVolume(vol) : { ok: false };",
                numberArgs: ["vol": Double(volume)]
            )

        case .skipNext:
            _ = try await runtime.callBridgeScript("return window.__mlogYTM ? window.__mlogYTM.next() : { ok: false, error: 'NO_NEXT' };")

        case .skipPrevious:
            _ = try await runtime.callBridgeScript("return window.__mlogYTM ? window.__mlogYTM.previous() : { ok: false, error: 'NO_PREV' };")
        }
    }

    public func isolateAndReset() async {
        activeSessionContext = nil
        activePlayContext = nil
        await MainActor.run {
            runtime.isolateAndReset()
        }
    }

    // MARK: - Event Translation

    private func handleInboundEvent(_ event: YouTubeMusicBridgeInboundEvent) {
        switch event {
        case .ready(let eid):
            broadcast(.readinessChanged(engineInstanceID: eid, isReady: true, isAuthorized: true))

        case .stateChanged(_, let state, let isAdPlaying):
            guard let ctx = activePlayContext else { return }
            if isAdPlaying {
                broadcast(.stateChanged(context: ctx, status: .buffering))
                return
            }
            let status: PlaybackTransportStatus = switch state {
            case "playing": .playing
            case "paused": .paused
            case "buffering": .buffering
            default: .idle
            }
            broadcast(.stateChanged(context: ctx, status: status))

        case .timeUpdate(_, let position, let duration, let isAdPlaying):
            guard !isAdPlaying, let ctx = activePlayContext else { return }
            broadcast(.positionUpdated(context: ctx, positionSeconds: position, durationSeconds: duration))

        case .itemChanged(_, let videoID, let title, let artist, let artworkURL, let duration):
            guard let ctx = activePlayContext else { return }
            broadcast(.itemChanged(
                context: ctx,
                trackID: videoID,
                title: title,
                artist: artist,
                albumTitle: "",
                artworkURL: artworkURL,
                durationSeconds: duration
            ))

        case .trackEnded(_, let position, let duration, let isAdPlaying):
            // Suppress track-ended signals emitted when an ad finishes.
            guard !isAdPlaying, let ctx = activePlayContext else { return }
            broadcast(.trackEnded(context: ctx, positionSeconds: position, durationSeconds: duration))

        case .error(_, let message):
            guard let ctx = activePlayContext else { return }
            broadcast(.stateChanged(context: ctx, status: .failed(message)))
        }
    }

    private func handleProcessTerminated(crashedEngineID: UUID) {
        broadcast(.crashed(engineInstanceID: crashedEngineID, reason: "YouTube Music WebContent process terminated"))
    }
}
