import AppKit
import AVFoundation
import CoreAudio
import Foundation
import IOBluetooth
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum StudioSection: String, CaseIterable, Identifiable {
    case overview
    case audio48k
    case settings
    case eink
    case recordings
    case battery

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .audio48k: return "HD Audio"
        case .settings: return "Mic Settings"
        case .eink: return "E-Ink Studio"
        case .recordings: return "Recordings"
        case .battery: return "Battery"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "mic.circle.fill"
        case .audio48k: return "waveform.badge.mic"
        case .settings: return "slider.horizontal.3"
        case .eink: return "photo.artframe"
        case .recordings: return "folder.fill"
        case .battery: return "battery.75percent"
        }
    }

    var legacyTabIndex: Int {
        switch self {
        case .overview: return 0
        case .settings: return 1
        case .recordings: return 2
        case .battery: return 3
        case .eink: return 4
        case .audio48k: return 5
        }
    }

    static func fromLegacyTab(_ index: Int) -> StudioSection {
        switch index {
        case 0: return .overview
        case 1: return .settings
        case 2: return .recordings
        case 3: return .battery
        case 4: return .eink
        case 5: return .audio48k
        default: return .overview
        }
    }

    static func resolve(_ raw: String) -> StudioSection? {
        if raw == "diagnostics" { return .battery }
        return StudioSection(rawValue: raw)
    }
}

enum EInkCreatorMode: String, CaseIterable, Identifiable {
    case aiGenerate
    case photo
    case templates
    case library

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aiGenerate: return "AI Art"
        case .photo: return "Photo"
        case .templates: return "Badge & QR"
        case .library: return "Saved"
        }
    }

    var systemImage: String {
        switch self {
        case .aiGenerate: return "wand.and.stars"
        case .photo: return "photo"
        case .templates: return "qrcode"
        case .library: return "square.grid.2x2"
        }
    }
}

enum AlertSurface: String, Equatable, Sendable {
    case menuBar
    case studio
}

enum GuardedMicAction: Identifiable, Equatable {
    case startLC3Monitor
    case startLC3Recording
    case disconnectBluetooth
    case handoffToPhone

    var id: String {
        switch self {
        case .startLC3Monitor: return "lc3_monitor"
        case .startLC3Recording: return "lc3_record"
        case .disconnectBluetooth: return "disconnect_bt"
        case .handoffToPhone: return "handoff_phone"
        }
    }

    var actionTitle: String {
        switch self {
        case .startLC3Monitor: return "Microphone Is in Use"
        case .startLC3Recording: return "Microphone Is in Use"
        case .disconnectBluetooth: return "Disconnect Mic Pro?"
        case .handoffToPhone: return "Switch Mic Pro to Phone?"
        }
    }

    var warningDetail: String {
        switch self {
        case .startLC3Monitor, .startLC3Recording:
            return "Starting 48 kHz HD Audio switches wireless modes and will pause audio in that app."
        case .disconnectBluetooth, .handoffToPhone:
            return "Disconnecting now will stop microphone audio in that app."
        }
    }
}

struct ScopedGuardedAction: Identifiable, Equatable {
    let action: GuardedMicAction
    let surface: AlertSurface
    var id: String { "\(surface.rawValue)-\(action.id)" }
}

struct StudioAlertError: LocalizedError, Identifiable {
    let id = UUID()
    let title: String
    let message: String
    var errorDescription: String? { title }
    var recoverySuggestion: String? { message }
}

struct CommandWriteOutcome: Sendable {
    let ok: Bool
    let error: String?
    let afterDescription: String?
}

/// Three mutually exclusive voice sound profiles. Every transition changes `noise_reduction`
/// (off / strong / weak) so the TX hardware confirms each switch with its haptic buzz, and
/// `activeProfileID` uniquely highlights whichever profile matches confirmed hardware state.
struct AudioProfilePreset: Identifiable {
    let id: String
    let name: String
    let shortName: String
    let subtitle: String
    let icon: String
    let commonTargets: [(String, String)]
    let moreTargets: [(String, String)]

    var allChanges: [(TXSettingsCodec.Group, String, String)] {
        commonTargets.map { (.txCommon, $0.0, $0.1) } + moreTargets.map { (.txMore, $0.0, $0.1) }
    }

    func matches(common: TXCommonState?, more: TXMoreState?) -> Bool {
        guard let common, let more else { return false }
        for (field, expected) in commonTargets {
            if common.valueString(for: field) != expected { return false }
        }
        for (field, expected) in moreTargets {
            if more.valueString(for: field) != expected { return false }
        }
        return true
    }

    static let all: [AudioProfilePreset] = [
        AudioProfilePreset(
            id: "studio_bright",
            name: "Studio",
            shortName: "Studio",
            subtitle: "NR Off · Bright · Low-Cut · Front",
            icon: "sparkles",
            commonTargets: [
                ("noise_reduction", "off"),
                ("pure_vocals", "off"),
                ("tone", "bright"),
            ],
            moreTargets: [
                ("low_cut", "on"),
                ("auto_gain", "auto"),
                ("sound_direction", "front"),
            ]
        ),
        AudioProfilePreset(
            id: "noisy_room",
            name: "Noisy Room",
            shortName: "Noisy",
            subtitle: "Strong NR · Pure Vocals · Dynamic · Omni",
            icon: "wind",
            commonTargets: [
                ("noise_reduction", "strong"),
                ("pure_vocals", "on"),
                ("tone", "normal"),
            ],
            moreTargets: [
                ("low_cut", "on"),
                ("auto_gain", "dynamic"),
                ("sound_direction", "omnidirectional"),
            ]
        ),
        AudioProfilePreset(
            id: "podcast_warm",
            name: "Podcast",
            shortName: "Podcast",
            subtitle: "Weak NR · Full Tone · Pure Vocals · Front",
            icon: "mic.and.signal.meter",
            commonTargets: [
                ("noise_reduction", "weak"),
                ("pure_vocals", "on"),
                ("tone", "full"),
            ],
            moreTargets: [
                ("low_cut", "on"),
                ("auto_gain", "auto"),
                ("sound_direction", "front"),
            ]
        ),
    ]
}

struct EInkPaletteColor: Identifiable {
    let id: Int
    let name: String
    let rgb: [Int]

    var swiftUIColor: Color {
        Color(red: Double(rgb[0]) / 255.0, green: Double(rgb[1]) / 255.0, blue: Double(rgb[2]) / 255.0)
    }

    static let all: [EInkPaletteColor] = [
        EInkPaletteColor(id: 0, name: "Black", rgb: wallpaperRGB[0]),
        EInkPaletteColor(id: 1, name: "White", rgb: wallpaperRGB[1]),
        EInkPaletteColor(id: 2, name: "Yellow", rgb: wallpaperRGB[2]),
        EInkPaletteColor(id: 3, name: "Red", rgb: wallpaperRGB[3]),
        EInkPaletteColor(id: 4, name: "Blue", rgb: wallpaperRGB[4]),
        EInkPaletteColor(id: 5, name: "Green", rgb: wallpaperRGB[5]),
    ]
}

struct TXCommonState: Equatable {
    var recording: Bool
    var mute: Bool
    var gainDB: Int
    var noiseReduction: String
    var pureVocals: Bool
    var tone: String

    init?(data: Data) {
        guard let decoded = try? TXSettingsCodec.decode(group: .txCommon, data: data) else { return nil }
        self.recording = (decoded["recording"] as? String) == "on"
        self.mute = (decoded["mute"] as? String) == "on"
        self.gainDB = (decoded["gain_db"] as? Int) ?? 0
        self.noiseReduction = (decoded["noise_reduction"] as? String) ?? "off"
        self.pureVocals = (decoded["pure_vocals"] as? String) == "on"
        self.tone = (decoded["tone"] as? String) ?? "normal"
    }

    func valueString(for field: String) -> String? {
        switch field {
        case "recording": return recording ? "on" : "off"
        case "mute": return mute ? "on" : "off"
        case "gain_db": return "\(gainDB)"
        case "noise_reduction": return noiseReduction
        case "pure_vocals": return pureVocals ? "on" : "off"
        case "tone": return tone
        default: return nil
        }
    }
}

struct TXMoreState: Equatable {
    var bit32Float: Bool
    var internalRecordStereo: Bool
    var loopRecording: Bool
    var recordFileType: String
    var lowCut: Bool
    var autoGain: String
    var soundDirection: String
    var powerButton: String
    var disableButtons: Bool
    var vibration: Bool
    var led: Bool
    var autoPowerOff: Bool

    init?(data: Data) {
        guard let decoded = try? TXSettingsCodec.decode(group: .txMore, data: data) else { return nil }
        self.bit32Float = (decoded["bit_32_float"] as? String) == "on"
        self.internalRecordStereo = (decoded["internal_record_stereo"] as? String) == "on"
        self.loopRecording = (decoded["loop_recording"] as? String) == "on"
        self.recordFileType = (decoded["record_file_type"] as? String) ?? "original"
        self.lowCut = (decoded["low_cut"] as? String) == "on"
        self.autoGain = (decoded["auto_gain"] as? String) ?? "off"
        self.soundDirection = (decoded["sound_direction"] as? String) ?? "omnidirectional"
        self.powerButton = (decoded["power_button"] as? String) ?? "record_then_noise_reduction"
        self.disableButtons = (decoded["disable_buttons"] as? String) == "on"
        self.vibration = (decoded["vibration"] as? String) == "on"
        self.led = (decoded["led"] as? String) == "on"
        self.autoPowerOff = (decoded["auto_power_off"] as? String) == "on"
    }

    func valueString(for field: String) -> String? {
        switch field {
        case "bit_32_float": return bit32Float ? "on" : "off"
        case "internal_record_stereo": return internalRecordStereo ? "on" : "off"
        case "loop_recording": return loopRecording ? "on" : "off"
        case "record_file_type": return recordFileType
        case "low_cut": return lowCut ? "on" : "off"
        case "auto_gain": return autoGain
        case "sound_direction": return soundDirection
        case "power_button": return powerButton
        case "disable_buttons": return disableButtons ? "on" : "off"
        case "vibration": return vibration ? "on" : "off"
        case "led": return led ? "on" : "off"
        case "auto_power_off": return autoPowerOff ? "on" : "off"
        default: return nil
        }
    }
}

struct RecordingRow: Identifiable, Hashable {
    let id: String
    let name: String
    let format: String
    let transport: String
    let sourceKind: String
    let fileTime: UInt32
    let sizeBytes: Int
    let durationSeconds: Double
    let fileID: UInt32?
    let fragment: UInt16?
    let relativePath: String?
    let usbRoot: String?

    var isTranscodedWAV: Bool { sourceKind == "wav_transcode" }

    var recordedDateText: String {
        guard fileTime > 946_684_800 else { return "—" }
        let date = Date(timeIntervalSince1970: TimeInterval(fileTime))
        return Self.dateFormatter.string(from: date)
    }

    var durationText: String {
        durationSeconds > 0 ? MicStyle.time(durationSeconds) : "—"
    }

    var transferLabel: String {
        isTranscodedWAV ? "WAV → OGG" : "OGG"
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()
}

struct BackupEntry: Identifiable, Hashable {
    let id: String
    let path: String
    let createdAt: String
    let previewPath: String
    let md5Hex: String
    let isCurrentOnDevice: Bool
}

struct LocalTakeEntry: Identifiable, Hashable {
    let id: String
    let url: URL
    let name: String
    let sizeBytes: Int
    let modified: Date
}

final class LocalWAVPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var timer: Timer?
    var onStateChange: ((_ isPlaying: Bool, _ url: URL?, _ currentTime: TimeInterval, _ duration: TimeInterval) -> Void)?

    var isPlaying: Bool { player?.isPlaying == true }
    var currentURL: URL? { player?.url }
    var currentTime: TimeInterval { player?.currentTime ?? 0 }
    var duration: TimeInterval { player?.duration ?? 0 }

    func normalizedMeter() -> Double {
        guard let p = player, p.isPlaying else { return 0 }
        p.updateMeters()
        let db = Double(p.averagePower(forChannel: 0))
        return max(0, min(1, (db + 55.0) / 55.0))
    }

    func toggle(url: URL) {
        if let p = player, p.url == url {
            if p.isPlaying {
                p.pause()
                stopTimer()
                onStateChange?(false, url, p.currentTime, p.duration)
            } else {
                p.play()
                startTimer()
                onStateChange?(true, url, p.currentTime, p.duration)
            }
            return
        }
        play(url: url)
    }

    func play(url: URL) {
        stop(notify: false)
        do {
            let audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer.delegate = self
            audioPlayer.isMeteringEnabled = true
            audioPlayer.prepareToPlay()
            audioPlayer.play()
            self.player = audioPlayer
            onStateChange?(true, url, 0, audioPlayer.duration)
            startTimer()
        } catch {
            onStateChange?(false, nil, 0, 0)
        }
    }

    func seek(to seconds: TimeInterval, url: URL? = nil) {
        if let targetURL = url, player?.url != targetURL {
            do {
                let audioPlayer = try AVAudioPlayer(contentsOf: targetURL)
                audioPlayer.delegate = self
                audioPlayer.isMeteringEnabled = true
                audioPlayer.prepareToPlay()
                audioPlayer.currentTime = max(0, min(audioPlayer.duration, seconds))
                self.player = audioPlayer
                onStateChange?(false, targetURL, audioPlayer.currentTime, audioPlayer.duration)
                return
            } catch {
                return
            }
        }
        guard let p = player else { return }
        p.currentTime = max(0, min(p.duration, seconds))
        onStateChange?(p.isPlaying, p.url, p.currentTime, p.duration)
    }

    func skip(by delta: TimeInterval, url: URL? = nil) {
        let base = (url == nil || player?.url == url) ? currentTime : 0
        seek(to: base + delta, url: url)
    }

    func stop(notify: Bool = true) {
        stopTimer()
        player?.stop()
        player = nil
        if notify {
            onStateChange?(false, nil, 0, 0)
        }
    }

    private func startTimer() {
        stopTimer()
        let tick = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            guard let self, let p = self.player else { return }
            self.onStateChange?(p.isPlaying, p.url, p.currentTime, p.duration)
        }
        timer = tick
        RunLoop.main.add(tick, forMode: .common)
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        stopTimer()
        let finishedURL = player.url
        let dur = player.duration
        player.currentTime = 0
        onStateChange?(false, finishedURL, 0, dur)
    }
}

@Observable
@MainActor
final class MicProStore {
    weak var probe: Probe?

    var selectedSection: StudioSection = .overview
    var studioOpenRequestToken: UInt64 = 0
    var settingsOpenRequestToken: UInt64 = 0

    // Connection & Hardware Status
    var configured = DeviceConfig.target != nil
    var serialSuffix = DeviceConfig.serialSuffix
    var deviceAddress = DeviceConfig.address
    var firmwareVersion: String?
    var bluetoothConnected = false
    var primaryControlAvailable = false
    var sppPort12Available = false
    var port10Authorized = false
    var usbVolumeName: String?
    var handoffSuppressed = false
    var handoffDescription = "In Use by Mac"
    var busy = false
    var linkNeedsReset = false
    var lastActionSummary = "Ready"

    // Native macOS Toolbar Status & Window-Scoped Alerts (Zero fake web bannerBar)
    var toolbarStatusText: String?
    private var toolbarStatusToken: UInt64 = 0
    var studioAlertError: StudioAlertError?

    // Surface-Scoped Active-Mic Conflict Shield ("Mic Guard")
    var activeMicClients: [String] = []
    var isMicActiveInOtherApp = false
    var pendingGuardedAction: ScopedGuardedAction?

    var activeMicClientSummary: String {
        activeMicClients.isEmpty ? "another macOS app" : activeMicClients.joined(separator: ", ")
    }

    // Battery & Activity (Port 10 0x1005 is primary truth; macOS helper is fallback)
    var batteryPercent: Int?
    var batteryIsPort10Live = false
    var batteryIsCached = false
    var batterySource: String?
    var sppTelemetryByte13: Int?
    var chargingLabel = "Charging status unknown"
    var powerConnected = false
    var activityText = "Checking Mac audio activity…"
    var recordingStatusText = "On-device Recording: Unknown"
    var internalRecording = false
    var batteryHistory: [PowerObservation] = []

    // Audio Routing (CoreAudio HAL privacy-filtered + live observer)
    var inputDevices: [AudioDevice] = []
    var outputDevices: [AudioDevice] = []
    var selectedInputUID = ""
    var selectedOutputUID = ""
    private var audioObserver: AudioRoutingObserver?

    // Tactile Actions (Rapid 4-cycle LED strobe default)
    var strobeCycles = 4
    var strobeHoldSeconds: Double = 0.18

    // 48 kHz LC3 HD Audio + Native Core Audio Process Tap Virtual Microphone
    var liblc3Available = DynamicLC3Decoder.availableLibraryPath != nil
    var liblc3Path = DynamicLC3Decoder.availableLibraryPath
    var lc3Active = false
    var lc3Opening = false
    var lc3Mode: LC3AudioSession.Mode = .idle
    var lc3Elapsed: TimeInterval = 0
    var lc3TargetDuration: TimeInterval?
    var lc3Packets = 0
    var lc3Frames = 0
    var lc3CrcErrors = 0
    var lc3DecodeErrors = 0
    var lc3RMSDB: Double = -120
    var lc3PeakDB: Double = -120
    var lc3OverallPeakDB: Double = -120
    var lc3NoiseReduction: UInt8?
    var lc3LevelHistory: [Double] = Array(repeating: 0, count: 48)
    var lc3MonitorOutputUID = ""
    var lc3RecordDurationSeconds = 5
    var lc3MonitorWhileRecording = false
    var lc3LastSavedURL: URL?
    var lc3LastError: String?
    var lc3LastRequestedMode: LC3AudioSession.Mode = .monitoring
    var lc3RecentTakes: [LocalTakeEntry] = []
    var virtualMicSupported = CoreAudioVirtualMic.isSupported
    var virtualMicActive = false
    var virtualMicHearInHeadphones = false
    var virtualMicError: String?
    var autoPlayTestClip: Bool = {
        if UserDefaults.standard.object(forKey: "autoPlayTestClip") == nil { return true }
        return UserDefaults.standard.bool(forKey: "autoPlayTestClip")
    }() {
        didSet { UserDefaults.standard.set(autoPlayTestClip, forKey: "autoPlayTestClip") }
    }
    private var wasTimedRecordingActive = false

    // Local WAV Playback (Voice Memos-grade interactive waveform player)
    let wavPlayer = LocalWAVPlayer()
    var playingTakeURL: URL?
    var isAudioPlaying = false
    var playbackTime: TimeInterval = 0
    var playbackDuration: TimeInterval = 0

    // Port 10 Auth & 18 TX Settings (Confirmed-State + Serial DeviceCommandLane)
    var port10Active = false
    var port10Stage = "idle"
    var port10StatusMessage = ""
    var waitingForPowerButton = false
    var unlockStartedAt: Date?
    var unlockTotalSeconds: Int = 90
    var unlockSecondsRemaining: Int = 90
    var justUnlockedCelebration = false
    var pendingFields: Set<String> = []
    var pendingProfileID: String?
    var inlineCommandError: String?
    var retryLastFailedCommand: (() -> Void)?
    var txCommon: TXCommonState?
    var txMore: TXMoreState?
    var txCommonHex = ""
    var txMoreHex = ""
    var autoDeleteAfterTransfer: Bool?
    var lastSettingFeedback: String?

    var settingWriteInFlight: Bool { !pendingFields.isEmpty || pendingProfileID != nil }

    func isFieldPending(_ field: String) -> Bool {
        pendingFields.contains(field)
    }

    var activeProfileID: String? {
        AudioProfilePreset.all.first(where: { $0.matches(common: txCommon, more: txMore) })?.id
    }

    var isSuperPointingActive: Bool {
        txMore?.soundDirection == "super_pointing"
    }

    // E-Ink Studio 3.0 (Image Playground + Photos HIG)
    var einkCreatorMode: EInkCreatorMode = .aiGenerate
    var einkInspectorVisible = false
    var deviceVerifiedWallpaper: NSImage?
    var deviceVerifiedWallpaperPath: String?
    var deviceVerifiedWallpaperMD5: String?
    var einkAutoSyncing = false
    var sourceImage: NSImage?
    var sourceImageName = "Blank Canvas"
    var einkFit: WallpaperRenderOptions.Fit = .contain
    var einkBackgroundIndex = 1
    var einkDither = true
    var einkSaturation: Double = 1.25
    var einkOffsetX: Double = 0
    var einkOffsetY: Double = 0
    var einkBannerText = ""
    var einkBannerPosition: WallpaperRenderOptions.LabelPosition = .bottom
    var einkBannerTextColorIndex = 1
    var einkBannerBgColorIndex = 0
    var renderedPreview: NSImage?
    var renderedPNGData: Data?
    var renderedByteCount = 0
    var einkRenderError: String?
    var einkStatusMessage = "Describe artwork below, choose a photo, or create a badge."
    var backups: [BackupEntry] = []
    var backupThumbnails: [String: NSImage] = [:]

    // Offline Templates & QR State
    var badgeHeadline = "ON AIR"
    var badgeSubline = "LIVE MIC"
    var badgeBgIndex = 3
    var badgeAccentIndex = 1
    var badgeTextIndex = 1
    var qrPayload = "https://github.com/yigitkonur"
    var qrCaption = "SCAN ME"

    // AI Prompt-to-E-Ink (Cloudflare Worker) State
    var aiWorkerURL: String = WallpaperAIClient.configuredEndpoint
    var aiPrompt = ""
    var aiStyle: EInkAIStyle = .boldIcon
    var aiModel: EInkAIModel = .flare
    var aiTransparentBg = true
    var aiGenerating = false
    var aiError: String?
    var aiRateLimitCountdown = 0
    private var aiCooldownTimer: Timer?

    // Saved Wallpaper Library
    var libraryAssets: [WallpaperAsset] = []
    var libraryThumbnails: [String: NSImage] = [:]
    private var wallpaperLibrary: WallpaperLibrary?

    // Recordings (Bluetooth-only in Mac app UI)
    var recordingTransport = "bluetooth"
    var recordingSearch = ""
    var recordings: [RecordingRow] = []
    var hasScannedRecordings = false
    var recordingScanError: String?
    var recordingsSummary = "Wireless Bluetooth export (originals stay on Mic Pro)"
    var recordingsStatus = ""
    var recordingRequestID: String?
    var recordingTransferActive = false
    var recordingTransferFraction: Double = 0
    var recordingTransferMetrics = ""
    var recordingTransferCanCancel = false
    var lastExportedRecordingPath: String?
    var isScanningRecordingList = false

    var isUSBAvailable: Bool {
        if usbVolumeName != nil { return true }
        if let custom = UserDefaults.standard.string(forKey: "recordingUSBRoot"),
           (try? USBRecordingStore(root: URL(fileURLWithPath: custom))) != nil {
            return true
        }
        return false
    }

    // Diagnostics & App Prefs
    var powerInsightsText = "Collecting power observations…"
    var powerAdviceText = ""
    var recentLogLines = ""
    var panelShortcutSelection = 0
    var panelShortcutError: String?
    var edgeDockEnabled = false
    var edgeDockCompact = false
    var edgeDockAlways = false
    var codexEnabled = DeviceConfig.codexQuotaEnabled
    var codexSummary = ""
    var codexDetail = ""
    var discoveryScanActive = false

    private var refreshTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var lastVerifiedPathCache: String?
    private var lastLogRefreshAt: Date = .distantPast
    private var lastBackupsRefreshAt: Date = .distantPast
    private var lastTakesRefreshAt: Date = .distantPast

    init(probe: Probe?) {
        self.probe = probe
        wavPlayer.onStateChange = { [weak self] playing, url, currentTime, duration in
            Task { @MainActor in
                guard let self else { return }
                self.isAudioPlaying = playing
                self.playingTakeURL = url
                self.playbackTime = currentTime
                self.playbackDuration = duration
            }
        }
        audioObserver = AudioRoutingObserver { [weak self] in
            Task { @MainActor in
                self?.refreshAudioDevices()
            }
        }
        installVolumeObservers()
        wireBackendCallbacks()
        if let existingPath = UserDefaults.standard.string(forKey: "lastVerifiedWallpaperPNG"),
           let existingImg = NSImage(contentsOfFile: existingPath) {
            sourceImage = Self.extractVisibleEInkViewport(existingImg)
            sourceImageName = "Current On-Device Screen"
            einkFit = .cover
            rerenderWallpaper()
        } else {
            createBlankSourceCanvas()
        }
        refreshBackups()
        refreshRecentTakes()
        refreshWallpaperLibrary()
        syncFromProbe()
        startRefreshTimer()
    }

    private static func extractVisibleEInkViewport(_ panelImage: NSImage) -> NSImage {
        let size = panelImage.size
        // Verified 240×240 hardware backups keep the visible circular E-Ink screen in y: 32..<240.
        guard abs(size.width - 240) < 2, abs(size.height - 240) < 2 else { return panelImage }
        let cropped = NSImage(size: NSSize(width: 240, height: 208))
        cropped.lockFocus()
        panelImage.draw(
            in: NSRect(x: 0, y: 0, width: 240, height: 208),
            from: NSRect(x: 0, y: 32, width: 240, height: 208),
            operation: .copy,
            fraction: 1
        )
        cropped.unlockFocus()
        return cropped
    }

    private func installVolumeObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        let mountObs = nc.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.probe?.usbVolumeCheckedAt = .distantPast
                self.syncFromProbe()
                if self.selectedSection == .recordings && self.recordingTransport == "usb" && self.isUSBAvailable {
                    self.refreshRecordings()
                }
            }
        }
        let unmountObs = nc.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.probe?.usbVolumeCheckedAt = .distantPast
                self.syncFromProbe()
                if self.recordingTransport == "usb" && !self.isUSBAvailable {
                    self.recordings = []
                    self.recordingsSummary = "Mic Pro USB drive ejected"
                }
            }
        }
        workspaceObservers = [mountObs, unmountObs]
    }

    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.syncFromProbe()
            }
        }
        refreshTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: - Window Navigation Requests (Scene Environment Bridge)

    func requestOpenStudio(section: StudioSection?) {
        if let section {
            selectedSection = section
        }
        studioOpenRequestToken &+= 1
    }

    func requestOpenSettings() {
        settingsOpenRequestToken &+= 1
    }

    // MARK: - Native Toolbar Status & Alerts

    func setToolbarStatus(_ text: String, autoDismissSeconds: Double = 3.2) {
        toolbarStatusText = text
        toolbarStatusToken &+= 1
        let captured = toolbarStatusToken
        guard autoDismissSeconds > 0 else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(autoDismissSeconds * 1_000_000_000))
            guard let self, self.toolbarStatusToken == captured else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self.toolbarStatusText = nil
            }
        }
    }

    func presentStudioError(title: String, message: String) {
        studioAlertError = StudioAlertError(title: title, message: message)
    }

    func clearInlineCommandError() {
        inlineCommandError = nil
        retryLastFailedCommand = nil
    }

    // MARK: - Backend Callback Wiring

    func wireBackendCallbacks() {
        guard let probe = probe else { return }
        if probe.lc3Session == nil { probe.lc3Session = LC3AudioSession(probe: probe) }
        probe.lc3Session?.onLiveUpdate = { [weak self] in
            Task { @MainActor in
                self?.syncLC3State()
            }
        }
        if probe.virtualMic == nil { probe.virtualMic = CoreAudioVirtualMic() }
        probe.virtualMic?.onStateChange = { [weak self] in
            Task { @MainActor in
                self?.syncVirtualMicState()
                self?.refreshAudioDevices()
            }
        }
        if probe.port10Session == nil { probe.port10Session = Port10DirectSession(probe: probe) }
        probe.port10Session?.onStateChange = { [weak self] stage, message in
            Task { @MainActor in
                guard let self else { return }
                let wasWaiting = self.waitingForPowerButton
                self.port10Stage = stage
                self.port10StatusMessage = message
                self.waitingForPowerButton = stage == "waiting_button"
                self.port10Active = stage != "idle"
                if self.waitingForPowerButton && !wasWaiting {
                    self.unlockStartedAt = Date()
                    self.unlockSecondsRemaining = self.unlockTotalSeconds
                } else if !self.waitingForPowerButton {
                    self.unlockStartedAt = nil
                }
            }
        }
        probe.port10Session?.onCompleted = { [weak self] mode, reply in
            Task { @MainActor in
                guard let self else { return }
                let ok = (reply["ok"] as? Bool) == true
                if mode == .authorize {
                    if ok {
                        NSSound(named: "Glass")?.play()
                        withAnimation(.spring(duration: 0.35)) {
                            self.justUnlockedCelebration = true
                        }
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: 2_200_000_000)
                            withAnimation(.easeOut(duration: 0.25)) {
                                self?.justUnlockedCelebration = false
                            }
                        }
                        self.clearInlineCommandError()
                        self.setToolbarStatus("Controls unlocked")
                    } else if (reply["error"] as? String) != "cancelled_by_user" {
                        self.inlineCommandError = "Unlock timed out — click Unlock and press the side Power button once."
                    }
                } else if mode == .settingsGet {
                    if ok {
                        self.lastSettingFeedback = "Synced"
                        self.setToolbarStatus("Synced with Mic Pro")
                    } else if (reply["error"] as? String) == "needs_physical_authorization" {
                        self.lastSettingFeedback = "Unlock with a single Power button press"
                    } else {
                        self.lastSettingFeedback = "Could not read settings"
                    }
                }
                self.syncFromProbe()
            }
        }
    }

    func syncFromProbe() {
        guard let probe = probe else { return }
        wireBackendCallbacks()

        let btDevice = SystemBattery.device()
        bluetoothConnected = btDevice?.isConnected() == true
        primaryControlAvailable = probe.primaryControlAvailable
        firmwareVersion = probe.firmwareVersion
        if let dev = btDevice, bluetoothConnected, let services = dev.services as? [IOBluetoothSDPServiceRecord] {
            sppPort12Available = services.contains { $0.matchesUUID16(0x1101) }
        } else {
            sppPort12Available = false
        }
        port10Authorized = probe.authorized
        usbVolumeName = probe.connectedUSBVolumes().first?.root.lastPathComponent
        handoffSuppressed = probe.handoffSuppressed
        handoffDescription = probe.handoffDescription
        busy = probe.deviceTransactionBusy
        linkNeedsReset = bluetoothConnected && probe.consecutiveTelemetryTimeouts >= 2
        lastActionSummary = probe.lastActionSummary ?? "Ready"
        einkAutoSyncing = probe.wallpaperAutoSyncInFlight
        discoveryScanActive = probe.discoveryObserver != nil

        // True battery priority: Port 10 0x1005 live reading FIRST -> macOS helper fallback
        if let p10Batt = probe.currentBatteryPower {
            batteryPercent = p10Batt.info.percent
            batteryIsPort10Live = true
            batteryIsCached = false
            batterySource = "Live"
            powerConnected = p10Batt.info.powerType == 1
        } else {
            batteryPercent = probe.batteryLevel
            batteryIsPort10Live = false
            batteryIsCached = probe.batteryIsCached
            batterySource = probe.batterySource
            powerConnected = false
        }
        chargingLabel = probe.chargingLabel

        // Fresh active-mic detection for Mic Guard
        let usage = PowerMonitor.usage(maxAge: 0.4)
        activeMicClients = (usage["active_input_client_names"] as? [String]) ?? []
        isMicActiveInOtherApp = (usage["mic_input_running"] as? Bool) == true

        let strings = probe.powerStrings()
        activityText = strings.activity
        recordingStatusText = strings.recording

        // Always reflect confirmed hardware bytes (no optimistic drift)
        if let common = probe.latestCommon {
            txCommon = TXCommonState(data: common)
            internalRecording = txCommon?.recording ?? (probe.currentRecording == true)
            txCommonHex = common.map { String(format: "%02x", $0) }.joined(separator: " ")
        } else {
            internalRecording = probe.currentRecording == true
        }
        if let more = probe.latestMore ?? probe.moreSettings {
            txMore = TXMoreState(data: more)
            txMoreHex = more.map { String(format: "%02x", $0) }.joined(separator: " ")
        }

        powerAdviceText = strings.advice

        if let started = unlockStartedAt, waitingForPowerButton {
            let elapsed = Int(Date().timeIntervalSince(started))
            unlockSecondsRemaining = max(0, unlockTotalSeconds - elapsed)
        }
        if let autoDel = probe.autoDeleteAfterTransfer {
            autoDeleteAfterTransfer = autoDel
        } else if let recAttrs = probe.port10Session?.lastRecAttrsData, recAttrs.count > 3 {
            autoDeleteAfterTransfer = recAttrs[3] != 0
        }

        if let p10 = probe.port10Session {
            port10Active = p10.active
            port10Stage = p10.stage
            waitingForPowerButton = p10.waitingForPowerButton
            if p10.active { port10StatusMessage = p10.statusMessage }
        }

        let verifiedPath = UserDefaults.standard.string(forKey: "lastVerifiedWallpaperPNG")
        let verifiedMD5 = UserDefaults.standard.string(forKey: "lastVerifiedWallpaperMD5")
        if verifiedPath != lastVerifiedPathCache || verifiedMD5 != deviceVerifiedWallpaperMD5 {
            lastVerifiedPathCache = verifiedPath
            deviceVerifiedWallpaperPath = verifiedPath
            deviceVerifiedWallpaperMD5 = verifiedMD5
            deviceVerifiedWallpaper = verifiedPath.flatMap { NSImage(contentsOfFile: $0) }
            refreshBackups()
        }

        refreshAudioDevices()
        syncLC3State()
        syncVirtualMicState()
        syncTransferProgress()

        panelShortcutSelection = probe.panelShortcut?.selection ?? 0
        panelShortcutError = probe.panelShortcut?.error
        edgeDockEnabled = probe.edgeDock?.enabled == true
        edgeDockCompact = probe.edgeDock?.compact == true
        edgeDockAlways = probe.edgeDock?.always == true
        codexSummary = probe.codexQuota.summary
        codexDetail = probe.codexQuota.detail

        if selectedSection == .battery || probe.settingsWindowVisible {
            probe.loadPowerHistory()
            batteryHistory = probe.powerHistory
            powerInsightsText = PowerInsights.summary(probe.powerHistory)
            if Date().timeIntervalSince(lastLogRefreshAt) >= 2 {
                lastLogRefreshAt = Date()
                refreshLogTail()
            }
        }
        if selectedSection == .eink && Date().timeIntervalSince(lastBackupsRefreshAt) >= 4 {
            lastBackupsRefreshAt = Date()
            refreshBackups()
        }
        if selectedSection == .audio48k && Date().timeIntervalSince(lastTakesRefreshAt) >= 3 {
            lastTakesRefreshAt = Date()
            refreshRecentTakes()
        }
    }

    func syncLC3State() {
        guard let session = probe?.lc3Session else { return }
        liblc3Available = DynamicLC3Decoder.availableLibraryPath != nil
        liblc3Path = DynamicLC3Decoder.availableLibraryPath
        let wasActive = lc3Active
        lc3Active = session.active
        lc3Opening = session.opening
        lc3Mode = session.mode
        lc3Elapsed = session.elapsedSeconds
        lc3TargetDuration = session.targetDuration
        lc3Packets = session.packetCount
        lc3Frames = session.frameCount
        lc3CrcErrors = session.crcErrors
        lc3DecodeErrors = session.decodeErrors
        lc3RMSDB = session.latestRMSDB
        lc3PeakDB = session.latestPeakDB
        lc3OverallPeakDB = session.peakOverallDB
        lc3NoiseReduction = session.lastNoiseReduction
        if let rawB13 = session.lastBatteryPercent {
            sppTelemetryByte13 = Int(rawB13)
        }
        lc3LevelHistory = session.levelHistory

        if session.active && session.mode == .recording && session.targetDuration != nil {
            wasTimedRecordingActive = true
        }

        // Only echo HD Audio errors in the global toolbar when the user isn't already viewing HD Audio
        // (avoids duplicating the exact same message in both toolbar and Signal Level card).
        if let err = session.lastError, err != lc3LastError, selectedSection != .audio48k {
            setToolbarStatus(err, autoDismissSeconds: 4.5)
        }
        lc3LastError = session.lastError

        // If HD streaming stops completely while Virtual Mic was active, tear down the virtual mic cleanly
        // so Zoom/Meet/OBS never hold onto a silent disconnected input device.
        if wasActive && !session.active && probe?.virtualMic?.isActive == true {
            probe?.virtualMic?.stop()
        }

        if let saved = session.lastSavedURL, saved != lc3LastSavedURL {
            lc3LastSavedURL = saved
            refreshRecentTakes()
            if wasActive && !session.active && wasTimedRecordingActive && session.frameCount > 0 {
                wasTimedRecordingActive = false
                if autoPlayTestClip {
                    wavPlayer.play(url: saved)
                    setToolbarStatus("Playing newly recorded 48 kHz clip")
                }
            }
        } else if !session.active {
            wasTimedRecordingActive = false
        }
    }

    func syncVirtualMicState() {
        guard let vm = probe?.virtualMic else { return }
        virtualMicActive = vm.isActive
        virtualMicHearInHeadphones = vm.hearInHeadphones
        virtualMicError = vm.lastError
    }

    func enableVirtualMic() {
        guard let probe = probe else { return }
        wireBackendCallbacks()
        guard let vm = probe.virtualMic else { return }
        do {
            try vm.start(hearInHeadphones: virtualMicHearInHeadphones)
            virtualMicError = nil
            syncVirtualMicState()
            refreshAudioDevices()
            if probe.lc3Session?.active != true && sppPort12Available && liblc3Available {
                startLC3Monitor(from: .studio)
            }
            setToolbarStatus("Virtual Microphone “\(CoreAudioVirtualMic.aggregateName)” ready")
        } catch {
            virtualMicError = error.localizedDescription
            syncVirtualMicState()
        }
    }

    func disableVirtualMic() {
        probe?.virtualMic?.stop()
        if probe?.lc3Session?.active == true && probe?.lc3Session?.mode == .monitoring {
            probe?.lc3Session?.stop()
        }
        syncVirtualMicState()
        syncLC3State()
        refreshAudioDevices()
        setToolbarStatus("Virtual Microphone disabled")
    }

    func setVirtualMicHearInHeadphones(_ enabled: Bool) {
        virtualMicHearInHeadphones = enabled
        probe?.virtualMic?.setHearInHeadphones(enabled)
        syncVirtualMicState()
    }

    func setVirtualMicAsMacDefaultInput() {
        selectSystemAudio(uid: CoreAudioVirtualMic.aggregateUID, direction: .input)
    }

    func openSystemAudioPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func dismissLC3Error() {
        probe?.lc3Session?.clearError()
        lc3LastError = nil
    }

    func retryLastLC3Action() {
        dismissLC3Error()
        if lc3LastRequestedMode == .recording {
            startLC3Recording(from: .studio)
        } else {
            startLC3Monitor(from: .studio)
        }
    }

    func refreshAudioDevices() {
        guard let all = try? AudioRouting.devices() else { return }
        inputDevices = all.filter { $0.inputChannels > 0 }
        // Never allow routing monitor playback back into our own Virtual Microphone aggregate device.
        outputDevices = all.filter { $0.outputChannels > 0 && $0.uid != CoreAudioVirtualMic.aggregateUID }
        if let curIn = try? AudioRouting.current(.input),
           let match = inputDevices.first(where: { $0.id == curIn }) {
            selectedInputUID = match.uid
        }
        if let curOut = try? AudioRouting.current(.output),
           let match = outputDevices.first(where: { $0.id == curOut }) {
            selectedOutputUID = match.uid
        }
    }

    func selectSystemAudio(uid: String, direction: AudioDirection) {
        do {
            try AudioRouting.select(uid: uid, direction: direction)
            let name = (direction == .input ? inputDevices : outputDevices).first(where: { $0.uid == uid })?.name ?? uid
            probe?.lastActionSummary = "Switched \(direction == .input ? "input" : "output") to \(name)"
            setToolbarStatus("Switched \(direction == .input ? "input" : "output") to \(name)")
            refreshAudioDevices()
        } catch {
            presentStudioError(title: "Audio Switch Failed", message: error.localizedDescription)
        }
    }

    // MARK: - Surface-Scoped Active-Mic Conflict Shield (Mic Guard)

    func requestGuardedAction(_ action: GuardedMicAction, from surface: AlertSurface) {
        let usage = PowerMonitor.usage(maxAge: 0)
        activeMicClients = (usage["active_input_client_names"] as? [String]) ?? []
        isMicActiveInOtherApp = (usage["mic_input_running"] as? Bool) == true

        if isMicActiveInOtherApp {
            pendingGuardedAction = ScopedGuardedAction(action: action, surface: surface)
            return
        }
        executeGuardedAction(action)
    }

    func confirmPendingGuardedAction() {
        guard let scoped = pendingGuardedAction else { return }
        pendingGuardedAction = nil
        executeGuardedAction(scoped.action)
    }

    func cancelPendingGuardedAction() {
        pendingGuardedAction = nil
    }

    private func executeGuardedAction(_ action: GuardedMicAction) {
        switch action {
        case .startLC3Monitor:
            startLC3MonitorUnchecked()
        case .startLC3Recording:
            startLC3RecordingUnchecked()
        case .disconnectBluetooth:
            probe?.toggleBluetooth()
        case .handoffToPhone:
            probe?.toggleDeviceOwnership()
        }
    }

    // MARK: - Hardware Actions

    func triggerVibrate() {
        if isSuperPointingActive {
            inlineCommandError = "Vibration test is unavailable in Super Pointing mode. Switch Pickup Mode or use Flash Lights."
            return
        }
        clearInlineCommandError()
        probe?.vibrateAndReconnect()
        setToolbarStatus("Sending vibration cue…", autoDismissSeconds: 6)
    }

    func triggerBlink() {
        clearInlineCommandError()
        probe?.startAgentBlink(id: UUID().uuidString, duration: strobeHoldSeconds, cycles: strobeCycles)
        setToolbarStatus("Flashing status lights (\(strobeCycles)×)…", autoDismissSeconds: 6)
    }

    func toggleBluetoothConnection(from surface: AlertSurface = .studio) {
        if bluetoothConnected {
            requestGuardedAction(.disconnectBluetooth, from: surface)
        } else {
            probe?.toggleBluetooth()
        }
    }

    func toggleDeviceHandoff(from surface: AlertSurface = .studio) {
        if !handoffSuppressed {
            requestGuardedAction(.handoffToPhone, from: surface)
        } else {
            probe?.toggleDeviceOwnership()
        }
    }

    func refreshAllStatus() {
        probe?.refreshPowerStatus()
        syncFromProbe()
        setToolbarStatus("Refreshing device status…", autoDismissSeconds: 2.0)
    }

    func resetBluetoothConnection() {
        probe?.resetBluetoothLink()
        setToolbarStatus("Refreshing Bluetooth connection…", autoDismissSeconds: 4.5)
        syncFromProbe()
    }

    func selectMonitorOutput(uid: String) {
        lc3MonitorOutputUID = uid
        probe?.lc3Session?.updateOutputDevice(resolvedMonitorOutputDeviceID())
    }

    // MARK: - 48 kHz LC3 HD Audio Actions

    private func resolvedMonitorOutputDeviceID() -> AudioDeviceID? {
        guard !lc3MonitorOutputUID.isEmpty else { return nil }
        return outputDevices.first(where: { $0.uid == lc3MonitorOutputUID })?.id
    }

    func startLC3Recording(from surface: AlertSurface = .studio) {
        requestGuardedAction(.startLC3Recording, from: surface)
    }

    func startLC3Monitor(from surface: AlertSurface = .studio) {
        requestGuardedAction(.startLC3Monitor, from: surface)
    }

    private func startLC3RecordingUnchecked() {
        guard let probe = probe else { return }
        if probe.lc3Session == nil { probe.lc3Session = LC3AudioSession(probe: probe) }
        wireBackendCallbacks()
        lc3LastRequestedMode = .recording
        if wavPlayer.isPlaying { wavPlayer.stop() }
        let dur: TimeInterval? = lc3RecordDurationSeconds > 0 ? TimeInterval(lc3RecordDurationSeconds) : nil
        wasTimedRecordingActive = dur != nil
        probe.lc3Session?.startRecord(
            id: nil,
            seconds: dur,
            outPath: nil,
            monitor: lc3MonitorWhileRecording,
            outputDeviceID: lc3MonitorWhileRecording ? resolvedMonitorOutputDeviceID() : nil
        )
        syncLC3State()
    }

    private func startLC3MonitorUnchecked() {
        guard let probe = probe else { return }
        if probe.lc3Session == nil { probe.lc3Session = LC3AudioSession(probe: probe) }
        wireBackendCallbacks()
        lc3LastRequestedMode = .monitoring
        if wavPlayer.isPlaying { wavPlayer.stop() }
        probe.lc3Session?.startMonitor(id: nil, outputDeviceID: resolvedMonitorOutputDeviceID())
        syncLC3State()
    }

    func stopLC3Session() {
        probe?.virtualMic?.stop()
        probe?.lc3Session?.stop()
        syncVirtualMicState()
        syncLC3State()
        refreshRecentTakes()
    }

    func refreshRecentTakes() {
        let dir = URL(fileURLWithPath: projectRoot + "/recordings")
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            lc3RecentTakes = []
            return
        }
        lc3RecentTakes = files
            .filter { $0.pathExtension.lowercased() == "wav" && $0.lastPathComponent.hasPrefix("lc3-48khz-") }
            .compactMap { url -> LocalTakeEntry? in
                let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let size = vals?.fileSize ?? 0
                guard size > 44 else { return nil }
                return LocalTakeEntry(
                    id: url.path,
                    url: url,
                    name: url.lastPathComponent,
                    sizeBytes: size,
                    modified: vals?.contentModificationDate ?? .distantPast
                )
            }
            .sorted { $0.modified > $1.modified }
            .prefix(12)
            .map { $0 }
        if let current = lc3LastSavedURL, !FileManager.default.fileExists(atPath: current.path) {
            lc3LastSavedURL = lc3RecentTakes.first?.url
        } else if lc3LastSavedURL == nil, let first = lc3RecentTakes.first {
            lc3LastSavedURL = first.url
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Port 10 Auth & Confirmed-State Serial DeviceCommandLane

    func startPort10Authorize() {
        guard let probe = probe else { return }
        clearInlineCommandError()
        if probe.port10Session == nil { probe.port10Session = Port10DirectSession(probe: probe) }
        wireBackendCallbacks()
        probe.port10Session?.startAuthorize(id: nil, timeout: 90)
    }

    func cancelPort10() {
        pendingFields.removeAll()
        pendingProfileID = nil
        unlockStartedAt = nil
        probe?.userCommandLaneBusy = false
        probe?.port10Session?.cancel()
    }

    func refreshTXSettings() {
        guard let probe = probe else { return }
        if probe.port10Session == nil { probe.port10Session = Port10DirectSession(probe: probe) }
        wireBackendCallbacks()
        probe.port10Session?.startSettingsGet(id: nil)
    }

    /// Serializes a single whole-group write (1..N fields in the same group) through `DeviceCommandLane`.
    private func executeGroupBatchOnLane(
        group: TXSettingsCodec.Group,
        changes: [(String, String)]
    ) async -> CommandWriteOutcome {
        guard let probe = probe else {
            return CommandWriteOutcome(ok: false, error: "not_connected", afterDescription: nil)
        }
        let lane = probe.commandLane
        probe.userCommandLaneBusy = true
        defer {
            Task { @MainActor [weak probe] in
                guard let probe else { return }
                let stillBusy = await probe.commandLane.isBusy
                probe.userCommandLaneBusy = stillBusy
            }
        }
        do {
            let store = self
            return try await lane.enqueue {
                await MainActor.run {
                    store.wireBackendCallbacks()
                }
                // Wait cleanly if a background telemetry poll is finishing its RFCOMM close (up to 3s).
                for _ in 0..<60 {
                    let isClear = await MainActor.run { () -> Bool in
                        guard let p = store.probe else { return true }
                        return p.port10Session?.active != true && p.recordingReader?.busy != true && !p.deviceTransactionBusy
                    }
                    if isClear { break }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }

                return await withCheckedContinuation { (continuation: CheckedContinuation<CommandWriteOutcome, Never>) in
                    Task { @MainActor in
                        guard let probe = store.probe else {
                            continuation.resume(returning: CommandWriteOutcome(ok: false, error: "not_connected", afterDescription: nil))
                            return
                        }
                        if probe.port10Session == nil {
                            probe.port10Session = Port10DirectSession(probe: probe)
                            store.wireBackendCallbacks()
                        }
                        probe.port10Session?.startSettingsSetBatch(id: nil, group: group, changes: changes) { reply in
                            let ok = (reply["ok"] as? Bool) == true
                            let err = reply["error"] as? String
                            let after = reply["after"].map { "\($0)" }
                            continuation.resume(returning: CommandWriteOutcome(ok: ok, error: err, afterDescription: after))
                        }
                    }
                }
            }
        } catch {
            return CommandWriteOutcome(ok: false, error: error.localizedDescription, afterDescription: nil)
        }
    }

    func setTXSetting(group: TXSettingsCodec.Group, field: String, value: String) {
        guard let probe = probe else { return }
        if probe.lc3Session?.active == true {
            inlineCommandError = "Stop HD Live Monitor before changing microphone settings."
            setToolbarStatus("Stop HD Live Monitor first")
            return
        }
        clearInlineCommandError()
        pendingFields.insert(field)
        lastSettingFeedback = "Updating…"

        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.executeGroupBatchOnLane(group: group, changes: [(field, value)])
            self.pendingFields.remove(field)
            self.syncFromProbe()

            if outcome.ok {
                self.lastSettingFeedback = "Saved"
                self.setToolbarStatus("Updated \(Self.friendlyFieldName(field))", autoDismissSeconds: 2.2)
            } else if outcome.error != "cancelled_by_user" {
                self.lastSettingFeedback = "Update failed"
                self.inlineCommandError = Self.friendlyWriteError(outcome.error)
                self.retryLastFailedCommand = { [weak self] in
                    self?.setTXSetting(group: group, field: field, value: value)
                }
            }
        }
    }

    func applyAudioPreset(_ preset: AudioProfilePreset) {
        guard port10Authorized else {
            inlineCommandError = "Unlock controls once with the side Power button before switching sound profiles."
            return
        }
        if probe?.lc3Session?.active == true {
            inlineCommandError = "Stop HD Live Monitor before switching sound profiles."
            return
        }

        let commonDiff = preset.commonTargets.filter { field, target in
            txCommon?.valueString(for: field) != target
        }
        let moreDiff = preset.moreTargets.filter { field, target in
            txMore?.valueString(for: field) != target
        }

        if commonDiff.isEmpty && moreDiff.isEmpty {
            setToolbarStatus("\(preset.name) is already active", autoDismissSeconds: 2.0)
            return
        }

        clearInlineCommandError()
        pendingProfileID = preset.id
        let tracked = commonDiff.map(\.0) + moreDiff.map(\.0)
        pendingFields.formUnion(tracked)
        lastSettingFeedback = "Applying \(preset.name)…"

        Task { @MainActor [weak self] in
            guard let self else { return }
            var firstFailure: CommandWriteOutcome?

            if !commonDiff.isEmpty {
                let res = await self.executeGroupBatchOnLane(group: .txCommon, changes: commonDiff)
                if !res.ok { firstFailure = res }
            }
            if firstFailure == nil, !moreDiff.isEmpty {
                if !commonDiff.isEmpty {
                    try? await Task.sleep(nanoseconds: 60_000_000)
                }
                let res = await self.executeGroupBatchOnLane(group: .txMore, changes: moreDiff)
                if !res.ok { firstFailure = res }
            }

            for f in tracked { self.pendingFields.remove(f) }
            if self.pendingProfileID == preset.id { self.pendingProfileID = nil }
            self.syncFromProbe()

            if let failure = firstFailure, failure.error != "cancelled_by_user" {
                self.lastSettingFeedback = "Profile incomplete"
                self.inlineCommandError = Self.friendlyWriteError(failure.error)
                self.retryLastFailedCommand = { [weak self] in
                    self?.applyAudioPreset(preset)
                }
            } else if firstFailure == nil {
                self.lastSettingFeedback = "\(preset.name) active"
                self.setToolbarStatus("Applied \(preset.name) profile", autoDismissSeconds: 2.8)
            }
        }
    }

    private static func friendlyFieldName(_ field: String) -> String {
        switch field {
        case "mute": return "Mute"
        case "recording": return "On-Device Recording"
        case "gain_db": return "Mic Gain"
        case "noise_reduction": return "Noise Canceling"
        case "pure_vocals": return "Pure Vocals"
        case "tone": return "Voice Tone"
        case "low_cut": return "Low-Cut Filter"
        case "auto_gain": return "Auto Gain"
        case "sound_direction": return "Pickup Pattern"
        case "bit_32_float": return "32-Bit Float"
        case "internal_record_stereo": return "Stereo Backup"
        case "loop_recording": return "Loop Recording"
        case "record_file_type": return "Backup Format"
        case "power_button": return "Power Button"
        case "disable_buttons": return "Lock Buttons"
        case "vibration": return "Haptic Feedback"
        case "led": return "Status Lights"
        case "auto_power_off": return "Auto Power-Off"
        default: return field.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private static func friendlyWriteError(_ code: String?) -> String {
        switch code {
        case "needs_physical_authorization":
            return "Press the side Power button on Mic Pro once to unlock controls."
        case "port10_control_unavailable":
            return "Mic Pro Bluetooth control link is not connected."
        case "handed_off; return-to-mac required":
            return "Mic Pro is currently assigned to your phone. Switch it back to Mac first."
        case "busy":
            return "Mic Pro is finishing another Bluetooth task. Try again."
        default:
            return "Mic Pro didn't confirm that change."
        }
    }

    // MARK: - E-Ink Studio 3.0 Actions

    func createBlankSourceCanvas() {
        let img = NSImage(size: NSSize(width: 240, height: 208))
        img.lockFocus()
        let bg = wallpaperRGB[einkBackgroundIndex]
        NSColor(deviceRed: Double(bg[0]) / 255, green: Double(bg[1]) / 255, blue: Double(bg[2]) / 255, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 240, height: 208).fill()
        img.unlockFocus()
        sourceImage = img
        sourceImageName = "Solid Background"
        rerenderWallpaper()
    }

    func applyBadgePreset(_ preset: WallpaperTemplates.BadgePreset) {
        badgeHeadline = preset.headline
        badgeSubline = preset.subline
        badgeBgIndex = preset.bgIndex
        badgeAccentIndex = preset.accentIndex
        badgeTextIndex = preset.textIndex
        renderCustomBadge()
    }

    func renderCustomBadge() {
        einkDither = false
        einkBackgroundIndex = badgeBgIndex
        einkBannerText = ""
        sourceImage = WallpaperTemplates.renderBadge(
            headline: badgeHeadline,
            subline: badgeSubline,
            bgIndex: badgeBgIndex,
            accentIndex: badgeAccentIndex,
            textIndex: badgeTextIndex
        )
        sourceImageName = "Badge · \(badgeHeadline)"
        einkStatusMessage = "Badge ready for Mic Pro display."
        rerenderWallpaper()
    }

    func renderQRWallpaper() {
        guard let qrImg = WallpaperTemplates.renderQRCode(payload: qrPayload, caption: qrCaption) else {
            einkRenderError = "Enter a URL or text to generate a QR code."
            return
        }
        einkDither = false
        einkBackgroundIndex = 1
        einkBannerText = ""
        sourceImage = qrImg
        sourceImageName = "QR · \(qrCaption.isEmpty ? qrPayload : qrCaption)"
        einkStatusMessage = "Scannable QR code ready."
        rerenderWallpaper()
    }

    func saveAIWorkerURL() {
        let trimmed = aiWorkerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: WallpaperAIClient.endpointDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: WallpaperAIClient.endpointDefaultsKey)
        }
    }

    func generateAIWallpaper() {
        if aiWorkerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            aiWorkerURL = WallpaperAIClient.defaultEndpoint
        }
        saveAIWorkerURL()
        guard !aiGenerating else { return }
        if aiRateLimitCountdown > 0 {
            aiError = "Rate limit active — wait \(aiRateLimitCountdown)s before generating again."
            return
        }
        aiGenerating = true
        aiError = nil
        einkStatusMessage = "Generating artwork…"

        let endpoint = aiWorkerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = aiPrompt
        let style = aiStyle
        let model = aiModel
        let transparent = aiTransparentBg

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await WallpaperAIClient.generate(
                    endpoint: endpoint,
                    prompt: prompt,
                    style: style,
                    model: model,
                    transparentBackground: transparent
                )
                self.aiGenerating = false
                self.sourceImage = result.image
                self.sourceImageName = "AI · \(prompt.prefix(24))"
                self.einkFit = .contain
                self.einkDither = true
                self.einkSaturation = 1.35
                self.rerenderWallpaper()
                self.einkStatusMessage = "Artwork ready — click Upload to Mic Pro."
                self.setToolbarStatus("AI artwork ready")
                self.startAICooldown(seconds: 60)
            } catch let err as EInkAIError {
                self.aiGenerating = false
                self.aiError = err.localizedDescription
                self.einkStatusMessage = err.localizedDescription
                if case .rateLimited(let seconds, _) = err {
                    self.startAICooldown(seconds: seconds)
                }
            } catch {
                self.aiGenerating = false
                self.aiError = error.localizedDescription
            }
        }
    }

    private func startAICooldown(seconds: Int) {
        aiCooldownTimer?.invalidate()
        aiRateLimitCountdown = max(0, seconds)
        guard aiRateLimitCountdown > 0 else { return }
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                if self.aiRateLimitCountdown > 1 {
                    self.aiRateLimitCountdown -= 1
                } else {
                    self.aiRateLimitCountdown = 0
                    timer.invalidate()
                    self.aiCooldownTimer = nil
                }
            }
        }
        aiCooldownTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    func refreshWallpaperLibrary() {
        let lib = WallpaperLibrary(root: DeviceConfig.dataDirectory)
        wallpaperLibrary = lib
        libraryAssets = lib.filtered(WallpaperFilter())
        var thumbs: [String: NSImage] = [:]
        for asset in libraryAssets.prefix(32) {
            if let img = lib.image(for: asset) {
                thumbs[asset.id] = img
            }
        }
        libraryThumbnails = thumbs
    }

    func loadLibraryAsset(_ asset: WallpaperAsset) {
        guard let img = wallpaperLibrary?.image(for: asset) else { return }
        sourceImage = img
        sourceImageName = asset.title
        einkStatusMessage = "Loaded '\(asset.title)'."
        rerenderWallpaper()
    }

    func importToLibrary(url: URL) {
        do {
            let asset = try wallpaperLibrary?.importImage(url)
            refreshWallpaperLibrary()
            if let asset { loadLibraryAsset(asset) }
        } catch {
            loadSourceImage(url: url)
        }
    }

    func loadSourceImage(url: URL) {
        do {
            let loaded = try loadWallpaperSource(url)
            sourceImage = loaded
            sourceImageName = url.lastPathComponent
            einkStatusMessage = "Loaded \(url.lastPathComponent)."
            rerenderWallpaper()
        } catch {
            einkRenderError = "Unsupported image (use PNG/JPG up to 20 MB)."
        }
    }

    func chooseImagePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a PNG or JPEG for the 6-color E-Ink display."
        if panel.runModal() == .OK, let url = panel.url {
            importToLibrary(url: url)
        }
    }

    func rerenderWallpaper() {
        guard let src = sourceImage else { return }
        var opts = WallpaperRenderOptions()
        opts.fit = einkFit
        opts.background = einkBackgroundIndex
        opts.dither = einkDither
        opts.saturation = einkSaturation
        opts.x = einkOffsetX
        opts.y = einkOffsetY
        opts.label = einkBannerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : einkBannerText
        opts.labelPosition = einkBannerPosition
        opts.labelColorIndex = einkBannerTextColorIndex
        opts.labelBgIndex = einkBannerBgColorIndex
        do {
            let png = try renderedWallpaper(image: src, options: opts)
            renderedPNGData = png
            renderedPreview = NSImage(data: png)
            renderedByteCount = png.count
            einkRenderError = nil
        } catch {
            einkRenderError = error.localizedDescription
        }
    }

    func backupCurrentWallpaper() {
        guard let probe = probe else { return }
        einkStatusMessage = "Reading current display from Mic Pro…"
        setToolbarStatus("Syncing E-Ink display…", autoDismissSeconds: 8)
        probe.backupWallpaper()
    }

    func uploadRenderedWallpaper() {
        guard let probe = probe, let data = renderedPNGData else {
            einkRenderError = "Render a valid image first."
            return
        }
        guard !probe.deviceTransactionBusy, !probe.handoffSuppressed, probe.primaryControlAvailable else {
            einkStatusMessage = "Connect Mic Pro over Bluetooth before uploading."
            return
        }
        let dir = URL(fileURLWithPath: projectRoot + "/logs/wallpaper-ui")
        let target = dir.appendingPathComponent("studio-preview.png")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: target, options: .atomic)
            let id = UUID().uuidString
            probe.screenUI = ScreenUIWorkflow(id: id, image: target.path)
            einkStatusMessage = "Backing up current display before uploading…"
            setToolbarStatus("Backing up current E-Ink…", autoDismissSeconds: 12)
            probe.startWallpaperBackup(id: id)
        } catch {
            einkRenderError = "Failed to stage image: \(error.localizedDescription)"
        }
    }

    func restoreBackup(_ entry: BackupEntry) {
        guard let probe = probe else { return }
        einkStatusMessage = "Restoring backup \(entry.id.prefix(8))…"
        setToolbarStatus("Restoring E-Ink backup…", autoDismissSeconds: 15)
        probe.startWallpaperUpload(id: UUID().uuidString, action: "wallpaper-restore", image: nil, backup: entry.path)
    }

    func exportRenderedPNG() {
        guard let data = renderedPNGData else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "mic-pro-eink-240x240.png"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url, options: .atomic)
                setToolbarStatus("Saved \(url.lastPathComponent)")
            } catch {
                presentStudioError(title: "Export Failed", message: error.localizedDescription)
            }
        }
    }

    func refreshBackups() {
        let root = URL(fileURLWithPath: projectRoot + "/backups")
        let liveMD5 = UserDefaults.standard.string(forKey: "lastVerifiedWallpaperMD5")
        guard let dirs = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            backups = []
            return
        }
        var result: [BackupEntry] = []
        for dir in dirs {
            let manifestURL = dir.appendingPathComponent("manifest.json")
            let pngURL = dir.appendingPathComponent("original.png")
            let panelURL = dir.appendingPathComponent("original.panel")
            guard let raw = try? Data(contentsOf: manifestURL),
                  let json = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
                  FileManager.default.fileExists(atPath: pngURL.path),
                  FileManager.default.fileExists(atPath: panelURL.path) else { continue }
            let created = (json["created_at"] as? String) ?? dir.lastPathComponent
            let md5 = (json["wallpaper_md5"] as? String) ?? ""
            result.append(BackupEntry(
                id: dir.lastPathComponent,
                path: dir.path,
                createdAt: created,
                previewPath: pngURL.path,
                md5Hex: md5,
                isCurrentOnDevice: !md5.isEmpty && md5 == liveMD5
            ))
        }
        backups = result.sorted { $0.createdAt > $1.createdAt }
        var thumbs: [String: NSImage] = [:]
        for entry in backups.prefix(12) {
            if let existing = backupThumbnails[entry.id] {
                thumbs[entry.id] = existing
            } else if let loaded = NSImage(contentsOfFile: entry.previewPath) {
                thumbs[entry.id] = loaded
            }
        }
        backupThumbnails = thumbs
    }

    // MARK: - Recordings Actions (Bluetooth Wireless)

    func refreshRecordings() {
        guard probe != nil, recordingRequestID == nil else { return }
        guard bluetoothConnected, primaryControlAvailable else {
            recordingScanError = "Connect your Mic Pro over Bluetooth to list recordings."
            recordingsStatus = ""
            return
        }
        let id = UUID().uuidString
        recordingRequestID = id
        recordingTransferActive = true
        isScanningRecordingList = true
        recordingScanError = nil
        recordingTransferFraction = 0
        recordingTransferCanCancel = false
        recordingsStatus = "Scanning Mic Pro over Bluetooth…"
        recordingTransferMetrics = ""
        dispatchBluetoothRecordingRequest(id: id, fileID: nil, fragment: nil)
    }

    func downloadRecording(_ row: RecordingRow) {
        guard probe != nil, recordingRequestID == nil else { return }
        guard let fid = row.fileID else { return }
        if internalRecording {
            recordingScanError = "Stop onboard recording on Mic Pro before transferring files over Bluetooth."
            return
        }
        let id = UUID().uuidString
        recordingRequestID = id
        recordingTransferActive = true
        isScanningRecordingList = false
        recordingScanError = nil
        recordingTransferFraction = 0
        recordingTransferCanCancel = false
        recordingsStatus = row.isTranscodedWAV
            ? "Preparing wireless transcode for \(row.name)…"
            : "Exporting \(row.name) over Bluetooth…"
        recordingTransferMetrics = ""
        dispatchBluetoothRecordingRequest(id: id, fileID: fid, fragment: row.fragment)
    }

    /// Waits briefly (up to 3s) if a short background telemetry poll or Port 10 command is finishing,
    /// then dispatches the Bluetooth recording list/download cleanly instead of failing with a transient "busy".
    private func dispatchBluetoothRecordingRequest(id: String, fileID: UInt32?, fragment: UInt16?) {
        Task { @MainActor [weak self] in
            guard let self, let probe = self.probe else { return }
            for _ in 0..<30 {
                if self.recordingRequestID != id { return }
                if !probe.deviceTransactionBusy { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard self.recordingRequestID == id else { return }
            probe.startRecordingRequest(id: id, fileID: fileID, fragment: fragment, transport: "bluetooth")
        }
    }

    func cancelRecordingTransfer() {
        guard let id = recordingRequestID, probe?.cancelRecordingTransfer(id) == true else { return }
        recordingsStatus = "Cancelling export…"
        recordingTransferCanCancel = false
    }

    func updateRecordingScanProgress(id: String, found: Int, details: Int, scanning: Bool) {
        guard recordingRequestID == id else { return }
        recordingsStatus = scanning ? "Scanning recordings (\(found) found)…" : "Reading file details \(details)/\(found)…"
    }

    private func syncTransferProgress() {
        guard let id = recordingRequestID,
              let snapshot = probe?.recordingTransferSnapshot(),
              snapshot["request_id"] as? String == id else { return }
        let total = (snapshot["total_bytes"] as? NSNumber)?.intValue ?? 0
        let received = (snapshot["received_bytes"] as? NSNumber)?.intValue ?? 0
        let phase = (snapshot["phase"] as? String) ?? "Exporting…"
        recordingTransferCanCancel = (snapshot["can_cancel"] as? Bool) == true
        recordingsStatus = phase
        if total > 0 {
            recordingTransferFraction = min(1, Double(received) / Double(total))
            let rate = (snapshot["speed_bytes_per_second"] as? NSNumber)?.intValue ?? 0
            let eta = (snapshot["eta_seconds"] as? NSNumber)?.doubleValue
            recordingTransferMetrics = "\(MicStyle.bytes(received)) / \(MicStyle.bytes(total)) · \(MicStyle.bytes(rate))/s" + (eta.map { " · ETA \(MicStyle.time($0))" } ?? "")
        }
    }

    func receiveAgentPayload(id: String, payload: [String: Any]) {
        let ok = (payload["ok"] as? Bool) == true
        let errMsg = (payload["error"] as? String) ?? "See diagnostic log for details."
        if let action = payload["action"] as? String {
            switch action {
            case "blink":
                setToolbarStatus(ok ? "Status lights flashed" : "Flash lights failed")
                if !ok { inlineCommandError = errMsg }
            case "vibrate":
                setToolbarStatus(ok ? "Vibration cue sent" : "Vibration unavailable")
                if !ok { inlineCommandError = errMsg }
            case "wallpaper-backup":
                einkStatusMessage = ok ? "Synced current display from Mic Pro." : "Sync failed: \(errMsg)"
                setToolbarStatus(ok ? "E-Ink synced from Mic Pro" : "E-Ink sync failed")
                refreshBackups()
            case "wallpaper-upload":
                einkStatusMessage = ok ? "Uploaded and verified on Mic Pro." : "Upload failed: \(errMsg)"
                setToolbarStatus(ok ? "E-Ink updated on Mic Pro" : "E-Ink upload failed")
                refreshBackups()
            case "wallpaper-restore":
                einkStatusMessage = ok ? "Restored backup to Mic Pro." : "Restore failed: \(errMsg)"
                setToolbarStatus(ok ? "E-Ink backup restored" : "E-Ink restore failed")
                refreshBackups()
            default:
                break
            }
        }
        guard recordingRequestID == id else { return }
        let wasListScan = isScanningRecordingList
        recordingRequestID = nil
        recordingTransferActive = false
        isScanningRecordingList = false
        recordingTransferCanCancel = false
        if ok {
            recordingScanError = nil
            if payload["action"] as? String == "recordings-list", let values = payload["items"] as? [[String: Any]] {
                hasScannedRecordings = true
                recordings = values.enumerated().map { idx, item in
                    let name = (item["name"] as? String) ?? "Recording \(idx + 1)"
                    let transport = (item["transport"] as? String) ?? "bluetooth"
                    let sourceKind = (item["source_kind"] as? String) ?? "meeting_ogg"
                    let ftime = (item["file_time"] as? NSNumber)?.uint32Value ?? 0
                    let rel = item["relative_path"] as? String
                    let fid = (item["file_id"] as? NSNumber)?.uint32Value ?? (ftime > 0 ? ftime : nil)
                    let frag = (item["fragment_raw"] as? NSNumber)?.uint16Value
                    let rowID = rel ?? "\(sourceKind)-\(fid ?? UInt32(idx))-\(frag ?? 0)-\(name)"
                    let size = (item["file_bytes"] as? NSNumber)?.intValue ?? 0
                    let dur = (item["duration_seconds"] as? NSNumber)?.doubleValue ?? (item["duration_raw"] as? NSNumber)?.doubleValue ?? 0
                    return RecordingRow(
                        id: rowID,
                        name: name,
                        format: (item["format"] as? String) ?? (sourceKind == "wav_transcode" ? "WAV → OGG" : "OGG"),
                        transport: transport,
                        sourceKind: sourceKind,
                        fileTime: ftime,
                        sizeBytes: size,
                        durationSeconds: dur,
                        fileID: fid,
                        fragment: frag,
                        relativePath: rel,
                        usbRoot: item["usb_root"] as? String
                    )
                }.sorted { $0.fileTime > $1.fileTime }
                recordingsSummary = recordings.isEmpty
                    ? "Bluetooth · No recordings on Mic Pro"
                    : "Bluetooth · \(recordings.count) recording\(recordings.count == 1 ? "" : "s") on Mic Pro"
                recordingsStatus = ""
                recordingTransferFraction = 0
                recordingTransferMetrics = ""
            } else if let filePath = payload["file"] as? String {
                lastExportedRecordingPath = filePath
                recordingTransferFraction = 1
                recordingsStatus = "Exported & verified over Bluetooth. Original kept on Mic Pro."
                setToolbarStatus("Exported \(URL(fileURLWithPath: filePath).lastPathComponent)")
            }
        } else {
            let err = (payload["error"] as? String) ?? "Bluetooth transfer incomplete."
            recordingScanError = err
            recordingsStatus = err
            if wasListScan { hasScannedRecordings = true }
            setToolbarStatus("Recordings: \(err)", autoDismissSeconds: 4.5)
        }
    }

    // MARK: - Diagnostics & Preferences

    func toggleDiscoveryObservation() {
        if probe?.discoveryObserver != nil {
            probe?.stopDiscoveryObservation()
            setToolbarStatus("Stopped BLE discovery scan")
        } else {
            probe?.startDiscoveryObservation()
            setToolbarStatus("Scanning nearby BLE for 60s…", autoDismissSeconds: 5)
        }
        syncFromProbe()
    }

    func refreshLogTail() {
        let path = projectRoot + "/logs/probe.log"
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            recentLogLines = "No log entries yet."
            return
        }
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        recentLogLines = lines.suffix(120).joined(separator: "\n")
    }

    func selectShortcut(_ index: Int) {
        probe?.panelShortcut?.select(index)
        syncFromProbe()
    }

    func setEdgeDock(enabled: Bool? = nil, compact: Bool? = nil, always: Bool? = nil) {
        guard let dock = probe?.edgeDock else { return }
        if let enabled = enabled, dock.enabled != enabled { dock.toggleEnabled() }
        if let compact = compact, dock.compact != compact { dock.toggleCompact() }
        if let always = always, dock.always != always { dock.toggleAlways() }
        syncFromProbe()
    }

    func openDataFolder() {
        NSWorkspace.shared.open(DeviceConfig.dataDirectory)
    }

    func openLogsFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: projectRoot + "/logs"))
    }
}
