import AppKit
import BornoFFI
import Carbon

private final class GuidePage: NSView {
    override var isFlipped: Bool { true }
}

private final class GuideCard: NSView {
    let accent: Bool

    init(accent: Bool = false) {
        self.accent = accent
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                      xRadius: 12, yRadius: 12)
        (accent ? NSColor.controlAccentColor.withAlphaComponent(0.10) : .controlBackgroundColor).setFill()
        background.fill()
        NSColor.separatorColor.withAlphaComponent(0.72).setStroke()
        background.stroke()
    }
}

/// Use separate lines so tall Bengali vowel marks cannot collide with the
/// Roman key. The labels are decorative; the native button receives clicks,
/// keyboard focus and the accessible label.
private final class GuideTile: NSButton {
    private final class Caption: NSTextField {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private let key = Caption(labelWithString: "")
    private let output = Caption(labelWithString: "")
    private let compact: Bool

    init(key text: String, glyph: NSAttributedString, compact: Bool) {
        self.compact = compact
        super.init(frame: .zero)
        title = ""
        bezelStyle = .regularSquare
        key.stringValue = text
        key.font = .monospacedSystemFont(ofSize: compact ? 10 : 13, weight: .semibold)
        key.textColor = .secondaryLabelColor
        output.attributedStringValue = glyph
        for caption in [key, output] {
            caption.alignment = .center
            caption.maximumNumberOfLines = 1
            caption.lineBreakMode = .byTruncatingTail
            caption.setAccessibilityElement(false)
            addSubview(caption)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let contentWidth = max(0, bounds.width - 8)
        func line(_ top: CGFloat, _ height: CGFloat) -> NSRect {
            NSRect(x: 4, y: isFlipped ? top : bounds.height - top - height, width: contentWidth, height: height)
        }
        key.frame = compact ? line(4, 13) : line(11, 18)
        output.frame = compact ? line(16, 24) : line(30, 36)
    }

    #if BORNO_GUIDE_TEST
    var testGlyph: NSAttributedString { output.attributedStringValue }
    #endif
}

/// A private preview editor, not an input method. It receives only events
/// AppKit dispatches while this view is focused in the Guide window.
private final class GuideFixedPracticeEditor: NSTextView {
    private var bridge: BornoBridge?
    // This private editor can inspect only its own synthetic practice text.
    // It never replaces a different mark or a user's new selection.
    private var prefixRange: NSRange?
    private var prefixHandoff = false
    private var applyingGuideEdit = false
    private static let byteLimit = 512

    func configure(layout: BornoLayout) {
        bridge = layout.isFixed ? BornoBridge(layout: layout) : nil
        setAccessibilityLabel("\(layout.title) practice input")
        clearPractice()
    }

    func clearPractice() {
        resetPrefix()
        string = ""
        setSelectedRange(NSRange(location: 0, length: 0))
        breakUndoCoalescing()
        undoManager?.removeAllActions(withTarget: self)
        needsDisplay = true
    }

    @discardableResult
    func insertPractice(_ value: String) -> Bool {
        let range = selectedRange()
        let length = (string as NSString).length
        guard range.location <= length, range.length <= length - range.location else { return false }
        let styled = BornoGuideView.bengaliDisplay(value, size: 22, weight: .regular, color: .labelColor)
        guard performValidatedReplacement(in: range, with: styled) else { return false }
        let end = range.location + value.utf16.count
        setSelectedRange(NSRange(location: end, length: 0))
        scrollRangeToVisible(selectedRange())
        return true
    }

    private func fitsPractice(_ value: String, in range: NSRange) -> Bool {
        let current = string as NSString
        return range.location <= current.length && range.length <= current.length - range.location
            && value.utf8.prefix(Self.byteLimit + 1).count <= Self.byteLimit
            && current.replacingCharacters(in: range, with: value).utf8.count <= Self.byteLimit
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if let replacementString, !fitsPractice(replacementString, in: affectedCharRange) { return false }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    private func containsPrefix(_ range: NSRange) -> Bool {
        let current = string as NSString
        return range.length == 1 && range.location < current.length
            && current.substring(with: range) == "্"
    }

    private func belongsToPrefix(_ range: NSRange) -> Bool {
        containsPrefix(range) && (hasMarkedText() ? markedRange() == range : prefixHandoff)
    }

    private func resetPrefix() {
        let old = prefixRange
        prefixRange = nil
        prefixHandoff = false
        _ = bridge?.step(.reset)
        if let old, hasMarkedText(), markedRange() == old, containsPrefix(old) { unmarkText() }
    }

    @discardableResult
    private func apply(_ key: BornoKey) -> Bool {
        if let prefixRange {
            let selected = selectedRange()
            guard belongsToPrefix(prefixRange), selected.location >= prefixRange.location,
                  selected.location <= NSMaxRange(prefixRange),
                  selected.length <= NSMaxRange(prefixRange) - selected.location else {
                // Close the old context; preserve its text and do not
                // replace the new selection with any stale combined result.
                resetPrefix()
                return apply(key)
            }
        }
        if prefixRange == nil && hasMarkedText() { return false }
        guard let bridge, let edit = bridge.step(key) else { resetPrefix(); return false }
        applyingGuideEdit = true
        defer { applyingGuideEdit = false }
        switch edit.operation {
        case BORNO_EDIT_MARK:
            let where_ = selectedRange()
            guard edit.pending, edit.text == "্", fitsPractice(edit.text, in: where_) else {
                resetPrefix()
                return false
            }
            let length = edit.text.utf16.count
            let styled = BornoGuideView.bengaliDisplay(edit.text, size: 22, weight: .regular, color: .labelColor)
            setMarkedText(styled, selectedRange: NSRange(location: length, length: 0), replacementRange: where_)
            let owned = NSRange(location: where_.location, length: length)
            guard hasMarkedText(), markedRange() == owned, containsPrefix(owned) else {
                // There was no prior foreign mark on entry. Retire any mark
                // this call created before enabling future Guide typing.
                if hasMarkedText() { unmarkText() }
                resetPrefix()
                return false
            }
            prefixRange = owned
            prefixHandoff = false
            scrollRangeToVisible(selectedRange())
        case BORNO_EDIT_INSERT:
            if let prefixRange {
                guard fitsPractice(edit.text, in: prefixRange) else { resetPrefix(); return false }
                self.prefixRange = nil
                prefixHandoff = false
                let styled = BornoGuideView.bengaliDisplay(edit.text, size: 22, weight: .regular, color: .labelColor)
                insertText(styled, replacementRange: prefixRange)
                scrollRangeToVisible(selectedRange())
            } else {
                _ = insertPractice(edit.text)
            }
        case BORNO_EDIT_CLEAR_MARK:
            if let prefixRange {
                self.prefixRange = nil
                prefixHandoff = false
                if hasMarkedText() {
                    setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: prefixRange)
                } else {
                    _ = performValidatedReplacement(in: prefixRange, with: NSAttributedString(string: ""))
                }
            }
        case BORNO_EDIT_NONE: break
        default: resetPrefix(); return false
        }
        return edit.consumed
    }

    func practiceKey(_ key: UInt8, layer: UInt8) { _ = apply(.physical(key, layer)) }

    func finishPracticePrefix() {
        if prefixRange != nil { _ = apply(.finalize) }
    }

    override func resignFirstResponder() -> Bool {
        // A modifier selector or keycap may take focus but still acts on
        // this one editor. If AppKit ends the mark as focus shifts, remember
        // its exact span only within the same Guide window and caret.
        let handling = applyingGuideEdit
        if let prefixRange, hasMarkedText(), markedRange() == prefixRange, containsPrefix(prefixRange) {
            prefixHandoff = true
            applyingGuideEdit = true
        }
        defer { applyingGuideEdit = handling }
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if window !== newWindow {
            finishPracticePrefix()
            if let old = window {
                NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: old)
            }
            if let newWindow {
                NotificationCenter.default.addObserver(self, selector: #selector(practiceWindowResigned(_:)),
                                                       name: NSWindow.didResignKeyNotification, object: newWindow)
            }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    @objc private func practiceWindowResigned(_ notification: Notification) { finishPracticePrefix() }

    override func mouseDown(with event: NSEvent) {
        finishPracticePrefix()
        super.mouseDown(with: event)
    }

    override func didChangeText() {
        if !applyingGuideEdit && prefixRange != nil { resetPrefix() }
        // Reapply one face per grapheme after edits so a joiner/vowel added
        // at a different keypress does not split an existing Bengali run.
        if let storage = textStorage, storage.length > 0 {
            let styled = BornoGuideView.bengaliDisplay(storage.string, size: 22, weight: .regular, color: .labelColor)
            storage.beginEditing()
            styled.enumerateAttributes(in: NSRange(location: 0, length: styled.length)) { attributes, range, _ in
                storage.setAttributes(attributes, range: range)
            }
            storage.endEditing()
        }
        super.didChangeText()
        needsDisplay = true
    }

    override func paste(_ sender: Any?) {
        finishPracticePrefix()
        pasteAsPlainText(sender)
    }

    override func keyDown(with event: NSEvent) {
        guard bridge != nil, window?.firstResponder === self else {
            super.keyDown(with: event)
            return
        }
        let flags = event.modifierFlags
        if !flags.intersection([.command, .control, .function]).isEmpty {
            // Do not take native shortcuts such as Copy, Undo, or Select All.
            finishPracticePrefix()
            super.keyDown(with: event)
            return
        }
        if let stroke = BornoPhysicalKey.stroke(for: event) {
            practiceKey(stroke.key, layer: stroke.layer)
            // An unmapped position has no practice output. Do not let the
            // currently selected OS input method re-interpret that key here.
            return
        }
        if prefixRange != nil && flags.intersection([.option, .shift]).isEmpty {
            if event.keyCode == UInt16(kVK_Delete), apply(.backspace) { return }
            if event.keyCode == UInt16(kVK_Escape), apply(.escape) { return }
        }
        finishPracticePrefix()
        switch Int(event.keyCode) {
        case kVK_Tab:
            if flags.contains(.shift) { window?.selectPreviousKeyView(self) }
            else { window?.selectNextKeyView(self) }
        case kVK_Escape:
            // Explicitly resign even when macOS full-keyboard navigation is
            // off and there is no preceding focusable control.
            window?.makeFirstResponder(nil)
        case kVK_Space where !flags.contains(.option):
            insertPractice(" ")
        case kVK_Return, kVK_ANSI_KeypadEnter:
            insertPractice("\n")
        case kVK_Delete, kVK_ForwardDelete, kVK_LeftArrow, kVK_RightArrow,
             kVK_UpArrow, kVK_DownArrow, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown:
            // The native editor implements grapheme deletion and selection.
            interpretKeyEvents([event])
        default:
            break
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        let point = NSPoint(x: textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0),
                            y: textContainerOrigin.y + 2)
        NSAttributedString(string: "Click here and type on your keyboard", attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.placeholderTextColor,
        ]).draw(at: point)
    }
}

/// One companion view, reused by the standalone app and the input menu.
/// Its layout selection and practice text belong only to this window.
final class BornoGuideView: NSView, NSTextFieldDelegate {
    enum Page: Int, CaseIterable {
        case overview, layouts, setup

        var title: String {
            switch self {
            case .overview: "Overview"
            case .layouts: "Layouts"
            case .setup: "Set Up"
            }
        }
    }

    static let size = NSSize(width: 860, height: 630)
    static let minimumSize = NSSize(width: 744, height: 584)

    private var selected: BornoLayout
    private var page: Page
    private var level = 0
    private var keys: [(position: UInt8, layer: UInt8)?] = []
    private var examples: [BornoGuideExample] = []
    private let backdrop = NSBox()
    private let brandBackground = GuideCard(accent: true)
    private let brand = NSTextField(labelWithString: "ব")
    private let heading = BornoGuideView.label("Borno Guide", 26, .semibold)
    private let subtitle = BornoGuideView.label("Bangla typing on macOS", 13, faint: true)
    private let navigation = NSSegmentedControl(labels: Page.allCases.map(\.title), trackingMode: .selectOne,
                                                 target: nil, action: nil)
    private let divider = NSBox()

    private let overview = GuidePage()
    private let introduction = GuideCard(accent: true)
    private let introKicker = BornoGuideView.label("START HERE", 10, .semibold)
    private let introTitle = BornoGuideView.label("Type Bangla on your Mac", 27, .semibold)
    private let introBody = BornoGuideView.label(
        "Try Borno in this window first. You don’t have to enable the keyboard to practice.",
        14, faint: true, wraps: true)
    private let sampleButton = NSButton(title: "Try a sample", target: nil, action: nil)
    private let setupButton = NSButton(title: "Set up Borno", target: nil, action: nil)
    private let sampleCard = GuideCard()
    private let sampleTitle = BornoGuideView.label("BORNO PHONETIC", 10, .semibold, faint: true)
    private let sampleKeys = BornoGuideView.label("ami bangla", 13, .medium)
    private let sampleResult = BornoGuideView.label("", 24, .semibold)
    private let layoutCard = GuideCard()
    private let layoutCardTitle = BornoGuideView.label("Find your layout", 16, .semibold)
    private let layoutCardBody = BornoGuideView.label(
        "Spell words with Borno, Avro, or Khipro. Or see the physical key positions for Jatiya and Probhat.",
        13, faint: true, wraps: true)
    private let layoutsButton = NSButton(title: "Browse layouts", target: nil, action: nil)
    private let suggestionCard = GuideCard()
    private let suggestionCardTitle = BornoGuideView.label("Keep what you type", 16, .semibold)
    private let suggestionCardBody = BornoGuideView.label(
        "In the installed keyboard, Space keeps your spelling. To use a suggestion, press Down, then Return.",
        13, faint: true, wraps: true)
    private let overviewFooter = BornoGuideView.label(
        "Practice stays in this window. It does not change your Mac’s input source.",
        12, faint: true, wraps: true)

    private let layouts = GuidePage()
    private let profileTitle = BornoGuideView.label("Preview layout", 13, .semibold)
    private let profiles = NSPopUpButton(frame: .zero, pullsDown: false)
    private let source = BornoGuideView.label("", 12, .medium, faint: true)
    private let explanation = BornoGuideView.label("", 12, faint: true)
    private let levels = NSSegmentedControl(labels: BornoGuideData.groups, trackingMode: .selectOne,
                                           target: nil, action: nil)
    private let explorer = NSView()
    private let practice = GuideCard()
    private let practiceTitle = BornoGuideView.label("Offline practice", 16, .semibold)
    private let practiceNote = BornoGuideView.label("", 12, faint: true)
    private let practiceInput = NSTextField()
    private let fixedEditor = GuideFixedPracticeEditor(frame: .zero)
    private let fixedScroll = NSScrollView()
    private let result = BornoGuideView.label("", 23, .medium)
    private let clear = NSButton(title: "Clear", target: nil, action: nil)

    private let setup = GuidePage()
    private let setupHeading = BornoGuideView.label("Set up the keyboard", 22, .semibold)
    private let setupNote = BornoGuideView.label(
        "This Guide is separate from Borno.app. It does not install, enable, or select an input source.",
        13, faint: true, wraps: true)
    private let setupSteps = [
        ("Install Borno",
         "Use the beta package or copy only Borno.app to ~/Library/Input Methods/. Keep the Guide outside that folder. If macOS blocks the unsigned beta, leave its protections on."),
        ("Enable Borno",
         "In System Settings → Keyboard, find Text Input, choose Edit → + → Bengali → Borno. If it isn’t listed, save your work, sign out and back in, then try again."),
        ("Select a layout and test",
         "Choose Borno from the macOS input menu, then reopen it and choose Typing layout. For Borno Phonetic, try ami in a blank TextEdit document.")
    ].enumerated().map { offset, step in
        SetupStep(number: offset + 1, title: step.0, description: step.1)
    }
    private let maintenance = GuideCard()
    private let maintenanceTitle = BornoGuideView.label("Uninstall Borno", 15, .semibold)
    private let maintenanceBody = BornoGuideView.label(
        "Switch to ABC, then remove Borno under Keyboard → Text Input → Edit. Quit the Guide, then move the installed Borno.app and, if wanted, Borno Guide.app to Trash. Keep your settings and backup. If Borno is still listed, save your work and sign out and back in.",
        12, faint: true, wraps: true)

    override var isFlipped: Bool { true }

    init(layout: BornoLayout, startAt: Page = .layouts) {
        selected = layout
        page = startAt
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        configure()
        showLayout()
        showPage(startAt)
    }

    required init?(coder: NSCoder) { nil }

    private static func label(_ value: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular,
                              faint: Bool = false, wraps: Bool = false) -> NSTextField {
        let text = wraps ? NSTextField(wrappingLabelWithString: value) : NSTextField(labelWithString: value)
        text.font = .systemFont(ofSize: size, weight: weight)
        text.textColor = faint ? .secondaryLabelColor : .labelColor
        if !wraps {
            text.maximumNumberOfLines = 1
            text.lineBreakMode = .byTruncatingTail
        }
        return text
    }

    /// Keep Roman key labels, symbols and emoji drawn with the host's normal
    /// fallback. Use the bundled face for Bengali graphemes, not the whole row.
    fileprivate static func bengaliDisplay(_ value: String, size: CGFloat, weight: NSFont.Weight,
                                      emphasis: Bool = false, color: NSColor,
                                      style: NSParagraphStyle? = nil) -> NSAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color
        ]
        if let style { attributes[.paragraphStyle] = style }
        let rendered = NSMutableAttributedString(string: value, attributes: attributes)
        var offset = 0
        var bengali: NSFont?
        for character in value {
            let length = String(character).utf16.count
            if character.unicodeScalars.contains(where: { (0x0980...0x09FF).contains($0.value) }) {
                if bengali == nil { bengali = BornoTypography.bengali(size: size, emphasis: emphasis) }
                if let bengali {
                    rendered.addAttribute(.font, value: bengali, range: NSRange(location: offset, length: length))
                }
            }
            offset += length
        }
        return rendered
    }

    private final class SetupStep: NSView {
        override var isFlipped: Bool { true }

        private let background = GuideCard()
        private let badge = GuideCard(accent: true)
        private let number: NSTextField
        private let title: NSTextField
        private let detail: NSTextField

        init(number: Int, title: String, description: String) {
            self.number = BornoGuideView.label(String(number), 12, .semibold)
            self.title = BornoGuideView.label(title, 15, .semibold)
            detail = BornoGuideView.label(description, 12, faint: true, wraps: true)
            super.init(frame: .zero)
            self.number.alignment = .center
            self.number.textColor = .controlAccentColor
            self.number.setAccessibilityLabel("Step \(number)")
            [background, badge, self.number, self.title, detail].forEach(addSubview)
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            background.frame = bounds
            badge.frame = NSRect(x: 15, y: 13, width: 27, height: 27)
            number.frame = NSRect(x: 15, y: 18, width: 27, height: 17)
            title.frame = NSRect(x: 54, y: 11, width: bounds.width - 70, height: 23)
            detail.frame = NSRect(x: 54, y: 37, width: bounds.width - 70, height: 35)
        }
    }

    private func configure() {
        backdrop.boxType = .custom
        backdrop.borderWidth = 0
        backdrop.fillColor = .windowBackgroundColor
        divider.boxType = .separator
        brand.font = BornoTypography.bengali(size: 31, emphasis: true)
        brand.alignment = .center
        brand.textColor = .controlAccentColor
        brand.setAccessibilityElement(false)
        navigation.target = self
        navigation.action = #selector(selectPage(_:))
        navigation.setAccessibilityLabel("Guide sections")
        [backdrop, brandBackground, brand, heading, subtitle, navigation,
         divider, overview, layouts, setup].forEach(addSubview)

        introKicker.textColor = .controlAccentColor
        sampleKeys.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        sampleResult.attributedStringValue = Self.bengaliDisplay(BornoGuideData.practice("ami bangla", layout: .borno),
            size: 24, weight: .semibold, emphasis: true, color: .labelColor)
        sampleResult.setAccessibilityLabel("Sample Bangla output")
        configure(sampleButton, #selector(tryStarter(_:)), help: "Preview the Borno Phonetic sample without changing your keyboard.")
        configure(setupButton, #selector(openSetup(_:)), help: "Read the manual setup steps.")
        configure(layoutsButton, #selector(openLayouts(_:)), help: "Browse the keyboard layouts in this window.")
        [introduction, layoutCard, suggestionCard, overviewFooter].forEach(overview.addSubview)
        [introKicker, introTitle, introBody, sampleButton, setupButton, sampleCard].forEach(introduction.addSubview)
        [sampleTitle, sampleKeys, sampleResult].forEach(sampleCard.addSubview)
        [layoutCardTitle, layoutCardBody, layoutsButton].forEach(layoutCard.addSubview)
        [suggestionCardTitle, suggestionCardBody].forEach(suggestionCard.addSubview)

        profiles.addItems(withTitles: BornoLayout.allCases.map(\.title))
        profiles.selectItem(at: BornoLayout.allCases.firstIndex(of: selected) ?? 0)
        profiles.target = self
        profiles.action = #selector(selectProfile(_:))
        profiles.setAccessibilityLabel("Layout to preview")
        profiles.setAccessibilityHelp("Changes this guide and practice only, not the active keyboard.")
        levels.target = self
        levels.action = #selector(selectLevel(_:))
        practiceInput.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        practiceInput.placeholderString = "Type Roman keys here"
        practiceInput.delegate = self
        practiceInput.setAccessibilityLabel("Practice input")
        practiceInput.setAccessibilityHelp("Text stays here. Nothing is sent or saved.")
        fixedEditor.setAccessibilityHelp("Focus here to type using the selected positional layout. Hold Shift or Right Option for extra characters. Unmapped keys are ignored. Text stays in this window.")
        fixedEditor.textContainerInset = NSSize(width: 8, height: 7)
        fixedEditor.isRichText = true
        fixedEditor.importsGraphics = false
        fixedEditor.usesFontPanel = false
        fixedEditor.allowsUndo = true
        fixedEditor.autoresizingMask = [.width]
        fixedEditor.isVerticallyResizable = true
        fixedEditor.isHorizontallyResizable = false
        fixedEditor.textContainer?.widthTracksTextView = true
        fixedEditor.isContinuousSpellCheckingEnabled = false
        fixedEditor.isGrammarCheckingEnabled = false
        fixedEditor.isAutomaticSpellingCorrectionEnabled = false
        fixedEditor.isAutomaticQuoteSubstitutionEnabled = false
        fixedEditor.isAutomaticDashSubstitutionEnabled = false
        fixedEditor.isAutomaticTextReplacementEnabled = false
        fixedEditor.isAutomaticTextCompletionEnabled = false
        fixedEditor.isAutomaticLinkDetectionEnabled = false
        fixedScroll.borderType = .bezelBorder
        fixedScroll.hasVerticalScroller = true
        fixedScroll.autohidesScrollers = true
        fixedScroll.documentView = fixedEditor
        result.setAccessibilityLabel("Practice result")
        configure(clear, #selector(clearPractice(_:)), help: "Clear this window’s practice text.")
        [profileTitle, profiles, source, explanation, levels, explorer, practice].forEach(layouts.addSubview)
        [practiceTitle, practiceNote, practiceInput, result, fixedScroll, clear].forEach(practice.addSubview)

        [setupHeading, setupNote].forEach(setup.addSubview)
        setupSteps.forEach(setup.addSubview)
        setup.addSubview(maintenance)
        [maintenanceTitle, maintenanceBody].forEach(maintenance.addSubview)
    }

    private func configure(_ button: NSButton, _ action: Selector, help: String) {
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.setAccessibilityHelp(help)
    }

    override func layout() {
        super.layout()
        let inset: CGFloat = 27
        let w = bounds.width
        let body = NSRect(x: inset, y: 99, width: w - inset * 2, height: bounds.height - 116)
        backdrop.frame = bounds
        brandBackground.frame = NSRect(x: inset, y: 19, width: 48, height: 48)
        brand.frame = NSRect(x: inset, y: 22, width: 48, height: 43)
        heading.frame = NSRect(x: 89, y: 17, width: w - 375, height: 34)
        subtitle.frame = NSRect(x: 90, y: 53, width: w - 375, height: 19)
        navigation.frame = NSRect(x: w - inset - 263, y: 26, width: 263, height: 30)
        divider.frame = NSRect(x: inset, y: 84, width: w - inset * 2, height: 1)
        overview.frame = body
        layouts.frame = body
        setup.frame = body
        layoutOverview(width: body.width)
        layoutExplorer(width: body.width)
        layoutSetup(width: body.width)
    }

    private func layoutOverview(width: CGFloat) {
        let sampleWidth = min(246, max(192, width * 0.32))
        let textWidth = width - sampleWidth - 78
        introduction.frame = NSRect(x: 0, y: 0, width: width, height: 190)
        introKicker.frame = NSRect(x: 21, y: 19, width: textWidth, height: 17)
        introTitle.frame = NSRect(x: 20, y: 44, width: textWidth, height: 34)
        introBody.frame = NSRect(x: 21, y: 86, width: textWidth, height: 42)
        sampleButton.frame = NSRect(x: 16, y: 141, width: 126, height: 29)
        setupButton.frame = NSRect(x: 143, y: 141, width: 119, height: 29)
        sampleCard.frame = NSRect(x: width - sampleWidth - 21, y: 22, width: sampleWidth, height: 146)
        sampleTitle.frame = NSRect(x: 15, y: 16, width: sampleWidth - 30, height: 17)
        sampleKeys.frame = NSRect(x: 15, y: 48, width: sampleWidth - 30, height: 25)
        sampleResult.frame = NSRect(x: 15, y: 84, width: sampleWidth - 30, height: 37)

        let column = (width - 13) / 2
        layoutCard.frame = NSRect(x: 0, y: 207, width: column, height: 138)
        suggestionCard.frame = NSRect(x: column + 13, y: 207, width: column, height: 138)
        for title in [layoutCardTitle, suggestionCardTitle] {
            title.frame = NSRect(x: 16, y: 15, width: column - 32, height: 23)
        }
        for description in [layoutCardBody, suggestionCardBody] {
            description.frame = NSRect(x: 16, y: 46, width: column - 32, height: 52)
        }
        layoutsButton.frame = NSRect(x: 11, y: 96, width: 132, height: 28)
        overviewFooter.frame = NSRect(x: 2, y: 361, width: width - 4, height: 38)
    }

    private func layoutExplorer(width: CGFloat) {
        profileTitle.frame = NSRect(x: 1, y: 5, width: 114, height: 23)
        profiles.frame = NSRect(x: 113, y: 0, width: min(305, width - 113), height: 30)
        source.frame = NSRect(x: 1, y: 43, width: width - 2, height: 20)
        explanation.frame = NSRect(x: 1, y: 69, width: width - 2, height: 20)
        levels.frame = NSRect(x: 0, y: 100, width: selected.isFixed ? 449 : 348, height: 26)
        explorer.frame = NSRect(x: 0, y: selected == .latin ? 101 : 135, width: width, height: 184)

        practice.frame = NSRect(x: 0, y: 326, width: width, height: 137)
        practiceTitle.frame = NSRect(x: 15, y: 11, width: width - 30, height: 23)
        practiceNote.frame = NSRect(x: 15, y: 38, width: width - 30, height: 18)
        clear.frame = NSRect(x: width - 84, y: 64, width: 72, height: 28)
        practiceInput.frame = NSRect(x: 15, y: 63, width: width - 105, height: 29)
        fixedScroll.frame = NSRect(x: 15, y: 62, width: width - 105, height: 62)
        if !fixedScroll.isHidden {
            let viewport = fixedScroll.contentSize
            fixedEditor.minSize = viewport
            fixedEditor.setFrameSize(NSSize(width: viewport.width, height: max(fixedEditor.frame.height, viewport.height)))
        }
        result.frame = NSRect(x: 15, y: 99, width: width - 30, height: 35)
        placeTiles()
    }

    private func layoutSetup(width: CGFloat) {
        setupHeading.frame = NSRect(x: 1, y: 0, width: width - 2, height: 30)
        setupNote.frame = NSRect(x: 1, y: 36, width: width - 2, height: 33)
        for (i, step) in setupSteps.enumerated() {
            step.frame = NSRect(x: 0, y: 75 + CGFloat(i) * 86, width: width, height: 78)
        }
        maintenance.frame = NSRect(x: 0, y: 341, width: width, height: 101)
        maintenanceTitle.frame = NSRect(x: 15, y: 14, width: width - 30, height: 22)
        maintenanceBody.frame = NSRect(x: 15, y: 41, width: width - 30, height: 45)
    }

    func showPage(_ next: Page) {
        if next != .layouts {
            fixedEditor.finishPracticePrefix()
            if window?.firstResponder === fixedEditor { window?.makeFirstResponder(navigation) }
        }
        page = next
        navigation.selectedSegment = next.rawValue
        overview.isHidden = next != .overview
        layouts.isHidden = next != .layouts
        setup.isHidden = next != .setup
        updateKeyLoop()
    }

    func showLayout(_ layout: BornoLayout) {
        if selected != layout { setLayout(layout) }
        showPage(.layouts)
    }

    private func setLayout(_ layout: BornoLayout) {
        if !layout.isFixed && window?.firstResponder === fixedEditor {
            window?.makeFirstResponder(profiles)
        }
        selected = layout
        profiles.selectItem(at: BornoLayout.allCases.firstIndex(of: layout) ?? 0)
        level = 0
        showLayout()
    }

    private func showLayout() {
        source.stringValue = BornoGuideData.source(for: selected)
        explanation.stringValue = selected.isFixed
            ? "Physical US-ANSI keys. Hold Shift or Right Option while typing. A dash means unmapped."
            : (selected == .latin ? "Borno does not change the host’s text in this mode."
                : "Click an example to try it. The next key can change the letters you see.")
        if selected.isFixed {
            let hint: String
            if selected == .nationalVowels {
                hint = "Type or click g then h → আ, g then d → ই, or g then Shift-D → ঈ."
            } else {
                let example = selected == .national ? "f h Shift-Q Shift-V h" : "b a Shift-L l a"
                hint = "Type in the field or click keycaps. Try \(example) → বাংলা."
            }
            practiceNote.attributedStringValue = Self.bengaliDisplay(
                hint, size: 12, weight: .regular, color: .secondaryLabelColor)
        } else {
            practiceNote.stringValue = "Use ABC to type Roman keys here. The preview does not test the installed keyboard."
        }
        let names = selected.isFixed ? BornoGuideData.layers : BornoGuideData.groups
        for (i, title) in names.enumerated() { levels.setLabel(title, forSegment: i) }
        levels.setAccessibilityLabel(selected.isFixed ? "Keycap modifier layer" : "Phonetic example category")
        levels.setAccessibilityHelp(selected.isFixed ? "Changes the displayed and clickable keycaps, not the physical typing modifiers." : nil)
        levels.selectedSegment = level
        levels.isHidden = selected == .latin
        practiceInput.isHidden = selected.isFixed
        fixedScroll.isHidden = !selected.isFixed
        result.isHidden = selected.isFixed
        fixedEditor.configure(layout: selected)
        practiceInput.stringValue = BornoGuideData.initialPractice(for: selected)
        updateResult()
        rebuildTiles()
    }

    private func updateKeyLoop() {
        let tail: [NSView]
        switch page {
        case .overview: tail = [sampleButton, setupButton, layoutsButton]
        case .setup: tail = []
        case .layouts:
            var controls: [NSView] = [profiles]
            if !levels.isHidden { controls.append(levels) }
            if selected.isFixed {
                // Reach physical practice without tabbing past 47 keycaps.
                controls += [fixedEditor, clear]
                controls += explorer.subviews.compactMap { $0 as? NSButton }.filter(\.isEnabled)
            } else {
                controls += explorer.subviews.compactMap { $0 as? NSButton }.filter(\.isEnabled)
                controls += [practiceInput, clear]
            }
            tail = controls
        }
        let loop: [NSView] = [navigation] + tail
        for (index, view) in loop.enumerated() { view.nextKeyView = loop[(index + 1) % loop.count] }
    }

    private func tile(key: String, output: String, hint: String, size: CGFloat, tag: Int,
                      action: Selector, enabled: Bool = true) -> NSButton {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let glyph = Self.bengaliDisplay(output, size: size, weight: .medium,
            color: enabled ? .labelColor : .tertiaryLabelColor, style: style)
        let button = GuideTile(key: key, glyph: glyph, compact: size < 20)
        button.target = self
        button.action = action
        button.tag = tag
        button.isEnabled = enabled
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
            keys = mapped.map { cell in
                guard cell.output != nil, let key = cell.key.utf8.first else { return nil }
                return (key, UInt8(level))
            }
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
        updateKeyLoop()
        needsLayout = true
    }

    private func placeTiles() {
        let cells = explorer.subviews
        if selected.isFixed {
            let widths = BornoGuideData.ansiRows.map(\.count)
            let step = min(56, explorer.bounds.width / 13)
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

    func controlTextDidBeginEditing(_ notification: Notification) {
        guard (notification.object as AnyObject?) === practiceInput,
              let editor = practiceInput.currentEditor() as? NSTextView else { return }
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
    }

    func controlTextDidChange(_ notification: Notification) {
        guard (notification.object as AnyObject?) === practiceInput, !selected.isFixed else { return }
        updateResult()
    }

    private func updateResult() {
        guard !selected.isFixed else { return }
        let value = BornoGuideData.practice(practiceInput.stringValue, layout: selected)
        result.attributedStringValue = Self.bengaliDisplay(value.isEmpty ? "Your Bangla preview appears here" : value,
            size: 23, weight: .medium, color: value.isEmpty ? .placeholderTextColor : .labelColor)
        result.setAccessibilityValue(value.isEmpty ? "No practice text" : value)
    }

    @objc private func selectPage(_ sender: NSSegmentedControl) {
        if let page = Page(rawValue: sender.selectedSegment) { showPage(page) }
    }

    @objc private func openSetup(_ sender: Any?) { showPage(.setup) }
    @objc private func openLayouts(_ sender: Any?) { showPage(.layouts) }

    @objc private func tryStarter(_ sender: Any?) {
        setLayout(.borno)
        showPage(.layouts)
        window?.makeFirstResponder(practiceInput)
    }

    @objc private func selectProfile(_ sender: NSPopUpButton) {
        guard BornoLayout.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        let layout = BornoLayout.allCases[sender.indexOfSelectedItem]
        if layout != selected { setLayout(layout) }
    }

    @objc private func selectLevel(_ sender: NSSegmentedControl) {
        guard BornoGuideData.layers.indices.contains(sender.selectedSegment) else { return }
        level = sender.selectedSegment
        rebuildTiles()
    }

    @objc private func tryExample(_ sender: NSButton) {
        guard examples.indices.contains(sender.tag) else { return }
        practiceInput.stringValue = examples[sender.tag].keys
        updateResult()
    }

    @objc private func tryKey(_ sender: NSButton) {
        guard selected.isFixed, keys.indices.contains(sender.tag), let value = keys[sender.tag] else { return }
        fixedEditor.practiceKey(value.position, layer: value.layer)
    }

    @objc private func clearPractice(_ sender: Any?) {
        if selected.isFixed {
            fixedEditor.clearPractice()
            window?.makeFirstResponder(fixedEditor)
        } else {
            practiceInput.stringValue = ""
            updateResult()
        }
    }

    #if BORNO_GUIDE_TEST
    var testResult: String { selected.isFixed ? fixedEditor.string : result.stringValue }
    var testResultRuns: NSAttributedString {
        if selected.isFixed, let value = fixedEditor.textStorage {
            return NSAttributedString(attributedString: value)
        }
        return result.attributedStringValue
    }
    var testFixedEditor: NSTextView { fixedEditor }
    var testFixedPracticeVisible: Bool { !fixedScroll.isHidden }
    var testModifierControl: NSView { levels }
    var testSampleRuns: NSAttributedString { sampleResult.attributedStringValue }
    func testPractice(_ value: String) {
        practiceInput.stringValue = value
        updateResult()
    }
    var testPage: Page { page }
    var testLayout: BornoLayout { selected }
    var testTiles: [NSButton] { explorer.subviews.compactMap { $0 as? NSButton } }
    var testTileGlyphs: [NSAttributedString] { explorer.subviews.compactMap { ($0 as? GuideTile)?.testGlyph } }
    var testSetupVisible: Bool { !setup.isHidden }
    var testPracticeInputVisible: Bool { !practiceInput.isHidden }
    var testVisiblePage: NSView {
        switch page {
        case .overview: overview
        case .layouts: layouts
        case .setup: setup
        }
    }
    func testSelect(_ layout: BornoLayout, level selectedLevel: Int = 0) {
        showLayout(layout)
        levels.selectedSegment = selectedLevel
        selectLevel(levels)
        layoutSubtreeIfNeeded()
    }
    func testNavigate(_ next: Page) {
        navigation.selectedSegment = next.rawValue
        selectPage(navigation)
    }
    func testSetup() {
        showPage(.overview)
        setupButton.performClick(nil)
    }
    func testStarter() { sampleButton.performClick(nil) }
    func testClear() { clear.performClick(nil) }
    #endif
}
