import Foundation

enum XMEffectCommandDisplay {
    static let fieldWidth = 3

    static func formatEffectField(effectType: UInt8, effectParam: UInt8) -> String {
        guard effectType != 0 || effectParam != 0 else {
            return "..."
        }

        let command = commandLetter(forEffectType: effectType) ?? "?"
        return String(format: "%@%02X", command, effectParam)
    }

    static func commandLetter(forEffectType effectType: UInt8) -> String? {
        switch effectType {
        case 0x00...0x0F:
            return String(format: "%X", effectType)
        case 0x10:
            return "G"
        case 0x11:
            return "H"
        case 0x14:
            return "K"
        case 0x15:
            return "L"
        case 0x19:
            return "P"
        case 0x1B:
            return "R"
        case 0x1D:
            return "T"
        case 0x21:
            // X names the raw command family. Playback implements X1x and X2x.
            return "X"
        default:
            return nil
        }
    }
}
