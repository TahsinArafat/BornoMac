enum BornoLayout: UInt32, CaseIterable {
    case borno = 1
    case avro = 2
    case khiproClassic = 3
    case national = 4
    case probhat = 5
    case latin = 6

    var title: String {
        switch self {
        case .borno: "Borno Phonetic"
        case .avro: "Avro Phonetic (iAvro)"
        case .khiproClassic: "Khipro Classic"
        case .national: "National (Jatiya, XKB)"
        case .probhat: "Probhat (XKB)"
        case .latin: "Latin · macOS pass-through"
        }
    }

    var detail: String {
        switch self {
        case .borno: "Type bangla for বাংলা. Borno phonetic rules and optional offline suggestions."
        case .avro: "Type ami for আমি. Classic iAvro phonetic rules, not Windows autocorrect."
        case .khiproClassic: "Type baxla for বাংলা. The desktop Classic layout."
        case .national: "The XKB Jatiya positions, not BDS 2018. Right Option accesses extra characters."
        case .probhat: "The XKB Probhat positions. Right Option accesses extra characters."
        case .latin: "The current macOS keyboard handles text, modifiers, and shortcuts."
        }
    }

    var isFixed: Bool { self == .national || self == .probhat }
}
