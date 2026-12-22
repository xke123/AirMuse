import Foundation
import CoreAudio
import AudioToolbox
import Accelerate
import os

// MARK: - RealtimeSpectrumAnalyzer

/// Real-time audio DSP engine (stereo RMS + 1024-point vDSP FFT into 8 logarithmic musical bands).
/// All scratch buffers are pre-allocated at init so the Core Audio IO callback does zero heap allocations.
private final class RealtimeSpectrumAnalyzer: @unchecked Sendable {

    private let fftSize = 1024
    private let halfN = 512
    private let log2n: vDSP_Length = 10
    private let fftSetup: FFTSetup?

    private var sampleRate: Double
    private let isFloatPCM: Bool
    private let bitsPerChannel: UInt32
    private var ringBuffer: [Float]
    private var ringWriteIndex: Int = 0
    private var samplesSinceLastFFT: Int = 0

    // Pre-allocated FFT scratch buffers (only touched on the serial Core Audio IO queue)
    private var windowed: [Float]
    private var window: [Float]
    private var realPart: [Float]
    private var imagPart: [Float]
    private var magnitudes: [Float]
    private var bandBinRanges: [(Int, Int)] = []

    // Smoothed DSP state on IO thread
    private var prevLeft: Float = 0
    private var prevRight: Float = 0
    private var prevBands: [Float] = [Float](repeating: 0, count: 8)

    private struct SharedState: Sendable {
        var frame: AudioSpectrumFrame = .silent
        var lastCallbackTime: CFAbsoluteTime = 0
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: SharedState())

    init(sampleRate: Double, isFloatPCM: Bool = true, bitsPerChannel: UInt32 = 32) {
        self.sampleRate = max(8000.0, sampleRate)
        self.isFloatPCM = isFloatPCM
        self.bitsPerChannel = bitsPerChannel
        self.fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        self.ringBuffer = [Float](repeating: 0, count: fftSize)
        self.windowed = [Float](repeating: 0, count: fftSize)
        self.window = [Float](repeating: 0, count: fftSize)
        self.realPart = [Float](repeating: 0, count: halfN)
        self.imagPart = [Float](repeating: 0, count: halfN)
        self.magnitudes = [Float](repeating: 0, count: halfN)

        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        recomputeBandRanges()
    }

    deinit {
        if let setup = fftSetup {
            vDSP_destroy_fftsetup(setup)
        }
    }

    func reset() {
        stateLock.withLock {
            $0.frame = .silent
            $0.lastCallbackTime = 0
        }
    }

    private func recomputeBandRanges() {
        // 8 musically spaced frequency edges (Hz): Sub-bass -> Air
        let edges: [Double] = [32, 75, 150, 310, 640, 1300, 2700, 6000, 16000]
        let binHz = sampleRate / Double(fftSize)
        var ranges: [(Int, Int)] = []
        ranges.reserveCapacity(8)
        for i in 0..<8 {
            let lowBin = max(1, min(halfN - 1, Int(floor(edges[i] / binHz))))
            let highBin = max(lowBin + 1, min(halfN, Int(ceil(edges[i + 1] / binHz))))
            ranges.append((lowBin, highBin))
        }
        bandBinRanges = ranges
    }

    /// Processes a Core Audio `AudioBufferList` on the real-time IO queue (never MainActor).
    func process(bufferList: UnsafePointer<AudioBufferList>) {
        // Only decode 32-bit float PCM (standard macOS Core Audio Process Tap format).
        guard isFloatPCM, bitsPerChannel == 32 else { return }

        let bufferCount = Int(bufferList.pointee.mNumberBuffers)
        guard bufferCount > 0 else { return }

        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))

        var sumSqL: Float = 0
        var sumSqR: Float = 0
        var frameCount: Int = 0

        if abl.count >= 2,
           let rawL = abl[0].mData,
           let rawR = abl[1].mData {
            // Non-interleaved stereo float32
            let byteCount = min(Int(abl[0].mDataByteSize), Int(abl[1].mDataByteSize))
            let count = byteCount / MemoryLayout<Float>.size
            guard count > 0 else { return }
            let ptrL = rawL.assumingMemoryBound(to: Float.self)
            let ptrR = rawR.assumingMemoryBound(to: Float.self)
            frameCount = count
            for i in 0..<count {
                let l = ptrL[i].isFinite ? ptrL[i] : 0
                let r = ptrR[i].isFinite ? ptrR[i] : 0
                sumSqL += l * l
                sumSqR += r * r
                ringBuffer[ringWriteIndex] = (l + r) * 0.5
                ringWriteIndex = (ringWriteIndex + 1) & (fftSize - 1)
            }
        } else if let raw = abl[0].mData {
            let channels = max(1, Int(abl[0].mNumberChannels))
            let totalSamples = Int(abl[0].mDataByteSize) / MemoryLayout<Float>.size
            let count = totalSamples / channels
            guard count > 0 else { return }
            let ptr = raw.assumingMemoryBound(to: Float.self)
            frameCount = count
            if channels >= 2 {
                for i in 0..<count {
                    let base = i * channels
                    let l = ptr[base].isFinite ? ptr[base] : 0
                    let r = ptr[base + 1].isFinite ? ptr[base + 1] : 0
                    sumSqL += l * l
                    sumSqR += r * r
                    ringBuffer[ringWriteIndex] = (l + r) * 0.5
                    ringWriteIndex = (ringWriteIndex + 1) & (fftSize - 1)
                }
            } else {
                for i in 0..<count {
                    let m = ptr[i].isFinite ? ptr[i] : 0
                    sumSqL += m * m
                    sumSqR += m * m
                    ringBuffer[ringWriteIndex] = m
                    ringWriteIndex = (ringWriteIndex + 1) & (fftSize - 1)
                }
            }
        }

        guard frameCount > 0 else { return }

        let rmsL = sqrtf(sumSqL / Float(frameCount))
        let rmsR = sqrtf(sumSqR / Float(frameCount))
        let normL = Self.normalizeDB(rmsL, minDB: -54.0, maxDB: -3.0)
        let normR = Self.normalizeDB(rmsR, minDB: -54.0, maxDB: -3.0)

        prevLeft = normL > prevLeft ? (prevLeft + (normL - prevLeft) * 0.65) : (prevLeft * 0.82)
        prevRight = normR > prevRight ? (prevRight + (normR - prevRight) * 0.65) : (prevRight * 0.82)

        samplesSinceLastFFT += frameCount
        if samplesSinceLastFFT >= 256 {
            samplesSinceLastFFT = 0
            computeSpectrumBands()
        }

        let bass = (prevBands[0] + prevBands[1]) * 0.5
        let mid = (prevBands[2] + prevBands[3] + prevBands[4]) / 3.0
        let treble = (prevBands[5] + prevBands[6] + prevBands[7]) / 3.0
        let isActive = prevLeft > 0.004 || prevRight > 0.004 || bass > 0.004 || mid > 0.004

        let snapshot = AudioSpectrumFrame(
            leftLevel: prevLeft,
            rightLevel: prevRight,
            bands: prevBands,
            bass: bass,
            mid: mid,
            treble: treble,
            isActive: isActive
        )
        let now = CFAbsoluteTimeGetCurrent()
        stateLock.withLock {
            $0.frame = snapshot
            $0.lastCallbackTime = now
        }
    }

    private func computeSpectrumBands() {
        guard let fftSetup else { return }

        // Linearize ring buffer into `windowed`
        let tailCount = fftSize - ringWriteIndex
        for i in 0..<tailCount {
            windowed[i] = ringBuffer[ringWriteIndex + i]
        }
        for i in 0..<ringWriteIndex {
            windowed[tailCount + i] = ringBuffer[i]
        }

        // Apply Hann window
        vDSP_vmul(windowed, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))

        // Pack into split complex and run forward real FFT
        realPart.withUnsafeMutableBufferPointer { rBuf in
            imagPart.withUnsafeMutableBufferPointer { iBuf in
                guard let rBase = rBuf.baseAddress, let iBase = iBuf.baseAddress else { return }
                var split = DSPSplitComplex(realp: rBase, imagp: iBase)
                windowed.withUnsafeBytes { rawBytes in
                    guard let dspPtr = rawBytes.baseAddress?.assumingMemoryBound(to: DSPComplex.self) else { return }
                    vDSP_ctoz(dspPtr, 2, &split, 1, vDSP_Length(halfN))
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(halfN))
            }
        }

        // Scale and convert 8 logarithmic bands to 0..1 with subtle treble tilt compensation
        let scale = 1.0 / Float(fftSize * fftSize)
        let tiltBoostDB: [Float] = [-2.0, 0.0, 2.0, 4.0, 6.0, 8.5, 11.0, 13.5]

        for b in 0..<8 {
            let (lo, hi) = bandBinRanges[b]
            var peakMagSq: Float = 0
            var avgMagSq: Float = 0
            let count = max(1, hi - lo)
            for bin in lo..<hi {
                let v = magnitudes[bin] * scale
                if v > peakMagSq { peakMagSq = v }
                avgMagSq += v
            }
            avgMagSq /= Float(count)
            let amp = sqrtf(peakMagSq * 0.55 + avgMagSq * 0.45)
            let db = 20.0 * log10f(max(amp, 1e-6)) + tiltBoostDB[b]
            let norm = min(1.0, max(0.0, (db - (-64.0)) / ((-10.0) - (-64.0))))

            let prev = prevBands[b]
            prevBands[b] = norm > prev ? (prev + (norm - prev) * 0.68) : (prev * 0.80)
        }
    }

    private static func normalizeDB(_ linear: Float, minDB: Float, maxDB: Float) -> Float {
        let db = 20.0 * log10f(max(linear, 1e-6))
        return min(1.0, max(0.0, (db - minDB) / (maxDB - minDB)))
    }

    func latestFrame(staleThreshold: TimeInterval = 0.30) -> (frame: AudioSpectrumFrame, isFresh: Bool) {
        let now = CFAbsoluteTimeGetCurrent()
        return stateLock.withLock { state in
            let fresh = state.lastCallbackTime > 0 && (now - state.lastCallbackTime) <= staleThreshold
            return (state.frame, fresh)
        }
    }
}

// MARK: - CoreAudioTapEngine (Non-isolated Background HAL Controller)

/// Strictly non-isolated Core Audio HAL lifecycle controller.
/// Keeps all blocking HAL IPC (`AudioHardwareCreateProcessTap`, `AudioDeviceStart`, teardown)
/// off `@MainActor` AND ensures the Core Audio IOProc block never inherits `@MainActor` isolation in Swift 6.
private final class CoreAudioTapEngine: @unchecked Sendable {

    private struct SharedState: Sendable {
        var status: CoreAudioTapSpectrumSource.Status = .idle
        var generation: UInt64 = 0
        var analyzer: RealtimeSpectrumAnalyzer?
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: SharedState())
    private let controlQueue = DispatchQueue(label: "com.mlog.visualizer.audiotap.control", qos: .userInitiated)
    private let ioQueue = DispatchQueue(label: "com.mlog.visualizer.audiotap.io", qos: .userInteractive)

    // HAL handles — accessed exclusively on `controlQueue`
    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateDeviceID: AudioObjectID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?

    var currentStatus: CoreAudioTapSpectrumSource.Status {
        stateLock.withLock { $0.status }
    }

    func requestStart(onStatusChange: @escaping @Sendable (CoreAudioTapSpectrumSource.Status) -> Void) {
        let startGen: UInt64? = stateLock.withLock { state in
            guard state.status == .idle else { return nil }
            state.status = .starting
            state.generation &+= 1
            return state.generation
        }
        guard let gen = startGen else { return }
        onStatusChange(.starting)

        controlQueue.async { [self] in
            self.startOnControlQueue(generation: gen, onStatusChange: onStatusChange)
        }
    }

    func requestStop(onStatusChange: (@Sendable (CoreAudioTapSpectrumSource.Status) -> Void)? = nil) {
        let newStatus: CoreAudioTapSpectrumSource.Status? = stateLock.withLock { state in
            state.generation &+= 1
            state.analyzer?.reset()
            state.analyzer = nil
            if state.status == .running || state.status == .starting {
                state.status = .idle
                return .idle
            }
            return nil
        }
        if let newStatus {
            onStatusChange?(newStatus)
        }
        controlQueue.async { [self] in
            self.teardownOnControlQueue()
        }
    }

    func resetAvailability(onStatusChange: (@Sendable (CoreAudioTapSpectrumSource.Status) -> Void)? = nil) {
        let changed = stateLock.withLock { state -> Bool in
            if state.status == .unavailable {
                state.status = .idle
                return true
            }
            return false
        }
        if changed {
            onStatusChange?(.idle)
        }
    }

    func latestFrame() -> (frame: AudioSpectrumFrame, isFresh: Bool)? {
        let analyzer: RealtimeSpectrumAnalyzer? = stateLock.withLock { state in
            state.status == .running ? state.analyzer : nil
        }
        return analyzer?.latestFrame()
    }

    private func isGenerationCurrent(_ gen: UInt64) -> Bool {
        stateLock.withLock { $0.generation == gen }
    }

    private func startOnControlQueue(
        generation gen: UInt64,
        onStatusChange: @escaping @Sendable (CoreAudioTapSpectrumSource.Status) -> Void
    ) {
        teardownOnControlQueue()
        guard isGenerationCurrent(gen) else { return }

        // 1. Create global stereo process tap
        let tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        let tapUUID = UUID()
        tapDesc.uuid = tapUUID
        tapDesc.name = "Music.log Visualizer Tap"
        tapDesc.isPrivate = true
        tapDesc.muteBehavior = .unmuted

        var createdTapID: AudioObjectID = kAudioObjectUnknown
        let tapErr = AudioHardwareCreateProcessTap(tapDesc, &createdTapID)
        guard tapErr == noErr, createdTapID != kAudioObjectUnknown else {
            markUnavailableIfCurrent(gen, onStatusChange: onStatusChange)
            return
        }
        self.tapID = createdTapID

        guard isGenerationCurrent(gen) else {
            teardownOnControlQueue()
            return
        }

        // 2. Query tap stream format for sample rate and PCM format flags
        var formatAddress = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var asbd = AudioStreamBasicDescription()
        var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let fmtErr = AudioObjectGetPropertyData(createdTapID, &formatAddress, 0, nil, &asbdSize, &asbd)
        let sampleRate = (fmtErr == noErr && asbd.mSampleRate >= 8000.0) ? asbd.mSampleRate : 48000.0
        let isFloatPCM = (fmtErr != noErr) || ((asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0)
        let bitsPerChannel: UInt32 = (fmtErr == noErr && asbd.mBitsPerChannel > 0) ? asbd.mBitsPerChannel : 32

        // 3. Create private Aggregate Device wrapping the tap
        let aggUID = "com.mlog.visualizer.agg.\(UUID().uuidString)"
        let tapEntry: [String: Any] = [
            kAudioSubTapUIDKey: tapUUID.uuidString,
            kAudioSubTapDriftCompensationKey: true
        ]
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Music.log Visualizer Aggregate",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [tapEntry]
        ]

        var createdAggID: AudioObjectID = kAudioObjectUnknown
        let aggErr = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &createdAggID)
        guard aggErr == noErr, createdAggID != kAudioObjectUnknown else {
            teardownOnControlQueue()
            markUnavailableIfCurrent(gen, onStatusChange: onStatusChange)
            return
        }
        self.aggregateDeviceID = createdAggID

        guard isGenerationCurrent(gen) else {
            teardownOnControlQueue()
            return
        }

        // 4. Attach real-time IOProc block (created outside @MainActor -> zero MainActor runtime assertions)
        let dsp = RealtimeSpectrumAnalyzer(
            sampleRate: sampleRate,
            isFloatPCM: isFloatPCM,
            bitsPerChannel: bitsPerChannel
        )

        var createdIOProcID: AudioDeviceIOProcID?
        let procErr = AudioDeviceCreateIOProcIDWithBlock(&createdIOProcID, createdAggID, ioQueue) {
            _, inInputData, _, _, _ in
            dsp.process(bufferList: inInputData)
        }
        guard procErr == noErr, let procID = createdIOProcID else {
            teardownOnControlQueue()
            markUnavailableIfCurrent(gen, onStatusChange: onStatusChange)
            return
        }
        self.ioProcID = procID

        guard isGenerationCurrent(gen) else {
            teardownOnControlQueue()
            return
        }

        let startErr = AudioDeviceStart(createdAggID, procID)
        guard startErr == noErr else {
            teardownOnControlQueue()
            markUnavailableIfCurrent(gen, onStatusChange: onStatusChange)
            return
        }

        let committed = stateLock.withLock { state -> Bool in
            guard state.generation == gen else { return false }
            state.analyzer = dsp
            state.status = .running
            return true
        }
        if committed {
            onStatusChange(.running)
        } else {
            teardownOnControlQueue()
        }
    }

    private func markUnavailableIfCurrent(
        _ gen: UInt64,
        onStatusChange: @escaping @Sendable (CoreAudioTapSpectrumSource.Status) -> Void
    ) {
        let shouldNotify = stateLock.withLock { state -> Bool in
            guard state.generation == gen else { return false }
            state.status = .unavailable
            state.analyzer = nil
            return true
        }
        if shouldNotify {
            onStatusChange(.unavailable)
        }
    }

    private func teardownOnControlQueue() {
        if aggregateDeviceID != kAudioObjectUnknown {
            if let procID = ioProcID {
                _ = AudioDeviceStop(aggregateDeviceID, procID)
                _ = AudioDeviceDestroyIOProcID(aggregateDeviceID, procID)
                ioProcID = nil
            }
            _ = AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            _ = AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
    }
}

// MARK: - CoreAudioTapSpectrumSource

/// Real-time macOS Core Audio Process Tap spectrum provider.
/// Delegates all HAL setup/teardown and audio IO callbacks to a non-isolated background engine
/// so `@MainActor` never blocks and Swift 6 actor isolation is strictly respected.
@MainActor
public final class CoreAudioTapSpectrumSource: AudioSpectrumProvider {

    public enum Status: Equatable, Sendable {
        case idle
        case starting
        case running
        case unavailable
    }

    public var status: Status {
        engine.currentStatus
    }

    public var onStatusChanged: (@MainActor (Status) -> Void)?

    private let engine = CoreAudioTapEngine()
    private var decayedFrame: AudioSpectrumFrame = .silent

    public init() {}

    isolated deinit {
        engine.requestStop()
    }

    public func setPlaying(_ playing: Bool) {
        if playing {
            startTapIfNeeded()
        } else {
            stop()
        }
    }

    /// Asynchronously starts the Core Audio Process Tap on a background queue if idle.
    public func startTapIfNeeded() {
        engine.requestStart { [weak self] newStatus in
            Task { @MainActor [weak self] in
                self?.onStatusChanged?(newStatus)
            }
        }
    }

    public func stop() {
        engine.requestStop { [weak self] newStatus in
            Task { @MainActor [weak self] in
                self?.onStatusChanged?(newStatus)
            }
        }
    }

    /// Resets `.unavailable` status so the user can retry after granting macOS audio capture permission.
    public func resetAvailability() {
        engine.resetAvailability { [weak self] newStatus in
            Task { @MainActor [weak self] in
                self?.onStatusChanged?(newStatus)
            }
        }
    }

    public func sample(dt: TimeInterval) -> AudioSpectrumFrame {
        if let (latest, isFresh) = engine.latestFrame(), isFresh {
            decayedFrame = latest
            return latest
        }

        // Smooth decay when paused, starting, or between buffers
        let factor = Float(max(0.0, 1.0 - min(dt, 0.05) * 7.0))
        decayedFrame.leftLevel *= factor
        decayedFrame.rightLevel *= factor
        decayedFrame.bass *= factor
        decayedFrame.mid *= factor
        decayedFrame.treble *= factor
        for i in 0..<decayedFrame.bands.count {
            decayedFrame.bands[i] *= factor
        }
        let active = decayedFrame.leftLevel > 0.003
            || decayedFrame.rightLevel > 0.003
            || decayedFrame.bands.contains { $0 > 0.003 }
        decayedFrame.isActive = active
        return active ? decayedFrame : .silent
    }
}
