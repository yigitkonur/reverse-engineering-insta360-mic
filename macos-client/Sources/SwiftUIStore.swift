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
        case .audio48k: return "48 kHz HD Audio"
        case .settings: return "TX Settings"
        case .eink: return "E-Ink Studio"
        case .recordings: return "Recordings"
        case .diagnostics: return "Power & Logs"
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
    let canRestore: Bool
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
    var bluetoothConnected = false
    var primaryControlAvailable = false
    var sppPort12Available = false
    var port10Authorized = false
    var usbVolumeName: String?
    var handoffSuppressed = false
    var handoffDescription = "In Use by Mac"
    var busy = false
    var lastActionSummary = "Ready"
    var statusBanner: String?
    var statusIsError = false

    // Battery & Activity
    var batteryPercent: Int?
    var batteryIsCached = false
    var batterySource: String?
    var sppBatteryPercent: Int?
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

    // Tactile Actions
    var blinkDuration: Double = 1.5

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
    var lc3MonitorOutputUID = "" // "" means System Default Output
    var lc3RecordDurationSeconds = 5 // 0 = manual stop
    var lc3MonitorWhileRecording = false
    var lc3LastSavedURL: URL?
    var lc3LastError: String?
    var lc3RecentTakes: [LocalTakeEntry] = []

    // Local WAV Playback
    let wavPlayer = LocalWAVPlayer()
    var playingTakeURL: URL?
    var playbackProgress: Double = 0
    var playbackDuration: Double = 0

    // Port 10 Auth & 18 TX Settings
    var port10Active = false
    var port10Stage = "idle"
    var port10StatusMessage = ""
    var waitingForPowerButton = false
    var txCommon: TXCommonState?
    var txMore: TXMoreState?
    var txCommonHex = ""
    var txMoreHex = ""
    var autoDeleteAfterTransfer: Bool?
    var lastSettingFeedback: String?

    // E-Ink Studio
    var deviceVerifiedWallpaper: NSImage?
    var deviceVerifiedWallpaperPath: String?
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
    var einkStatusMessage = "Drop an image or type a text banner to preview."
    var backups: [BackupEntry] = []
    var backupThumbnails: [String: NSImage] = [:]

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
        createBlankSourceCanvas()
        refreshBackups()
        refreshRecentTakes()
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
                self.port10Stage = stage
                self.port10StatusMessage = message
                self.waitingForPowerButton = stage == "waiting_button"
                self.port10Active = stage != "idle"
            }
        }
        probe.port10Session?.onCompleted = { [weak self] mode, reply in
            Task { @MainActor in
                guard let self else { return }
                let ok = (reply["ok"] as? Bool) == true
                if mode == .authorize {
                    if ok {
                        self.setBanner("Port 10 authorized! All 18 TX settings are now unlocked.", isError: false)
                    } else {
                        self.setBanner("Authorization incomplete: \(reply["error"] as? String ?? "unknown")", isError: true)
                    }
                } else if mode == .settingsGet {
                    if ok {
                        self.lastSettingFeedback = "Loaded all 18 TX settings from device."
                    } else if (reply["error"] as? String) == "needs_physical_authorization" {
                        self.lastSettingFeedback = "Press 'Authorize via Power Button' once to unlock Port 10 settings."
                    } else {
                        self.lastSettingFeedback = "Settings read failed: \(reply["error"] as? String ?? "unknown")"
                    }
                } else if mode == .settingsSet {
                    let field = reply["field"] as? String ?? "setting"
                    if ok {
                        let before = "\(reply["before"] ?? "?")"
                        let after = "\(reply["after"] ?? "?")"
                        self.lastSettingFeedback = "Verified \(field): \(before) → \(after)"
                        self.setBanner("Updated \(field) → \(after) (readback verified)", isError: false)
                    } else {
                        let err = reply["error"] as? String ?? "rejected"
                        self.lastSettingFeedback = "Could not update \(field): \(err)"
                        self.setBanner("Setting \(field) failed: \(err)", isError: true)
                    }
                }
                self.syncFromProbe()
            }
        }
    }

    func setBanner(_ text: String, isError: Bool) {
        statusBanner = text
        statusIsError = isError
    }

    func dismissBanner() {
        statusBanner = nil
    }

    func syncFromProbe() {
        guard let probe = probe else { return }
        wireBackendCallbacks()

        let btDevice = SystemBattery.device()
        bluetoothConnected = btDevice?.isConnected() == true
        primaryControlAvailable = probe.primaryControlAvailable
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
        lastActionSummary = probe.lastActionSummary ?? "Ready"

        batteryPercent = probe.batteryLevel
        batteryIsCached = probe.batteryIsCached
        batterySource = probe.batterySource
        chargingLabel = probe.chargingLabel
        powerConnected = probe.currentBatteryPower?.info.powerType == 1

        let strings = probe.powerStrings()
        activityText = strings.activity
        recordingStatusText = strings.recording
        internalRecording = probe.currentRecording == true
        powerAdviceText = strings.advice

        if let common = probe.latestCommon {
            txCommon = TXCommonState(data: common)
            txCommonHex = common.map { String(format: "%02x", $0) }.joined(separator: " ")
        }
        if let more = probe.latestMore ?? probe.moreSettings {
            txMore = TXMoreState(data: more)
            txMoreHex = more.map { String(format: "%02x", $0) }.joined(separator: " ")
        }
        if let recAttrs = probe.port10Session?.lastRecAttrsData, recAttrs.count > 3 {
            autoDeleteAfterTransfer = recAttrs[3] != 0
        }

        if let p10 = probe.port10Session {
            port10Active = p10.active
            port10Stage = p10.stage
            waitingForPowerButton = p10.waitingForPowerButton
            if p10.active { port10StatusMessage = p10.statusMessage }
        }

        let verifiedPath = UserDefaults.standard.string(forKey: "lastVerifiedWallpaperPNG")
        if verifiedPath != lastVerifiedPathCache {
            lastVerifiedPathCache = verifiedPath
            deviceVerifiedWallpaperPath = verifiedPath
            deviceVerifiedWallpaper = verifiedPath.flatMap { NSImage(contentsOfFile: $0) }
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
        if let sppBatt = session.lastBatteryPercent {
            sppBatteryPercent = Int(sppBatt)
        }
        lc3LevelHistory = session.levelHistory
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

    // MARK: - Hardware Actions

    func triggerVibrate() {
        probe?.vibrateAndReconnect()
        setBanner("Sent haptic vibration pulse (original settings restored automatically).", isError: false)
    }

    func triggerBlink() {
        probe?.startAgentBlink(id: UUID().uuidString, duration: blinkDuration)
        setBanner(String(format: "Flashing status LEDs for %.1fs…", blinkDuration), isError: false)
    }

    func toggleBluetoothConnection() {
        probe?.toggleBluetooth()
    }

    func toggleDeviceHandoff() {
        probe?.toggleDeviceOwnership()
    }

    func refreshAllStatus() {
        probe?.refreshPowerStatus()
        syncFromProbe()
    }

    // MARK: - 48 kHz LC3 HD Audio Actions

    private func resolvedMonitorOutputDeviceID() -> AudioDeviceID? {
        guard !lc3MonitorOutputUID.isEmpty else { return nil }
        return outputDevices.first(where: { $0.uid == lc3MonitorOutputUID })?.id
    }

    func startLC3Recording() {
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

    func startLC3Monitor() {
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
                return LocalTakeEntry(
                    id: url.path,
                    url: url,
                    name: url.lastPathComponent,
                    sizeBytes: vals?.fileSize ?? 0,
                    modified: vals?.contentModificationDate ?? .distantPast
                )
            }
            .sorted { $0.modified > $1.modified }
            .prefix(12)
            .map { $0 }
        if lc3LastSavedURL == nil, let first = lc3RecentTakes.first {
            lc3LastSavedURL = first.url
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Port 10 Auth & 18 TX Settings

    func startPort10Authorize() {
        guard let probe = probe else { return }
        if probe.port10Session == nil { probe.port10Session = Port10DirectSession(probe: probe) }
        wireBackendCallbacks()
        probe.port10Session?.startAuthorize(id: nil, timeout: 90)
    }

    func cancelPort10() {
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
        if probe.port10Session == nil { probe.port10Session = Port10DirectSession(probe: probe) }
        wireBackendCallbacks()
        lastSettingFeedback = "Writing \(field) = \(value) with preflight & readback guard…"
        probe.port10Session?.startSettingsSet(id: nil, group: group, field: field, value: value)
    }

    // MARK: - E-Ink Studio Actions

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
            loadSourceImage(url: url)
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
        einkStatusMessage = "Backing up current E-Ink wallpaper over Port 10…"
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
            probe.startWallpaperBackup(id: id)
        } catch {
            einkRenderError = "Failed to stage wallpaper PNG: \(error.localizedDescription)"
        }
    }

    func restoreBackup(_ entry: BackupEntry) {
        guard let probe = probe else { return }
        einkStatusMessage = "Restoring verified backup \(entry.id.prefix(8))…"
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
            let restorePlanURL = dir.appendingPathComponent("restoration-plan.json")
            guard let raw = try? Data(contentsOf: manifestURL),
                  let json = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
                  FileManager.default.fileExists(atPath: pngURL.path) else { continue }
            let created = (json["created_at"] as? String) ?? dir.lastPathComponent
            result.append(BackupEntry(
                id: dir.lastPathComponent,
                path: dir.path,
                createdAt: created,
                previewPath: pngURL.path,
                canRestore: FileManager.default.fileExists(atPath: restorePlanURL.path)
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
        if let action = payload["action"] as? String {
            switch action {
            case "wallpaper-backup":
                einkStatusMessage = ok ? "Verified E-Ink backup saved." : "Backup failed: \(payload["error"] as? String ?? "see log")"
                refreshBackups()
            case "wallpaper-upload":
                einkStatusMessage = ok ? "E-Ink wallpaper uploaded and verified by device!" : "Upload failed: \(payload["error"] as? String ?? "see log")"
                refreshBackups()
            case "wallpaper-restore":
                einkStatusMessage = ok ? "E-Ink wallpaper restored from backup!" : "Restore failed: \(payload["error"] as? String ?? "see log")"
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
