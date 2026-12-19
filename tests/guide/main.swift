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

let labels = [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)]
if let path = ProcessInfo.processInfo.environment["BORNO_GUIDE_PREVIEW_DIRECTORY"] {
    let directory = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for (theme, name) in labels {
        let appearance = NSAppearance(named: name)!
        for (page, layout, level) in [("phonetic", BornoLayout.borno, 0),
                                      ("national", .national, 0),
                                      ("modifier", .probhat, 2),
                                      ("setup", .borno, 0)] {
            var picture: Data?
            appearance.performAsCurrentDrawingAppearance {
                let window = BornoGuideWindows.standalone()
                window.appearance = appearance
                let view = window.contentView as! BornoGuideView
                view.testSelect(layout, level: level)
                if page == "setup" {
                    view.testSetup()
                    check(view.testSetupVisible, "setup tab surfaces manual onboarding")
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

print("PASS Borno Guide: \(checks) assertions, exact Rust key outputs and all four modifier layers")
