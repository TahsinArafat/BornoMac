import AppKit
import CoreText

/// The unmodified Codepotro faces are private views' rendering assets.
/// Open exact bundled TTF graphics faces and bridge to NSFont; do not
/// register a named font even at process level, search user font folders,
/// affect an editor's attributed text, or force a font on committed text.
enum BornoTypography {
    private static let regular = load("Bornomala-Regular", directory: resourceDirectory)
    private static let bold = load("Bornomala-Bold", directory: resourceDirectory)

    private static let resourceDirectory: URL? = {
        #if BORNO_TESTING || BORNO_GUIDE_TEST
        // Native test executables sit outside the signed app bundles.
        if let directory = ProcessInfo.processInfo.environment["BORNO_TEST_FONT_DIRECTORY"] {
            return URL(fileURLWithPath: directory, isDirectory: true)
        }
        #endif
        return Bundle.main.resourceURL?.appendingPathComponent("Fonts/Bornomala", isDirectory: true)
    }()

    private static func load(_ postScriptName: String, directory: URL?) -> CGFont? {
        guard let url = directory?.appendingPathComponent(postScriptName + ".ttf", isDirectory: false),
              let provider = CGDataProvider(url: url as CFURL),
              let face = CGFont(provider),
              face.postScriptName as String? == postScriptName else { return nil }
        return face
    }

    /// Lazily loads the faces at first view rendering, never during listener
    /// startup, transliteration, or writing to a host.
    static func bengali(size: CGFloat, emphasis: Bool = false) -> NSFont {
        render(size: size, emphasis: emphasis, regular: regular, bold: emphasis ? bold : nil)
    }

    private static func render(size: CGFloat, emphasis: Bool, regular: CGFont?, bold: CGFont?) -> NSFont {
        guard let face = (emphasis ? bold : regular) ?? regular else {
            return .systemFont(ofSize: size, weight: emphasis ? .semibold : .regular)
        }
        return CTFontCreateWithGraphicsFont(face, size, nil, nil) as NSFont
    }

    #if BORNO_TESTING
    // Exercise missing-file fallback without altering a caller's filesystem
    // or sharing lazy state with the main bundled-face lookup.
    static func testFont(size: CGFloat, emphasis: Bool, directory: URL?) -> NSFont {
        render(size: size, emphasis: emphasis, regular: load("Bornomala-Regular", directory: directory),
               bold: emphasis ? load("Bornomala-Bold", directory: directory) : nil)
    }
    #endif
}
