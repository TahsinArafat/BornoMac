import AppKit
import CoreText

func verify(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("FAIL typography: \(message)\n".utf8))
        exit(1)
    }
}

func glyphRuns(_ string: String, font: NSFont) -> [CTRun] {
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font]))
    return CTLineGetGlyphRuns(line) as! [CTRun]
}

let regular = BornoTypography.bengali(size: 18)
let bold = BornoTypography.bengali(size: 18, emphasis: true)
verify(regular.fontName == "Bornomala-Regular", "the exact bundled regular face is used")
verify(bold.fontName == "Bornomala-Bold", "selection uses the exact bundled bold face")

for font in [regular, bold] {
    for word in ["বাংলাদেশ", "ক্ষুদ্র", "প্রত্যয়", "জ্ঞানের", "বৃষ্টি", "হৃৎপিণ্ড", "কর্ম", "নিঃশব্দ", "র্ক্ষ্ণ", "দুঃখ"] {
        let runs = glyphRuns(word, font: font)
        verify(!runs.isEmpty, "Bengali shaped text produced runs")
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let effective = attributes[kCTFontAttributeName] as! CTFont
            verify(CTFontCopyPostScriptName(effective) as String == font.fontName,
                   "shaping must use the verified font, not a fallback named variant")
            var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            verify(!glyphs.isEmpty && !glyphs.contains(0), "Bengali conjunct renders without missing glyphs")
        }
    }
    let conjunct = glyphRuns("ক্ষ", font: font).reduce(0) { $0 + CTRunGetGlyphCount($1) }
    verify(conjunct < "ক্ষ".utf16.count, "ক্ষ was shaped, not emitted as separate raw glyphs")
}
let fallback = BornoTypography.testFont(size: 18, emphasis: true, directory: nil)
verify(fallback.fontName != "Bornomala-Bold" && !glyphRuns("বাংলা", font: fallback).isEmpty,
       "missing font assets keep a working system fallback")
let emojiRuns = glyphRuns("😢🇧🇩", font: .systemFont(ofSize: 20))
verify(emojiRuns.contains { run in
    let attributes = CTRunGetAttributes(run) as NSDictionary
    let effective = attributes[kCTFontAttributeName] as! CTFont
    return (CTFontCopyPostScriptName(effective) as String).contains("Emoji")
}, "normal system rendering preserves color glyphs")
print("PASS bundle-only typography: both Bornomala faces, Bengali CoreText shaping, fallback and color emoji")
