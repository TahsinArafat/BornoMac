import AppKit

/// The AppKit reference is shared by the normal companion window and the
/// input menu. The guide only edits its own in-memory practice result.
final class BornoGuideView: NSView, NSTextFieldDelegate {
    static let size = NSSize(width: 792, height: 592)

    private var selected: BornoLayout
    private var level = 0
    private var page = 0
    private var fixedPractice = ""
    private var keys: [String?] = []
    private var examples: [BornoGuideExample] = []
    private var explorerItems: [NSView] = []
    private let backdrop = NSBox()
    private let brand = NSTextField(labelWithString: "ব")
    private let heading = NSTextField(labelWithString: "Borno Layout Guide")
    private let subtitle = NSTextField(labelWithString: "Explore the keys, practice a word, or set up the keyboard.")
    private let navigation = NSSegmentedControl(labels: ["Layouts", "Set Up"], trackingMode: .selectOne,
                                                 target: nil, action: nil)
    private let profileTitle = NSTextField(labelWithString: "View layout")
    private let profiles = NSPopUpButton(frame: .zero, pullsDown: false)
    private let source = NSTextField(labelWithString: "")
    private let explanation = NSTextField(labelWithString: "")
    private let levels = NSSegmentedControl(labels: BornoGuideData.groups, trackingMode: .selectOne,
                                           target: nil, action: nil)
    private let explorer = NSView()
    private let practiceTitle = NSTextField(labelWithString: "Offline practice")
    private let practiceNote = NSTextField(labelWithString: "")
    private let practiceInput = NSTextField()
    private let result = NSTextField(labelWithString: "")
    private let clear = NSButton(title: "Clear", target: nil, action: nil)
    private let setup = NSView()

    override var isFlipped: Bool { true }

    init(layout: BornoLayout) {
        selected = layout
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        configure()
        showLayout()
    }

    required init?(coder: NSCoder) { nil }

    private func configure() {
        backdrop.boxType = .custom
        backdrop.borderWidth = 0
        backdrop.fillColor = .windowBackgroundColor
        addSubview(backdrop)

        brand.font = .systemFont(ofSize: 35, weight: .semibold)
        brand.alignment = .center
        brand.textColor = .controlAccentColor
        brand.setAccessibilityLabel("Borno")
        heading.font = .systemFont(ofSize: 27, weight: .semibold)
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        navigation.target = self
        navigation.action = #selector(selectPage(_:))
        navigation.setAccessibilityLabel("Guide sections")
        navigation.selectedSegment = 0

        profileTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        profiles.addItems(withTitles: BornoLayout.allCases.map(\.title))
        profiles.selectItem(at: BornoLayout.allCases.firstIndex(of: selected) ?? 0)
        profiles.target = self
        profiles.action = #selector(selectProfile(_:))
        profiles.setAccessibilityLabel("Layout to view")
        profiles.setAccessibilityHelp("Changes this guide and practice only, not the active keyboard.")
        source.font = .systemFont(ofSize: 12, weight: .medium)
        source.textColor = .secondaryLabelColor
        explanation.font = .systemFont(ofSize: 12)
        explanation.textColor = .secondaryLabelColor
        levels.target = self
        levels.action = #selector(selectLevel(_:))

        practiceTitle.font = .systemFont(ofSize: 16, weight: .semibold)
        practiceNote.font = .systemFont(ofSize: 12)
        practiceNote.textColor = .secondaryLabelColor
        practiceInput.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
        practiceInput.placeholderString = "Type Roman keys here"
        practiceInput.delegate = self
        practiceInput.setAccessibilityLabel("Practice input")
        practiceInput.setAccessibilityHelp("Text stays here. Nothing is sent or saved.")
        result.font = .systemFont(ofSize: 25, weight: .medium)
        result.maximumNumberOfLines = 1
        result.lineBreakMode = .byTruncatingTail
        result.setAccessibilityLabel("Practice result")
        clear.target = self
        clear.action = #selector(clearPractice(_:))
        clear.bezelStyle = .rounded

        explorerItems = [profileTitle, profiles, source, explanation, levels,
                         explorer, practiceTitle, practiceNote, practiceInput, result, clear]
        for view in [brand, heading, subtitle, navigation] + explorerItems + [setup] { addSubview(view) }
        buildSetup()
        navigation.nextKeyView = profiles
        profiles.nextKeyView = levels
        levels.nextKeyView = practiceInput
        practiceInput.nextKeyView = clear
        clear.nextKeyView = navigation
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        backdrop.frame = bounds
        brand.frame = NSRect(x: 20, y: 14, width: 48, height: 57)
        heading.frame = NSRect(x: 78, y: 19, width: w - 320, height: 36)
        subtitle.frame = NSRect(x: 80, y: 61, width: w - 170, height: 19)
        navigation.frame = NSRect(x: w - 218, y: 27, width: 189, height: 28)
        profileTitle.frame = NSRect(x: 25, y: 103, width: 89, height: 23)
        profiles.frame = NSRect(x: 113, y: 99, width: 284, height: 30)
        source.frame = NSRect(x: 25, y: 143, width: w - 50, height: 20)
        explanation.frame = NSRect(x: 25, y: 169, width: w - 50, height: 20)
        levels.frame = NSRect(x: 25, y: 203, width: selected.isFixed ? 449 : 348, height: 26)
        explorer.frame = NSRect(x: 24, y: selected == .latin ? 199 : 239, width: w - 48, height: 184)
        practiceTitle.frame = NSRect(x: 25, y: 427, width: w - 50, height: 24)
        practiceNote.frame = NSRect(x: 25, y: 456, width: w - 77, height: 22)
        clear.frame = NSRect(x: w - 95, y: 485, width: 67, height: 28)
        practiceInput.frame = NSRect(x: 25, y: 485, width: w - 136, height: 27)
        result.frame = NSRect(x: 25, y: selected.isFixed ? 483 : 528,
                              width: w - (selected.isFixed ? 129 : 51), height: 45)
        setup.frame = NSRect(x: 25, y: 100, width: w - 50, height: bounds.height - 116)
        placeTiles()
    }

    private func showLayout() {
        source.stringValue = BornoGuideData.source(for: selected)
        explanation.stringValue = selected.isFixed
            ? "Physical US-ANSI positions. A dash means macOS handles the key."
            : (selected == .latin ? "Borno does not change host text in this mode."
                : "Phonetic sequences depend on their neighbors. Click a sample or type your own.")
        practiceNote.stringValue = selected.isFixed
            ? "Click keycaps to try the selected layer. This does not change your keyboard."
            : "Use ABC to enter Roman keys. This does not test the installed input source."
        let titles = selected.isFixed ? BornoGuideData.layers : BornoGuideData.groups
        for (i, title) in titles.enumerated() { levels.setLabel(title, forSegment: i) }
        levels.setAccessibilityLabel(selected.isFixed ? "Key modifier layer" : "Phonetic example category")
        levels.selectedSegment = level
        fixedPractice = ""
        practiceInput.stringValue = BornoGuideData.initialPractice(for: selected)
        updateResult()
        visibility()
        rebuildTiles()
    }

    private func visibility() {
        for view in explorerItems { view.isHidden = page == 1 }
        levels.isHidden = page == 1 || selected == .latin
        practiceInput.isHidden = page == 1 || selected.isFixed
        setup.isHidden = page == 0
    }

    private func buildSetup() {
        let card = NSBox(frame: NSRect(x: 0, y: 0, width: Self.size.width - 50, height: 434))
        card.boxType = .custom
        card.titlePosition = .noTitle
        card.borderWidth = 0
        card.cornerRadius = 12
        card.fillColor = .controlBackgroundColor
        let inner = NSView(frame: card.bounds)
        card.contentView = inner
        setup.addSubview(card)
        func line(_ text: String, size: CGFloat, bold: Bool, y: CGFloat, h: CGFloat = 25) {
            let view = NSTextField(wrappingLabelWithString: text)
            view.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            if !bold { view.textColor = .secondaryLabelColor }
            view.frame = NSRect(x: 20, y: y, width: 680, height: h)
            inner.addSubview(view)
        }
        line("Set up the Borno input source", size: 22, bold: true, y: 361, h: 35)
        line("This guide is a local reference. It doesn’t install or enable input sources.",
             size: 13, bold: false, y: 330, h: 22)
        line("1. Copy the keyboard", size: 16, bold: true, y: 284)
        line("Put Borno.app in your user’s ~/Library/Input Methods/ folder. Updating? Switch to ABC first and move the old copy to a backup folder.",
             size: 14, bold: false, y: 237, h: 41)
        line("2. Add Borno in System Settings", size: 16, bold: true, y: 192)
        line("Go to Keyboard → Text Input → Edit → + → Bengali → Borno. If it isn’t listed, save your work, sign out and back in, then retry.",
             size: 14, bold: false, y: 145, h: 43)
        line("3. Select Borno and try a word", size: 16, bold: true, y: 100)
        line("Use the macOS input menu to select Borno. In a blank TextEdit document, try ami. Reopen the input menu to change typing layout or preferences.",
             size: 14, bold: false, y: 49, h: 44)
    }

    private func tile(key: String, output: String, hint: String, size: CGFloat, tag: Int,
                      action: Selector, enabled: Bool = true) -> NSButton {
        let button = NSButton(title: "", target: self, action: action)
        button.tag = tag
        button.bezelStyle = .regularSquare
        button.isEnabled = enabled
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let label = NSMutableAttributedString(string: key + "\n",
            attributes: [.font: NSFont.monospacedSystemFont(ofSize: size < 20 ? 10 : 13, weight: .semibold),
                         .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style])
        label.append(NSAttributedString(string: output,
            attributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium),
                         .foregroundColor: NSColor.labelColor, .paragraphStyle: style]))
        button.attributedTitle = label
        button.cell?.wraps = true
        button.setAccessibilityLabel(key + ", " + hint)
        button.toolTip = hint
        return button
    }

    private func rebuildTiles() {
        explorer.subviews.forEach { $0.removeFromSuperview() }
        keys = []
        examples = []
        if selected.isFixed {
            let mapped = BornoGuideData.fixedKeys(for: selected, layer: level).flatMap { $0 }
            keys = mapped.map(\.output)
            for (i, cell) in mapped.enumerated() {
                let glyph = BornoGuideData.display(cell.output)
                let size: CGFloat = glyph == "ZWNJ" || glyph == "ZWJ" ? 13 : 18
                explorer.addSubview(tile(key: cell.key.uppercased(), output: glyph,
                    hint: BornoGuideData.spoken(cell.output), size: size, tag: i,
                    action: #selector(tryKey(_:)), enabled: cell.output != nil))
            }
        } else {
            examples = BornoGuideData.examples(for: selected, group: level)
            for (i, example) in examples.enumerated() {
                let value = BornoGuideData.practice(example.keys, layout: selected)
                explorer.addSubview(tile(key: example.keys, output: value,
                    hint: "\(value). \(example.hint).", size: 24, tag: i, action: #selector(tryExample(_:))))
            }
        }
        needsLayout = true
    }

    private func placeTiles() {
        let cells = explorer.subviews
        if selected.isFixed {
            let widths = BornoGuideData.ansiRows.map(\.count)
            let step = min(53.0, explorer.bounds.width / 13.0)
            var index = 0
            for (row, count) in widths.enumerated() {
                let x = (explorer.bounds.width - CGFloat(count) * step) / 2
                for column in 0..<count where cells.indices.contains(index) {
                    cells[index].frame = NSRect(x: x + CGFloat(column) * step, y: 136 - CGFloat(row) * 44,
                                                width: step - 5, height: 42)
                    index += 1
                }
            }
        } else {
            let gap: CGFloat = 9
            let width = (explorer.bounds.width - gap * 3) / 4
            for (i, view) in cells.enumerated() {
                view.frame = NSRect(x: CGFloat(i % 4) * (width + gap), y: 95 - CGFloat(i / 4) * 88,
                                    width: width, height: 74)
            }
        }
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        guard (obj.object as AnyObject?) === practiceInput,
              let editor = practiceInput.currentEditor() as? NSTextView else { return }
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
    }

    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as AnyObject?) === practiceInput, !selected.isFixed else { return }
        updateResult()
    }

    private func updateResult() {
        let value = selected.isFixed ? fixedPractice
            : BornoGuideData.practice(practiceInput.stringValue, layout: selected)
        result.stringValue = value.isEmpty ? "Your preview appears here" : value
        result.textColor = value.isEmpty ? .placeholderTextColor : .labelColor
        result.setAccessibilityValue(value.isEmpty ? "No practice text" : value)
    }

    @objc private func selectPage(_ sender: NSSegmentedControl) {
        page = sender.selectedSegment
        visibility()
    }

    @objc private func selectProfile(_ sender: NSPopUpButton) {
        guard BornoLayout.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        selected = BornoLayout.allCases[sender.indexOfSelectedItem]
        level = 0
        showLayout()
    }

    @objc private func selectLevel(_ sender: NSSegmentedControl) {
        guard (0..<4).contains(sender.selectedSegment) else { return }
        level = sender.selectedSegment
        rebuildTiles()
    }

    @objc private func tryExample(_ sender: NSButton) {
        guard examples.indices.contains(sender.tag) else { return }
        practiceInput.stringValue = examples[sender.tag].keys
        updateResult()
    }

    @objc private func tryKey(_ sender: NSButton) {
        guard keys.indices.contains(sender.tag), let value = keys[sender.tag],
              fixedPractice.utf8.count + value.utf8.count <= 512 else { return }
        fixedPractice += value
        updateResult()
    }

    @objc private func clearPractice(_ sender: Any?) {
        fixedPractice = ""
        practiceInput.stringValue = ""
        updateResult()
    }

    #if BORNO_GUIDE_TEST
    var testResult: String { result.stringValue }
    var testTiles: [NSButton] { explorer.subviews.compactMap { $0 as? NSButton } }
    var testSetupVisible: Bool { !setup.isHidden }
    func testSelect(_ layout: BornoLayout, level selectedLevel: Int = 0) {
        profiles.selectItem(at: BornoLayout.allCases.firstIndex(of: layout)!)
        selectProfile(profiles)
        levels.selectedSegment = selectedLevel
        selectLevel(levels)
        layoutSubtreeIfNeeded()
    }
    func testSetup() {
        navigation.selectedSegment = 1
        selectPage(navigation)
    }
    #endif
}
