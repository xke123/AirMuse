import Foundation

// MARK: - AudioSpectrumFrame

/// Normalized stereo + 8-band spectrum snapshot consumed by the Liquid Glass visualizer.
public struct AudioSpectrumFrame: Sendable, Equatable {
    public var leftLevel: Float
    public var rightLevel: Float
    public var bands: [Float]
    public var bass: Float
    public var mid: Float
    public var treble: Float
    public var isActive: Bool

    public static let silent = AudioSpectrumFrame(
        leftLevel: 0,
        rightLevel: 0,
        bands: [Float](repeating: 0, count: 8),
        bass: 0,
        mid: 0,
        treble: 0,
        isActive: false
    )

    public init(
        leftLevel: Float,
        rightLevel: Float,
        bands: [Float],
        bass: Float,
        mid: Float,
        treble: Float,
        isActive: Bool
    ) {
        self.leftLevel = leftLevel
        self.rightLevel = rightLevel
        self.bands = bands
        self.bass = bass
        self.mid = mid
        self.treble = treble
        self.isActive = isActive
    }
}

// MARK: - AudioSpectrumProvider

/// Abstraction over simulated beat generation (Phase 3) and real Core Audio Process Tap FFT (Phase 4).
@MainActor
public protocol AudioSpectrumProvider: AnyObject {
    func setPlaying(_ playing: Bool)
    func sample(dt: TimeInterval) -> AudioSpectrumFrame
}

// MARK: - SimulatedBeatAudioSource

/// Musical envelope generator driven strictly by playback state for permission-free visual tuning.
/// Smoothly decays to zero when paused so the display driver can stop with idle-zero-wakeup.
@MainActor
public final class SimulatedBeatAudioSource: AudioSpectrumProvider {

    private var isPlaying: Bool = false
    private var phase: Double = 0
    private var envelope: Double = 0

    public init() {}

    public func setPlaying(_ playing: Bool) {
        self.isPlaying = playing
    }

    public func sample(dt: TimeInterval) -> AudioSpectrumFrame {
        let clampedDt = min(max(dt, 0.001), 0.05)
        let targetEnv: Double = isPlaying ? 1.0 : 0.0
        let rate: Double = isPlaying ? 7.5 : 4.5
        envelope += (targetEnv - envelope) * min(1.0, clampedDt * rate)

        if envelope < 0.002 && !isPlaying {
            envelope = 0
            return .silent
        }

        phase += clampedDt
        // ~118 BPM musical pulse + harmonic modulation across 8 frequency bands
        let beatHz = 118.0 / 60.0
        let beatCycle = phase * beatHz
        let beatFrac = beatCycle - floor(beatCycle)
        let kick = exp(-beatFrac * 6.5)
        let offBeatFrac = (beatCycle + 0.5) - floor(beatCycle + 0.5)
        let snare = exp(-offBeatFrac * 8.0) * (0.55 + 0.45 * sin(phase * 1.1))

        let swell = 0.65 + 0.35 * sin(phase * 0.72)
        var bands = [Float](repeating: 0, count: 8)
        for i in 0..<8 {
            let fi = Double(i)
            let weightKick = max(0.0, 1.0 - fi * 0.24)
            let weightMid = exp(-pow((fi - 3.2) / 2.2, 2.0))
            let weightHigh = max(0.0, (fi - 3.0) / 4.0)

            let osc1 = 0.5 + 0.5 * sin(phase * (2.6 + fi * 0.93) + fi * 1.3)
            let osc2 = 0.5 + 0.5 * cos(phase * (4.1 + fi * 1.47) - fi * 0.7)

            let raw = (
                kick * 0.68 * weightKick +
                snare * 0.52 * weightMid +
                (0.24 + 0.42 * osc1 * osc2) * (0.45 + 0.55 * weightMid + 0.50 * weightHigh)
            ) * swell

            let val = min(1.0, max(0.04, raw)) * envelope
            bands[i] = Float(val)
        }

        let bass = (bands[0] + bands[1]) * 0.5
        let mid = (bands[2] + bands[3] + bands[4]) / 3.0
        let treble = (bands[5] + bands[6] + bands[7]) / 3.0

        let stereoPan = 0.10 * sin(phase * 1.9)
        let baseLevel = Double(bass * 0.48 + mid * 0.34 + treble * 0.18)
        let left = Float(min(1.0, max(0.0, baseLevel * (1.0 - stereoPan))))
        let right = Float(min(1.0, max(0.0, baseLevel * (1.0 + stereoPan))))

        return AudioSpectrumFrame(
            leftLevel: left,
            rightLevel: right,
            bands: bands,
            bass: bass,
            mid: mid,
            treble: treble,
            isActive: envelope > 0.002
        )
    }
}
