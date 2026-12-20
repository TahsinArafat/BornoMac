import BornoFFI

struct BornoGuideExample {
    let keys: String
    let hint: String
}

/// Fixed glyphs come from the actual physical-key ABI. The phonetic guide
/// captions describe independently authored examples run through that engine.
enum BornoGuideData {
    static let ansiRows = ["`1234567890-=", "qwertyuiop[]\\", "asdfghjkl;'", "zxcvbnm,./"]
    static let layers = ["Base", "Shift", "Right Option", "Shift + Right Option"]
    static let groups = ["Words", "Vowels", "Consonants", "Special keys"]
    static let inputLimit = 96

    static func fixedKeys(for layout: BornoLayout, layer: Int) -> [[(key: String, output: String?)]] {
        guard layout.isFixed, layers.indices.contains(layer),
              let bridge = BornoBridge(layout: layout.keycapLayout)
        else { return [] }
        return ansiRows.map { row in
            row.utf8.map { key in
                (String(UnicodeScalar(key)), fixedOutput(bridge: bridge, key: key, layer: UInt8(layer)))
            }
        }
    }

    static func fixedOutput(bridge: BornoBridge, key: UInt8, layer: UInt8) -> String? {
        guard let edit = bridge.step(.physical(key, layer)), edit.operation == BORNO_EDIT_INSERT,
              edit.consumed else { return nil }
        return edit.text
    }

    static func display(_ output: String?) -> String {
        guard let output else { return "—" }
        return switch output {
        case "\u{200D}": "ZWJ"
        case "\u{200C}": "ZWNJ"
        default:
            if let first = output.unicodeScalars.first,
               first.properties.generalCategory == .nonspacingMark
                || first.properties.generalCategory == .spacingMark {
                "◌" + output
            } else {
                output
            }
        }
    }

    static func spoken(_ output: String?) -> String {
        switch output {
        case "\u{200D}": "zero-width joiner"
        case "\u{200C}": "zero-width non-joiner"
        case nil: "handled by macOS"
        default: display(output)
        }
    }

    /// Practice only. No worker, document, clipboard, or input-source access.
    static func practice(_ text: String, layout: BornoLayout) -> String {
        let input = text.prefix(inputLimit)
        if layout == .latin { return String(input) }
        guard !layout.isFixed, let bridge = BornoBridge(layout: layout) else { return "" }
        var committed = ""
        var marked = ""
        for character in input {
            let key = String(character)
            guard let edit = bridge.step(.text(key)) else { return "" }
            switch edit.operation {
            case BORNO_EDIT_MARK: marked = edit.text
            case BORNO_EDIT_CLEAR_MARK: marked = ""
            case BORNO_EDIT_INSERT:
                committed += edit.text
                marked = ""
            case BORNO_EDIT_NONE: break
            default: return ""
            }
            if !edit.consumed { committed += key }
        }
        return committed + marked
    }

    static func examples(for layout: BornoLayout, group: Int = 0) -> [BornoGuideExample] {
        if layout.isFixed { return [] }
        if layout == .latin {
            return [("Hello", "Host text"), ("123", "Digits"), ("A–Z", "No remapping")]
                .map { BornoGuideExample(keys: $0.0, hint: $0.1) }
        }
        let common: [String]?
        switch group {
        case 1: common = ["a", "i", "u", "e", "o", "O", "ka", "ki"]
        case 2: common = ["k", "kh", "g", "gh", "t", "th", "b", "bh"]
        case 3: common = switch layout {
            case .borno: ["1", "12.34", "rr", "k^", "borrNo", "k,,", "?", "."]
            case .avro: ["1", "12.3", "rrk", "k^", "ngO", "t``", "?", "."]
            case .khiproClassic: ["1", "1..", "rr", "kh/", "ma/", "n;mb;r", "?", "."]
            default: []
            }
        default: common = nil
        }
        if let common {
            return common.map { BornoGuideExample(keys: $0, hint: groups[group]) }
        }
        let words: [(String, String)] = switch layout {
        case .borno: [("ami", "I"), ("bangla", "Bangla"), ("borrNo", "Letter"),
                      ("bhalo", "Literal spelling"), ("shanti", "Peace"), ("ma", "Mother"),
                      ("kkhoma", "Conjunct"), ("nodI", "River")]
        case .avro: [("ami", "I"), ("bangla", "Bangla"), ("bhalo", "Literal spelling"),
                     ("ngO", "Case matters"), ("ma", "Mother"), ("ek", "One"),
                     ("rrk", "Reph"), ("12.3", "Digits")]
        case .khiproClassic: [("ami", "I"), ("baxla", "Bangla"), ("bhalO", "Case matters"),
                              ("kh/", "Context"), ("n;mb;r", "Explicit vowels"),
                              ("rr", "Reph rule"), ("ma/", "Modifier"), ("1..", "Punctuation")]
        default: []
        }
        return words.map { BornoGuideExample(keys: $0.0, hint: $0.1) }
    }

    static func initialPractice(for layout: BornoLayout) -> String {
        switch layout {
        case .borno, .avro: "ami bangla"
        case .khiproClassic: "ami baxla"
        case .latin: "Hello, Borno"
        default: ""
        }
    }

    static func source(for layout: BornoLayout) -> String {
        switch layout {
        case .borno: "Borno Phonetic · published Borno and sampled BornoTSF behavior"
        case .avro: "Avro Phonetic · classic phonetic rules, no Windows dictionary"
        case .khiproClassic: "Khipro Classic · pinned desktop m17n rules, not Khipro Dark"
        case .national: "National (Jatiya) · XKB 2.48 via Debian 2.48-2; not BDS 1738:2018"
        case .nationalVowels: "Jatiya XKB keys + nine vowel shortcuts from the BCC 2006 guide"
        case .probhat: "Probhat · XKB 2.48 via Debian 2.48-2; not the Codepotro variant"
        case .latin: "Latin pass-through · the host supplies the actual text"
        }
    }
}
