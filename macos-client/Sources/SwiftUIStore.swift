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
    case diagnostics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .audio48k: return "HD Audio"
        case .settings: return "Mic Settings"
        case .eink: return "E-Ink Studio"
        case .recordings: return "Recordings"
        case .diagnostics: return "Battery & Advanced"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "mic.circle.fill"
        case .audio48k: return "waveform.badge.mic"
        case .settings: return "slider.horizontal.3"
        case .eink: return "photo.artframe"
        case .recordings: return "folder.fill"
        case .diagnostics: return "bolt.batteryblock.fill"
        }
    }

    var legacyTabIndex: Int {
        switch self {
        case .overview: return 0
        case .settings: return 1
        case .recordings: return 2
        case .diagnostics: return 3
        case .eink: return 4
        case .audio48k: return 5
        }
    }

    static func fromLegacyTab(_ index: Int) -> StudioSection {
        switch index {
        case 0: return .overview
        case 1: return .settings
        case 2: return .recordings
        case 3: return .diagnostics
        case 4: return .eink
        case 5: return .audio48k
        default: return .overview
        }
    }
}

enum EInkCreatorMode: String, CaseIterable, Identifiable {
    case photo
    case templates
    case aiGenerate
    case library

    var id: String { rawValue }

    var title: String {
        switch self {
        case .photo: return "Photo"
        case .templates: return "Badges & QR"
        case .aiGenerate: return "AI Generate"
        case .library: return "Library"
        }
    }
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
            return "Starting 48 kHz HD Audio switches the wireless mode and will pause audio in that app."
        case .disconnectBluetooth, .handoffToPhone:
            return "Disconnecting now will stop microphone audio in that app."
        }
    }
}

struct AudioProfilePreset: Identifiable {
    let id: String
    let name: String
    let subtitle: String
    let icon: String
    let changes: [(TXSettingsCodec.Group, String, String)]

    static let all: [AudioProfilePreset] = [
        AudioProfilePreset(
            id: "studio_bright",
            name: "Studio Bright",
            subtitle: "+2 dB · Bright · Low-Cut · Auto Gain",
            icon: "sparkles",
            changes: [
                (.txCommon, "gain_db", "2"),
                (.txCommon, "tone", "bright"),
                (.txMore, "low_cut", "on"),
                (.txMore, "auto_gain", "auto"),
            ]
        ),
        AudioProfilePreset(
            id: "noisy_cafe",
            name: "Noisy Cafe (AI-NR)",
            subtitle: "Omni · Strong AI-NR · Pure Vocals · Dynamic",
            icon: "wind",
            changes: [
                (.txMore, "sound_direction", "omnidirectional"),
                (.txCommon, "noise_reduction", "strong"),
                (.txCommon, "pure_vocals", "on"),
                (.txMore, "low_cut", "on"),
                (.txMore, "auto_gain", "dynamic"),
            ]
        ),
        AudioProfilePreset(
            id: "podcast_natural",
            name: "Podcast Warm",
            subtitle: "Front · Weak NR · Full Tone · Pure Vocals",
            icon: "mic.and.signal.meter",
            changes: [
                (.txMore, "sound_direction", "front"),
                (.txCommon, "noise_reduction", "weak"),
                (.txCommon, "pure_vocals", "on"),
                (.txCommon, "tone", "full"),
                (.txMore, "low_cut", "on"),
            ]
        ),
        AudioProfilePreset(
            id: "field_32bit",
            name: "Field 32-Bit Backup",
            subtitle: "32-bit Float · Stereo · Loop · Original WAV",
            icon: "externaldrive.badge.checkmark",
            changes: [
                (.txMore, "bit_32_float", "on"),
                (.txMore, "internal_record_stereo", "on"),
                (.txMore, "loop_recording", "on"),
                (.txMore, "record_file_type", "original"),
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

    mutating func applyOptimistic(field: String, value: String) {
        switch field {
        case "recording": recording = (value == "on")
        case "mute": mute = (value == "on")
        case "gain_db": if let v = Int(value) { gainDB = max(-12, min(12, v)) }
        case "noise_reduction": noiseReduction = value
        case "pure_vocals": pureVocals = (value == "on")
        case "tone": tone = value
        default: break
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

    mutating func applyOptimistic(field: String, value: String) {
        switch field {
        case "bit_32_float": bit32Float = (value == "on")
        case "internal_record_stereo": internalRecordStereo = (value == "on")
        case "loop_recording": loopRecording = (value == "on")
        case "record_file_type": recordFileType = value
        case "low_cut": lowCut = (value == "on")
        case "auto_gain": autoGain = value
        case "sound_direction": soundDirection = value
        case "power_button": powerButton = value
        case "disable_buttons": disableButtons = (value == "on")
        case "vibration": vibration = (value == "on")
        case "led": led = (value == "on")
        case "auto_power_off": autoPowerOff = (value == "on")
        default: break
        }
    }
}

struct RecordingRow: Identifiable, Hashable {
    let id: String
    let name: String
    let format: String
    let transport: String
    let sizeBytes: Int
    let durationSeconds: Double
    let fileID: UInt32?
    let fragment: UInt16?
    let relativePath: String?
    let usbRoot: String?

    var sizeText: String {
        sizeBytes > 0 ? MicStyle.bytes(sizeBytes) : "On download"
    }

    var durationText: String {
        durationSeconds > 0 ? MicStyle.time(durationSeconds) : "—"
    }

    var sourceLabel: String {
        transport == "usb" ? "USB" : "Bluetooth"
    }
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
    var onStateChange: ((_ isPlaying: Bool, _ url: URL?, _ progress: Double, _ duration: Double) -> Void)?

    var isPlaying: Bool { player?.isPlaying == true }
    var currentURL: URL? { player?.url }

    func toggle(url: URL) {
        if isPlaying, player?.url == url {
            stop()
            return
        }
        play(url: url)
    }

    func play(url: URL) {
        stop()
        do {
            let audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer.delegate = self
            audioPlayer.prepareToPlay()
            audioPlayer.play()
            self.player = audioPlayer
            onStateChange?(true, url, 0, audioPlayer.duration)
            let tick = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
                guard let self = self, let p = self.player else { return }
                let dur = max(0.01, p.duration)
                self.onStateChange?(p.isPlaying, p.url, min(1, p.currentTime / dur), p.duration)
            }
            timer = tick
            RunLoop.main.add(tick, forMode: .common)
        } catch {
            onStateChange?(false, nil, 0, 0)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        onStateChange?(false, nil, 0, 0)
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        stop()
    }
}

@Observable
@MainActor
final class MicProStore {
    weak var probe: Probe?

    var selectedSection: StudioSection = .overview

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
    var statusBanner: String?
    var statusIsError = false
    private var bannerToken: UInt64 = 0

    // Active-Mic Conflict Shield ("Mic Guard")
    var activeMicClients: [String] = []
    var isMicActiveInOtherApp = false
    var pendingGuardedAction: GuardedMicAction?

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

    // Audio Routing
    var inputDevices: [AudioDevice] = []
    var outputDevices: [AudioDevice] = []
    var selectedInputUID = ""
    var selectedOutputUID = ""
    var blackHoleOutputDevice: AudioDevice?

    // Tactile Actions (Rapid 4-cycle LED strobe default)
    var strobeCycles = 4
    var strobeHoldSeconds: Double = 0.18

    // 48 kHz LC3 HD Audio
    var liblc3Available = DynamicLC3Decoder.availableLibraryPath != nil
    var liblc3Path = DynamicLC3Decoder.availableLibraryPath
    var lc3Active = false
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
    var lc3RecentTakes: [LocalTakeEntry] = []

    // Local WAV Playback
    let wavPlayer = LocalWAVPlayer()
    var playingTakeURL: URL?
    var playbackProgress: Double = 0
    var playbackDuration: Double = 0

    // Port 10 Auth & 18 TX Settings + Instant Optimistic Coalescing Queue
    var port10Active = false
    var port10Stage = "idle"
    var port10StatusMessage = ""
    var waitingForPowerButton = false
    var unlockStartedAt: Date?
    var unlockTotalSeconds: Int = 90
    var unlockSecondsRemaining: Int = 90
    var justUnlockedCelebration = false
    var settingWriteInFlight = false
    var txCommon: TXCommonState?
    var txMore: TXMoreState?
    var txCommonHex = ""
    var txMoreHex = ""
    var autoDeleteAfterTransfer: Bool?
    var lastSettingFeedback: String?
    var activePresetName: String?
    private var pendingWriteQueue: [(TXSettingsCodec.Group, String, String)] = []

    var isSuperPointingActive: Bool {
        txMore?.soundDirection == "super_pointing"
    }

    // E-Ink Studio 2.0
    var einkCreatorMode: EInkCreatorMode = .photo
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
    var einkStatusMessage = "Drop an image, pick a badge/QR, or generate with AI."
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

    // Recordings
    var recordingTransport = "auto"
    var recordingSearch = ""
    var recordings: [RecordingRow] = []
    var recordingsSummary = "Refresh to list recordings from USB or Bluetooth."
    var recordingsStatus = "Original files on the transmitter are never deleted."
    var recordingRequestID: String?
    var recordingTransferActive = false
    var recordingTransferFraction: Double = 0
    var recordingTransferMetrics = ""
    var recordingTransferCanCancel = false
    var lastExportedRecordingPath: String?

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
    private var lastVerifiedPathCache: String?
    private var lastLogRefreshAt: Date = .distantPast
    private var lastBackupsRefreshAt: Date = .distantPast
    private var lastTakesRefreshAt: Date = .distantPast

    init(probe: Probe?) {
        self.probe = probe
        wavPlayer.onStateChange = { [weak self] playing, url, progress, duration in
            Task { @MainActor in
                guard let self else { return }
                self.playingTakeURL = playing ? url : nil
                self.playbackProgress = progress
                self.playbackDuration = duration
            }
        }
        wireBackendCallbacks()
        if let existingPath = UserDefaults.standard.string(forKey: "lastVerifiedWallpaperPNG"),
           let existingImg = NSImage(contentsOfFile: existingPath) {
            sourceImage = existingImg
            sourceImageName = "Current On-Device Screen"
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

    func wireBackendCallbacks() {
        guard let probe = probe else { return }
        if probe.lc3Session == nil { probe.lc3Session = LC3AudioSession(probe: probe) }
        probe.lc3Session?.onLiveUpdate = { [weak self] in
            Task { @MainActor in
                self?.syncLC3State()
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
                        self.setBanner("Controls unlocked! All microphone settings are ready.", isError: false)
                    } else if (reply["error"] as? String) != "cancelled_by_user" {
                        self.setBanner("Unlock timed out — click Unlock and press the side Power button once.", isError: true)
                    }
                } else if mode == .settingsGet {
                    if ok {
                        self.lastSettingFeedback = "Synced with microphone"
                    } else if (reply["error"] as? String) == "needs_physical_authorization" {
                        self.lastSettingFeedback = "Unlock controls once with a single Power button press."
                    } else {
                        self.lastSettingFeedback = "Could not read settings"
                    }
                } else if mode == .settingsSet {
                    self.settingWriteInFlight = false
                    if ok {
                        let after = "\(reply["after"] ?? "")"
                        self.lastSettingFeedback = after.isEmpty ? "Saved" : "Saved (\(after))"
                        if !self.pendingWriteQueue.isEmpty {
                            self.drainPendingWriteQueueIfIdle()
                            return
                        }
                        if let presetName = self.activePresetName {
                            self.activePresetName = nil
                            self.setBanner("Applied \(presetName) profile.", isError: false, autoDismissSeconds: 3.0)
                        }
                    } else {
                        let err = reply["error"] as? String ?? "rejected"
                        self.pendingWriteQueue.removeAll()
                        self.activePresetName = nil
                        self.lastSettingFeedback = "Could not update setting"
                        if err != "busy" && err != "cancelled_by_user" {
                            self.setBanner("Microphone didn't accept that change. Restored previous value.", isError: true, autoDismissSeconds: 4.5)
                        }
                    }
                }
                self.syncFromProbe()
            }
        }
    }

    func setBanner(_ text: String, isError: Bool, autoDismissSeconds: Double? = nil) {
        statusBanner = text
        statusIsError = isError
        bannerToken &+= 1
        let captured = bannerToken
        let delay = autoDismissSeconds ?? (isError ? nil : 4.5)
        if let delay {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard let self, self.bannerToken == captured else { return }
                self.statusBanner = nil
            }
        }
    }

    func dismissBanner() {
        bannerToken &+= 1
        statusBanner = nil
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
            batterySource = "Port 10 live"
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
        if !settingWriteInFlight && pendingWriteQueue.isEmpty {
            internalRecording = probe.currentRecording == true || txCommon?.recording == true
            if let common = probe.latestCommon {
                txCommon = TXCommonState(data: common)
                internalRecording = txCommon?.recording ?? (probe.currentRecording == true)
                txCommonHex = common.map { String(format: "%02x", $0) }.joined(separator: " ")
            }
            if let more = probe.latestMore ?? probe.moreSettings {
                txMore = TXMoreState(data: more)
                txMoreHex = more.map { String(format: "%02x", $0) }.joined(separator: " ")
            }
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
        syncTransferProgress()

        panelShortcutSelection = probe.panelShortcut?.selection ?? 0
        panelShortcutError = probe.panelShortcut?.error
        edgeDockEnabled = probe.edgeDock?.enabled == true
        edgeDockCompact = probe.edgeDock?.compact == true
        edgeDockAlways = probe.edgeDock?.always == true
        codexSummary = probe.codexQuota.summary
        codexDetail = probe.codexQuota.detail

        if selectedSection == .diagnostics {
            probe.loadPowerHistory()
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
        lc3Active = session.active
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
        if let err = session.lastError, err != lc3LastError {
            setBanner(err, isError: true)
        }
        lc3LastError = session.lastError
        if let saved = session.lastSavedURL, saved != lc3LastSavedURL {
            lc3LastSavedURL = saved
            refreshRecentTakes()
        }
    }

    func refreshAudioDevices() {
        guard let all = try? AudioRouting.devices() else { return }
        inputDevices = all.filter { $0.inputChannels > 0 }
        outputDevices = all.filter { $0.outputChannels > 0 }
        if let curIn = try? AudioRouting.current(.input),
           let match = inputDevices.first(where: { $0.id == curIn }) {
            selectedInputUID = match.uid
        }
        if let curOut = try? AudioRouting.current(.output),
           let match = outputDevices.first(where: { $0.id == curOut }) {
            selectedOutputUID = match.uid
        }
        blackHoleOutputDevice = outputDevices.first(where: { $0.name.localizedCaseInsensitiveContains("BlackHole") })
    }

    func selectSystemAudio(uid: String, direction: AudioDirection) {
        do {
            try AudioRouting.select(uid: uid, direction: direction)
            let name = (direction == .input ? inputDevices : outputDevices).first(where: { $0.uid == uid })?.name ?? uid
            probe?.lastActionSummary = "Switched \(direction == .input ? "input" : "output") to \(name)"
            setBanner("Switched \(direction == .input ? "Mac input" : "Mac output") to \(name)", isError: false)
            refreshAudioDevices()
        } catch {
            setBanner("Audio switch failed: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Active-Mic Conflict Shield (Mic Guard)

    func requestGuardedAction(_ action: GuardedMicAction) {
        // Re-read fresh mic activity right before executing any disruptive action.
        let usage = PowerMonitor.usage(maxAge: 0)
        activeMicClients = (usage["active_input_client_names"] as? [String]) ?? []
        isMicActiveInOtherApp = (usage["mic_input_running"] as? Bool) == true

        if isMicActiveInOtherApp {
            pendingGuardedAction = action
            return
        }
        executeGuardedAction(action)
    }

    func confirmPendingGuardedAction() {
        guard let action = pendingGuardedAction else { return }
        pendingGuardedAction = nil
        executeGuardedAction(action)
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
            setBanner("Firmware locks Noise Reduction while 'Super Pointing' is active — switch pickup off Super Pointing to test haptic, or use Rapid LED Strobe.", isError: true)
            return
        }
        probe?.vibrateAndReconnect()
        setBanner("Triggering haptic vibration pulse…", isError: false, autoDismissSeconds: 8)
    }

    func triggerBlink() {
        probe?.startAgentBlink(id: UUID().uuidString, duration: strobeHoldSeconds, cycles: strobeCycles)
        setBanner("Running rapid LED strobe (\(strobeCycles)× flashes)…", isError: false, autoDismissSeconds: 8)
    }

    func toggleBluetoothConnection() {
        if bluetoothConnected {
            requestGuardedAction(.disconnectBluetooth)
        } else {
            probe?.toggleBluetooth()
        }
    }

    func toggleDeviceHandoff() {
        if !handoffSuppressed {
            requestGuardedAction(.handoffToPhone)
        } else {
            probe?.toggleDeviceOwnership()
        }
    }

    func refreshAllStatus() {
        probe?.refreshPowerStatus()
        syncFromProbe()
    }

    func resetBluetoothConnection() {
        probe?.resetBluetoothLink()
        setBanner("Refreshing Bluetooth audio connection…", isError: false, autoDismissSeconds: 5)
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

    func startLC3Recording() {
        requestGuardedAction(.startLC3Recording)
    }

    func startLC3Monitor() {
        requestGuardedAction(.startLC3Monitor)
    }

    private func startLC3RecordingUnchecked() {
        guard let probe = probe else { return }
        if probe.lc3Session == nil { probe.lc3Session = LC3AudioSession(probe: probe) }
        wireBackendCallbacks()
        let dur: TimeInterval? = lc3RecordDurationSeconds > 0 ? TimeInterval(lc3RecordDurationSeconds) : nil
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
        probe.lc3Session?.startMonitor(id: nil, outputDeviceID: resolvedMonitorOutputDeviceID())
        syncLC3State()
    }

    func stopLC3Session() {
        probe?.lc3Session?.stop()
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
                guard size > 44 else { return nil } // Ignore empty 44-byte WAV headers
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

    // MARK: - Port 10 Auth, 18 TX Settings & Sequential Audio Presets

    func startPort10Authorize() {
        guard let probe = probe else { return }
        if probe.port10Session == nil { probe.port10Session = Port10DirectSession(probe: probe) }
        wireBackendCallbacks()
        probe.port10Session?.startAuthorize(id: nil, timeout: 90)
    }

    func cancelPort10() {
        pendingWriteQueue.removeAll()
        settingWriteInFlight = false
        activePresetName = nil
        unlockStartedAt = nil
        probe?.port10Session?.cancel()
    }

    func refreshTXSettings() {
        guard let probe = probe else { return }
        if probe.port10Session == nil { probe.port10Session = Port10DirectSession(probe: probe) }
        wireBackendCallbacks()
        probe.port10Session?.startSettingsGet(id: nil)
    }

    func setTXSetting(group: TXSettingsCodec.Group, field: String, value: String) {
        guard let probe = probe else { return }
        if probe.lc3Session?.active == true {
            setBanner("Pause HD Live Monitor before changing microphone settings.", isError: true, autoDismissSeconds: 3.5)
            return
        }
        if probe.port10Session == nil { probe.port10Session = Port10DirectSession(probe: probe) }
        wireBackendCallbacks()

        // 1. Instant optimistic UI mutation (<16ms visual response, zero freeze on rapid taps)
        withAnimation(.snappy(duration: 0.16)) {
            if group == .txCommon {
                txCommon?.applyOptimistic(field: field, value: value)
                if field == "recording" { internalRecording = (value == "on") }
                if field == "mute", var raw = probe.latestCommon, raw.count > 1 {
                    raw[1] = (value == "on") ? 1 : 0
                    probe.latestCommon = raw
                    probe.updateStatusTitle()
                }
            } else {
                txMore?.applyOptimistic(field: field, value: value)
            }
        }

        // 2. Coalesce rapid taps on the same field so only the latest intent hits Bluetooth
        pendingWriteQueue.removeAll { $0.0 == group && $0.1 == field }
        pendingWriteQueue.append((group, field, value))
        lastSettingFeedback = "Syncing…"
        drainPendingWriteQueueIfIdle()
    }

    func applyAudioPreset(_ preset: AudioProfilePreset) {
        guard port10Authorized else {
            setBanner("Unlock controls once before applying a sound profile.", isError: true)
            return
        }
        if probe?.lc3Session?.active == true {
            setBanner("Pause HD Live Monitor before switching sound profiles.", isError: true, autoDismissSeconds: 3.5)
            return
        }
        let needed = preset.changes.filter { group, field, target in
            let current = group == .txCommon ? txCommon?.valueString(for: field) : txMore?.valueString(for: field)
            return current != target
        }
        guard !needed.isEmpty else {
            setBanner("\(preset.name) is already active.", isError: false, autoDismissSeconds: 2.5)
            return
        }
        activePresetName = preset.name
        withAnimation(.snappy(duration: 0.18)) {
            for (group, field, target) in needed {
                if group == .txCommon {
                    txCommon?.applyOptimistic(field: field, value: target)
                } else {
                    txMore?.applyOptimistic(field: field, value: target)
                }
                pendingWriteQueue.removeAll { $0.0 == group && $0.1 == field }
                pendingWriteQueue.append((group, field, target))
            }
        }
        drainPendingWriteQueueIfIdle()
    }

    private func drainPendingWriteQueueIfIdle() {
        guard !settingWriteInFlight, !pendingWriteQueue.isEmpty,
              let probe = probe, probe.port10Session?.active != true else { return }
        if probe.recordingReader?.busy == true {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 120_000_000)
                self?.drainPendingWriteQueueIfIdle()
            }
            return
        }
        let next = pendingWriteQueue.removeFirst()
        settingWriteInFlight = true
        probe.port10Session?.startSettingsSet(id: nil, group: next.0, field: next.1, value: next.2)
    }

    // MARK: - E-Ink Studio 2.0 Actions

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
        einkStatusMessage = "Crisp 6-color badge rendered (zero dithering speckle)."
        rerenderWallpaper()
    }

    func renderQRWallpaper() {
        guard let qrImg = WallpaperTemplates.renderQRCode(payload: qrPayload, caption: qrCaption) else {
            einkRenderError = "Enter a URL or text to generate a QR code."
            return
        }
        einkDither = false
        einkBackgroundIndex = 1 // Pure E-Ink white
        einkBannerText = ""
        sourceImage = qrImg
        sourceImageName = "QR · \(qrCaption.isEmpty ? qrPayload : qrCaption)"
        einkStatusMessage = "Scannable QR code rendered for 240×208 E-Ink."
        rerenderWallpaper()
    }

    func saveAIWorkerURL() {
        UserDefaults.standard.set(aiWorkerURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: WallpaperAIClient.endpointDefaultsKey)
    }

    func generateAIWallpaper() {
        saveAIWorkerURL()
        guard !aiGenerating else { return }
        if aiRateLimitCountdown > 0 {
            aiError = "Rate limit active — wait \(aiRateLimitCountdown)s before generating again."
            return
        }
        aiGenerating = true
        aiError = nil
        einkStatusMessage = "Generating E-Ink artwork via Cloudflare Worker (\(aiModel.label))…"

        let endpoint = aiWorkerURL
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
                self.einkStatusMessage = "AI artwork quantized to 6-color E-Ink (\(result.model)). Ready to upload!"
                self.setBanner("AI E-Ink image ready — inspect preview and click Upload.", isError: false)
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
        einkStatusMessage = "Loaded '\(asset.title)' from library."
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
            einkStatusMessage = "Loaded \(url.lastPathComponent) — preview updated."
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
        panel.message = "Choose a PNG or JPEG for the 240×208 6-color E-Ink display."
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
        einkStatusMessage = "Reading current E-Ink screen over Port 10…"
        probe.backupWallpaper()
    }

    func uploadRenderedWallpaper() {
        guard let probe = probe, let data = renderedPNGData else {
            einkRenderError = "Render a valid wallpaper first."
            return
        }
        guard !probe.deviceTransactionBusy, !probe.handoffSuppressed, probe.primaryControlAvailable else {
            einkStatusMessage = "Connect Mic Pro over Bluetooth and wait for any active task to finish."
            return
        }
        let dir = URL(fileURLWithPath: projectRoot + "/logs/wallpaper-ui")
        let target = dir.appendingPathComponent("studio-preview.png")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: target, options: .atomic)
            let id = UUID().uuidString
            probe.screenUI = ScreenUIWorkflow(id: id, image: target.path)
            einkStatusMessage = "Step 1/2: Backing up current E-Ink panel before writing…"
            setBanner("Backing up current E-Ink before upload…", isError: false, autoDismissSeconds: 12)
            probe.startWallpaperBackup(id: id)
        } catch {
            einkRenderError = "Failed to stage wallpaper PNG: \(error.localizedDescription)"
        }
    }

    func restoreBackup(_ entry: BackupEntry) {
        guard let probe = probe else { return }
        einkStatusMessage = "Restoring verified backup \(entry.id.prefix(8))…"
        setBanner("Restoring E-Ink backup \(entry.id.prefix(8))…", isError: false, autoDismissSeconds: 15)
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
                setBanner("Saved E-Ink PNG to \(url.lastPathComponent)", isError: false)
            } catch {
                setBanner("Export failed: \(error.localizedDescription)", isError: true)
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

    // MARK: - Recordings Actions

    func refreshRecordings() {
        guard let probe = probe, recordingRequestID == nil else { return }
        let id = UUID().uuidString
        recordingRequestID = id
        recordingTransferActive = true
        recordingTransferFraction = 0
        recordingTransferCanCancel = false
        recordingsStatus = "Loading recording index (\(recordingTransport.uppercased()))…"
        recordingTransferMetrics = ""
        probe.startRecordingRequest(
            id: id,
            transport: recordingTransport,
            usbRoot: UserDefaults.standard.string(forKey: "recordingUSBRoot")
        )
    }

    func downloadRecording(_ row: RecordingRow) {
        guard let probe = probe, recordingRequestID == nil else { return }
        let id = UUID().uuidString
        recordingRequestID = id
        recordingTransferActive = true
        recordingTransferFraction = 0
        recordingTransferCanCancel = false
        recordingsStatus = "Preparing export: \(row.name)…"
        recordingTransferMetrics = ""
        if row.transport == "usb" {
            probe.startRecordingRequest(id: id, transport: "usb", usbRoot: row.usbRoot, relative: row.relativePath)
        } else {
            probe.startRecordingRequest(id: id, fileID: row.fileID, fragment: row.fragment, transport: "bluetooth")
        }
    }

    func cancelRecordingTransfer() {
        guard let id = recordingRequestID, probe?.cancelRecordingTransfer(id) == true else { return }
        recordingsStatus = "Cancelling transfer; original recording preserved on device…"
        recordingTransferCanCancel = false
    }

    func chooseUSBDrivePanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        panel.message = "Select the mounted Mic Pro USB drive (read-only)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard (try? USBRecordingStore(root: url)) != nil else {
            setBanner(TransferError.invalidRoot.localizedDescription, isError: true)
            return
        }
        UserDefaults.standard.set(url.path, forKey: "recordingUSBRoot")
        recordingTransport = "usb"
        refreshRecordings()
    }

    func updateRecordingScanProgress(id: String, found: Int, details: Int, scanning: Bool) {
        guard recordingRequestID == id else { return }
        recordingsStatus = scanning ? "Scanning Bluetooth recordings (found \(found))…" : "Reading file metadata \(details)/\(found)…"
    }

    private func syncTransferProgress() {
        guard let id = recordingRequestID,
              let snapshot = probe?.recordingTransferSnapshot(),
              snapshot["request_id"] as? String == id else { return }
        let total = (snapshot["total_bytes"] as? NSNumber)?.intValue ?? 0
        let received = (snapshot["received_bytes"] as? NSNumber)?.intValue ?? 0
        let phase = (snapshot["phase"] as? String) ?? "Transferring…"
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
        let errMsg = (payload["error"] as? String) ?? "see diagnostic log"
        if let action = payload["action"] as? String {
            switch action {
            case "blink":
                setBanner(ok ? "Rapid LED strobe complete · Original LED state restored." : "LED strobe failed: \(errMsg)", isError: !ok)
            case "vibrate":
                setBanner(ok ? "Vibration cue verified · Settings restored." : "Vibration cue blocked: \(errMsg)", isError: !ok)
            case "wallpaper-backup":
                einkStatusMessage = ok ? "Synced & backed up current on-device E-Ink screen." : "Backup failed: \(errMsg)"
                if ok { setBanner("Current E-Ink screen synced & backed up.", isError: false) }
                else { setBanner("E-Ink backup failed: \(errMsg)", isError: true) }
                refreshBackups()
            case "wallpaper-upload":
                einkStatusMessage = ok ? "E-Ink wallpaper uploaded and verified by device!" : "Upload failed: \(errMsg)"
                setBanner(ok ? "E-Ink wallpaper uploaded & verified!" : "E-Ink upload failed: \(errMsg)", isError: !ok)
                refreshBackups()
            case "wallpaper-restore":
                einkStatusMessage = ok ? "E-Ink wallpaper restored from backup!" : "Restore failed: \(errMsg)"
                setBanner(ok ? "E-Ink backup restored & verified!" : "E-Ink restore failed: \(errMsg)", isError: !ok)
                refreshBackups()
            default:
                break
            }
        }
        guard recordingRequestID == id else { return }
        recordingRequestID = nil
        recordingTransferActive = false
        recordingTransferCanCancel = false
        if ok {
            if payload["action"] as? String == "recordings-list", let values = payload["items"] as? [[String: Any]] {
                recordings = values.enumerated().map { idx, item in
                    let name = (item["name"] as? String) ?? "Recording \(idx + 1)"
                    let transport = (item["transport"] as? String) ?? "bluetooth"
                    let rel = item["relative_path"] as? String
                    let fid = (item["file_id"] as? NSNumber)?.uint32Value
                    let rowID = rel ?? fid.map { "bt-\($0)" } ?? "\(transport)-\(idx)-\(name)"
                    let size = (item["file_bytes"] as? NSNumber)?.intValue ?? 0
                    let dur = (item["duration_seconds"] as? NSNumber)?.doubleValue ?? (item["duration_raw"] as? NSNumber)?.doubleValue ?? 0
                    return RecordingRow(
                        id: rowID,
                        name: name,
                        format: (item["format"] as? String) ?? "OGG",
                        transport: transport,
                        sizeBytes: size,
                        durationSeconds: dur,
                        fileID: fid,
                        fragment: (item["fragment_raw"] as? NSNumber)?.uint16Value,
                        relativePath: rel,
                        usbRoot: item["usb_root"] as? String
                    )
                }
                let isUSB = payload["transport"] as? String == "usb"
                let totalBytes = recordings.reduce(0) { $0 + $1.sizeBytes }
                recordingsSummary = (isUSB ? "USB Drive" : "Bluetooth OGG Index") + " · \(recordings.count) files" + (totalBytes > 0 ? " · \(MicStyle.bytes(totalBytes))" : "")
                recordingsStatus = "List updated. Double-click or right-click a recording to export."
                recordingTransferFraction = 0
                recordingTransferMetrics = ""
            } else if let filePath = payload["file"] as? String {
                lastExportedRecordingPath = filePath
                recordingTransferFraction = 1
                recordingsStatus = "Export complete and SHA-256 verified! Original kept on device."
                setBanner("Exported \(URL(fileURLWithPath: filePath).lastPathComponent)", isError: false)
            }
        } else {
            let err = (payload["error"] as? String) ?? "Operation incomplete."
            recordingsStatus = err
            setBanner("Recordings: \(err)", isError: true)
        }
    }

    // MARK: - Diagnostics & Preferences

    func toggleDiscoveryObservation() {
        if probe?.discoveryObserver != nil {
            probe?.stopDiscoveryObservation()
            setBanner("Stopped BLE discovery observation.", isError: false)
        } else {
            probe?.startDiscoveryObservation()
            setBanner("Observing nearby BLE advertisements for 60s (read-only)…", isError: false)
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
