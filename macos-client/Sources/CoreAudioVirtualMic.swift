import CoreAudio
import Foundation

enum VirtualMicError: LocalizedError {
    case unsupportedMacOS
    case processLookupFailed(OSStatus)
    case noClockOutputDevice
    case tapCreationFailed(OSStatus)
    case tapUIDLookupFailed(OSStatus)
    case aggregateCreationFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .unsupportedMacOS:
            return "Built-in Virtual Microphone requires macOS 14.2 or newer."
        case .processLookupFailed(let status):
            return "Could not identify Mic Pro audio process (Core Audio error \(status))."
        case .noClockOutputDevice:
            return "No active Mac audio output device available to clock the virtual microphone."
        case .tapCreationFailed(let status):
            if status == kAudioHardwareIllegalOperationError || status == -50 {
                return "Allow System Audio Recording for Mic Pro in System Settings → Privacy & Security → Screen & System Audio Recording."
            }
            return "Could not create Core Audio process tap (status \(status)). Grant System Audio Recording permission in System Settings if prompted."
        case .tapUIDLookupFailed(let status):
            return "Could not read Core Audio tap identifier (status \(status))."
        case .aggregateCreationFailed(let status):
            return "Could not register “Insta360 Mic Pro 48 kHz HD” virtual microphone (status \(status))."
        }
    }
}

/// Native macOS 14.2+ Core Audio Process Tap Virtual Microphone.
/// Creates a public process tap of Mic Pro's own 48 kHz playback stream and exposes it as a
/// system-wide Core Audio aggregate input device ("Insta360 Mic Pro 48 kHz HD") visible to
/// Zoom, Google Meet, Chrome, Discord, OBS, and QuickTime — with zero third-party drivers.
final class CoreAudioVirtualMic {
    static let aggregateUID = "org.micpromac.virtual-mic-48k"
    static let aggregateName = "Insta360 Mic Pro 48 kHz HD"
    static let tapName = "Insta360 Mic Pro 48 kHz HD Tap"

    private(set) var isActive = false
    private(set) var tapID: AudioObjectID = kAudioObjectUnknown
    private(set) var aggregateDeviceID: AudioDeviceID = kAudioObjectUnknown
    private(set) var clockSubDeviceUID: String?
    private(set) var hearInHeadphones = false
    private(set) var lastError: String?

    var onStateChange: (() -> Void)?

    static var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    deinit {
        stop()
    }

    func start(hearInHeadphones: Bool) throws {
        guard #available(macOS 14.2, *) else {
            lastError = VirtualMicError.unsupportedMacOS.localizedDescription
            onStateChange?()
            throw VirtualMicError.unsupportedMacOS
        }
        if isActive {
            setHearInHeadphones(hearInHeadphones)
            return
        }

        // Clean up any stale orphaned aggregate device left by a previous unclean exit.
        destroyStaleAggregateIfPresent()

        let selfProcessObject = try translateSelfPIDToProcessObject()
        guard let clockUID = resolveClockOutputDeviceUID() else {
            lastError = VirtualMicError.noClockOutputDevice.localizedDescription
            onStateChange?()
            throw VirtualMicError.noClockOutputDevice
        }

        let desc = CATapDescription(monoMixdownOfProcesses: [selfProcessObject])
        desc.name = Self.tapName
        desc.isPrivate = false
        desc.muteBehavior = hearInHeadphones ? .unmuted : .mutedWhenTapped

        var createdTap = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(desc, &createdTap)
        guard tapStatus == noErr, createdTap != kAudioObjectUnknown else {
            let err = VirtualMicError.tapCreationFailed(tapStatus)
            lastError = err.localizedDescription
            onStateChange?()
            throw err
        }

        guard let tapUID = readTapUID(createdTap), !tapUID.isEmpty else {
            _ = AudioHardwareDestroyProcessTap(createdTap)
            let err = VirtualMicError.tapUIDLookupFailed(-1)
            lastError = err.localizedDescription
            onStateChange?()
            throw err
        }

        let aggregateDict: [String: Any] = [
            kAudioAggregateDeviceNameKey: Self.aggregateName,
            kAudioAggregateDeviceUIDKey: Self.aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: false,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: clockUID,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: clockUID]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true,
                ]
            ],
        ]

        var createdAgg = AudioDeviceID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggregateDict as CFDictionary, &createdAgg)
        guard aggStatus == noErr, createdAgg != kAudioObjectUnknown else {
            _ = AudioHardwareDestroyProcessTap(createdTap)
            let err = VirtualMicError.aggregateCreationFailed(aggStatus)
            lastError = err.localizedDescription
            onStateChange?()
            throw err
        }

        self.tapID = createdTap
        self.aggregateDeviceID = createdAgg
        self.clockSubDeviceUID = clockUID
        self.hearInHeadphones = hearInHeadphones
        self.isActive = true
        self.lastError = nil
        onStateChange?()
    }

    func setHearInHeadphones(_ hear: Bool) {
        self.hearInHeadphones = hear
        guard #available(macOS 14.2, *), isActive, tapID != kAudioObjectUnknown else { return }
        guard let selfProcessObject = try? translateSelfPIDToProcessObject() else { return }
        let desc = CATapDescription(monoMixdownOfProcesses: [selfProcessObject])
        desc.name = Self.tapName
        desc.isPrivate = false
        desc.muteBehavior = hear ? .unmuted : .mutedWhenTapped
        var addr = AudioRouting.address(kAudioTapPropertyDescription)
        var unmanagedDesc: Unmanaged<CATapDescription>? = Unmanaged.passRetained(desc)
        let status = withUnsafeMutablePointer(to: &unmanagedDesc) { ptr in
            AudioObjectSetPropertyData(
                tapID,
                &addr,
                0,
                nil,
                UInt32(MemoryLayout<Unmanaged<CATapDescription>?>.size),
                ptr
            )
        }
        unmanagedDesc?.release()
        if status != noErr {
            lastError = "Could not update headphone monitoring mute state (\(status))."
        }
        onStateChange?()
    }

    func clearError() {
        lastError = nil
        onStateChange?()
    }

    func stop() {
        let hadResources = isActive || aggregateDeviceID != kAudioObjectUnknown || tapID != kAudioObjectUnknown
        if aggregateDeviceID != kAudioObjectUnknown {
            _ = AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = kAudioObjectUnknown
        }
        if #available(macOS 14.2, *), tapID != kAudioObjectUnknown {
            _ = AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
        clockSubDeviceUID = nil
        isActive = false
        if hadResources {
            onStateChange?()
        }
    }

    @available(macOS 14.2, *)
    private func translateSelfPIDToProcessObject() throws -> AudioObjectID {
        var pid = getpid()
        var procObj = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioRouting.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            UInt32(MemoryLayout<pid_t>.size),
            &pid,
            &size,
            &procObj
        )
        guard status == noErr, procObj != kAudioObjectUnknown else {
            throw VirtualMicError.processLookupFailed(status)
        }
        return procObj
    }

    @available(macOS 14.2, *)
    private func readTapUID(_ id: AudioObjectID) -> String? {
        var addr = AudioRouting.address(kAudioTapPropertyUID)
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &cfStr) { ptr in
            AudioObjectGetPropertyData(id, &addr, 0, nil, &size, UnsafeMutableRawPointer(ptr))
        }
        guard status == noErr, let str = cfStr?.takeRetainedValue() else { return nil }
        return str as String
    }

    private func resolveClockOutputDeviceUID() -> String? {
        if let defaultOut = try? AudioRouting.current(.output) {
            let uid = AudioRouting.string(defaultOut, selector: kAudioDevicePropertyDeviceUID)
            if !uid.isEmpty && uid != Self.aggregateUID {
                return uid
            }
        }
        if let all = try? AudioRouting.devices(includeNonDefault: true),
           let fallback = all.first(where: { $0.outputChannels > 0 && $0.uid != Self.aggregateUID }) {
            return fallback.uid
        }
        return nil
    }

    private func destroyStaleAggregateIfPresent() {
        guard let all = try? AudioRouting.devices(includeNonDefault: true) else { return }
        for dev in all where dev.uid == Self.aggregateUID {
            _ = AudioHardwareDestroyAggregateDevice(dev.id)
        }
    }
}
