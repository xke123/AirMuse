import Foundation
import Domain
import Infrastructure

// MARK: - SpotifyWebEngine

/// Core V2 playback engine bridging `PlaybackEngineProtocol` to the official Spotify Web Playback SDK
/// hosted inside `SpotifyWebRuntime`. Starts tracks via Web API `PUT /v1/me/player/play?device_id=...`.
public actor SpotifyWebEngine: PlaybackEngineProtocol {
    private let runtime: SpotifyWebRuntime
    private let webClient: SpotifyWebClient
    private let tokenProvider: @Sendable () async -> String?
    private var activeSessionContext: SessionContext?
    private var activePlayContext: PlaybackOperationContext?
    private var lastTrackID: String?
    private var continuations: [UUID: AsyncStream<EngineEvent>.Continuation] = [:]

    public init(
        runtime: SpotifyWebRuntime,
        webClient: SpotifyWebClient,
        tokenProvider: @escaping @Sendable () async -> String?
    ) {
        self.runtime = runtime
        self.webClient = webClient
        self.tokenProvider = tokenProvider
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
        if let token = await tokenProvider() {
            await MainActor.run { runtime.pushAccessToken(token) }
        }
        try await MainActor.run {
            Task { @MainActor in
                try? await runtime.loadIfNeeded()
            }
        }
        try await runtime.loadIfNeeded()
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

        if let token = await tokenProvider() {
            await MainActor.run { runtime.pushAccessToken(token) }
        }

        switch command {
        case .playItem(let id, _, _):
            activePlayContext = context
            guard let deviceID = await MainActor.run(body: { runtime.deviceID }), !deviceID.isEmpty else {
                throw CoreError.engineUnavailable("Spotify 播放设备尚未就绪")
            }
            let trackURI = id.hasPrefix("spotify:track:") ? id : "spotify:track:\(id)"
            try await webClient.playTrackOnDevice(trackURI: trackURI, deviceID: deviceID)

        case .play:
            try await runtime.callControl("return window.__mlogSpotifyControl && window.__mlogSpotifyControl.resume();")

        case .pause, .stop:
            try await runtime.callControl("return window.__mlogSpotifyControl && window.__mlogSpotifyControl.pause();")

        case .seek(let seconds):
            try await runtime.callControl(
                "return window.__mlogSpotifyControl && window.__mlogSpotifyControl.seek(ms);",
                numberArgs: ["ms": max(0, seconds * 1000.0)]
            )

        case .setVolume(let volume):
            try await runtime.callControl(
                "return window.__mlogSpotifyControl && window.__mlogSpotifyControl.setVolume(vol);",
                numberArgs: ["vol": Double(volume)]
            )

        case .skipNext:
            try await runtime.callControl("return window.__mlogSpotifyControl && window.__mlogSpotifyControl.next();")

        case .skipPrevious:
            try await runtime.callControl("return window.__mlogSpotifyControl && window.__mlogSpotifyControl.previous();")
        }
    }

    public func isolateAndReset() async {
        activeSessionContext = nil
        activePlayContext = nil
        lastTrackID = nil
        await MainActor.run {
            runtime.isolateAndReset()
        }
    }

    // MARK: - Event Translation

    private func handleInboundEvent(_ event: SpotifyBridgeInboundEvent) {
        switch event {
        case .ready(let eid, _):
            broadcast(.readinessChanged(engineInstanceID: eid, isReady: true, isAuthorized: true))

        case .notReady(let eid, _):
            broadcast(.readinessChanged(engineInstanceID: eid, isReady: false, isAuthorized: true))

        case .stateChanged(_, let isPlaying, let position, let duration, let trackID, let title, let artist, let album, let artworkURL):
            guard let ctx = activePlayContext else { return }
            if !trackID.isEmpty && trackID != lastTrackID {
                lastTrackID = trackID
                broadcast(.itemChanged(
                    context: ctx,
                    trackID: trackID,
                    title: title,
                    artist: artist,
                    albumTitle: album,
                    artworkURL: artworkURL,
                    durationSeconds: duration
                ))
            }
            broadcast(.stateChanged(context: ctx, status: isPlaying ? .playing : .paused))
            broadcast(.positionUpdated(context: ctx, positionSeconds: position, durationSeconds: duration))

        case .trackEnded(_, let position, let duration):
            guard let ctx = activePlayContext else { return }
            broadcast(.trackEnded(context: ctx, positionSeconds: position, durationSeconds: duration))

        case .error(_, let message):
            guard let ctx = activePlayContext else { return }
            broadcast(.stateChanged(context: ctx, status: .failed(message)))
        }
    }

    private func handleProcessTerminated(crashedEngineID: UUID) {
        broadcast(.crashed(engineInstanceID: crashedEngineID, reason: "Spotify WebContent process terminated"))
    }
}
