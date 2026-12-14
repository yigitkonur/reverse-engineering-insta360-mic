import Foundation

/// Guarded feedback transaction with full-group conflict checks and restoration.
final class AppControlPulsePlan {
    enum Kind { case noise, led }
    let kind: Kind
    let group: UInt16
    let ledHold: TimeInterval
    let cycles: Int
    private(set) var completedCycles = 0
    private(set) var resumeAt: Date?
    enum State: Equatable { case guardRead, change, verifyChange, restoreGuard, restore, verifyRestore, ready, failed }
    private(set) var state: State = .guardRead
    private(set) var error: String?
    private(set) var restored = false
    private(set) var wroteChange = false
    let identity: Data
    let original: Data
    let proposed: Data
    private var message: UInt16 = 0x80
    private var pending: (UInt16, UInt16)?
    private var changeACK = false
    private var restoreACK = false
    init(identity: Data, original: Data, kind: Kind = .noise, ledHold: TimeInterval = 0.4, cycles: Int = 1) throws {
        guard identity.count == 32, ledHold.isFinite, (0.12...3).contains(ledHold), (1...6).contains(cycles) else { throw ProtocolError.invalidSettings }
        self.identity = identity; self.original = original; self.kind = kind; self.ledHold = ledHold; self.cycles = kind == .led ? cycles : 1
        group = kind == .noise ? 0x1000 : 0x1012
        if kind == .noise { proposed = try noiseFeedbackSnapshot(original) }
        else { proposed = try moreToggleSnapshot(original, field: .led, enabled: original.count == 12 && original[10] == 0) }
    }
    func nextRequest(now: Date = Date()) -> Data? {
        if let resumeAt = resumeAt, (state == .restoreGuard || state == .guardRead), now < resumeAt { return nil }
        guard pending == nil, state != .ready, state != .failed else { return nil }
        let writing = state == .change || state == .restore
        let command: UInt16 = writing ? 0x1015 : 0x1014
        let body: Data
        if writing {
            guard let encoded = try? (kind == .noise ? commonSettingsWriteBody(identity: identity, values: state == .change ? proposed : original) : moreSettingsWriteBody(identity: identity, values: state == .change ? proposed : original)) else { fail("Write payload encoding failed"); return nil }
            body = encoded
            if state == .change { wroteChange = true }
        } else { body = Data([UInt8(group & 255), UInt8(group >> 8),0,0]) + identity }
        message &+= 1; pending = (command, message)
        let payload = Data([UInt8(message & 255),UInt8(message >> 8)]) + body
        return Data([0xFE,0xEF,1,UInt8(command & 255),UInt8(command >> 8),0,0,UInt8(payload.count),0]) + payload
    }
    func consume(_ frame: Frame, now: Date = Date()) {
        guard frame.sequence >> 14 == 0, let pending = pending, frame.command == pending.0, frame.payload.count >= 3,
              UInt16(frame.payload[0]) | UInt16(frame.payload[1]) << 8 == pending.1 else { return }
        self.pending = nil
        let body = Data(frame.payload.dropFirst(3))
        if state == .change || state == .restore {
            let acknowledged = frame.payload[2] == 0 && body.isEmpty
            if state == .change { changeACK = acknowledged; state = .verifyChange }
            else { restoreACK = acknowledged; state = .verifyRestore }
            return // Even a rejected/ambiguous write must be followed by a fresh read.
        }
        guard frame.payload[2] == 0, let values = try? settingsResponse(body, identity: identity, group: group) else { fail("Full settings read invalid; restore unconfirmed"); return }
        switch state {
        case .guardRead:
            guard values == original else { fail("Settings modified externally; pulse canceled"); return }
            resumeAt = nil
            state = .change
        case .verifyChange:
            if values == original { restored = true; fail("Settings unchanged; pulse not confirmed"); return }
            guard values == proposed else { fail("Unexpected settings state; avoiding overwriting external changes"); return }
            state = .restoreGuard
            if kind == .led { resumeAt = now.addingTimeInterval(ledHold) }
        case .restoreGuard:
            guard values == proposed else { fail("Settings changed before restore; aborting overwrite"); return }
            state = .restore; resumeAt = nil
        case .verifyRestore:
            guard values == original else { fail("Original settings restore unconfirmed"); return }
            restored = true
            completedCycles += 1
            if changeACK && restoreACK {
                if completedCycles < cycles {
                    changeACK = false
                    restoreACK = false
                    state = .guardRead
                    resumeAt = now.addingTimeInterval(ledHold)
                } else {
                    state = .ready
                }
            }
            else { fail("Original settings restored on readback, but write ACK was incomplete") }
        default: break
        }
    }
    func timeout() {
        guard pending != nil else { return }; pending = nil
        if state == .change { state = .verifyChange }
        else if state == .restore { state = .verifyRestore }
        else { fail("Read timed out without auto-retry; verify restore state") }
    }
    private func fail(_ value: String) { error = value; state = .failed }
}
