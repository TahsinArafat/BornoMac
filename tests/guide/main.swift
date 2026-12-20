import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ hint: String) {
    checks += 1
    if !condition() { fatalError(hint) }
}

let starter: [(BornoLayout, String, String)] = [
    (.borno, "ami bangla", "আমি বাংলা"),
    (.avro, "ami bangla", "আমি বাংলা"),
    (.khiproClassic, "ami baxla", "আমি বাংলা"),
    (.latin, "Hello & বাংলা", "Hello & বাংলা"),
]
for (layout, input, expected) in starter {
    check(BornoGuideData.practice(input, layout: layout) == expected, "practice should use real engine output")
}
for layout in [BornoLayout.borno, .avro, .khiproClassic] {
    check(BornoGuideData.practice("ami 🧪", layout: layout) == "আমি 🧪", "unicode passthrough")
    for level in 0..<4 {
        let examples = BornoGuideData.examples(for: layout, group: level)
        check(examples.count == 8, "each phonetic layout has four authored groups of eight")
        check(examples.allSatisfy { !BornoGuideData.practice($0.keys, layout: layout).isEmpty },
              "each authored example must display a nonempty engine preview")
    }
}
check(BornoGuideData.display("\u{09BE}") == "◌া", "dotted circle only for display")
check(BornoGuideData.display("\u{200D}") == "ZWJ" && BornoGuideData.display("\u{200C}") == "ZWNJ",
      "invisible keys are labelled")
check(BornoGuideData.practice(String(repeating: "X", count: 2_000), layout: .latin).count == 96,
      "offline preview is bounded")

for layout in [BornoLayout.national, .probhat] {
    for level in BornoGuideData.layers.indices {
        let rows = BornoGuideData.fixedKeys(for: layout, layer: level)
        check(rows.map(\.count) == [13, 13, 11, 10], "exact physical US-ANSI positions")
        let window = BornoGuideWindows.standalone()
        guard let guide = window.contentView as? BornoGuideView else { fatalError("standalone content") }
        guide.testSelect(layout, level: level)
        check(guide.testTiles.count == 47, "every mapped physical key has one visible tile")
        check(guide.testTiles.allSatisfy(\.title.isEmpty), "keycaps must not draw a second default button title")
        for (button, cell) in zip(guide.testTiles, rows.flatMap({ $0 })) {
            check(button.isEnabled == (cell.output != nil) && button.accessibilityLabel() != nil,
                  "macOS fallback is explicit and accessible")
        }
        for button in guide.testTiles where button.isEnabled { button.performClick(nil) }
        let expected = rows.flatMap { $0 }.compactMap(\.output).joined()
        check(guide.testResult == expected, "clicks insert exact native key outputs, without display dotted circles")
        check(!window.isVisible, "test does not show or activate a user window")
    }
}

for (layout, key, layer, answer) in [
    (BornoLayout.national, "4", 2, "৳"), (.probhat, "r", 2, "₹"),
    (.probhat, ".", 2, "\u{09BC}"), (.probhat, "4", 2, "৷"),
] {
    check(BornoGuideData.fixedKeys(for: layout, layer: layer).flatMap({ $0 })
        .first(where: { $0.key == key })?.output == answer, "documented pinned XKB mappings")
}

// Exercise the same controls used by the real companion; no preferences or
// native input source is touched while doing so.
let window = BornoGuideWindows.standalone()
let guide = window.contentView as! BornoGuideView
check(guide.testPage == .overview, "standalone opens the Overview")
check(!window.isVisible, "creating a test window does not show it")
check(window.contentMinSize == BornoGuideView.minimumSize &&
      window.styleMask.contains(.resizable), "window has a supported compact size")
guide.testStarter()
check(guide.testPage == .layouts && guide.testLayout == .borno &&
      guide.testResult == "আমি বাংলা", "Try a sample uses Borno in the Layouts page")
guard let word = guide.testTiles.first else { fatalError("phonetic samples") }
word.performClick(nil)
check(guide.testResult == "আমি", "an example routes through the native guide action")
guide.testNavigate(.setup)
check(guide.testSetupVisible, "the Set Up segment shows the steps")
guide.testNavigate(.layouts)
check(guide.testResult == "আমি", "changing pages preserves practice")
guide.testClear()
check(guide.testResult == "Your Bangla preview appears here", "Clear resets the practice field")
guide.testSetup()
check(guide.testSetupVisible, "standalone CTA also routes to setup")
guide.showLayout(.probhat)
check(guide.testPage == .layouts && guide.testLayout == .probhat &&
      !guide.testPracticeInputVisible && guide.testTiles.count == 47,
      "the input-menu route opens its current layout without a Roman field for fixed maps")
guide.testNavigate(.overview)
guide.testStarter()
check(guide.testResult == "আমি বাংলা" && guide.testPracticeInputVisible,
      "the starter remains independent of the preceding layout")
let menuView = BornoGuideView(layout: .khiproClassic)
check(menuView.testPage == .layouts && menuView.testResult == "আমি বাংলা",
      "opening the reference directly starts on the requested layout")

func assertContentFits(_ page: NSView, _ name: String) {
    for item in page.subviews where !item.isHidden {
        check(page.bounds.insetBy(dx: -1, dy: -1).contains(item.frame),
              "\(name) content stays within the supported window")
        assertContentFits(item, name)
    }
}

// The readout uses the app Bengali face without changing content, English,
// emoji or a dotted-vowel keycap's enclosing grapheme.
func fontName(in text: NSAttributedString, at token: String) -> String? {
    let range = (text.string as NSString).range(of: token)
    guard range.location != NSNotFound else { return nil }
    return (text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)?.fontName
}
check(fontName(in: guide.testSampleRuns, at: "আমি") ==
      BornoTypography.bengali(size: 24, emphasis: true).fontName, "overview uses the emphasized Bengali face")
let bundledFontMode = ProcessInfo.processInfo.environment["BORNO_TEST_FONT_DIRECTORY"] != nil
if bundledFontMode {
    check(fontName(in: guide.testSampleRuns, at: "আমি") == "Bornomala-Bold",
          "the packaged Guide uses the original Bornomala Bold face")
}
guide.testSelect(.latin)
guide.testPractice("ASCII ক্ষ্ম 🧪")
let mixed = guide.testResultRuns
check(mixed.string == "ASCII ক্ষ্ম 🧪", "attributing mixed preview text does not change Unicode")
check(fontName(in: mixed, at: "ক্ষ্ম") == BornoTypography.bengali(size: 23).fontName,
      "mixed preview applies the Bengali face to an entire conjunct")
if bundledFontMode {
    check(fontName(in: mixed, at: "ক্ষ্ম") == "Bornomala-Regular",
          "the packaged Guide uses the original Bornomala Regular face")
}
let native = NSFont.systemFont(ofSize: 23, weight: .medium).fontName
check(fontName(in: mixed, at: "ASCII") == native && fontName(in: mixed, at: "🧪") == native,
      "Latin and emoji use ordinary native fallback")
guide.testSelect(.national)
guard let sign = guide.testTileGlyphs.first(where: { $0.string.contains("◌া") })
    else { fatalError("National contains a key with a dotted-circle vowel") }
check(fontName(in: sign, at: "◌া") == BornoTypography.bengali(size: 18).fontName,
      "dotted marks get the Bengali face without changing their text")
guide.testStarter()

window.setContentSize(BornoGuideView.minimumSize)
for page in BornoGuideView.Page.allCases {
    guide.testNavigate(page)
    guide.layoutSubtreeIfNeeded()
    assertContentFits(guide.testVisiblePage, page.title)
}

let labels = [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)]
if let path = ProcessInfo.processInfo.environment["BORNO_GUIDE_PREVIEW_DIRECTORY"] {
    let directory = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for (theme, name) in labels {
        let appearance = NSAppearance(named: name)!
        for (page, layout, level, compact) in [
            ("overview", BornoLayout.borno, 0, false), ("phonetic", .borno, 0, false),
            ("national", .national, 0, false), ("modifier", .probhat, 2, false),
            ("setup", .borno, 0, false), ("setup-compact", .borno, 0, true),
        ] {
            var picture: Data?
            appearance.performAsCurrentDrawingAppearance {
                let window = BornoGuideWindows.standalone()
                window.appearance = appearance
                let view = window.contentView as! BornoGuideView
                if compact { window.setContentSize(BornoGuideView.minimumSize) }
                if page.hasPrefix("setup") {
                    view.testSetup()
                    check(view.testSetupVisible, "setup tab surfaces manual onboarding")
                } else if page != "overview" {
                    view.testSelect(layout, level: level)
                }
                view.layoutSubtreeIfNeeded()
                let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: bitmap)
                picture = bitmap.representation(using: .png, properties: [:])
            }
            guard let picture else { fatalError("guide screenshot") }
            try picture.write(to: directory.appendingPathComponent("guide-\(page)-\(theme).png"))
        }
    }
}

print("PASS Borno Guide: \(checks) assertions, entry actions, compact layout, and exact Rust key outputs")
