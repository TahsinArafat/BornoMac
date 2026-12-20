import AppKit
import CryptoKit
import BornoFFI

struct BornoPreferenceSnapshot {
    let layout: BornoLayout
    let suggestions: Bool
    let emojiSuggestions: Bool
    let choiceMemory: Bool
    let generation: UInt64
}

/// Preferences belong to Borno's own app domain, never HIToolbox or another
/// process. A key callback reads the cached immutable snapshot only.
final class BornoPreferences: NSObject {
    static let shared = BornoPreferences()
    private static let layoutKey = "borno.layout.v1"
    private static let suggestionsKey = "borno.suggestions.v1"
    private static let emojiKey = "borno.emojiSuggestions.v1"
    private static let memoryEnabledKey = "borno.choiceMemory.enabled.v1"
    private static let memoryDataKey = "borno.choiceMemory.words.v1"
    private struct Mapping: Codable {
        let readingID: Data
        let wordID: Data
    }
    private struct LocalChoices: Codable {
        let key: Data
        let pairs: [Mapping]
    }
    private var localKey: SymmetricKey?
    private static func eligible(_ layout: BornoLayout, _ reading: String) -> Bool {
        [.borno, .avro, .khiproClassic].contains(layout) && (1...48).contains(reading.utf8.count)
            && reading.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) }
    }
    private func fingerprint(_ tag: UInt8, layout: BornoLayout, text: String, key: SymmetricKey) -> Data {
        var bytes = Data([tag, UInt8(layout.rawValue)])
        bytes.append(contentsOf: text.utf8)
        return Data(HMAC<SHA256>.authenticationCode(for: bytes, using: key))
    }
    // Oldest accepted explicit choice is evicted; no timestamps, context, typed
    // sentences, clipboard, application IDs, or cloud storage.
    static let choiceLimit = 128
    private var mappings: [Mapping] = []
    private var saveGeneration: UInt64 = 0
    static let panelSize = NSSize(width: 475, height: 332)

    private let defaults: UserDefaults?
    private(set) var snapshot: BornoPreferenceSnapshot
    private var panel: NSPanel?
    private weak var layoutPicker: NSPopUpButton?
    private weak var suggestionsControl: NSButton?
    private weak var emojiControl: NSButton?
    private weak var memoryControl: NSButton?
    private weak var clearMemoryControl: NSButton?
    private weak var detailLabel: NSTextField?

    private override convenience init() {
        #if BORNO_TESTING
        self.init(defaults: nil)
        #else
        self.init(defaults: .standard)
        #endif
    }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        let saved = defaults?.object(forKey: Self.layoutKey) as? Int ?? 0
        let choice = UInt32(exactly: saved).flatMap(BornoLayout.init(rawValue:)) ?? .borno
        let suggestions = defaults?.object(forKey: Self.suggestionsKey) as? Bool ?? true
        let emoji = defaults?.object(forKey: Self.emojiKey) as? Bool ?? true
        let enabled = defaults?.object(forKey: Self.memoryEnabledKey) as? Bool ?? false
        snapshot = BornoPreferenceSnapshot(layout: choice, suggestions: suggestions,
                                           emojiSuggestions: emoji, choiceMemory: enabled, generation: 1)
        if enabled, let data = defaults?.data(forKey: Self.memoryDataKey), data.count <= 32 * 1024,
           let saved = try? JSONDecoder().decode(LocalChoices.self, from: data), saved.key.count == 32,
           saved.pairs.count <= Self.choiceLimit,
           saved.pairs.allSatisfy({ $0.readingID.count == 32 && $0.wordID.count == 32 }) {
            localKey = SymmetricKey(data: saved.key)
            mappings = saved.pairs
        }
        super.init()
    }

    func setLayout(_ layout: BornoLayout) {
        guard layout != snapshot.layout else { return }
        replace(layout: layout, suggestions: snapshot.suggestions, emoji: snapshot.emojiSuggestions)
        defaults?.set(Int(layout.rawValue), forKey: Self.layoutKey)
    }

    func setSuggestions(_ enabled: Bool) {
        guard enabled != snapshot.suggestions else { return }
        replace(layout: snapshot.layout, suggestions: enabled, emoji: snapshot.emojiSuggestions)
        defaults?.set(enabled, forKey: Self.suggestionsKey)
    }

    func setEmojiSuggestions(_ enabled: Bool) {
        guard enabled != snapshot.emojiSuggestions else { return }
        replace(layout: snapshot.layout, suggestions: snapshot.suggestions, emoji: enabled)
        defaults?.set(enabled, forKey: Self.emojiKey)
    }

    private func replace(layout: BornoLayout, suggestions: Bool, emoji: Bool, memory: Bool? = nil) {
        let next = snapshot.generation == UInt64.max ? 1 : snapshot.generation + 1
        snapshot = BornoPreferenceSnapshot(layout: layout, suggestions: suggestions,
                                           emojiSuggestions: emoji, choiceMemory: memory ?? snapshot.choiceMemory, generation: next)
        // Invalidation never asks another client to write text or changes its
        // layout mid-word. Its owning controller reconciles the next callback.
        BornoCandidateService.shared.preferencesChanged()
        refresh()
    }

    func setChoiceMemory(_ enabled: Bool) {
        guard snapshot.choiceMemory != enabled else { return }
        if !enabled { eraseChoices() }
        defaults?.set(enabled, forKey: Self.memoryEnabledKey)
        replace(layout: snapshot.layout, suggestions: snapshot.suggestions, emoji: snapshot.emojiSuggestions,
                memory: enabled)
    }

    func clearChoices() {
        eraseChoices()
        replace(layout: snapshot.layout, suggestions: snapshot.suggestions, emoji: snapshot.emojiSuggestions)
    }

    private func eraseChoices() {
        saveGeneration &+= 1
        mappings.removeAll()
        localKey = nil
        defaults?.removeObject(forKey: Self.memoryDataKey)
    }

    func preferredWord(layout: BornoLayout, reading: String, among words: [String]) -> String? {
        guard snapshot.choiceMemory, snapshot.suggestions, Self.eligible(layout, reading), let localKey else { return nil }
        let id = fingerprint(1, layout: layout, text: reading, key: localKey)
        guard let wanted = mappings.last(where: { $0.readingID == id })?.wordID else { return nil }
        return words.prefix(4).first { fingerprint(2, layout: layout, text: $0, key: localKey) == wanted }
    }

    /// Called only after an explicit dictionary choice was inserted into the same live owner.
    func rememberWord(layout: BornoLayout, reading: String, word: String) {
        guard snapshot.choiceMemory, snapshot.suggestions, Self.eligible(layout, reading),
              (1...192).contains(word.utf8.count),
              let first = word.unicodeScalars.first, (0x0985...0x09F1).contains(first.value),
              word.unicodeScalars.allSatisfy({ (0x0980...0x09FF).contains($0.value)
                  || $0.value == 0x200C || $0.value == 0x200D }) else { return }
        let key = localKey ?? SymmetricKey(size: .bits256)
        localKey = key
        let item = Mapping(readingID: fingerprint(1, layout: layout, text: reading, key: key),
                           wordID: fingerprint(2, layout: layout, text: word, key: key))
        mappings.removeAll { $0.readingID == item.readingID }
        if mappings.count >= Self.choiceLimit { mappings.removeFirst() }
        mappings.append(item)
        refresh()
        saveGeneration &+= 1
        let expected = saveGeneration
        // Outside the key callback. A later choice, opt-out or erase supersedes
        // this pending write, so deleted mappings cannot reappear after a clear.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.saveGeneration == expected, self.snapshot.choiceMemory,
                  let defaults = self.defaults, let key = self.localKey else { return }
            let store = LocalChoices(key: key.withUnsafeBytes { Data($0) }, pairs: self.mappings)
            guard let data = try? JSONEncoder().encode(store), data.count <= 32 * 1024 else { return }
            defaults.set(data, forKey: Self.memoryDataKey)
        }
    }

    func show() {
        if let panel {
            refresh()
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let rect = NSRect(origin: .zero, size: Self.panelSize)
        let window = NSPanel(contentRect: rect,
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered, defer: false)
        window.title = "Borno Preferences"
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = false
        window.contentView = content(frame: rect)
        window.initialFirstResponder = layoutPicker
        panel = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(layoutPicker)
    }

    func content(frame: NSRect) -> NSView {
        let view = NSView(frame: frame)
        func label(_ text: String, at frame: NSRect, font: NSFont, secondary: Bool = false) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = font
            label.textColor = secondary ? .secondaryLabelColor : .labelColor
            label.frame = frame
            return label
        }
        let heading = label("Typing & suggestions", at: NSRect(x: 22, y: 289, width: 430, height: 29),
                            font: .systemFont(ofSize: 20, weight: .semibold))
        view.addSubview(heading)
        view.addSubview(label("These preferences only change Borno.", at: NSRect(x: 22, y: 265, width: 430, height: 18),
                              font: .systemFont(ofSize: 12), secondary: true))

        let layoutLabel = label("Keyboard layout", at: NSRect(x: 22, y: 225, width: 140, height: 19),
                                font: .systemFont(ofSize: 13, weight: .medium))
        view.addSubview(layoutLabel)
        let picker = NSPopUpButton(frame: NSRect(x: 166, y: 220, width: 275, height: 27), pullsDown: false)
        picker.addItems(withTitles: BornoLayout.allCases.map(\.title))
        picker.setAccessibilityLabel("Keyboard layout")
        picker.target = self
        picker.action = #selector(onLayout(_:))
        view.addSubview(picker)
        layoutPicker = picker

        let detail = NSTextField(wrappingLabelWithString: snapshot.layout.detail)
        detail.frame = NSRect(x: 23, y: 178, width: 421, height: 34)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        view.addSubview(detail)
        detailLabel = detail

        let checkbox = NSButton(checkboxWithTitle: "Show offline suggestions in composing layouts",
                                target: self, action: #selector(onSuggestions(_:)))
        checkbox.frame = NSRect(x: 22, y: 146, width: 430, height: 22)
        checkbox.setAccessibilityHelp("Typing and ordinary commits always keep the typed spelling.")
        view.addSubview(checkbox)
        suggestionsControl = checkbox
        let emoji = NSButton(checkboxWithTitle: "Show emoji suggestions",
                             target: self, action: #selector(onEmojiSuggestions(_:)))
        emoji.frame = NSRect(x: 22, y: 117, width: 430, height: 22)
        emoji.setAccessibilityHelp("Offers emoji for some Bengali words. Emoji are never inserted automatically.")
        view.addSubview(emoji)
        emojiControl = emoji
        let memory = NSButton(checkboxWithTitle: "Remember my word choices on this Mac",
                              target: self, action: #selector(onChoiceMemory(_:)))
        memory.frame = NSRect(x: 22, y: 82, width: 312, height: 22)
        memory.setAccessibilityHelp("Opt in to remember explicit word choices. Turning this off removes saved choices.")
        view.addSubview(memory)
        memoryControl = memory
        let clearMemory = NSButton(title: "Forget choices", target: self, action: #selector(onClearChoices(_:)))
        clearMemory.bezelStyle = .rounded
        clearMemory.frame = NSRect(x: 325, y: 78, width: 123, height: 28)
        clearMemory.setAccessibilityHelp("Erases learned spelling choices from this Mac.")
        view.addSubview(clearMemory)
        clearMemoryControl = clearMemory
        view.addSubview(label("Return accepts a highlighted choice. Space always keeps your spelling.",
                              at: NSRect(x: 40, y: 51, width: 405, height: 23),
                              font: .systemFont(ofSize: 11), secondary: true))
        let guideButton = NSButton(title: "Layout Guide…", target: self, action: #selector(onGuide(_:)))
        guideButton.bezelStyle = .rounded
        guideButton.frame = NSRect(x: 304, y: 11, width: 139, height: 25)
        guideButton.setAccessibilityHelp("Show the keyboard map and offline practice.")
        view.addSubview(guideButton)
        picker.nextKeyView = checkbox
        checkbox.nextKeyView = emoji
        emoji.nextKeyView = memory
        memory.nextKeyView = clearMemory
        clearMemory.nextKeyView = guideButton
        guideButton.nextKeyView = picker

        view.addSubview(label("Ordinary commits never autocorrect.", at: NSRect(x: 40, y: 15, width: 246, height: 17),
                              font: .systemFont(ofSize: 11), secondary: true))
        refresh()
        return view
    }

    private func refresh() {
        if let index = BornoLayout.allCases.firstIndex(of: snapshot.layout) {
            layoutPicker?.selectItem(at: index)
        }
        suggestionsControl?.state = snapshot.suggestions ? .on : .off
        emojiControl?.state = snapshot.emojiSuggestions ? .on : .off
        emojiControl?.isEnabled = snapshot.suggestions
        memoryControl?.state = snapshot.choiceMemory ? .on : .off
        memoryControl?.isEnabled = snapshot.suggestions || snapshot.choiceMemory
        clearMemoryControl?.isEnabled = snapshot.choiceMemory || !mappings.isEmpty
        detailLabel?.stringValue = snapshot.layout.detail
    }

    @objc private func onChoiceMemory(_ sender: NSButton) {
        setChoiceMemory(sender.state == .on)
    }

    @objc private func onClearChoices(_ sender: Any?) {
        clearChoices()
    }

    @objc private func onLayout(_ sender: NSPopUpButton) {
        let i = sender.indexOfSelectedItem
        if BornoLayout.allCases.indices.contains(i) { setLayout(BornoLayout.allCases[i]) }
    }

    @objc private func onGuide(_ sender: Any?) {
        BornoGuideWindows.fromInputMenu(layout: snapshot.layout)
    }

    @objc private func onSuggestions(_ sender: NSButton) {
        setSuggestions(sender.state == .on)
    }

    @objc private func onEmojiSuggestions(_ sender: NSButton) {
        guard snapshot.suggestions else { return }
        setEmojiSuggestions(sender.state == .on)
    }
}
