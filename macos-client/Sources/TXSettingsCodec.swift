import Foundation

/// Pure offline 18-field TX Common (0x1000) & TX More (0x1012) encoder/decoder matching reverse-engineering schema.
enum TXSettingsCodec {
    enum Group: String {
        case txCommon = "tx_common"
        case txMore = "tx_more"
        var code: UInt16 { self == .txCommon ? 0x1000 : 0x1012 }
        var size: Int { self == .txCommon ? 6 : 12 }
    }

    private static let boolChoices = ["off", "on"]
    private static let commonFields: [(String, Int, [String]?)] = [
        ("recording", 0, boolChoices),
        ("mute", 1, boolChoices),
        ("gain_db", 2, nil),
        ("noise_reduction", 3, ["off", "weak", "strong"]),
        ("pure_vocals", 4, boolChoices),
        ("tone", 5, ["normal", "full", "bright"]),
    ]
    private static let moreFields: [(String, Int, [String]?)] = [
        ("bit_32_float", 0, boolChoices),
        ("internal_record_stereo", 1, boolChoices),
        ("loop_recording", 2, boolChoices),
        ("record_file_type", 3, ["original", "original_and_processed"]),
        ("low_cut", 4, boolChoices),
        ("auto_gain", 5, ["off", "auto", "dynamic"]),
        ("sound_direction", 6, ["omnidirectional", "front", "front_and_back", "super_pointing"]),
        ("power_button", 7, ["record_then_noise_reduction", "noise_reduction_then_record"]),
        ("disable_buttons", 8, boolChoices),
        ("vibration", 9, boolChoices),
        ("led", 10, boolChoices),
        ("auto_power_off", 11, boolChoices),
    ]

    private static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
    }

    static func decode(group: Group, data: Data) throws -> [String: Any] {
        guard data.count == group.size else { throw ProtocolError.invalidSettings }
        let defs = group == .txCommon ? commonFields : moreFields
        var out: [String: Any] = [:]
        for (name, offset, choices) in defs {
            let raw = data[offset]
            if let choices = choices {
                guard Int(raw) < choices.count else { throw ProtocolError.invalidSettings }
                out[name] = choices[Int(raw)]
            } else {
                let signed = Int(Int8(bitPattern: raw))
                guard (-12...12).contains(signed) else { throw ProtocolError.invalidSettings }
                out[name] = signed
            }
        }
        return out
    }

    static func planChange(group: Group, data: Data, field: String, value: String) throws -> (offset: Int, before: Any, after: Any, proposed: Data) {
        let decodedBefore = try decode(group: group, data: data)
        let normField = normalize(field)
        let defs = group == .txCommon ? commonFields : moreFields
        guard let def = defs.first(where: { $0.0 == normField }) else {
            throw ProtocolError.invalidSettings
        }
        let encodedByte: UInt8
        let afterSemantic: Any
        if let choices = def.2 {
            let normVal = normalize(value)
            guard let idx = choices.firstIndex(of: normVal) else { throw ProtocolError.invalidSettings }
            encodedByte = UInt8(idx)
            afterSemantic = normVal
        } else {
            guard let gain = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)), (-12...12).contains(gain) else {
                throw ProtocolError.invalidSettings
            }
            encodedByte = UInt8(bitPattern: Int8(gain))
            afterSemantic = gain
        }
        guard data[def.1] != encodedByte else { throw ProtocolError.invalidSettings }
        var proposed = data
        proposed[def.1] = encodedByte
        _ = try decode(group: group, data: proposed)
        return (def.1, decodedBefore[normField] ?? "", afterSemantic, proposed)
    }
}
