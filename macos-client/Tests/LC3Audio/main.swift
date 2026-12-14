import CoreAudio
import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func makeSyntheticF1Packet(seq: UInt16) -> Data {
    var subframes = Data([0x00, 0x00])
    for i in 0..<3 {
        let ts = UInt32(0x1000 + i * 0x20)
        subframes += encoded32(ts)
        subframes += Data([122, 0, 120, 0])
        subframes += Data(repeating: UInt8(i + 1), count: 120)
    }
    let crc = wallpaperCRC(subframes)
    var payload = Data([
        UInt8(seq & 0xFF), UInt8(seq >> 8),
        UInt8(crc & 0xFF), UInt8(crc >> 8),
        UInt8(subframes.count & 0xFF), UInt8(subframes.count >> 8),
        0, 0,
    ])
    payload += subframes
    let header = Data([0xFC, 0xEF, 0xFD, 0xF1, 0xFF, 0xFF, UInt8(payload.count & 0xFF), UInt8(payload.count >> 8)])
    return header + payload
}

// 1. Test LC3PacketStream resync, CRC-16/X-25 verification, 3x120B extraction, and F3 control parsing
var stream = LC3PacketStream()
let validF1 = makeSyntheticF1Packet(seq: 42)
let validF3 = Data([0xFC, 0xEF, 0xFD, 0xF3, 0xFF, 0x00, 0x06, 0x00, 0x13, 0x04, 0x55, 0x00, 0x00, 0x00])
var badF1 = validF1
badF1[badF1.count - 1] ^= 0xFF

expect(stream.append(Data([0xAA, 0xBB]) + validF1.prefix(15)).isEmpty, "partial packet buffered")
let events = stream.append(validF1.dropFirst(15) + validF3 + badF1)
expect(events.count == 3, "expected 3 events, got \(events.count)")
if case .audio(let pkt) = events[0] {
    expect(pkt.sequence == 42, "sequence mismatch")
    expect(pkt.frames.count == 3, "frame count mismatch")
    expect(pkt.frames.map(\.data.count) == [120, 120, 120], "LC3 frame sizes")
    expect(pkt.frames.map(\.timestamp) == [0x1000, 0x1020, 0x1040], "LC3 timestamps")
} else {
    expect(false, "first event should be .audio")
}
if case .control(let ctrl) = events[1] {
    expect(ctrl.subcommand == 0x13 && ctrl.value == 0x55, "control battery value")
} else {
    expect(false, "second event should be .control")
}
expect(events[2] == .invalidCRC, "corrupted packet must fail CRC")

// 2. Test WAVWriter roundtrip header integrity
let tmpWav = FileManager.default.temporaryDirectory.appendingPathComponent("lc3-test-\(UUID().uuidString).wav")
defer { try? FileManager.default.removeItem(at: tmpWav) }
let writer = try WAVWriter(url: tmpWav, sampleRate: 48_000, channels: 1)
try writer.append(samples: [Int16](repeating: 1000, count: 480))
try writer.finalize()
let wavData = try Data(contentsOf: tmpWav)
expect(wavData.count == 44 + 960, "WAV size")
expect(String(decoding: wavData.prefix(4), as: UTF8.self) == "RIFF", "RIFF magic")
expect(little32(wavData, 24) == 48_000, "WAV 48 kHz sample rate")
expect(little32(wavData, 40) == 960, "WAV data chunk length")

// 3. If liblc3 is installed on this machine, test real silence-frame decode at 48 kHz
if DynamicLC3Decoder.availableLibraryPath != nil {
    let dec = try DynamicLC3Decoder(sampleRate: 48_000, frameDurationUs: 10_000)
    expect(dec.frameSamples == 480, "48 kHz 10ms = 480 samples")
    var silence = Data(repeating: 0, count: 112)
    silence += Data([0xE0, 0x93, 0xE5, 0x28, 0x34, 0x00, 0x00, 0x04])
    let (pcm, ok) = dec.decodeS16(silence)
    expect(ok && pcm.count == 480, "real liblc3 silence frame decode")
}

// 4. Test TXSettingsCodec 18-field decoding and guarded mutation
let common = Data([0, 0, UInt8(bitPattern: Int8(-6)), 2, 1, 1])
let decodedCommon = try TXSettingsCodec.decode(group: .txCommon, data: common)
expect(decodedCommon["gain_db"] as? Int == -6, "signed gain decode")
expect(decodedCommon["noise_reduction"] as? String == "strong", "noise reduction decode")
let plan = try TXSettingsCodec.planChange(group: .txCommon, data: common, field: "gain_db", value: "3")
expect(plan.offset == 2 && plan.proposed[2] == 3, "gain change plan")

let more = Data([1, 1, 0, 1, 1, 2, 3, 0, 0, 1, 1, 1])
let decodedMore = try TXSettingsCodec.decode(group: .txMore, data: more)
expect(decodedMore["sound_direction"] as? String == "super_pointing", "direction decode")
let morePlan = try TXSettingsCodec.planChange(group: .txMore, data: more, field: "vibration", value: "off")
expect(morePlan.offset == 9 && morePlan.proposed[9] == 0, "vibration change plan")

var threw = false
do { _ = try TXSettingsCodec.planChange(group: .txCommon, data: common, field: "gain_db", value: "13") } catch { threw = true }
expect(threw, "gain > 12 must reject")

// 5. Test atomic multi-field group batching (planMultiChange) and field-scoped readback (matchesTargets)
let multiPlan = try TXSettingsCodec.planMultiChange(
    group: .txCommon,
    data: common,
    changes: [("noise_reduction", "weak"), ("pure_vocals", "off"), ("tone", "bright")]
)
expect(multiPlan.proposed.count == 6, "multiPlan keeps full 6-byte tx_common payload")
expect(multiPlan.proposed[0] == common[0] && multiPlan.proposed[1] == common[1] && multiPlan.proposed[2] == common[2], "unrelated bytes preserved")
expect(multiPlan.proposed[3] == 1 && multiPlan.proposed[4] == 0 && multiPlan.proposed[5] == 2, "all 3 targets encoded atomically")
expect(TXSettingsCodec.matchesTargets(data: multiPlan.proposed, targets: multiPlan.requestedTargets), "exact match passes field-scoped readback")

var driftedOtherByte = multiPlan.proposed
driftedOtherByte[0] = 1 // e.g., recording bit changed concurrently by hardware
expect(TXSettingsCodec.matchesTargets(data: driftedOtherByte, targets: multiPlan.requestedTargets), "unrelated byte drift does not trigger false failure")

var wrongTarget = multiPlan.proposed
wrongTarget[3] = 2
expect(!TXSettingsCodec.matchesTargets(data: wrongTarget, targets: multiPlan.requestedTargets), "mismatched target byte must fail verification")

// 6. Test CoreAudio HAL privacy filter (excludes CADefaultDeviceAggregate, private/auto aggregates, dead/hidden devices; keeps BlackHole & real devices)
expect(
    AudioRouting.isExcludedInternalDevice(
        uid: "CADefaultDeviceAggregate-50037-0",
        name: "CADefaultDeviceAggregate-50037-0",
        transportType: kAudioDeviceTransportTypeAggregate,
        isPrivateAggregate: true,
        isAlive: true,
        isHidden: false
    ),
    "CADefaultDeviceAggregate private aggregate must be excluded"
)
expect(
    AudioRouting.isExcludedInternalDevice(
        uid: "CADefaultDeviceAggregate-999-1",
        name: "CADefaultDeviceAggregate-999-1",
        transportType: kAudioDeviceTransportTypeAutoAggregate,
        isPrivateAggregate: false,
        isAlive: true,
        isHidden: false
    ),
    "Auto-aggregate device must be excluded"
)
expect(
    AudioRouting.isExcludedInternalDevice(
        uid: "SomeHiddenDevice",
        name: "Hidden",
        transportType: kAudioDeviceTransportTypeVirtual,
        isPrivateAggregate: false,
        isAlive: true,
        isHidden: true
    ),
    "Hidden HAL device must be excluded"
)
expect(
    AudioRouting.isExcludedInternalDevice(
        uid: "DeadDevice",
        name: "Disconnected",
        transportType: kAudioDeviceTransportTypeBluetooth,
        isPrivateAggregate: false,
        isAlive: false,
        isHidden: false
    ),
    "Non-alive HAL device must be excluded"
)
expect(
    !AudioRouting.isExcludedInternalDevice(
        uid: "BlackHole2ch_UID",
        name: "BlackHole 2ch",
        transportType: kAudioDeviceTransportTypeVirtual,
        isPrivateAggregate: false,
        isAlive: true,
        isHidden: false
    ),
    "BlackHole 2ch virtual device must remain visible"
)
expect(
    !AudioRouting.isExcludedInternalDevice(
        uid: "UserStudioAggregate",
        name: "My Multi-Output Device",
        transportType: kAudioDeviceTransportTypeAggregate,
        isPrivateAggregate: false,
        isAlive: true,
        isHidden: false
    ),
    "User-created public aggregate device must remain visible"
)
expect(
    !AudioRouting.isExcludedInternalDevice(
        uid: "F0-55-82-00-00-01:input",
        name: "Insta360 Mic Pro TX",
        transportType: kAudioDeviceTransportTypeBluetooth,
        isPrivateAggregate: false,
        isAlive: true,
        isHidden: false
    ),
    "Mic Pro Bluetooth device must remain visible"
)

print("PASS: LC3 48kHz packet CRC/resync, WAVWriter, liblc3 decode, TXSettingsCodec batching, and CoreAudio HAL privacy filter")
