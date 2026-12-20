import AppKit
import BornoFFI

struct BornoPreferenceSnapshot {
    let layout: BornoLayout
    let suggestions: Bool
    let emojiSuggestions: Bool
    let generation: UInt64
}

/// Preferences belong to Borno's own app domain, never HIToolbox or another
/// process. A key callback reads the cached immutable snapshot only.
final class BornoPreferences: NSObject {
    static let shared = BornoPreferences()
    private static let layoutKey = "borno.layout.v1"
    private static let suggestionsKey = "borno.suggestions.v1"
    private static let emojiKey = "borno.emojiSuggestions.v1"
    static let panelSize = NSSize(width: 475, height: 264)

    private let defaults: UserDefaults?
    private(set) var snapshot: BornoPreferenceSnapshot
    private var panel: NSPanel?
    private weak var layoutPicker: NSPopUpButton?
    private weak var suggestionsControl: NSButton?
    private weak var emojiControl: NSButton?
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
        snapshot = BornoPreferenceSnapshot(layout: choice, suggestions: suggestions,
                                           emojiSuggestions: emoji, generation: 1)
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

    private func replace(layout: BornoLayout, suggestions: Bool, emoji: Bool) {
        let next = snapshot.generation == UInt64.max ? 1 : snapshot.generation + 1
        snapshot = BornoPreferenceSnapshot(layout: layout, suggestions: suggestions,
                                           emojiSuggestions: emoji, generation: next)
        // Invalidation never asks another client to write text or changes its
        // layout mid-word. Its owning controller reconciles the next callback.
        BornoCandidateService.shared.preferencesChanged()
        refresh()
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
        let heading = label("Typing & suggestions", at: NSRect(x: 22, y: 221, width: 430, height: 29),
                            font: .systemFont(ofSize: 20, weight: .semibold))
        view.addSubview(heading)
        view.addSubview(label("These preferences only change Borno.", at: NSRect(x: 22, y: 197, width: 430, height: 18),
                              font: .systemFont(ofSize: 12), secondary: true))

        let layoutLabel = label("Keyboard layout", at: NSRect(x: 22, y: 157, width: 140, height: 19),
                                font: .systemFont(ofSize: 13, weight: .medium))
        view.addSubview(layoutLabel)
        let picker = NSPopUpButton(frame: NSRect(x: 166, y: 152, width: 275, height: 27), pullsDown: false)
        picker.addItems(withTitles: BornoLayout.allCases.map(\.title))
        picker.setAccessibilityLabel("Keyboard layout")
        picker.target = self
        picker.action = #selector(onLayout(_:))
        view.addSubview(picker)
        layoutPicker = picker

        let detail = NSTextField(wrappingLabelWithString: snapshot.layout.detail)
        detail.frame = NSRect(x: 23, y: 110, width: 421, height: 34)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        view.addSubview(detail)
        detailLabel = detail

        let checkbox = NSButton(checkboxWithTitle: "Show offline suggestions in composing layouts",
                                target: self, action: #selector(onSuggestions(_:)))
        checkbox.frame = NSRect(x: 22, y: 78, width: 430, height: 22)
        checkbox.setAccessibilityHelp("Typing and ordinary commits always keep the typed spelling.")
        view.addSubview(checkbox)
        suggestionsControl = checkbox
        let emoji = NSButton(checkboxWithTitle: "Show emoji suggestions",
                             target: self, action: #selector(onEmojiSuggestions(_:)))
        emoji.frame = NSRect(x: 22, y: 49, width: 430, height: 22)
        emoji.setAccessibilityHelp("Offers emoji for some Bengali words. Emoji are never inserted automatically.")
        view.addSubview(emoji)
        emojiControl = emoji
        let guideButton = NSButton(title: "Layout Guide…", target: self, action: #selector(onGuide(_:)))
        guideButton.bezelStyle = .rounded
        guideButton.frame = NSRect(x: 304, y: 11, width: 139, height: 25)
        guideButton.setAccessibilityHelp("Show the keyboard map and offline practice.")
        view.addSubview(guideButton)
        picker.nextKeyView = checkbox
        checkbox.nextKeyView = emoji
        emoji.nextKeyView = guideButton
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
        detailLabel?.stringValue = snapshot.layout.detail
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
