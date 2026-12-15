import Foundation
let root = URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
let source = root.appendingPathComponent("mic/AIRecord");try FileManager.default.createDirectory(at:source,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:root)}
let bytes = Data(repeating:71,count:1024*1024);try bytes.write(to:source.appendingPathComponent("test.ogg"))
let store = try USBRecordingStore(root:root.appendingPathComponent("mic"));let inventory = try store.inventory();assert(inventory.count == 1)
let worker = USBRecordingTransfer(id:UUID().uuidString,store:store,relative:"AIRecord/test.ogg",destination:root.appendingPathComponent("out"))
let r = worker.run();let copied = try Data(contentsOf:URL(fileURLWithPath:r["file"] as! String));assert(r["ok"] as? Bool == true && copied == bytes)
let cancelled = USBRecordingTransfer(id:UUID().uuidString,store:store,relative:"AIRecord/test.ogg",destination:root.appendingPathComponent("out"))
cancelled.onProgress = { if (cancelled.snapshot["received_bytes"] as? Int ?? 0) > 0 { cancelled.cancel() } }
assert(cancelled.run()["cancelled"] as? Bool == true)
let original = try Data(contentsOf:source.appendingPathComponent("test.ogg"));assert(original == bytes)
do { _ = try store.file("../test.ogg");assertionFailure() } catch { }
let outside = root.appendingPathComponent("outside.ogg");try bytes.write(to:outside)
try FileManager.default.createSymbolicLink(at:source.appendingPathComponent("escape.ogg"),withDestinationURL:outside)
do { _ = try store.file("AIRecord/escape.ogg");assertionFailure() } catch { }

// Test Bluetooth RecordingListPlan dual-index scan (listType=1 WAV via 0x1035 + listType=0 meeting OGG via 0x101F)
func makeFrame(_ cmd: UInt16, _ payload: Data) -> Frame { Frame(command: cmd, sequence: 0, payload: payload) }
func makeOggPage(payload: Data, eos: Bool) -> Data {
    var page = Data("OggS".utf8)
    page.append(0) // version
    page.append(eos ? 4 : 2) // flags
    page.append(Data(repeating: 0, count: 16)) // granule, serial, seq
    page.append(Data(repeating: 0, count: 4)) // crc placeholder at 22..<26
    page.append(1) // 1 segment
    page.append(UInt8(payload.count))
    page.append(payload)
    var crc: UInt32 = 0
    for byte in page {
        crc ^= UInt32(byte) << 24
        for _ in 0..<8 { crc = crc & 0x80000000 == 0 ? crc << 1 : (crc << 1) ^ 0x04C11DB7 }
    }
    page.replaceSubrange(22..<26, with: encoded32(crc))
    return page
}

let listPlan = RecordingListPlan(scanAll: true)
let req1 = listPlan.nextRequest()!
assert(little16(req1, 3) == 0x002A && req1[11] == 1) // First scans listType=1 (WAV)
let msg1 = little16(req1, 9)
let wavEntry = encoded32(1_765_750_000) + Data([4, 0, 0, 0]) // 4s WAV
listPlan.consume(makeFrame(0x002A, Data([UInt8(msg1 & 255), UInt8(msg1 >> 8), 0, 1, 0, 0, 0, 1, 0]) + wavEntry))
let req2 = listPlan.nextRequest()!
assert(little16(req2, 3) == 0x002A && req2[11] == 1) // End-of-page probe for listType=1
let msg2 = little16(req2, 9)
listPlan.consume(makeFrame(0x002A, Data([UInt8(msg2 & 255), UInt8(msg2 >> 8), 0, 1, 0, 0, 0, 0, 0])))
let req3 = listPlan.nextRequest()!
assert(little16(req3, 3) == 0x002A && req3[11] == 0) // Now scans listType=0 (meeting OGG)
let msg3 = little16(req3, 9)
listPlan.consume(makeFrame(0x002A, Data([UInt8(msg3 & 255), UInt8(msg3 >> 8), 0, 0, 0, 0, 0, 0, 0])))
let reqInfo = listPlan.nextRequest()!
assert(little16(reqInfo, 3) == 0x1035) // Queries WAV transcode metadata via 0x1035!
let msgInfo = little16(reqInfo, 9)
var wavMeta = Data("audio_261215_001500_test_a.ogg".utf8)
wavMeta.append(Data(repeating: 0, count: 64 - wavMeta.count))
wavMeta.append(encoded32(1_765_750_000))
wavMeta.append(Data([4, 0, 0, 0])) // non-zero trailing duration bytes!
listPlan.consume(makeFrame(0x1035, Data([UInt8(msgInfo & 255), UInt8(msgInfo >> 8), 0]) + wavMeta))
assert(listPlan.state == .ready && listPlan.result.count == 1)
assert((listPlan.result[0]["source_kind"] as? String) == "wav_transcode")

// Test Bluetooth RecordingDownloadPlan variable-length WAV→OGG transcode (WAV->OPUS auto-switch, estimate != actual size, wholeCRC == 0, auto WAV restore)
let fakeIdentity = Data(repeating: 0x42, count: 32)
let dl = try RecordingDownloadPlan(metadata: wavMeta, identity: fakeIdentity, isTranscode: true, asynchronousValidation: false)
let safetyReq = dl.nextRequest()!
let sMsg = little16(safetyReq, 9)
let safetyBody = fakeIdentity + Data([0x17, 0x10]) + Data(repeating: 0, count: 20) + Data([0, 0, 0]) // 57-byte FW 2.2.0.4 0x1017 reply (rec_mode=0 WAV)
dl.consume(makeFrame(0x1014, Data([UInt8(sMsg & 255), UInt8(sMsg >> 8), 0]) + safetyBody))
assert(dl.state == .switchingToOpus)
let switchReq = dl.nextRequest()!
assert(little16(switchReq, 3) == 0x1015 && switchReq[11 + 3 + 32 + 7] == 1) // sets rec_mode=1 (OPUS)
let swMsg = little16(switchReq, 9)
dl.consume(makeFrame(0x1015, Data([UInt8(swMsg & 255), UInt8(swMsg >> 8), 0])))
assert(dl.state == .settlingOpus && dl.switchedModeForTranscode)
assert(dl.advanceSettleIfReady(now: Date().addingTimeInterval(2.0)))
assert(dl.state == .start)
let startReq = dl.nextRequest()!
let stMsg = little16(startReq, 9)
let validOgg = makeOggPage(payload: Data(repeating: 0x55, count: 60), eos: false) + makeOggPage(payload: Data(repeating: 0x66, count: 40), eos: true)
assert(validOggFile(validOgg))
// Manifest advertises estimate_ogg_size = 500 (way larger than actual validOgg.count!) and wholeCRC = 0
var manifest = Data(wavMeta.prefix(68))
manifest.append(Data([100, 0])) // block=100
manifest.append(encoded32(500)) // estimate_ogg_size=500
manifest.append(encoded32(0))
manifest.append(encoded32(5))   // estimated count=5
manifest.append(Data([0, 0, 2, 0])) // wholeCRC=0, b84=2, b85=0
dl.consume(makeFrame(0x0035, Data([UInt8(stMsg & 255), UInt8(stMsg >> 8), 0]) + manifest))
assert(dl.state == .receiving)
// Send validOgg split into 100-byte chunks (actual packets = 2, NOT estimated 5!)
var seq = 0
var off = 0
while off < validOgg.count {
    let end = min(validOgg.count, off + 100)
    let chunk = validOgg.subdata(in: off..<end)
    let isLast = end == validOgg.count
    let pktTail = encoded32(UInt32(seq)) + Data([isLast ? 1 : 0, 0]) + chunk
    let crc = wallpaperCRC(pktTail)
    let pkt = Data([UInt8(crc & 255), UInt8(crc >> 8)]) + pktTail
    dl.consume(makeFrame(0x0043, pkt))
    seq += 1
    off = end
}
assert(dl.state == .safetyEnd && dl.deviceCRCMatches == nil)
let safetyEndReq = dl.nextRequest()!
let seMsg = little16(safetyEndReq, 9)
dl.consume(makeFrame(0x1014, Data([UInt8(seMsg & 255), UInt8(seMsg >> 8), 0]) + safetyBody))
let endReq = dl.nextRequest()!
let eMsg = little16(endReq, 9)
dl.consume(makeFrame(0x0038, Data([UInt8(eMsg & 255), UInt8(eMsg >> 8), 0])))
assert(dl.state == .restoringWavMode)
let restoreReq = dl.nextRequest()!
assert(little16(restoreReq, 3) == 0x1015 && restoreReq[11 + 3 + 32 + 7] == 0) // restores rec_mode=0 (WAV)
let rsMsg = little16(restoreReq, 9)
dl.consume(makeFrame(0x1015, Data([UInt8(rsMsg & 255), UInt8(rsMsg >> 8), 0])))
assert(dl.state == .ready && dl.modeRestored && dl.file == validOgg && dl.size == validOgg.count)

// Test alwaysRestoreWavMode when device is ALREADY in OPUS mode (rec_mode=1) + cancel restore frame
let dlOpus = try RecordingDownloadPlan(metadata: wavMeta, identity: fakeIdentity, isTranscode: true, alwaysRestoreWavMode: true, asynchronousValidation: false)
let opSafetyReq = dlOpus.nextRequest()!
let opSMsg = little16(opSafetyReq, 9)
var opusValues = Data(repeating: 0, count: 20)
opusValues[7] = 1 // already OPUS mode
let opusSafetyBody = fakeIdentity + Data([0x17, 0x10]) + opusValues + Data([0, 0, 0])
dlOpus.consume(makeFrame(0x1014, Data([UInt8(opSMsg & 255), UInt8(opSMsg >> 8), 0]) + opusSafetyBody))
assert(dlOpus.state == .start && dlOpus.switchedModeForTranscode && !dlOpus.modeRestored)
let cancelRestore = dlOpus.requestModeRestoreFrame()!
assert(little16(cancelRestore, 3) == 0x1015 && cancelRestore[11 + 3 + 32 + 7] == 0)

print("PASS USB inventory, Bluetooth WAV+OGG dual-index list, variable-length transcode OGG verification, BLE OPUS restore, and path confinement")
