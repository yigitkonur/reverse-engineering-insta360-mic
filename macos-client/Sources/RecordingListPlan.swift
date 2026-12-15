import Foundation

/// Read-only allowlist: 002A list (listType 1 = internal WAV transcode index, listType 0 = meeting OGG index),
/// 1035 WAV transcode metadata, and 101F meeting OGG metadata. Never constructs delete 0033.
final class RecordingListPlan {
    enum State { case list, info, ready, failed }
    struct Entry: Hashable {
        let listType: UInt8   // 1 = internal WAV (/SD:/wav/, info via 0x1035), 0 = meeting OGG (/SD:/AIRecord/, info via 0x101F)
        let raw: Data         // 8-byte index entry: file_time(u32le), duration(u16le), fragment_or_enc(u16le)
    }

    private(set) var state: State = .list
    private(set) var error: String?
    private(set) var total = 0
    private(set) var reportedTotal = 0
    private(set) var listingComplete = false
    private var listTypesToScan: [UInt8] = [1, 0]
    private var currentListTypeIndex = 0
    private var offset = 0
    private var seen = Set<Entry>()
    private let scanAll: Bool
    let pageSize = 20
    private(set) var responses = 0
    private(set) var indexedEntries = [Entry]()
    var entries: [Data] { indexedEntries.map(\.raw) }
    private(set) var metadata = [Data]()
    private var message: UInt16 = 0xD0
    private var pending: (UInt16, UInt16)?
    private var index = 0
    private var detailIndices = [Int]()
    let selectedDetailsOnly: Bool
    private let preferredFileID: UInt32?
    private let preferredFragment: UInt16?

    init(preferredFileID: UInt32? = nil, preferredFragment: UInt16? = nil, scanAll: Bool = true, selectedDetailsOnly: Bool = false) {
        self.preferredFileID = preferredFileID
        self.preferredFragment = preferredFragment
        self.scanAll = scanAll
        self.selectedDetailsOnly = selectedDetailsOnly
        if selectedDetailsOnly && preferredFileID == nil {
            state = .failed
            error = "Single-file details require a recording ID"
        }
    }

    private var activeListType: UInt8 {
        currentListTypeIndex < listTypesToScan.count ? listTypesToScan[currentListTypeIndex] : 0
    }

    func nextRequest() -> Data? {
        guard pending == nil else { return nil }
        let command: UInt16
        let body: Data
        switch state {
        case .list:
            command = 0x2A
            // Payload: req_list_type(u8) + start_time(u64le=0) + offset(u16le) + max_count(u16le)
            var listBody = Data([activeListType])
            listBody.append(Data(repeating: 0, count: 8))
            listBody.append(Data([UInt8(offset & 255), UInt8(offset >> 8), UInt8(scanAll ? pageSize : 5), 0]))
            body = listBody
        case .info:
            let entry = indexedEntries[detailIndices[index]]
            command = entry.listType == 1 ? 0x1035 : 0x101F
            body = entry.raw
        default:
            return nil
        }
        message &+= 1
        pending = (command, message)
        return wallpaperFrame(command, Data([UInt8(message & 255), UInt8(message >> 8)]) + body)
    }

    func consume(_ frame: Frame) {
        guard let pending = pending, frame.command == pending.0, frame.sequence >> 14 == 0,
              frame.payload.count >= 3, little16(frame.payload, 0) == pending.1 else { return }
        self.pending = nil
        responses += 1

        if frame.payload[2] != 0 {
            // Older firmware may not implement listType=1 (WAV transcode list). Fall through to listType=0 gracefully.
            if state == .list && activeListType == 1 && currentListTypeIndex + 1 < listTypesToScan.count {
                currentListTypeIndex += 1
                offset = 0
                return
            }
            fail("Recording read rejected, status=\(frame.payload[2])")
            return
        }

        let body = Data(frame.payload.dropFirst(3))
        if state == .list {
            guard body.count >= 6 else { fail("Incomplete recording list header"); return }
            let pageReported = Int(little16(body, 0))
            let count = Int(body[4])
            guard little16(body, 2) == 0, body[5] == 0, count <= (scanAll ? pageSize : 5), body.count == 6 + count * 8 else {
                fail("Unknown recording list page format")
                return
            }
            if offset == 0 {
                reportedTotal += pageReported
            }
            let listType = activeListType
            let page = (0..<count).map { Entry(listType: listType, raw: Data(body[(6 + $0 * 8)..<(14 + $0 * 8)])) }
            for entry in page {
                guard seen.insert(entry).inserted else {
                    fail("Device returned duplicate page; stopping to avoid loop or omissions")
                    return
                }
                indexedEntries.append(entry)
            }
            guard indexedEntries.count <= 4096 else { fail("Recording index exceeded 4,096-entry safety limit"); return }
            offset += count
            total = indexedEntries.count

            // Probe current listType until an empty page.
            if scanAll && count > 0 { return }

            // Advance to next listType (e.g. WAV type=1 -> meeting OGG type=0).
            if currentListTypeIndex + 1 < listTypesToScan.count {
                currentListTypeIndex += 1
                offset = 0
                return
            }

            listingComplete = scanAll
            // Firmware START reuses its most recently queried file-info cache.
            // Query the selected recording last so its size/CRC cannot belong to another file.
            if let id = preferredFileID {
                let matches = indexedEntries.indices.filter {
                    little32(indexedEntries[$0].raw, 0) == id &&
                    (preferredFragment == nil || little16(indexedEntries[$0].raw, 6) == preferredFragment)
                }
                guard matches.count == 1, let i = matches.first else {
                    fail(matches.isEmpty ? "Selected recording is no longer in index" : "Multiple fragments exist for this recording; specify --fragment")
                    return
                }
                let selected = indexedEntries.remove(at: i)
                indexedEntries.append(selected)
            }
            detailIndices = selectedDetailsOnly ? (indexedEntries.isEmpty ? [] : [indexedEntries.count - 1]) : Array(indexedEntries.indices)
            state = indexedEntries.isEmpty ? .ready : .info
        } else {
            let entry = indexedEntries[detailIndices[index]]
            guard body.count >= 68, body.prefix(64).contains(0) else {
                fail("Unknown recording metadata length: \(body.count)")
                return
            }
            if entry.listType == 0 {
                guard little32(body, 64) == little32(entry.raw, 0) else {
                    fail("Recording metadata identity mismatch")
                    return
                }
            }
            metadata.append(body)
            index += 1
            state = index == detailIndices.count ? .ready : .info
        }
    }

    private func selectedOffset() -> (entryIndex: Int, metadataOffset: Int)? {
        guard state == .ready, let id = preferredFileID,
              let metaIdx = detailIndices.firstIndex(where: {
                  let entry = indexedEntries[$0]
                  let matchesTime = little32(entry.raw, 0) == id
                  return matchesTime && (preferredFragment == nil || little16(entry.raw, 6) == preferredFragment)
              }),
              metaIdx < metadata.count else { return nil }
        return (detailIndices[metaIdx], metaIdx)
    }

    var selectedMetadata: Data? {
        selectedOffset().map { metadata[$0.metadataOffset] }
    }

    var selectedIsTranscode: Bool {
        selectedOffset().map { indexedEntries[$0.entryIndex].listType == 1 } ?? false
    }

    var metadataComplete: Bool { state == .ready && listingComplete && metadata.count == indexedEntries.count }

    var result: [[String: Any]] {
        let resultIndices = selectedDetailsOnly ? detailIndices : Array(indexedEntries.indices)
        let metadataOffsets = Dictionary(uniqueKeysWithValues: detailIndices.enumerated().map { ($0.element, $0.offset) })
        return resultIndices.map { entryIndex in
            let entry = indexedEntries[entryIndex]
            let isTranscode = entry.listType == 1
            var item: [String: Any] = [
                "file_time": little32(entry.raw, 0),
                "duration_raw": little16(entry.raw, 4),
                "duration_seconds": Double(little16(entry.raw, 4)),
                "fragment_raw": little16(entry.raw, 6),
                "list_type": Int(entry.listType),
                "source_kind": isTranscode ? "wav_transcode" : "meeting_ogg",
                "format": isTranscode ? "WAV → OGG" : "OGG",
                "transport": "bluetooth",
            ]
            if let offset = metadataOffsets[entryIndex], offset < metadata.count {
                let data = metadata[offset]
                item["name"] = String(decoding: data.prefix(64).prefix(while: { $0 != 0 }), as: UTF8.self)
                item["file_id"] = little32(entry.raw, 0)
                item["device_file_id"] = little32(data, 64)
                item["metadata_hex"] = data.map { String(format: "%02x", $0) }.joined()
            }
            return item
        }
    }

    func timeout() { fail("Recording read-only request timed out; not retried automatically") }
    private func fail(_ message: String) { state = .failed; error = message }
}
