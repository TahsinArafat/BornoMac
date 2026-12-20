import AppKit

enum BornoLayout: UInt32, CaseIterable {
    case borno = 1
    case avro = 2
    case khiproClassic = 3
    case national = 4
    case nationalVowels = 7
    case probhat = 5
    case latin = 6

    var title: String {
        switch self {
        case .borno: "Borno Phonetic"
        case .avro: "Avro Phonetic"
        case .khiproClassic: "Khipro Classic"
        case .national: "National (Jatiya, XKB)"
        case .nationalVowels: "National (Jatiya, vowel shortcuts)"
        case .probhat: "Probhat (XKB)"
        case .latin: "Latin · macOS pass-through"
        }
    }

    var detail: String {
        switch self {
        case .borno: "Type bangla for বাংলা. Borno phonetic rules and optional offline suggestions."
        case .avro: "Type ami for আমি. Classic Avro phonetic behavior, not Windows autocorrect."
        case .khiproClassic: "Type baxla for বাংলা. The desktop Classic layout."
        case .national: "The XKB Jatiya positions, not BDS 2018. Right Option accesses extra characters."
        case .nationalVowels: "Same Jatiya keys. Press g, then h, d, or Shift-D for independent vowels."
        case .probhat: "The XKB Probhat positions. Right Option accesses extra characters."
        case .latin: "The current macOS keyboard handles text, modifiers, and shortcuts."
        }
    }

    var isFixed: Bool { self == .national || self == .nationalVowels || self == .probhat }

    // In the Guide the keycaps show the positional layer, not editor state.
    var keycapLayout: BornoLayout { self == .nationalVowels ? .national : self }
}


/// One macOS positional-key interpretation for InputMethodKit and the
/// focused Guide practice field. The event's already-translated characters
/// aren't used. The selected XKB variant still interprets the physical key.
enum BornoPhysicalKey {
    static let ansiByKeyCode: [UInt16: UInt8] = [
        0: 97, 1: 115, 2: 100, 3: 102, 4: 104, 5: 103, 6: 122, 7: 120, 8: 99, 9: 118,
        11: 98, 12: 113, 13: 119, 14: 101, 15: 114, 16: 121, 17: 116,
        18: 49, 19: 50, 20: 51, 21: 52, 22: 54, 23: 53, 24: 61, 25: 57, 26: 55, 27: 45,
        28: 56, 29: 48, 30: 93, 31: 111, 32: 117, 33: 91, 34: 105, 35: 112,
        37: 108, 38: 106, 39: 39, 40: 107, 41: 59, 42: 92, 43: 44, 44: 47,
        45: 110, 46: 109, 47: 46, 50: 96,
    ] // Carbon kVK_ANSI_* positions; values are unshifted ASCII.

    static func layer(for flags: NSEvent.ModifierFlags) -> UInt8? {
        guard flags.intersection([.command, .control, .function]).isEmpty else { return nil }
        let option = flags.contains(.option)
        // IOKit hidsystem/IOLLEvent.h: the low device bits identify the
        // independent left and right Option keys. An unknown side (or both
        // Option keys together) is not the XKB Right Option modifier.
        guard !option || flags.rawValue & 0x60 == 0x40 else { return nil }
        return (flags.contains(.shift) ? 1 : 0) | (option ? 2 : 0)
    }

    static func stroke(for event: NSEvent) -> (key: UInt8, layer: UInt8)? {
        guard event.type == .keyDown, let key = ansiByKeyCode[event.keyCode],
              let layer = layer(for: event.modifierFlags) else { return nil }
        return (key, layer)
    }
}
