import Foundation
import Darwin

struct LC3Subframe: Equatable {
    let timestamp: UInt32
    let data: Data
}

struct LC3AudioPacket: Equatable {
    let sequence: UInt16
    let checksum: UInt16
    let frames: [LC3Subframe]
}

struct SPPControlReading: Equatable {
    let subcommand: UInt8
    let fieldType: UInt8
    let value: UInt8
}

enum SPPStreamEvent: Equatable {
    case audio(LC3AudioPacket)
    case control(SPPControlReading)
    case invalidCRC
}

enum LC3Error: LocalizedError {
    case libraryNotFound
    case decoderInitFailed
    case invalidPacket
    case fileWriteFailed(String)

    var errorDescription: String? {
        switch self {
        case .libraryNotFound:
            return "liblc3 dynamic library not found (install via: brew install liblc3)"
        case .decoderInitFailed:
            return "failed to initialize 48 kHz LC3 decoder"
        case .invalidPacket:
            return "invalid FC EF FD F1 LC3 packet"
        case .fileWriteFailed(let msg):
            return "WAV write failed: \(msg)"
        }
    }
}

/// Parses RFCOMM port 12 (SPP 0x1101) FC EF FD frames:
/// - 0xF1: 48 kHz / 96 kbps standard LC3 audio (3 x 10 ms 120-byte frames, CRC-16/X-25 protected)
/// - 0xF3: live device telemetry/control (0x05 noise reduction, 0x13 battery percent)
struct LC3PacketStream {
    private var buffer = [UInt8]()

    mutating func append(_ data: Data) -> [SPPStreamEvent] {
        buffer.append(contentsOf: data)
        var events: [SPPStreamEvent] = []
        while buffer.count >= 8 {
            guard buffer[0] == 0xFC, buffer[1] == 0xEF, buffer[2] == 0xFD else {
                buffer.removeFirst()
                continue
            }
            let payloadLen = Int(buffer[6]) | (Int(buffer[7]) << 8)
            guard payloadLen <= 4096 else {
                buffer.removeFirst()
                continue
            }
            guard buffer.count >= 8 + payloadLen else { break }
            let cmd = buffer[3]
            let payload = Data(buffer[8..<(8 + payloadLen)])
            buffer.removeFirst(8 + payloadLen)
            if cmd == 0xF1 {
                if let parsed = Self.parseAudioPayload(payload) {
                    events.append(.audio(parsed))
                } else {
                    events.append(.invalidCRC)
                }
            } else if cmd == 0xF3, payload.count == 6, payload[3] == 0, payload[4] == 0, payload[5] == 0 {
                events.append(.control(SPPControlReading(subcommand: payload[0], fieldType: payload[1], value: payload[2])))
            }
        }
        return events
    }

    static func parseAudioPayload(_ payload: Data) -> LC3AudioPacket? {
        guard payload.count >= 10 else { return nil }
        let seq = little16(payload, 0)
        let declaredCRC = little16(payload, 2)
        let bodyLen = Int(little16(payload, 4))
        guard 8 + bodyLen == payload.count, bodyLen >= 2 else { return nil }
        let crcRegion = Data(payload[8..<(8 + bodyLen)])
        guard wallpaperCRC(crcRegion) == declaredCRC else { return nil }
        guard crcRegion[0] == 0, crcRegion[1] == 0 else { return nil }
        var frames: [LC3Subframe] = []
        var cursor = 2
        while cursor < bodyLen {
            guard cursor + 8 <= bodyLen else { return nil }
            let ts = little32(crcRegion, cursor)
            let outerLen = Int(little16(crcRegion, cursor + 4))
            let lc3Len = Int(little16(crcRegion, cursor + 6))
            guard outerLen == lc3Len + 2, (1...400).contains(lc3Len), cursor + 8 + lc3Len <= bodyLen else {
                return nil
            }
            let frameBytes = Data(crcRegion[(cursor + 8)..<(cursor + 8 + lc3Len)])
            frames.append(LC3Subframe(timestamp: ts, data: frameBytes))
            cursor += 8 + lc3Len
        }
        guard !frames.isEmpty else { return nil }
        return LC3AudioPacket(sequence: seq, checksum: declaredCRC, frames: frames)
    }
}

/// Runtime dynamic loader for Google's liblc3 (48 kHz / 10 ms frame = 480 samples).
/// Keeps compilation dependency-free while enabling native LC3 decoding when liblc3 is installed.
final class DynamicLC3Decoder {
    typealias DecoderSizeFn = @convention(c) (Int32, Int32) -> UInt32
    typealias SetupDecoderFn = @convention(c) (Int32, Int32, Int32, UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
    typealias FrameSamplesFn = @convention(c) (Int32, Int32) -> Int32
    typealias DecodeFn = @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?, Int32, Int32, UnsafeMutableRawPointer?, Int32) -> Int32

    static let searchPaths = [
        "/opt/homebrew/opt/liblc3/lib/liblc3.dylib",
        "/opt/homebrew/lib/liblc3.dylib",
        "/usr/local/opt/liblc3/lib/liblc3.dylib",
        "/usr/local/lib/liblc3.dylib",
        "liblc3.dylib",
    ]

    static var availableLibraryPath: String? {
        for path in searchPaths {
            if path.hasPrefix("/") {
                if FileManager.default.isReadableFile(atPath: path) { return path }
            } else if let handle = dlopen(path, RTLD_LAZY) {
                dlclose(handle)
                return path
            }
        }
        return nil
    }

    let sampleRate: Int32
    let frameDurationUs: Int32
    let frameSamples: Int
    private let handle: UnsafeMutableRawPointer
    private let decodeFn: DecodeFn
    private let memory: UnsafeMutableRawPointer
    private let decoder: UnsafeMutableRawPointer

    init(sampleRate: Int32 = 48_000, frameDurationUs: Int32 = 10_000) throws {
        var opened: UnsafeMutableRawPointer?
        for path in Self.searchPaths {
            if let h = dlopen(path, RTLD_LAZY) {
                opened = h
                break
            }
        }
        guard let handle = opened else { throw LC3Error.libraryNotFound }
        guard let szSym = dlsym(handle, "lc3_decoder_size"),
              let setupSym = dlsym(handle, "lc3_setup_decoder"),
              let samplesSym = dlsym(handle, "lc3_frame_samples"),
              let decSym = dlsym(handle, "lc3_decode") else {
            dlclose(handle)
            throw LC3Error.decoderInitFailed
        }
        let sizeFn = unsafeBitCast(szSym, to: DecoderSizeFn.self)
        let setupFn = unsafeBitCast(setupSym, to: SetupDecoderFn.self)
        let samplesFn = unsafeBitCast(samplesSym, to: FrameSamplesFn.self)
        let decodeFn = unsafeBitCast(decSym, to: DecodeFn.self)

        let bytes = Int(sizeFn(frameDurationUs, sampleRate))
        let samples = Int(samplesFn(frameDurationUs, sampleRate))
        guard bytes > 0, samples > 0 else {
            dlclose(handle)
            throw LC3Error.decoderInitFailed
        }
        let mem = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 16)
        mem.initializeMemory(as: UInt8.self, repeating: 0, count: bytes)
        guard let dec = setupFn(frameDurationUs, sampleRate, 0, mem) else {
            mem.deallocate()
            dlclose(handle)
            throw LC3Error.decoderInitFailed
        }
        self.handle = handle
        self.decodeFn = decodeFn
        self.memory = mem
        self.decoder = dec
        self.sampleRate = sampleRate
        self.frameDurationUs = frameDurationUs
        self.frameSamples = samples
    }

    deinit {
        memory.deallocate()
        dlclose(handle)
    }

    /// Decodes one LC3 frame into 480 signed 16-bit PCM samples. Returns (samples, ok).
    func decodeS16(_ frame: Data) -> ([Int16], Bool) {
        var pcm = [Int16](repeating: 0, count: frameSamples)
        let status: Int32 = frame.withUnsafeBytes { rawIn in
            pcm.withUnsafeMutableBytes { rawOut in
                // LC3_PCM_FORMAT_S16 = 0
                decodeFn(decoder, rawIn.baseAddress, Int32(frame.count), 0, rawOut.baseAddress, 1)
            }
        }
        return (pcm, status == 0)
    }

    static func levelStats(samples: [Int16]) -> (rmsDB: Double, peakDB: Double) {
        guard !samples.isEmpty else { return (-120.0, -120.0) }
        var sumSq: Double = 0
        var peak: Double = 0
        for s in samples {
            let v = abs(Double(s)) / 32768.0
            sumSq += v * v
            if v > peak { peak = v }
        }
        let rms = sqrt(sumSq / Double(samples.count))
        let rmsDB = rms > 1e-6 ? 20.0 * log10(rms) : -120.0
        let peakDB = peak > 1e-6 ? 20.0 * log10(peak) : -120.0
        return (rmsDB, peakDB)
    }
}

/// Streaming 16-bit PCM WAV writer for 48 kHz mono LC3 captures.
final class WAVWriter {
    let url: URL
    let sampleRate: UInt32
    let channels: UInt16
    private let handle: FileHandle
    private(set) var dataBytes: UInt32 = 0
    private var finalized = false

    init(url: URL, sampleRate: UInt32 = 48_000, channels: UInt16 = 1) throws {
        self.url = url
        self.sampleRate = sampleRate
        self.channels = channels
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: Data(repeating: 0, count: 44), attributes: [.posixPermissions: 0o600])
        guard let h = try? FileHandle(forWritingTo: url) else {
            throw LC3Error.fileWriteFailed("cannot open \(url.path)")
        }
        self.handle = h
        try self.handle.seek(toOffset: 44)
    }

    func append(samples: [Int16]) throws {
        guard !finalized else { return }
        var le = samples.map { $0.littleEndian }
        let bytes = le.withUnsafeMutableBytes { Data($0) }
        try handle.write(contentsOf: bytes)
        dataBytes &+= UInt32(bytes.count)
    }

    func finalize() throws {
        guard !finalized else { return }
        finalized = true
        var header = Data()
        header.append(contentsOf: "RIFF".utf8)
        header.append(encoded32(36 &+ dataBytes))
        header.append(contentsOf: "WAVE".utf8)
        header.append(contentsOf: "fmt ".utf8)
        header.append(encoded32(16))
        header.append(contentsOf: [1, 0]) // PCM
        header.append(contentsOf: [UInt8(channels & 0xFF), UInt8(channels >> 8)])
        header.append(encoded32(sampleRate))
        let byteRate = sampleRate * UInt32(channels) * 2
        header.append(encoded32(byteRate))
        let blockAlign = channels * 2
        header.append(contentsOf: [UInt8(blockAlign & 0xFF), UInt8(blockAlign >> 8)])
        header.append(contentsOf: [16, 0]) // 16-bit
        header.append(contentsOf: "data".utf8)
        header.append(encoded32(dataBytes))
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: header)
        try handle.close()
    }

    deinit {
        if !finalized { try? finalize() }
    }
}
