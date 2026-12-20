import AppKit
import Carbon

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ hint: String) {
    checks += 1
    if !condition() { fatalError(hint) }
}

let rightOption = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x40)
let leftOption = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x20)
let physicalModifiers: [NSEvent.ModifierFlags] = [[], .shift, rightOption, [.shift, rightOption]]
let keyCodes = Dictionary(uniqueKeysWithValues: BornoPhysicalKey.ansiByKeyCode.map { ($0.value, $0.key) })

func sendKey(_ window: NSWindow, _ code: UInt16, flags: NSEvent.ModifierFlags = [],
             text: String = "§", repeatKey: Bool = false) {
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                characters: text, charactersIgnoringModifiers: text,
                                isARepeat: repeatKey, keyCode: code)!
    window.sendEvent(event)
}

func typePhysical(_ window: NSWindow, _ keys: String) {
    for key in keys.utf8 {
        let shift = (65...90).contains(key)
        guard let code = keyCodes[shift ? key + 32 : key] else { fatalError("bad fixture key") }
        sendKey(window, code, flags: shift ? .shift : [])
    }
}

func focusFixed(_ window: NSWindow, _ view: BornoGuideView) {
    check(window.makeFirstResponder(view.testFixedEditor) && window.firstResponder === view.testFixedEditor,
          "the Guide's fixed practice is a native focusable text editor")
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
        guide.testClear()
        focusFixed(window, guide)
        for cell in rows.flatMap({ $0 }) {
            let key = cell.key.utf8.first!
            sendKey(window, keyCodes[key]!, flags: physicalModifiers[level])
        }
        check(guide.testResult == expected,
              "NSWindow key events insert all exact native key outputs and ignore unmapped keys")
        check(!window.isVisible, "test does not show or activate a user window")
    }
}

do {
    let window = BornoGuideWindows.standalone()
    let guide = window.contentView as! BornoGuideView
    let layout = BornoLayout.nationalVowels
    func clickPhysical(_ char: String, layer: Int = 0) {
        guide.testSelect(layout, level: layer)
        let index = BornoGuideData.ansiRows.joined().firstIndex(of: Character(char))!
        let keys = BornoGuideData.ansiRows.joined()
        guide.testTiles[keys.distance(from: keys.startIndex, to: index)].performClick(nil)
    }
    let samples: [(String, String)] = [("gh", "আ"), ("gd", "ই"), ("gD", "ঈ"), ("gs", "উ"),
                                       ("gS", "ঊ"), ("ga", "ঋ"), ("gc", "এ"), ("gC", "ঐ"), ("gx", "ও")]
    for (sample, output) in samples {
        guide.testSelect(layout)
        guide.testClear()
        focusFixed(window, guide)
        typePhysical(window, "g")
        check(guide.testResult == "্" && guide.testFixedEditor.hasMarkedText(),
              "a physical g in Guide is a bounded, owned AppKit mark")
        typePhysical(window, String(sample.last!))
        check(guide.testResult == output && !guide.testFixedEditor.hasMarkedText(),
              "actual Guide keyboard events match native shortcut conversion")
        guide.testClear()
        clickPhysical("g")
        let second = String(sample.last!)
        clickPhysical(second.lowercased(), layer: second == second.uppercased() ? 1 : 0)
        check(guide.testResult == output && !guide.testFixedEditor.hasMarkedText(),
              "actual Guide keycaps use the same reducer, including Shift sequences")
    }
    guide.testSelect(layout)
    guide.testClear()
    typePhysical(window, "g")
    clickPhysical("h")
    check(guide.testResult == "আ", "one sequence can mix physical g with a clicked Guide key")
    guide.testClear()
    typePhysical(window, "g")
    check(window.makeFirstResponder(guide.testModifierControl), "exercise real responder change to layer control")
    clickPhysical("d", layer: 1)
    check(guide.testResult == "ঈ", "moving focus to the same Guide’s modifier control keeps the owned prefix")
    guide.testClear()
    typePhysical(window, "gX")
    check(guide.testResult == "্ৌ", "unlisted g + Shift-X stays literal")
    guide.testClear()
    typePhysical(window, "jgk")
    check(guide.testResult == "ক্ত", "Guide preserves the ordinary conjunct")
    guide.testClear()
    typePhysical(window, "g")
    sendKey(window, UInt16(kVK_Delete), text: "\u{7f}")
    check(guide.testResult.isEmpty && !guide.testFixedEditor.hasMarkedText(), "Backspace cancels pending g")
    typePhysical(window, "g")
    sendKey(window, UInt16(kVK_Escape), text: "\u{1b}")
    check(guide.testResult.isEmpty && window.firstResponder === guide.testFixedEditor,
          "the first Escape cancels without leaving practice")
    typePhysical(window, "g")
    sendKey(window, UInt16(kVK_Space), text: " ")
    typePhysical(window, "h")
    check(guide.testResult == "্ া", "space flushes g and survives once in the practice field")
    guide.testClear()
    typePhysical(window, "g")
    guide.testNavigate(.setup)
    guide.testNavigate(.layouts)
    focusFixed(window, guide)
    typePhysical(window, "h")
    check(guide.testResult == "্া", "leaving the page finalizes g only in the old practice field")
    guide.testClear()
    typePhysical(window, "g")
    guide.testClear()
    typePhysical(window, "h")
    check(guide.testResult == "া", "Clear revokes the prefix as well as text")
    guide.testClear()
    typePhysical(window, "g")
    guide.testSelect(.national)
    focusFixed(window, guide)
    typePhysical(window, "gh")
    check(guide.testResult == "্া", "switching practice mode clears pending input and leaves exact XKB unchanged")
    for layer in 0..<4 {
        let expected = BornoGuideData.fixedKeys(for: .national, layer: layer).flatMap { $0 }.map(\.output)
        let actual = BornoGuideData.fixedKeys(for: .nationalVowels, layer: layer).flatMap { $0 }.map(\.output)
        check(actual == expected && actual.count == 47, "stateful mode's keycap map stays the pure XKB projection")
    }
    check(!window.isVisible, "National shortcut practice verification does not open a user window")
}

for (layout, key, layer, answer) in [
    (BornoLayout.national, "4", 2, "৳"), (.probhat, "r", 2, "₹"),
    (.probhat, ".", 2, "\u{09BC}"), (.probhat, "4", 2, "৷"),
] {
    check(BornoGuideData.fixedKeys(for: layout, layer: layer).flatMap({ $0 })
        .first(where: { $0.key == key })?.output == answer, "documented pinned XKB mappings")
}

for (layout, sample) in [(BornoLayout.national, "fhQVh"), (.probhat, "baLla")] {
    let window = BornoGuideWindows.standalone()
    let guide = window.contentView as! BornoGuideView
    guide.testSelect(layout, level: 3) // the keycap tab must not control physical input
    focusFixed(window, guide)
    check(guide.testModifierControl.nextKeyView === guide.testFixedEditor,
          "Tab can reach fixed practice before cycling through all keycaps")
    check(guide.testFixedEditor.accessibilityLabel()?.contains(layout.title) == true,
          "the practice field exposes its layout to accessibility")
    typePhysical(window, sample)
    check(guide.testResult == "বাংলা", "documented physical sequence types বাংলা regardless of keycap tab")
    sendKey(window, UInt16(kVK_Space), text: " ")
    sendKey(window, keyCodes[52]!, flags: rightOption)
    check(guide.testResult == "বাংলা " + (layout == .national ? "৳" : "৷"),
          "right Option physical number uses pinned layer two")
    sendKey(window, keyCodes[52]!, flags: [.shift, rightOption])
    check(guide.testResult.hasSuffix("৲"), "Shift + Right Option reaches pinned layer three")
    sendKey(window, keyCodes[52]!, flags: leftOption)
    sendKey(window, keyCodes[52]!, flags: .option)
    check(guide.testResult == "বাংলা " + (layout == .national ? "৳" : "৷") + "৲",
          "generic or Left Option is not remapped as Right Option")
    sendKey(window, UInt16(kVK_Delete), text: "\u{7f}")
    check(!guide.testResult.hasSuffix("৲"), "native backspace removes the previous character")
    let focused = guide.testResult
    sendKey(window, UInt16(kVK_Escape), text: "\u{1b}")
    check(window.firstResponder !== guide.testFixedEditor && guide.testResult == focused,
          "Escape leaves the practice field without deleting the draft")
    focusFixed(window, guide)
    guide.testFixedEditor.selectAll(nil)
    typePhysical(window, layout == .national ? "f" : "b")
    check(guide.testResult == "ব", "native selection is replaced at the editor caret")
    sendKey(window, keyCodes[layout == .national ? 106 : 107]!, repeatKey: true)
    check(guide.testResult == "বক", "a repeating physical key is still a single position per event")
    guide.testClear()
    check(guide.testResult.isEmpty && window.firstResponder === guide.testFixedEditor,
          "Clear restores focus without leaving stale text")
    check(guide.testFixedEditor.performValidatedReplacement(in: .init(location: 0, length: 0),
        with: NSAttributedString(string: String(repeating: "ব", count: 170))),
          "fixed practice can hold its bounded local text")
    typePhysical(window, layout == .national ? "f" : "b")
    check(guide.testResult.utf8.count == 510, "fixed practice does not exceed the existing byte cap")
    guide.testSelect(layout == .national ? .probhat : .national)
    check(guide.testResult.isEmpty, "changing fixed layouts resets previously mapped text")
    guide.testSelect(.borno)
    check(guide.testResult == "আমি বাংলা" && window.firstResponder !== guide.testFixedEditor,
          "switching to phonetics keeps its original practice behavior and leaves fixed focus")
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
      !guide.testPracticeInputVisible && guide.testFixedPracticeVisible && guide.testTiles.count == 47,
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
focusFixed(window, guide)
typePhysical(window, "fhQVh")
check(fontName(in: guide.testResultRuns, at: "বাংলা") == BornoTypography.bengali(size: 22).fontName,
      "the native physical editor displays practice in the bundled Bengali face")
if bundledFontMode {
    check(fontName(in: guide.testResultRuns, at: "বাংলা") == "Bornomala-Regular",
          "actual fixed practice uses Bornomala, not the system Bengali fallback")
}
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
            ("national-vowels", .nationalVowels, 0, true),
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
                   if layout.isFixed {
                       focusFixed(window, view)
                       if layout == .nationalVowels {
                           for (i, input) in ["gh", "gd", "gD"].enumerated() {
                               if i > 0 { sendKey(window, UInt16(kVK_Space), text: " ") }
                               typePhysical(window, input)
                           }
                           check(view.testResult == "আ ই ঈ", "shortcut screenshot reflects real physical practice")
                           view.layoutSubtreeIfNeeded()
                           assertContentFits(view.testVisiblePage, "National vowel shortcuts")
                       } else {
                           typePhysical(window, layout == .national ? "fhQVh" : "baLla")
                           if level == 2 {
                               sendKey(window, UInt16(kVK_Space), text: " ")
                               sendKey(window, UInt16(kVK_ANSI_R), flags: rightOption)
                           }
                           check(view.testResult.hasPrefix("বাংলা"), "fixed-layout screenshot includes real physical practice")
                       }
                   }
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
