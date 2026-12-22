import AppKit
import Foundation

public enum LaunchIntroStyle: String, CaseIterable, Sendable {
    /// Stage 3 lands the play triangle on `playPauseButton`, briefly showcases playback controls, then crossfades to idle track info.
    case revealControlsThenIdle
    /// Stage 3 glides the play triangle toward `playPauseButton` and crossfades directly into the idle panel state.
    case directCrossfadeToIdle
}

public enum VisualizerEffectMode: String, CaseIterable, Sendable {
    /// Dual-channel optical glass VU needles and peak floaters gliding over the album cover.
    case opticalVU
    /// 8-band vertical Liquid Glass mercury spectrum bars that fuse seamlessly.
    case mercurySpectrum
    /// 3-band (bass/mid/treble) floating glass droplets that merge and separate on beats.
    case triBandDroplets
    /// Disables foreground motion, keeping a clean continuous album cover window.
    case staticCover
}

public enum VisualizerAudioSourceMode: String, CaseIterable, Sendable {
    /// Deterministic musical beat envelope generator for permission-free debugging and tuning.
    case simulatedBeat
    /// Real-time Core Audio Process Tap + vDSP FFT (Phase 4 integration; falls back gracefully when unavailable).
    case coreAudioTap
}

// MARK: - GlassInteractionCoordinator

/// Coordinates global rendering preferences (`Original` vs `Enhanced`, `1×` vs `Retina 4×`, `uiScale`, frosted normal bars)
/// and notifies subscribed views when the user switches modes.
@MainActor
public final class GlassInteractionCoordinator {

    public static let shared = GlassInteractionCoordinator()

    public static let modeDidChangeNotification = Notification.Name("MLogRenderModeDidChange")

    private enum Keys {
        static let renderMode = "mlog.ui.renderMode"
        static let resolutionMode = "mlog.ui.resolutionMode"
        static let uiScale = "mlog.ui.scale"
        static let frostedNormalBars = "mlog.ui.frostedNormalBars"
        static let trackpadGestures = "mlog.ui.trackpadGestures"
        static let pinchModeGesture = "mlog.ui.pinchModeGesture"
        static let modeSequenceTotalDuration = "mlog.ui.modeSequenceTotalDuration"
        static let launchIntroStyle = "mlog.ui.launchIntroStyle"
        static let visualizerPanelVisible = "mlog.ui.visualizer.visible"
        static let visualizerEffectMode = "mlog.ui.visualizer.effectMode"
        static let visualizerCoverBleedEnabled = "mlog.ui.visualizer.coverBleedEnabled"
        static let visualizerCoverOpacity = "mlog.ui.visualizer.coverOpacity"
        static let visualizerAudioSourceMode = "mlog.ui.visualizer.audioSourceMode"
    }

    public var renderMode: MLogRenderMode {
        didSet {
            guard oldValue != renderMode else { return }
            UserDefaults.standard.set(renderMode.rawValue, forKey: Keys.renderMode)
            NotificationCenter.default.post(name: Self.modeDidChangeNotification, object: self)
        }
    }

    public var resolutionMode: SkinResolutionMode {
        didSet {
            guard oldValue != resolutionMode else { return }
            UserDefaults.standard.set(resolutionMode.rawValue, forKey: Keys.resolutionMode)
            RenderCache.shared.invalidateAll()
            NotificationCenter.default.post(name: Self.modeDidChangeNotification, object: self)
        }
    }

    public var uiScale: CGFloat {
        didSet {
            let clamped = min(max(uiScale, 1.0), 2.0)
            if abs(uiScale - clamped) > 0.001 {
                uiScale = clamped
                return
            }
            guard abs(oldValue - uiScale) > 0.001 else { return }
            UserDefaults.standard.set(Double(uiScale), forKey: Keys.uiScale)
            RenderCache.shared.invalidateAll()
            NotificationCenter.default.post(name: Self.modeDidChangeNotification, object: self)
        }
    }

    public var useFrostedBarsInNormalMode: Bool {
        didSet {
            guard oldValue != useFrostedBarsInNormalMode else { return }
            UserDefaults.standard.set(useFrostedBarsInNormalMode, forKey: Keys.frostedNormalBars)
            RenderCache.shared.invalidateAll()
            NotificationCenter.default.post(name: Self.modeDidChangeNotification, object: self)
        }
    }

    /// M24: Enables bounded area trackpad gestures (progress horizontal scrub, volume vertical scroll).
    public var enableTrackpadGestures: Bool {
        didSet {
            guard oldValue != enableTrackpadGestures else { return }
            UserDefaults.standard.set(enableTrackpadGestures, forKey: Keys.trackpadGestures)
        }
    }

    /// M24: Optional pinch gesture on player background to toggle Normal/Mini mode (off by default until user opts in).
    public var enablePinchToToggleMiniMode: Bool {
        didSet {
            guard oldValue != enablePinchToToggleMiniMode else { return }
            UserDefaults.standard.set(enablePinchToToggleMiniMode, forKey: Keys.pinchModeGesture)
        }
    }

    /// Total duration across the 3-step Normal <-> Mini choreography (1.0s / 1.2s / 1.5s).
    public var modeSequenceTotalDuration: TimeInterval {
        didSet {
            let clamped = min(max(modeSequenceTotalDuration, 0.3), 3.0)
            if abs(modeSequenceTotalDuration - clamped) > 0.001 {
                modeSequenceTotalDuration = clamped
                return
            }
            guard abs(oldValue - modeSequenceTotalDuration) > 0.001 else { return }
            UserDefaults.standard.set(modeSequenceTotalDuration, forKey: Keys.modeSequenceTotalDuration)
        }
    }

    /// Startup animation variant (LOML -> Music.Log -> Main Player).
    public var launchIntroStyle: LaunchIntroStyle {
        didSet {
            guard oldValue != launchIntroStyle else { return }
            UserDefaults.standard.set(launchIntroStyle.rawValue, forKey: Keys.launchIntroStyle)
        }
    }

    /// Whether the 4th panel (Liquid Glass Visualizer) is visible below the Main Player.
    public var isVisualizerPanelVisible: Bool {
        didSet {
            guard oldValue != isVisualizerPanelVisible else { return }
            UserDefaults.standard.set(isVisualizerPanelVisible, forKey: Keys.visualizerPanelVisible)
            NotificationCenter.default.post(name: Self.modeDidChangeNotification, object: self)
        }
    }

    /// Active Liquid Glass dynamic effect rendered inside the 4th panel.
    public var visualizerEffectMode: VisualizerEffectMode {
        didSet {
            guard oldValue != visualizerEffectMode else { return }
            UserDefaults.standard.set(visualizerEffectMode.rawValue, forKey: Keys.visualizerEffectMode)
            NotificationCenter.default.post(name: Self.modeDidChangeNotification, object: self)
        }
    }

    /// Whether the album cover seamlessly bleeds from Main Player down into the 4th panel.
    public var visualizerCoverBleedEnabled: Bool {
        didSet {
            guard oldValue != visualizerCoverBleedEnabled else { return }
            UserDefaults.standard.set(visualizerCoverBleedEnabled, forKey: Keys.visualizerCoverBleedEnabled)
            NotificationCenter.default.post(name: Self.modeDidChangeNotification, object: self)
        }
    }

    /// Opacity of the continuous album artwork backdrop inside the 4th panel (0.0 .. 1.0).
    public var visualizerCoverOpacity: CGFloat {
        didSet {
            let clamped = min(max(visualizerCoverOpacity, 0.0), 1.0)
            if abs(visualizerCoverOpacity - clamped) > 0.001 {
                visualizerCoverOpacity = clamped
                return
            }
            guard abs(oldValue - visualizerCoverOpacity) > 0.001 else { return }
            UserDefaults.standard.set(Double(visualizerCoverOpacity), forKey: Keys.visualizerCoverOpacity)
            NotificationCenter.default.post(name: Self.modeDidChangeNotification, object: self)
        }
    }

    /// Audio source feeding the 4th panel visualizer.
    public var visualizerAudioSourceMode: VisualizerAudioSourceMode {
        didSet {
            guard oldValue != visualizerAudioSourceMode else { return }
            UserDefaults.standard.set(visualizerAudioSourceMode.rawValue, forKey: Keys.visualizerAudioSourceMode)
            NotificationCenter.default.post(name: Self.modeDidChangeNotification, object: self)
        }
    }

    public var isEnhancedMode: Bool {
        renderMode == .enhanced
    }

    public init() {
        if let raw = UserDefaults.standard.string(forKey: Keys.renderMode),
           let mode = MLogRenderMode(rawValue: raw) {
            self.renderMode = mode
        } else {
            self.renderMode = .enhanced
        }

        if let rawRes = UserDefaults.standard.string(forKey: Keys.resolutionMode),
           let res = SkinResolutionMode(rawValue: rawRes) {
            self.resolutionMode = res
        } else {
            self.resolutionMode = .retina4x
        }

        let storedScale = UserDefaults.standard.double(forKey: Keys.uiScale)
        self.uiScale = storedScale >= 1.0 ? CGFloat(storedScale) : OriginalDesignTokens.Scale.macDefault

        if UserDefaults.standard.object(forKey: Keys.frostedNormalBars) != nil {
            self.useFrostedBarsInNormalMode = UserDefaults.standard.bool(forKey: Keys.frostedNormalBars)
        } else {
            self.useFrostedBarsInNormalMode = true
        }

        if UserDefaults.standard.object(forKey: Keys.trackpadGestures) != nil {
            self.enableTrackpadGestures = UserDefaults.standard.bool(forKey: Keys.trackpadGestures)
        } else {
            self.enableTrackpadGestures = true
        }

        self.enablePinchToToggleMiniMode = UserDefaults.standard.bool(forKey: Keys.pinchModeGesture)

        let storedModeDuration = UserDefaults.standard.double(forKey: Keys.modeSequenceTotalDuration)
        self.modeSequenceTotalDuration = storedModeDuration >= 0.3 ? storedModeDuration : 1.0

        if let rawIntro = UserDefaults.standard.string(forKey: Keys.launchIntroStyle),
           let intro = LaunchIntroStyle(rawValue: rawIntro) {
            self.launchIntroStyle = intro
        } else {
            self.launchIntroStyle = .revealControlsThenIdle
        }

        if UserDefaults.standard.object(forKey: Keys.visualizerPanelVisible) != nil {
            self.isVisualizerPanelVisible = UserDefaults.standard.bool(forKey: Keys.visualizerPanelVisible)
        } else {
            self.isVisualizerPanelVisible = true
        }

        if let rawEffect = UserDefaults.standard.string(forKey: Keys.visualizerEffectMode),
           let effect = VisualizerEffectMode(rawValue: rawEffect) {
            self.visualizerEffectMode = effect
        } else {
            self.visualizerEffectMode = .opticalVU
        }

        if UserDefaults.standard.object(forKey: Keys.visualizerCoverBleedEnabled) != nil {
            self.visualizerCoverBleedEnabled = UserDefaults.standard.bool(forKey: Keys.visualizerCoverBleedEnabled)
        } else {
            self.visualizerCoverBleedEnabled = true
        }

        if UserDefaults.standard.object(forKey: Keys.visualizerCoverOpacity) != nil {
            let storedOpacity = UserDefaults.standard.double(forKey: Keys.visualizerCoverOpacity)
            self.visualizerCoverOpacity = CGFloat(min(max(storedOpacity, 0.0), 1.0))
        } else {
            self.visualizerCoverOpacity = 0.35
        }

        if let rawAudio = UserDefaults.standard.string(forKey: Keys.visualizerAudioSourceMode),
           let audio = VisualizerAudioSourceMode(rawValue: rawAudio) {
            self.visualizerAudioSourceMode = audio
        } else {
            self.visualizerAudioSourceMode = .coreAudioTap
        }
    }
}
