import Foundation
import CoreAudio

struct AudioDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let inputChannels: Int
    let outputChannels: Int
    let canBeDefaultInput: Bool
    let canBeDefaultOutput: Bool
}

enum AudioDirection { case input, output }

struct AudioRoutingError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct AudioRouting {
    static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func string(_ device: AudioDeviceID, selector: AudioObjectPropertySelector) -> String {
        var property = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let result = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(device, &property, 0, nil, &size, UnsafeMutableRawPointer(pointer))
        }
        guard result == noErr, let cfStr = value?.takeRetainedValue() else { return "" }
        return cfStr as String
    }

    static func uint32(_ device: AudioDeviceID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var property = address(selector, scope: scope)
        guard AudioObjectHasProperty(device, &property) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let result = AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value)
        guard result == noErr else { return nil }
        return value
    }

    static func isPrivateAggregate(_ device: AudioDeviceID) -> Bool {
        let cls = uint32(device, selector: kAudioObjectPropertyClass)
        let transport = uint32(device, selector: kAudioDevicePropertyTransportType)
        guard cls == kAudioAggregateDeviceClassID || transport == kAudioDeviceTransportTypeAggregate else {
            return false
        }
        var property = address(kAudioAggregateDevicePropertyComposition)
        guard AudioObjectHasProperty(device, &property) else { return false }
        var value: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
        let result = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(device, &property, 0, nil, &size, UnsafeMutableRawPointer(pointer))
        }
        guard result == noErr, let dict = value?.takeRetainedValue() as? [String: Any] else {
            return false
        }
        if let raw = dict[kAudioAggregateDeviceIsPrivateKey] {
            if let num = raw as? NSNumber { return num.boolValue }
            if let flag = raw as? Bool { return flag }
        }
        return false
    }

    /// Pure testable filter matching macOS System Settings -> Sound without hiding legitimate user aggregates or BlackHole.
    static func isExcludedInternalDevice(
        uid: String,
        name: String,
        transportType: UInt32?,
        isPrivateAggregate: Bool,
        isAlive: Bool,
        isHidden: Bool
    ) -> Bool {
        if uid.isEmpty || !isAlive || isHidden || isPrivateAggregate { return true }
        if transportType == kAudioDeviceTransportTypeAutoAggregate { return true }
        let prefixes = ["CADefaultDeviceAggregate", "CADefaultSystemDeviceAggregate"]
        if prefixes.contains(where: { uid.hasPrefix($0) || name.hasPrefix($0) }) { return true }
        return false
    }

    static func channels(_ device: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var property = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &property, 0, nil, &size) == noErr, size >= MemoryLayout<AudioBufferList>.size else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, raw) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self)).reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func devices(includeNonDefault: Bool = false) throws -> [AudioDevice] {
        var property = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr else {
            throw AudioRoutingError(message: "Unable to read audio device list")
        }
        guard size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        let result = ids.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(system, &property, 0, nil, &size, $0.baseAddress!)
        }
        guard result == noErr else {
            throw AudioRoutingError(message: "Failed to read audio device list (\(result))")
        }
        return ids.compactMap { id -> AudioDevice? in
            let uid = string(id, selector: kAudioDevicePropertyDeviceUID)
            let name = string(id, selector: kAudioObjectPropertyName)
            let alive = (uint32(id, selector: kAudioDevicePropertyDeviceIsAlive) ?? 1) != 0
            let hidden = (uint32(id, selector: kAudioDevicePropertyIsHidden) ?? 0) != 0
            let transport = uint32(id, selector: kAudioDevicePropertyTransportType)
            let privAgg = isPrivateAggregate(id)
            if isExcludedInternalDevice(
                uid: uid,
                name: name,
                transportType: transport,
                isPrivateAggregate: privAgg,
                isAlive: alive,
                isHidden: hidden
            ) {
                return nil
            }
            let inCh = channels(id, scope: kAudioObjectPropertyScopeInput)
            let outCh = channels(id, scope: kAudioObjectPropertyScopeOutput)
            guard inCh > 0 || outCh > 0 else { return nil }
            let canDefIn = inCh > 0 && ((uint32(id, selector: kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: kAudioObjectPropertyScopeInput) ?? 1) != 0)
            let canDefOut = outCh > 0 && ((uint32(id, selector: kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: kAudioObjectPropertyScopeOutput) ?? 1) != 0)
            if !includeNonDefault && !canDefIn && !canDefOut { return nil }
            return AudioDevice(
                id: id,
                uid: uid,
                name: name.isEmpty ? uid : name,
                inputChannels: inCh,
                outputChannels: outCh,
                canBeDefaultInput: canDefIn,
                canBeDefaultOutput: canDefOut
            )
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func current(_ direction: AudioDirection) throws -> AudioDeviceID {
        try current(selector: direction == .input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
    }

    static func current(selector: AudioObjectPropertySelector) throws -> AudioDeviceID {
        var property = address(selector)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let result = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &id)
        guard result == noErr else { throw AudioRoutingError(message: "Failed to read current audio device (\(result))") }
        return id
    }

    private static func set(_ id: AudioDeviceID, selector: AudioObjectPropertySelector) throws {
        var property = address(selector)
        var value = id
        let result = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &value)
        guard result == noErr else { throw AudioRoutingError(message: "Switch failed: device may be disconnected or cannot be default (\(result))") }
        guard try current(selector: selector) == id else { throw AudioRoutingError(message: "System did not apply the selected audio device; refresh and try again") }
    }

    static func select(uid: String, direction: AudioDirection) throws {
        guard let device = try devices(includeNonDefault: true).first(where: { $0.uid == uid }),
              direction == .input ? device.inputChannels > 0 : device.outputChannels > 0 else {
            throw AudioRoutingError(message: "Selected device is disconnected or does not support this direction")
        }
        if direction == .input {
            try set(device.id, selector: kAudioHardwarePropertyDefaultInputDevice)
        } else {
            let oldOutput = try current(.output)
            let oldSystem = try current(selector: kAudioHardwarePropertyDefaultSystemOutputDevice)
            do {
                try set(device.id, selector: kAudioHardwarePropertyDefaultOutputDevice)
                try set(device.id, selector: kAudioHardwarePropertyDefaultSystemOutputDevice)
            } catch {
                try? set(oldOutput, selector: kAudioHardwarePropertyDefaultOutputDevice)
                try? set(oldSystem, selector: kAudioHardwarePropertyDefaultSystemOutputDevice)
                throw error
            }
        }
    }
}

/// Live CoreAudio HAL property observer so device attach/detach and default route changes update SwiftUI immediately.
final class AudioRoutingObserver {
    private let queue = DispatchQueue(label: "org.micpromac.audio-hal-observer")
    private var listenerBlock: AudioObjectPropertyListenerBlock?
    private let selectors: [AudioObjectPropertySelector] = [
        kAudioHardwarePropertyDevices,
        kAudioHardwarePropertyDefaultInputDevice,
        kAudioHardwarePropertyDefaultOutputDevice,
    ]

    init(onChange: @escaping @Sendable () -> Void) {
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            onChange()
        }
        self.listenerBlock = block
        let system = AudioObjectID(kAudioObjectSystemObject)
        for sel in selectors {
            var addr = AudioRouting.address(sel)
            AudioObjectAddPropertyListenerBlock(system, &addr, queue, block)
        }
    }

    deinit {
        guard let block = listenerBlock else { return }
        let system = AudioObjectID(kAudioObjectSystemObject)
        for sel in selectors {
            var addr = AudioRouting.address(sel)
            AudioObjectRemovePropertyListenerBlock(system, &addr, queue, block)
        }
    }
}
