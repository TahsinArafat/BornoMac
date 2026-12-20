import AppKit
import BornoFFI
import Carbon
import InputMethodKit

// A headless, synthetic IMKTextInput peer. Its edits are performed by a real
// AppKit NSTextView; no app/window, global event, or user's data is used.
private final class Client: NSObject, IMKTextInput {
    let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
    var id: String
    var availableRanges = true
    var deferMarkReport = false
    var returnOldCaretInMark = false
    var unknownMarkButKnownCaret = false
    private var markBeforeHostReturn: NSRange?
    var reportLag = 0
    var decomposeMarks = false
    var decomposeCommits = false
    var forcedMarkRange: NSRange?
    var candidateRect: NSRect = .zero
    var candidateRectFor: ((NSRange) -> NSRect)?
    var candidateLineRect: NSRect = .zero
    var candidateLineRectFor: ((Int) -> NSRect)?
    var didQueryCandidateRect: (() -> Void)?
    var hideMarkReads = 0
    var unavailableMarkReads = 0
    var forcedSelectionRange: NSRange?
    var selectionLag = 0
    var retirementLag = 0
    private var retiredReport: (range: NSRange, reads: Int)?
    private var markFrames: [NSRange] = []
    private var selectionFrames: [NSRange] = []
    var unicode = true
    var refuseMark = false
    var didInsert: (() -> Void)?
    var didQueryMark: (() -> Void)?
    var onSetMark: (() -> Void)?
    var inserts = 0
    var updates = 0

    init(_ id: String, prefix: String = "", suffix: String = "") {
        self.id = id
        super.init()
        view.string = prefix + suffix
        view.setSelectedRange(NSRange(location: prefix.utf16.count, length: 0))
    }

    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) {
        updates += 1
        onSetMark?()
        if deferMarkReport { markBeforeHostReturn = view.markedRange() }
        if !refuseMark, let string {
            if (string as? String)?.isEmpty == true { cacheRetiredReport() }
            if decomposeMarks, let original = string as? String {
                let decomposed = original.decomposedStringWithCanonicalMapping
                let caret = NSRange(location: decomposed.utf16.count, length: 0)
                view.setMarkedText(decomposed as NSString, selectedRange: caret, replacementRange: replacementRange)
            } else {
                view.setMarkedText(string, selectedRange: selectionRange, replacementRange: replacementRange)
            }
            if view.hasMarkedText() {
                markFrames.append(view.markedRange())
                selectionFrames.append(view.selectedRange())
                if markFrames.count > 20 {
                    markFrames.removeFirst()
                    selectionFrames.removeFirst()
                }
            } else {
                markFrames.removeAll(keepingCapacity: true)
                selectionFrames.removeAll(keepingCapacity: true)
            }
        }
    }
    func insertText(_ string: Any!, replacementRange: NSRange) {
        cacheRetiredReport()
        inserts += 1
        didInsert?()
        if decomposeCommits, let text = string as? String {
            view.insertText(text.decomposedStringWithCanonicalMapping as NSString, replacementRange: replacementRange)
        } else if let string {
            view.insertText(string, replacementRange: replacementRange)
        }
        markFrames.removeAll(keepingCapacity: true)
        selectionFrames.removeAll(keepingCapacity: true)
    }
    func selectedRange() -> NSRange {
        guard availableRanges else { return NSRange(location: NSNotFound, length: NSNotFound) }
        if let forcedSelectionRange { return forcedSelectionRange }
        if returnOldCaretInMark && view.hasMarkedText() {
            return NSRange(location: view.markedRange().location, length: 0)
        }
        if selectionLag > 0 && selectionFrames.count > selectionLag && view.hasMarkedText() {
            return selectionFrames[selectionFrames.count - 1 - selectionLag]
        }
        return view.selectedRange()
    }
    func markedRange() -> NSRange {
        didQueryMark?()
        if hideMarkReads > 0 {
            hideMarkReads -= 1
            return NSRange(location: NSNotFound, length: 0)
        }
        if unavailableMarkReads > 0 {
            unavailableMarkReads -= 1
            return NSRange(location: NSNotFound, length: NSNotFound)
        }
        guard availableRanges, !unknownMarkButKnownCaret else {
            return NSRange(location: NSNotFound, length: NSNotFound)
        }
        if let forcedMarkRange { return forcedMarkRange }
        if var cached = retiredReport, cached.reads > 0 {
            cached.reads -= 1
            retiredReport = cached
            return cached.range
        }
        if let markBeforeHostReturn { return markBeforeHostReturn }
        if reportLag > 0 && markFrames.count > reportLag && view.hasMarkedText() {
            return markFrames[markFrames.count - 1 - reportLag]
        }
        return view.markedRange()
    }
    func finishEvent() { markBeforeHostReturn = nil }

    private func cacheRetiredReport() {
        if retirementLag > 0 && view.hasMarkedText() {
            retiredReport = (view.markedRange(), retirementLag)
        }
    }
    func attributedSubstring(from range: NSRange) -> NSAttributedString! {
        fatalError("The IME must not read the host's document text.")
    }
    func length() -> Int { fatalError("The IME must not request the host document length.") }
    func characterIndex(for point: NSPoint, tracking: IMKLocationToOffsetMappingMode,
                        inMarkedRange: UnsafeMutablePointer<ObjCBool>!) -> Int { NSNotFound }
    func attributes(forCharacterIndex index: Int,
                    lineHeightRectangle lineRect: UnsafeMutablePointer<NSRect>!) -> [AnyHashable: Any]! {
        lineRect?.pointee = candidateLineRectFor?(index) ?? candidateLineRect
        return [:]
    }
    func validAttributesForMarkedText() -> [Any]! { [] }
    func overrideKeyboard(withKeyboardNamed keyboardUniqueName: String!) {}
    func selectMode(_ modeIdentifier: String!) {}
    func supportsUnicode() -> Bool { unicode }
    func bundleIdentifier() -> String! { "test.same-app" }
    func windowLevel() -> CGWindowLevel { 0 }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { false }
    func uniqueClientIdentifierString() -> String! { id }
    func string(from range: NSRange, actualRange: NSRangePointer!) -> String! {
        fatalError("The IME must not fetch text from the client.")
    }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer!) -> NSRect {
        didQueryCandidateRect?()
        return candidateRectFor?(range) ?? candidateRect
    }
}

private struct Rig {
    let controller: BornoInputController
    let client: Client

    init(_ label: String, prefix: String = "", suffix: String = "",
         frameworkClient: Bool = false, preactivate: Bool = true) {
        client = Client(label, prefix: prefix, suffix: suffix)
        controller = BornoInputController(server: nil, delegate: nil, client: nil)
        if frameworkClient { controller.testFrameworkBoundClient = client }
        if preactivate { controller.activateServer(client) }
    }

    @discardableResult
    func key(_ chars: String, code: UInt16 = 0, mods: NSEvent.ModifierFlags = [],
             repeated: Bool = false, sentBy other: Client? = nil) -> Bool {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods,
                                    timestamp: 0, windowNumber: 0, context: nil, characters: chars,
                                    charactersIgnoringModifiers: chars, isARepeat: repeated, keyCode: code)!
        let peer = other ?? client
        defer { peer.finishEvent() }
        return controller.handle(event, client: peer)
    }

    func type(_ raw: String) {
        for scalar in raw.unicodeScalars {
            let mods: NSEvent.ModifierFlags = CharacterSet.uppercaseLetters.contains(scalar) ? [.shift] : []
            check(key(String(scalar), mods: mods), "known key consumed")
        }
    }

    var shown: String { controller.composedString(client) as? String ?? "" }
}

private var checks = 0
private func check(_ condition: @autoclosure () -> Bool, _ message: String,
                   line: UInt = #line) {
    checks += 1
    guard condition() else {
        FileHandle.standardError.write(Data("FAIL [line \(line)] \(message)\n".utf8))
        exit(1)
    }
}

private let backspace = UInt16(kVK_Delete)
private let esc = UInt16(kVK_Escape)
private let enter = UInt16(kVK_Return)

_ = NSApplication.shared
NSApplication.shared.setActivationPolicy(.prohibited)

do {
    let rig = Rig("deferred native marking", prefix: "🧪", suffix: "Z")
    rig.client.deferMarkReport = true
    check(rig.key("a", code: UInt16(kVK_ANSI_A)), "first Bangla keystroke accepted")
    check(rig.client.view.string == "🧪আZ", "host applies the first Bangla character")
    check(rig.key("m", code: UInt16(kVK_ANSI_M)), "second keystroke stays Bangla after a deferred mark report")
    check(rig.key("i", code: UInt16(kVK_ANSI_I)), "third keystroke stays Bangla")
    check(rig.client.view.string == "🧪আমিZ", "whole word replaces preedit after an emoji")
    check(rig.key(" ", code: UInt16(kVK_Space)), "commit the first word once")
    rig.client.returnOldCaretInMark = true
    rig.type("bangla")
    check(rig.key(" ", code: UInt16(kVK_Space)), "commit a second word with a caret at the start of the mark")
    check(rig.client.view.string == "🧪আমি বাংলা Z" && rig.client.inserts == 2, "no loss of caret, suffix or spaces")
}

do {
    let rig = Rig("burst with lagging geometry", prefix: "🧪", suffix: "Z")
    rig.type("ama")
    rig.client.reportLag = 2
    check(rig.key("r", code: UInt16(kVK_ANSI_R)), "two-event-old mark must not pass a valid Bengali key as Latin")
    check(rig.client.view.string == "🧪আমারZ", "the old mark is replaced, including the latest key")
    rig.client.reportLag = 0
    check(rig.key(" ", code: UInt16(kVK_Space)), "a word with lagging geometry still commits")
    check(rig.client.view.string == "🧪আমার Z", "host receives the entire word once")
}

do {
    let rig = Rig("retired mark after space and Escape", prefix: "🧪", suffix: "Z")
    rig.client.retirementLag = 3
    rig.type("ami")
    check(rig.key(" ", code: UInt16(kVK_Space)), "first word commits before its old range is discarded")
    check(rig.key("b", code: UInt16(kVK_ANSI_B)), "a retired range must not leak the next Bengali letter")
    rig.type("angla")
    check(rig.key(" ", code: UInt16(kVK_Space)), "a word still commits after its first marks overlapped a retired report")
    check(rig.client.view.string == "🧪আমি বাংলা Z", "two words and separators appear exactly once")
    rig.type("korrmo")
    check(rig.key("\u{1B}", code: esc), "Escape removes the current mark")
    rig.type("ma")
    check(rig.key("\r", code: enter), "typing resumes after Escape despite stale geometry")
    check(rig.client.view.string == "🧪আমি বাংলা মাZ", "no discarded or cross-word draft remains")
}

do {
    let rig = Rig("stale mark at an unrelated selection", prefix: "🧪", suffix: "Z")
    rig.client.retirementLag = 3
    rig.type("ami")
    check(rig.key(" "), "prior word committed")
    rig.client.forcedSelectionRange = NSRange(location: 0, length: 2)
    check(!rig.key("k"), "retired evidence cannot authorize a new edit at a different selection")
    check(rig.client.view.string == "🧪আমি Z", "unrelated emoji and committed word untouched")
}

do {
    let rig = Rig("ordinary", prefix: "🧪", suffix: "Z")
    check(rig.client.view.string == "🧪Z", "initial document")
    rig.type("khi")
    check(rig.shown == "খি", "composed string is the visible phonetic result")
    check(rig.client.view.string == "🧪খিZ", "native mark leaves surrounding text intact")
    check(rig.client.markedRange() == NSRange(location: 2, length: 2), "native mark uses UTF-16 after emoji")
    check(rig.key("\u{7F}", code: backspace), "editing key consumed")
    check(rig.shown == "খ", "undo last raw vowel")
    check(rig.key("\u{7F}", code: backspace), "digraph edit consumed")
    check(rig.shown == "ক", "undo only the last raw letter of the digraph")
    check(rig.key("\u{1B}", code: esc), "Escape consumes active mark")
    check(rig.client.view.string == "🧪Z" && !rig.client.view.hasMarkedText(), "Escape removes only our mark")
    check(rig.client.inserts == 0 && rig.shown.isEmpty, "Escape never commits")
    check(!rig.key("\u{1B}", code: esc), "idle Escape reaches host")

    rig.type("ami")
    check(rig.key("\u{7F}", code: backspace, repeated: true), "Backspace repeat consumes while composing")
    check(rig.shown == "আম", "repeat edits raw inputs")
    check(rig.key("i"), "restored vowel consumes")
    check(rig.key(" "), "space commits word and delimiter as one native insert")
    check(rig.client.view.string == "🧪আমি Z" && rig.client.inserts == 1, "exactly one space and commit")
    check(!rig.key(" "), "idle space is the host's")
    rig.type("bangla")
    check(rig.key("\r", code: enter), "first Return commits without newline")
    check(rig.client.view.string == "🧪আমি বাংলাZ" && rig.client.inserts == 2, "only the marked text was replaced")
    check(!rig.key("\r", code: enter), "second Return passes through")
    rig.type("ma")
    check(!rig.key("\t", code: UInt16(kVK_Tab)), "navigation event passes through")
    check(rig.client.view.string == "🧪আমি বাংলামাZ", "navigation finalizes without swallowing host action")
}

do {
    let a = Rig("field-A")
    let b = Rig("field-B")
    a.type("ma")
    b.type("bhalO")
    check(a.shown == "মা" && b.shown == "ভালো", "two fields in same app have independent native marks")
    check(!a.key("t", sentBy: b.client), "wrong sender cannot use A controller")
    a.controller.commitComposition(b.client)
    check(a.client.inserts == 0 && b.client.inserts == 0, "wrong lifecycle sender cannot commit either mark")
    a.controller.deactivateServer(a.client)
    check(a.client.view.string == "মা" && a.client.inserts == 1, "A deactivation commits owned mark")
    check(b.client.view.string == "ভালো" && b.client.view.hasMarkedText(), "B still editing independently")
    check(!a.key("k") && a.client.inserts == 1, "stale A key passes after deactivation")
    a.controller.deactivateServer(a.client)
    check(a.client.inserts == 1, "second deactivation does not duplicate A")
    check(b.key("!"), "B punctuation consumes only B's mark")
    check(b.client.view.string == "ভালো!" && b.client.inserts == 1, "B owns its punctuation")
    a.controller.activateServer(a.client)
    a.type("na")
    check(a.shown == "না", "reactivation starts with an empty buffer")
}

do {
    let rig = Rig("switch")
    let other = Client("second same controller", prefix: "🧪")
    rig.type("ma")
    rig.controller.activateServer(other)
    rig.controller.commitComposition(rig.client)
    check(!rig.key("k"), "same-controller handoff rejects late event from old proxy")
    check(rig.key("a", sentBy: other), "new client starts independently")
    check(other.view.string == "🧪আ" && rig.client.inserts == 0 && other.inserts == 0,
          "no stale write to either field")
    rig.controller.inputControllerWillClose()
    check(!rig.key("m", sentBy: other), "closed controller never accepts another key")
}

do {
    let rig = Rig("reentrant")
    rig.client.onSetMark = {
        rig.controller.commitComposition(rig.client)
    }
    rig.type("ma")
    rig.client.onSetMark = nil
    check(rig.client.inserts == 0, "set-mark reentry cannot unexpectedly commit")
    rig.client.didInsert = { rig.controller.commitComposition(rig.client) }
    rig.controller.commitComposition(rig.client)
    rig.client.didInsert = nil
    check(rig.client.inserts == 1 && rig.client.view.string == "মা" && rig.shown.isEmpty,
          "host commit is reentrancy safe")
    rig.controller.commitComposition(rig.client)
    check(rig.client.inserts == 1, "duplicate host commit is ignored")

    let next = Client("switch during query", prefix: "B")
    rig.type("ami")
    rig.client.didQueryMark = { rig.controller.activateServer(next) }
    check(!rig.key("!"), "focus change during range query invalidates the old edit")
    rig.client.didQueryMark = nil
    check(rig.client.inserts == 1 && next.view.string == "B", "no write after reentrant switch")
    check(rig.key("m", sentBy: next) && next.view.string == "Bম", "new activation can type")
}

do {
    let rig = Rig("passthrough")
    check(!rig.key("@") && !rig.key("🙂"), "unmapped ASCII and Unicode pass unchanged")
    check(!rig.key("m", mods: [.option]) && !rig.key("m", mods: [.control]), "host shortcuts pass idle")
    check(rig.client.inserts == 0 && rig.client.updates == 0, "no edits for idle pass-through")
    rig.type("ma")
    check(!rig.key("c", mods: [.command]), "Cmd+C is not swallowed")
    check(rig.client.view.string == "মা" && rig.client.inserts == 1, "shortcut only finalizes the old mark")
    rig.type("ami")
    check(!rig.key("🙂") && rig.client.view.string == "মাআমি", "Unicode event is never used as inserted Latin text")
    rig.type("ma")
    check(!rig.key("@") && rig.client.view.string == "মাআমিমা", "unmapped ASCII passes after the old mark")
    // An OS-delivered pass-through key is inserted by the host, never the IME.
    rig.client.view.insertText("@" as NSString, replacementRange: NSRange(location: NSNotFound, length: 0))
    check(rig.client.view.string == "মাআমিমা@", "literal host insertion appears once")
}

do {
    let rig = Rig("host-changes", prefix: "🧪", suffix: "Z")
    rig.client.view.setSelectedRange(NSRange(location: 0, length: 2))
    rig.client.forcedMarkRange = NSRange(location: 0, length: 2)
    check(!rig.key("a") && rig.client.updates == 0, "foreign marked selection is left to the host")
    check(!rig.key("\u{1B}", code: esc) && rig.client.view.string == "🧪Z",
          "cancel without an owned mark never deletes a selected emoji")
    rig.client.forcedMarkRange = nil
    rig.client.view.setSelectedRange(NSRange(location: 2, length: 0))
    rig.client.unicode = false
    check(!rig.key("m") && rig.client.updates == 0, "non-Unicode host is not modified")
    rig.client.unicode = true
    rig.type("ma")
    rig.client.view.unmarkText()
    let updates = rig.client.updates
    check(!rig.key("\u{1B}", code: esc), "lost mark not cleared at a new selection")
    check(rig.client.inserts == 0 && rig.client.updates == updates, "lost mark does not trigger a host mutation")
    check(rig.client.view.string == "🧪মাZ", "surrounding text and finalized mark stay intact")
    rig.client.refuseMark = true
    check(rig.key("a") && rig.client.view.string == "🧪মাZ", "host refusing a mark did not receive a duplicate key")
    check(!rig.key("\r", code: enter) && rig.client.inserts == 0 && rig.shown.isEmpty, "unverified absent mark never commits")
}

do {
    let rig = Rig("secure")
    rig.type("ma")
    rig.controller.secureInput = { true }
    let updates = rig.client.updates
    check(!rig.key("a") && rig.shown.isEmpty, "secure signal bypasses IME and clears draft")
    rig.controller.commitComposition(rig.client)
    check(rig.client.inserts == 0 && rig.client.updates == updates, "no host edits while secure")
    rig.client.view.unmarkText()  // Simulated OS clearing old mark on field change.
    rig.controller.secureInput = { false }
    rig.type("na")
    check(rig.shown == "না", "draft from before secure field never returns")
}

do {
    let rig = Rig("unavailable mark query", prefix: "🧪")
    rig.client.unknownMarkButKnownCaret = true
    rig.type("shikkha")
    check(rig.key(" ", code: UInt16(kVK_Space)), "host without a mark range uses its current inline session")
    check(rig.client.view.string == "🧪শিক্ষা ", "missing range does not revert letters to English")
    rig.client.availableRanges = false
    rig.type("ami")
    check(rig.key(" ", code: UInt16(kVK_Space)), "host with no geometry still commits to the same client")
    check(rig.client.view.string == "🧪শিক্ষা আমি ", "no raw Latin or duplicated Bengali")
    rig.type("ma")
    let before = rig.client.updates
    check(!rig.key("\u{1B}", code: esc), "no destructive empty replacement without a verified mark or caret")
    check(rig.client.updates == before, "Escape didn't replace an unknown selection")
}

do {
    let rig = Rig("expanded profile")
    rig.type("borrNo 12.34")
    check(rig.key(" ", code: UInt16(kVK_Space)), "extended numbers are committed")
    rig.type("Borno\\\\ ebong bangla.")
    check(rig.key("\r", code: enter), "extended punctuation is committed")
    check(rig.client.view.string == "বর্ণ ১২.৩৪ Borno এবং বাংলা।", "native profile uses reph, digits, literal escape and danda")

    rig.type("o`")
    check(rig.shown.isEmpty, "operator leaves no visible mark")
    check(rig.key("\u{7F}", code: backspace), "Backspace still sees hidden raw input")
    check(rig.shown == "অ" && rig.client.view.string.hasSuffix("অ"), "edit restores the hidden vowel's mark")
    check(rig.key("\u{1B}", code: esc), "Escape clears the restored mark")
    check(rig.client.view.string == "বর্ণ ১২.৩৪ Borno এবং বাংলা।", "empty preedit journey never touched committed text")
}

do {
    let rig = Rig("lost mark recovery")
    rig.type("ma")
    rig.client.view.unmarkText()
    check(rig.key("a", code: UInt16(kVK_ANSI_A)), "a valid letter can begin a fresh draft after host removes the previous mark")
    check(rig.shown == "আ" && rig.client.view.string == "মাআ", "no old phonetics carried into the new draft")
}

do {
    let decomposing = Set((0x0980...0x09FF).compactMap { value -> Int? in
        guard let scalar = Unicode.Scalar(value) else { return nil }
        let text = String(scalar)
        return text.utf16.count < text.decomposedStringWithCanonicalMapping.utf16.count ? value : nil
    })
    check(decomposing == [0x09CB, 0x09CC, 0x09DC, 0x09DD, 0x09DF],
          "Bengali width model matches Apple Foundation canonical decomposition")
    let rig = Rig("decomposed marked text", prefix: "🧪", suffix: "Z")
    rig.client.decomposeMarks = true
    rig.type("baRi")
    check(rig.shown == "বাড়ি" && rig.client.view.string == "🧪বাড়িZ",
          "canonical-equivalent decomposed marks keep their raw history")
    check(rig.key(" "), "commit decomposed reading once")
    rig.type("bhalO")
    check(rig.key(" "), "commit a Bengali vowel with a decomposed sign")
    rig.type("sOUrab")
    check(rig.key("\r", code: enter), "commit decomposed ঔ sign")
    check(rig.client.view.string == "🧪বাড়ি ভালো সৌরাবZ" && rig.client.inserts == 3,
          "normalizing host does not cause mixed letters or duplicate commits")
}

do {
    let rig = Rig("moved caret guards unrelated document text", prefix: "🧪", suffix: "Z")
    rig.type("ama")
    rig.client.forcedSelectionRange = NSRange(location: 0, length: 2)
    check(!rig.key("r", code: UInt16(kVK_ANSI_R)), "caret pointing at unrelated emoji prevents a mark edit")
    check(rig.client.view.string == "🧪আমাZ" && rig.client.inserts == 0,
          "out-of-mark caret never deletes or replaces unrelated text")
    rig.client.forcedSelectionRange = nil
    rig.client.view.unmarkText()
    check(rig.key("k"), "after the host confirms the old mark is gone, restart Bangla safely")
    check(rig.shown == "ক" && rig.client.view.string == "🧪আমাকZ", "a fresh word gets just the new key")

    let wrong = Rig("foreign range cannot be hijacked", prefix: "🧪", suffix: "Z")
    wrong.type("ama")
    wrong.client.forcedMarkRange = NSRange(location: 0, length: 3)
    check(!wrong.key("a"), "same width at a different anchor is not our mark")
    check(wrong.client.view.string == "🧪আমাZ" && wrong.client.inserts == 0, "foreign mark is untouched")
}

do {
    let first = Rig("burst field A", prefix: "🧪", suffix: "Z")
    let second = Rig("burst field B", prefix: "🧷", suffix: "Y")
    let words = [
        ("amader", "আমাদের"), ("bangla", "বাংলা"), ("korrmo", "কর্ম"), ("shikkha", "শিক্ষা"),
        ("dhonyobad", "ধন্যবাদ"), ("bhalO", "ভালো"), ("baRi", "বাড়ি"), ("prothom", "প্রথম"),
    ]
    let clients = [first, second]
    var tails = ["", ""]
    var seed = 0xB073_2026 as UInt32
    func next() -> Int {
        seed = 1_664_525 &* seed &+ 1_013_904_223
        return Int(seed >> 16)
    }
    for pass in 0..<160 {
        let index = pass & 1
        let active = clients[index]
        let peer = clients[1 - index]
        active.controller.activateServer(active.client)
        active.client.decomposeMarks = pass % 3 == 0
        let (word, expected) = words[next() % words.count]
        for (i, ch) in word.enumerated() {
            active.client.reportLag = next() % 6
            active.client.selectionLag = next() % 6
            let mods: NSEvent.ModifierFlags = ch.isUppercase ? [.shift] : []
            check(active.key(String(ch), mods: mods), "burst letter caught across inconsistent native geometry")
            if i % 3 == 2 {
                check(active.key("m", repeated: true), "repeated synthetic key stays in this draft")
                active.client.selectionLag = 3
                check(active.key("\u{7F}", code: backspace), "backspace restores the earlier grapheme span")
            }
        }
        check(active.shown == expected, "generated edit history leaves exactly the authored word")
        if pass % 4 == 0 {
            check(!active.key("c", mods: [.command]), "command shortcut retains native pass-through")
            tails[index] += expected
        } else {
            check(active.key(" "), "word commits once even when the host reports a stale span")
            tails[index] += expected + " "
        }
        check(!active.key("r", sentBy: peer.client), "late key from other field cannot reach active draft")
        active.controller.deactivateServer(active.client)
        let prefix = index == 0 ? "🧪" : "🧷"
        let suffix = index == 0 ? "Z" : "Y"
        check(active.client.view.string == prefix + tails[index] + suffix, "no stray Latin or duplicated word")
    }
    check(first.client.view.string == "🧪" + tails[0] + "Z", "field A survives repeated focus changes")
    check(second.client.view.string == "🧷" + tails[1] + "Y", "field B survives repeated focus changes")
}

do {
    let rig = Rig("rapid consecutive words", prefix: "🧪", suffix: "Z")
    rig.client.decomposeMarks = true
    rig.client.decomposeCommits = true
    let corpus = [("ami", "আমি"), ("bhalO", "ভালো"), ("baRi", "বাড়ি"),
                  ("shikkharrthI", "শিক্ষার্থী"), ("vaSha", "ভাষা")]
    var body = ""
    for pass in 0..<96 {
        let (raw, expected) = corpus[pass % corpus.count]
        rig.client.retirementLag = pass % 4
        for (idx, ch) in raw.enumerated() {
            rig.client.reportLag = (pass + idx) % 4
            rig.client.selectionLag = (pass ^ idx) % 4
            let mods: NSEvent.ModifierFlags = ch.isUppercase ? [.shift] : []
            check(rig.key(String(ch), mods: mods), "rapid word boundary does not leak a keystroke")
            if idx % 4 == 2 {
                check(rig.key("m", repeated: true), "repeat in a continuous draft")
                check(rig.key("\u{7F}", code: backspace), "delete repeated key with lagging mark geometry")
            }
        }
        check(rig.shown == expected, "all raw keys remain inside the intended Bengali word")
        check(rig.key(" "), "rapid word commits exactly once")
        body += expected + " "
        check(rig.client.view.string == "🧪" + body + "Z", "no lost word and no letter or separator duplication")
    }
}

do {
    let rig = Rig("handoff cannot borrow retired geometry", prefix: "🧪", suffix: "Z")
    rig.client.retirementLag = 4
    rig.type("ami")
    check(rig.key(" "), "old client committed before focus changes")
    let new = Client("new client similar geometry", prefix: "🧪", suffix: "ABCD")
    new.forcedMarkRange = NSRange(location: 2, length: "আমি".utf16.count)
    new.forcedSelectionRange = NSRange(location: 2 + "আমি ".utf16.count, length: 0)
    rig.controller.deactivateServer(rig.client)
    rig.controller.activateServer(new)
    check(!rig.key("b", code: UInt16(kVK_ANSI_B), sentBy: new),
          "retired ranges do not authorize rewriting a new client's mark")
    check(new.view.string == "🧪ABCD" && new.updates == 0, "other client was not touched")
    new.forcedMarkRange = nil
    new.forcedSelectionRange = nil
    check(rig.key("b", code: UInt16(kVK_ANSI_B), sentBy: new),
          "known clean focus can start fresh composition")
    check(rig.client.view.string == "🧪আমি Z" && new.view.string == "🧪বABCD",
          "independent focus has no previous draft or word")
}

do {
    let cold = Rig("cold event before activation", prefix: "🧪", frameworkClient: true, preactivate: false)
    check(cold.key("a", code: UInt16(kVK_ANSI_A)), "first delivered event starts a cold native controller")
    check(cold.key("m", code: UInt16(kVK_ANSI_M)), "second cold event stays Bengali")
    cold.controller.activateServer(cold.client)
    check(cold.key("i", code: UInt16(kVK_ANSI_I)) && cold.shown == "আমি",
          "delayed activation does not reset the first two delivered keys")
}

do {
    let rig = Rig("quick same-field source switch", prefix: "🧪", suffix: "Z")
    rig.type("ami")
    rig.client.retirementLag = 2
    rig.controller.deactivateServer(rig.client)
    check(rig.client.view.string == "🧪আমিZ" && rig.client.inserts == 1, "deactivation finalized only our mark")
    check(!rig.key("b", code: UInt16(kVK_ANSI_B)), "no implicit resurrection while suspended")
    rig.controller.activateServer(rig.client)
    check(rig.key("b", code: UInt16(kVK_ANSI_B)), "first delivered letter after quick reactivation stays Bangla")
    check(rig.key("a", code: UInt16(kVK_ANSI_A)), "second delivered letter after quick reactivation stays Bangla")
    check(rig.key(" "), "new word commits once after source switch")
    check(rig.client.view.string == "🧪আমিবা Z" && rig.client.inserts == 2,
          "fresh composition starts at the previously committed caret")
}

do {
    let rig = Rig("explicit sender-less activation", prefix: "Z", frameworkClient: true)
    rig.controller.deactivateServer(rig.client)
    rig.controller.activateServer(nil)
    check(rig.key("b", code: UInt16(kVK_ANSI_B)), "explicit reactivation can recover its framework-bound client")
    check(rig.key("a", code: UInt16(kVK_ANSI_A)) && rig.shown == "বা", "same bound client keeps the first letters")

    let noBound = Rig("sender-less activation without a framework binding", prefix: "Z")
    noBound.controller.deactivateServer(noBound.client)
    noBound.controller.activateServer(nil)
    check(!noBound.key("b", code: UInt16(kVK_ANSI_B)), "no fallback owner is guessed for a suspended client")
    check(noBound.client.view.string == "Z", "unknown owner receives no Borno edit")
}

do {
    let rig = Rig("resume authorization expires", prefix: "🧪", suffix: "Z")
    var clock: TimeInterval = 1_000
    rig.controller.handoffClock = { clock }
    rig.type("ami")
    rig.client.retirementLag = 2
    rig.controller.deactivateServer(rig.client)
    clock += 0.5
    rig.controller.activateServer(rig.client)
    check(!rig.key("b"), "expired handoff does not excuse a potentially foreign mark")
    check(rig.client.view.string == "🧪আমিZ" && rig.client.inserts == 1, "expired geometry cannot overwrite")
    rig.client.retirementLag = 0
    _ = rig.client.markedRange() // drain the fake's final delayed report
    check(rig.key("b") && rig.shown == "ব", "fresh verified geometry resumes ordinary typing")
}

private let down = UInt16(kVK_DownArrow)
private let up = UInt16(kVK_UpArrow)
private let syntheticCaret = NSRect(x: 400, y: 500, width: 0, height: 18)

private func pendingOptions(_ rig: Rig, atLeast count: Int = 2, timeout: TimeInterval = 1.0) -> ([String], Int)? {
    let until = Date().addingTimeInterval(timeout)
    repeat {
        if let shown = BornoCandidateService.shared.testSnapshot(for: rig.controller), shown.0.count >= count { return shown }
        RunLoop.current.run(until: Date().addingTimeInterval(0.004))
    } while Date() < until
    return nil
}

do {
    let service = BornoCandidateService.shared
    let pref = BornoPreferences.shared
    service.testSkipWorker = true // exact emoji suggestions need no dictionary result
    defer { service.testSkipWorker = false; pref.setEmojiSuggestions(true); pref.setLayout(.borno) }
    check(pref.snapshot.suggestions && pref.snapshot.emojiSuggestions, "emoji enabled by default with suggestions")
    let rig = Rig("emoji keyboard selection", prefix: "🧪", suffix: "Z")
    rig.client.candidateRect = syntheticCaret
    rig.type("kanna")
    check(rig.shown == "কান্না" && rig.client.inserts == 0, "literal typing never waits for emoji")
    check(pendingOptions(rig)?.0 == ["কান্না", "😢"], "native preview offers an exact Bengali emoji")
    check(rig.key("\r", code: enter) && rig.client.view.string == "🧪কান্নাZ",
          "ordinary Return keeps Bengali even with an emoji")
    rig.type("kanna")
    check(pendingOptions(rig)?.0 == ["কান্না", "😢"] && rig.key("\u{F701}", code: down),
          "Down deliberately highlights the emoji")
    check(rig.key(" ", code: UInt16(kVK_Space)) && rig.client.view.string == "🧪কান্নাকান্না Z",
          "even a highlighted emoji cannot replace the word on Space")
    rig.type("kanna")
    check(pendingOptions(rig)?.0 == ["কান্না", "😢"] && rig.key("\u{F701}", code: down)
          && rig.key("\r", code: enter), "explicit Return on the emoji inserts it")
    check(rig.client.view.string == "🧪কান্নাকান্না 😢Z" && rig.client.inserts == 3,
          "emoji replaces just the owned mark, leaving both neighbouring strings intact")
    rig.type("kanna")
    check(pendingOptions(rig)?.0 == ["কান্না", "😢"], "emoji shown before toggling it off")
    let toggle = rig.controller.menu()!.item(withTitle: "Emoji suggestions")!
    check(toggle.state == .on && toggle.isEnabled, "input menu indicates emoji enabled")
    check(NSApplication.shared.sendAction(toggle.action!, to: rig.controller, from: nil),
          "the actual input menu selector toggles emoji")
    check(!pref.snapshot.emojiSuggestions && pref.snapshot.suggestions
          && service.testSnapshot(for: rig.controller) == nil && rig.shown == "কান্না",
          "emoji off immediately revokes its options without editing a draft or disabling words")
    check(rig.key("\r", code: enter), "the retained draft still commits")
    rig.type("kanna")
    check(pendingOptions(rig, atLeast: 1, timeout: 0.20)?.0 == ["কান্না"],
          "literal suggestions still work with emoji disabled")
    check(rig.key("\r", code: enter), "commit after toggling")
    pref.setEmojiSuggestions(true)
    check(BornoEmoji.suggestion(for: "কান্") == nil && BornoEmoji.suggestion(for: "kanna") == nil,
          "emoji lookup is exact and never offers Latin or incomplete words")
    for (profile, raw) in [(BornoLayout.borno, "bangladesh"), (.avro, "bangladesh"),
                           (.khiproClassic, "baxladesh")] {
        pref.setLayout(profile)
        let flag = Rig("country emoji in \(profile.title)")
        flag.client.candidateRect = syntheticCaret
        flag.type(raw)
        check(pendingOptions(flag)?.0 == ["বাংলাদেশ", "🇧🇩"],
              "all three composing layouts can suggest the relevant flag")
        check(flag.key("\u{F701}", code: down) && flag.key("\r", code: enter)
              && flag.client.view.string == "🇧🇩", "multi-scalar emoji is committed exactly once")
    }
}

do {
    let service = BornoCandidateService.shared
    service.testSkipWorker = true
    service.testExerciseWindow = true
    defer { service.testExerciseWindow = false; service.testSkipWorker = false }
    let rig = Rig("accessibility button, exact target", prefix: "🧪", suffix: "Z", frameworkClient: true)
    rig.client.candidateRect = syntheticCaret
    rig.type("hasi")
    check(pendingOptions(rig)?.0 == ["হাসি", "😊"] && service.testVisibleWindow != nil,
          "real non-key AppKit recommendation panel orders with an emoji")
    guard let emoji = service.testButtons(for: rig.controller).last, let action = emoji.action
    else { fatalError("missing native emoji button") }
    check(emoji.accessibilityLabel()?.contains("Emoji") == true, "native button has an explicit emoji label")
    check(NSApplication.shared.sendAction(action, to: emoji.target, from: emoji),
          "the real AppKit button runs a candidate action")
    check(rig.client.view.string == "🧪😊Z" && rig.client.inserts == 1,
          "the clicked emoji edits only the still-bound marked word")
    rig.type("kanna")
    check(pendingOptions(rig)?.0 == ["কান্না", "😢"], "next composing word produces a fresh choice")
    guard let old = service.testButtons(for: rig.controller).last, let staleAction = old.action
    else { fatalError("missing first bound recommendation") }
    let outside = Client("different binding")
    rig.controller.testFrameworkBoundClient = outside
    check(NSApplication.shared.sendAction(staleAction, to: old.target, from: old),
          "force delivery of stale click")
    check(rig.shown == "কান্না" && rig.client.inserts == 1 && outside.inserts == 0,
          "an input-target change rejects the click without even committing literal text")
    rig.controller.testFrameworkBoundClient = rig.client
    check(rig.key("\r", code: enter), "normal typed commit remains available")
    rig.type("kanna")
    check(pendingOptions(rig)?.0 == ["কান্না", "😢"], "old revision panel fixture")
    guard let prior = service.testButtons(for: rig.controller).last, let priorAction = prior.action
    else { fatalError("missing old-revision button") }
    check(rig.key("r"), "edit advances the same controller's revision")
    check(NSApplication.shared.sendAction(priorAction, to: prior, from: prior),
          "force delivery of obsolete same-field click")
    check(rig.client.inserts == 2 && rig.shown != "😢", "old row cannot edit a new revision")
    check(rig.key("\r", code: enter), "commit the edited draft")

    rig.type("kanna")
    check(pendingOptions(rig)?.0 == ["কান্না", "😢"], "candidate ready before a reentrant binding change")
    guard let rebound = service.testButtons(for: rig.controller).last, let reboundAction = rebound.action
    else { fatalError("missing geometry-rebinding button") }
    rig.client.didQueryMark = {
        rig.controller.testFrameworkBoundClient = outside
    }
    check(NSApplication.shared.sendAction(reboundAction, to: rebound.target, from: rebound),
          "candidate action entered before the binding changed")
    rig.client.didQueryMark = nil
    check(rig.client.inserts == 3 && rig.shown == "কান্না" && outside.inserts == 0,
          "a platform rebind during a marked-range read still prevents the click from changing any host")
    rig.controller.testFrameworkBoundClient = rig.client
    check(rig.key("\r", code: enter), "rebind rejection did not destroy the original word")
}

do {
    let rig = Rig("candidate acceptance", prefix: "🧪", suffix: "Z")
    rig.client.candidateRect = syntheticCaret
    rig.type("bhalo")
    check(rig.shown == "ভাল" && rig.client.view.string == "🧪ভালZ", "literal comes before waiting for the worker")
    let shown = pendingOptions(rig)
    check(shown?.0 == ["ভাল", "ভালো", "ভালোবাসা", "ভালোবাসি", "ভালোই"] && shown?.1 == 0,
          "native worker shows the literal first and exact spelling second")
    check(rig.key("\u{F701}", code: down, mods: [.numericPad, .function]), "Down deliberately highlights an alternate")
    check(BornoCandidateService.shared.testSnapshot(for: rig.controller)?.1 == 1, "first alternate selected")
    check(rig.key("\u{F700}", code: up, mods: [.numericPad]), "Up can return to the literal")
    check(BornoCandidateService.shared.testSnapshot(for: rig.controller)?.1 == 0, "Up clears alternate intent")
    check(rig.key("\u{F701}", code: down), "alternate can be selected again")
    check(rig.client.inserts == 0 && rig.shown == "ভাল", "navigation does not change the draft")
    check(rig.key("\r", code: enter), "explicit Return commits alternate")
    check(rig.client.view.string == "🧪ভালোZ" && rig.client.inserts == 1, "only owning mark is replaced once")
    check(BornoCandidateService.shared.testSnapshot(for: rig.controller) == nil, "commit hides candidates immediately")
    check(!rig.key("\r", code: enter), "second Return belongs to the host")
}

do {
    let rig = Rig("literal normal editing")
    rig.client.candidateRect = syntheticCaret
    rig.type("bhalo")
    check(pendingOptions(rig) != nil, "alternates arrive before plain Return")
    check(rig.key("\r", code: enter), "plain Return commits")
    check(rig.client.view.string == "ভাল", "plain Return does not correct spelling")
    rig.type("bhalo")
    check(pendingOptions(rig) != nil && rig.key("\u{F701}", code: down), "select alternate before Space")
    check(rig.key(" ", code: UInt16(kVK_Space)), "Space still commits with a separator")
    check(rig.client.view.string == "ভালভাল ", "highlighted alternate never changes a Space commit")
    rig.type("bhalo")
    check(pendingOptions(rig) != nil && rig.key("\u{F701}", code: down), "select alternate before Escape")
    check(rig.key("\u{1B}", code: esc) && rig.shown == "ভাল", "first Escape dismisses selection without editing")
    check(BornoCandidateService.shared.testSnapshot(for: rig.controller) == nil, "dismissed panel remains hidden")
    check(rig.key("\u{1B}", code: esc) && rig.shown.isEmpty, "second Escape cancels the draft")
    rig.type("bhalo")
    check(pendingOptions(rig) != nil && rig.key("\u{F701}", code: down), "select alternate before shortcut")
    check(!rig.key("c", code: UInt16(kVK_ANSI_C), mods: [.command]), "Cmd+C is still delivered to the host")
    check(rig.client.view.string == "ভালভাল ভাল", "shortcut finalizes only the literal")
}

do {
    let a = Rig("old candidate owner")
    a.client.candidateRect = syntheticCaret
    a.type("bhalo")
    check(pendingOptions(a) != nil && a.key("\u{F701}", code: down), "old field holds a selection")
    a.controller.deactivateServer(a.client)
    let b = Rig("new candidate owner", prefix: "Z")
    b.client.candidateRect = syntheticCaret
    b.type("bangla")
    let current = pendingOptions(b)
    check(current?.0.first == "বাংলা" && current?.0.dropFirst().first == "বাংলাদেশ",
          "new client gets its own candidates, not the old word")
    check(BornoCandidateService.shared.testSnapshot(for: a.controller) == nil, "old controller cannot read later result")
    check(!a.key("\r", code: enter), "late event from old client cannot apply its alternate")
    check(b.key("\r", code: enter), "new field commits its own word")
    check(a.client.view.string == "ভাল" && b.client.view.string == "Zবাংলা", "no cross-client selection")
}

do {
    let rig = Rig("removed mark and secure field", prefix: "Z")
    rig.client.candidateRect = syntheticCaret
    rig.type("bhalo")
    check(pendingOptions(rig) != nil && rig.key("\u{F701}", code: down), "choose before host removes ownership")
    rig.client.forcedMarkRange = NSRange(location: NSNotFound, length: 0)
    check(!rig.key("\r", code: enter), "a missing verified mark refuses a selected replacement")
    check(rig.client.inserts == 0 && BornoCandidateService.shared.testSnapshot(for: rig.controller) == nil,
          "no alternate inserted at an unverified caret")
    let secure = Rig("secure change")
    secure.client.candidateRect = syntheticCaret
    secure.type("bhalo")
    secure.controller.secureInput = { true }
    check(pendingOptions(secure, atLeast: 1, timeout: 0.09) == nil, "secure change discards pending suggestions")
    check(!secure.key("b", code: UInt16(kVK_ANSI_B)), "secure input bypasses the reducer")
}

do {
    let rig = Rig("old draft stale after edit then commit")
    rig.client.candidateRect = syntheticCaret
    rig.type("bhalo")
    check(pendingOptions(rig)?.0.first == "ভাল", "known prior snapshot")
    check(rig.key("\u{7F}", code: backspace), "new revision differs from the prior snapshot")
    check(BornoCandidateService.shared.testSnapshot(for: rig.controller)?.0 == [rig.shown],
          "old alternates are gone, retaining only the revised typed preview")
    check(rig.key(" "), "commit before the new query returns")
    check(pendingOptions(rig, atLeast: 1, timeout: 0.10) == nil, "neither revision reopens the panel after commit")
}

do {
    let rig = Rig("whole selected owned preedit", prefix: "🧪", suffix: "Z")
    rig.client.candidateRect = syntheticCaret
    rig.type("bhalo")
    rig.client.forcedSelectionRange = rig.client.view.markedRange()
    check(pendingOptions(rig)?.0.dropFirst().first == "ভালো", "the exact selected preedit still has alternatives")
    check(rig.key("\u{F701}", code: down) && rig.key("\r", code: enter),
          "a full selected preedit allows explicit Down plus Return")
    check(rig.client.view.string == "🧪ভালোZ" && rig.client.inserts == 1,
          "explicit selection replaces only the verified mark")

    let partial = Rig("partial or outside selections do not authorize alternates", prefix: "🧪", suffix: "Z")
    partial.client.candidateRect = syntheticCaret
    partial.type("bhalo")
    partial.client.forcedSelectionRange = NSRange(location: 3, length: 1)
    check(pendingOptions(partial, atLeast: 1, timeout: 0.30) == nil,
          "a partial selection cannot masquerade as the selected preedit")
    partial.client.forcedSelectionRange = NSRange(location: 0, length: 5)
    check(!partial.key("\u{F701}", code: down) && partial.client.inserts == 0,
          "a selection extends outside the mark, so nothing is overwritten")
}

do {
    let rig = Rig("replace ordinary selection", prefix: "🧪", suffix: "replaceZ")
    rig.client.view.setSelectedRange(NSRange(location: 2, length: 7))
    rig.type("ami")
    check(rig.shown == "আমি" && rig.client.view.string == "🧪আমিZ", "plain selected text is replaced by Bengali, not ASCII")
    check(rig.key(" ") && rig.client.view.string == "🧪আমি Z", "selected replacement has exactly one Bengali commit")
}

do {
    let service = BornoCandidateService.shared
    service.testExerciseWindow = true
    NSApplication.shared.setActivationPolicy(.accessory)
    defer {
        service.testExerciseWindow = false
        NSApplication.shared.setActivationPolicy(.prohibited)
    }
    let rig = Rig("same word panel keeps its frame but revokes stale choices")
    rig.client.candidateRect = syntheticCaret
    rig.type("bha")
    check(pendingOptions(rig) != nil, "first mark has a visible native preview snapshot")
    let window = service.testVisibleWindow
    check(window != nil, "the actual non-activating AppKit panel is ordered")
    check(rig.key("l", code: UInt16(kVK_ANSI_L)), "next rapid Bengali key is consumed")
    check(service.testVisibleWindow == window, "the same AppKit panel stays ordered after an edit")
    check(BornoCandidateService.shared.testSnapshot(for: rig.controller)?.0 == [rig.shown],
          "same-anchor window retains the new typed row while ranking updates")
    check(rig.key("o", code: UInt16(kVK_ANSI_O)), "second rapid Bengali key is consumed")
    check(BornoCandidateService.shared.testSnapshot(for: rig.controller)?.0 == ["ভাল"],
          "choices from either old revision are not selectable")
    check(rig.key("\r", code: enter) && rig.client.view.string == "ভাল",
          "Return during an unfinished ranking pass commits the typed word")
    check(BornoCandidateService.shared.testSnapshot(for: rig.controller) == nil
          && service.testVisibleWindow == nil, "commit actually orders out the retained window")
}

do {
    let rig = Rig("literal preview without dictionary matches")
    rig.client.candidateRect = syntheticCaret
    rig.type("xyzz")
    let typed = rig.shown
    check(!typed.isEmpty && pendingOptions(rig, atLeast: 1)?.0 == [typed],
          "no lexicon match still has the correctly rendered typed row")
    RunLoop.current.run(until: Date().addingTimeInterval(0.025))
    check(BornoCandidateService.shared.testSnapshot(for: rig.controller)?.0 == [typed],
          "empty alternate result does not remove the literal preview")
    check(!rig.key("\u{F701}", code: down) && rig.client.view.string == typed,
          "Down with literal only behaves as a host navigation key")
}

do {
    let service = BornoCandidateService.shared
    service.testSkipWorker = true
    let rig = Rig("literal preview when ranking is unavailable")
    rig.client.candidateRect = syntheticCaret
    rig.type("bhalo")
    check(pendingOptions(rig, atLeast: 1)?.0 == ["ভাল"], "literal appears independently of index startup")
    RunLoop.current.run(until: Date().addingTimeInterval(0.025))
    check(service.testSnapshot(for: rig.controller)?.0 == ["ভাল"] && rig.client.inserts == 0,
          "unavailable worker leaves typed-only guidance without edits")
    check(rig.key(" "), "Space commits even with ranking unavailable")
    check(rig.client.view.string == "ভাল " && service.testSnapshot(for: rig.controller) == nil,
          "unavailable worker does not change commit")
    service.testSkipWorker = false
}

do {
    let rig = Rig("geometry lag plus full-span fallback", prefix: "🧪", suffix: "Z")
    rig.type("bhalo")
    rig.client.hideMarkReads = 2
    rig.client.candidateRectFor = { range in
        range.length > 0 ? syntheticCaret : NSRect(x: 800_000, y: 900_000, width: 0, height: 15)
    }
    rig.client.forcedSelectionRange = NSRange(location: NSNotFound, length: NSNotFound)
    check(pendingOptions(rig)?.0.dropFirst().first == "ভালো",
          "bounded reads recover after a late mark, bad end rectangle, and unpublished selection")
    check(rig.key("\u{F701}", code: down) && rig.key("\r", code: enter),
          "explicit candidate commit accepts a verified mark even without a selection range")
    check(rig.client.view.string == "🧪ভালোZ" && rig.client.inserts == 1, "verified mark replaced once")
}

do {
    let first = Rig("IMK rebound senderless activation", prefix: "A", frameworkClient: true)
    first.type("ma")
    let next = Client("new framework client", prefix: "B")
    first.controller.testFrameworkBoundClient = next
    first.controller.deactivateServer(nil)
    first.controller.activateServer(nil)
    check(first.key("a", sentBy: next), "senderless activation follows the replaced framework binding")
    check(first.key("m", sentBy: next) && first.key("i", sentBy: next),
          "new framework client keeps all its first Bengali letters")
    check(!first.key("q") && first.client.view.string == "Aমা" && next.view.string == "Bআমি",
          "old client cannot affect the rebound client")
}

do {
    let rig = Rig("synthetic key reenters an async geometry probe", prefix: "🧪", suffix: "Z")
    rig.client.candidateRect = syntheticCaret
    rig.type("bha")
    var delivered = false
    var consumed = false
    rig.client.didQueryCandidateRect = {
        rig.client.didQueryCandidateRect = nil
        delivered = true
        consumed = rig.key("l", code: UInt16(kVK_ANSI_L))
        if !consumed {
            // Simulate the host's default processing of a delivered key.
            rig.client.view.insertText("l", replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
        }
    }
    let until = Date().addingTimeInterval(0.25)
    while !delivered && Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.004)) }
    check(delivered && consumed, "read-only candidate geometry cannot reject a real nested phonetic key")
    check(rig.shown == "ভাল" && rig.client.view.string == "🧪ভালZ",
          "reentrant geometry read leaves the actual Bengali word, not a Latin insertion")
    check(pendingOptions(rig, atLeast: 1)?.0.first == "ভাল", "old geometry cannot publish the previous revision")
}

do {
    let prefix = String(repeating: "Z", count: 800)
    let rig = Rig("IME line fallback uses an inline index", prefix: prefix)
    var received: [Int] = []
    rig.client.candidateLineRectFor = { index in
        received.append(index)
        return index == 0 ? syntheticCaret : .zero
    }
    rig.type("bhalo")
    check(pendingOptions(rig)?.0.dropFirst().first == "ভালো", "a late-document composition still gets alternatives")
    check(!received.isEmpty && received.allSatisfy({ $0 == 0 }), "IMK line lookup uses a composition-relative zero")
}

do {
    let rig = Rig("late no-mark report can show the owned literal")
    rig.client.candidateRect = syntheticCaret
    rig.client.forcedMarkRange = NSRange(location: NSNotFound, length: 0)
    rig.type("b")
    check(pendingOptions(rig, atLeast: 1)?.0 == ["ব"], "a fresh exact Bengali caret endpoint gets a typed-only row")
    RunLoop.current.run(until: Date().addingTimeInterval(0.12))
    check(BornoCandidateService.shared.testSnapshot(for: rig.controller)?.0 == ["ব"],
          "typed row stays while the host still has not confirmed a mark")
    rig.client.forcedMarkRange = nil
    check(pendingOptions(rig)?.0.first == "ব", "late mark upgrades the same row without an additional key")
    check(rig.key(" ") && rig.client.view.string == "ব ", "a delayed promotion never changes the normal commit")
}

do {
    let rig = Rig("caret-only preview upgrades when the mark arrives")
    rig.client.candidateRect = syntheticCaret
    rig.type("bhalo")
    rig.client.unavailableMarkReads = 2
    check(pendingOptions(rig, atLeast: 1)?.0 == ["ভাল"], "temporarily unavailable mark still shows the typed preview")
    check(pendingOptions(rig)?.0.dropFirst().first == "ভালো",
          "verified mark arriving later upgrades the same preview without a new key")
    check(rig.key(" ") && rig.client.view.string == "ভাল ", "late upgrade never silently corrects")
}

do {
    let rig = Rig("caret-only geometry does not arm alternates", prefix: "🧪", suffix: "Z")
    rig.client.unknownMarkButKnownCaret = true
    rig.client.candidateLineRect = syntheticCaret
    rig.type("bhalo")
    check(pendingOptions(rig, atLeast: 1)?.0 == ["ভাল"],
          "verified current caret with no mark geometry anchors a literal-only preview")
    RunLoop.current.run(until: Date().addingTimeInterval(0.025))
    check(BornoCandidateService.shared.testSnapshot(for: rig.controller)?.0 == ["ভাল"],
          "no exact mark means there is no selectable alternate")
    check(!rig.key("\u{F701}", code: down) && rig.client.view.string == "🧪ভালZ",
          "typed-only caret fallback never intercepts host navigation")
    rig.type("bhalo")
    rig.client.forcedSelectionRange = NSRange(location: 0, length: 0)
    check(pendingOptions(rig, atLeast: 1, timeout: 0.08) == nil,
          "an unrelated caret cannot borrow or display the previous preview")
}

do {
    let rig = Rig("no preview in a Latin draft")
    rig.client.candidateRect = syntheticCaret
    rig.type("Borno\\\\")
    check(rig.shown == "Borno", "literal escape outputs actual Latin")
    check(pendingOptions(rig, atLeast: 1, timeout: 0.08) == nil, "no suggestion panel for English")
    check(rig.key(" "), "Latin literal still commits without a panel")
    check(rig.client.view.string == "Borno ", "Latin content is untouched")
}

do {
    let bounds = NSRect(x: -800, y: 40, width: 780, height: 550)
    let size = NSSize(width: 254, height: 155)
    let upper = BornoCandidateWindow.placement(caret: NSRect(x: -48, y: 500, width: 2, height: 21),
                                               size: size, within: bounds)
    check(upper != nil && upper!.maxX == bounds.maxX - 8 && upper!.maxY < 500,
          "panel fits below caret, clamped on a secondary display")
    let lower = BornoCandidateWindow.placement(caret: NSRect(x: -250, y: 51, width: 2, height: 21),
                                               size: size, within: bounds)
    check(lower != nil && lower!.minY > 72, "low caret flips the panel above")
    check(BornoCandidateWindow.placement(caret: syntheticCaret, size: size,
          within: NSRect(x: 0, y: 0, width: 100, height: 100)) == nil, "hide rather than overlap a cramped screen")
    for y: CGFloat in [53, 180, 493] {
        let caret = NSRect(x: -130, y: y, width: 2, height: 21)
        let preview = BornoCandidateWindow.stablePlacement(caret: caret, size: NSSize(width: 306, height: 50), within: bounds)
        let ranked = BornoCandidateWindow.stablePlacement(caret: caret, size: NSSize(width: 306, height: 252), within: bounds)
        let below = preview?.maxY == caret.minY - 5 && ranked?.maxY == caret.minY - 5
        let above = preview?.minY == caret.maxY + 5 && ranked?.minY == caret.maxY + 5
        check(below || above, "preview and growing list stay on the same side, five points from the caret")
    }
    // Exercise actual transparent native NSPanel with synthetic caret and data.
    if let screen = NSScreen.screens.first {
        let caret = NSRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY, width: 1, height: 20)
        let panel = BornoCandidateWindow()
        panel.alphaValue = 0
        defer { panel.orderOut(nil) }
        check(panel.present(rows: [.typed("ভাশা")], highlight: 0, caret: caret) { _ in }, "present native literal")
        let original = panel.contentView
        let accessible = original?.accessibilityChildren()?.first as? NSTextField
        panel.stageLiteral("মাতৃভাশা")
        check(panel.present(rows: [.typed("মাতৃভাশা"), .word("মাতৃভাষা")], highlight: 1, caret: caret) { _ in },
              "promote native word")
        let later = panel.contentView?.accessibilityChildren()?.first as? NSTextField
        check(original === panel.contentView && accessible != nil && accessible === later && later?.stringValue == "মাতৃভাশা",
              "native card and accessible Preview field retain their identity across edits and late promotion")
    }
    if let preview = ProcessInfo.processInfo.environment["BORNO_PREVIEW_DIRECTORY"] {
        let directory = URL(fileURLWithPath: preview, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, theme, rows, chosen) in [
            ("light", NSAppearance.Name.aqua, [BornoCandidateRow.typed("ভাল"), .word("ভালো"),
                .word("ভালোবাসা"), .word("ভালোবাসি"), .word("ভালোই")], 1),
            ("dark", NSAppearance.Name.darkAqua, [.typed("ভাল"), .word("ভালো"),
                .word("ভালোবাসা"), .word("ভালোবাসি"), .word("ভালোই")], 1),
            ("emoji-light", NSAppearance.Name.aqua, [.typed("ফুল"), .word("ফুলের"),
                .word("ফুলে"), .word("ফুলগুলো"), .word("ফুলগুলি"), BornoEmoji.suggestion(for: "ফুল")!], 5),
            ("emoji-dark", NSAppearance.Name.darkAqua, [.typed("ফুল"), .word("ফুলের"),
                .word("ফুলে"), .word("ফুলগুলো"), .word("ফুলগুলি"), BornoEmoji.suggestion(for: "ফুল")!], 5),
            ("feedback-light", NSAppearance.Name.aqua, [.typed("মাতৃভাশা"), .word("মাতৃভাষা")], 1),
            ("feedback-dark", NSAppearance.Name.darkAqua, [.typed("মাতৃভাশা"), .word("মাতৃভাষা")], 1),
            ("typed-dark", NSAppearance.Name.darkAqua, [.typed("অজানা")], 0),
            ("typed-light", NSAppearance.Name.aqua, [.typed("অজানা")], 0),
        ] {
            guard let appearance = NSAppearance(named: theme) else { fatalError("missing system appearance") }
            var rendered: Data?
            appearance.performAsCurrentDrawingAppearance {
                let window = BornoCandidateWindow()
                window.appearance = appearance
                let content = BornoCandidateWindow.content(rows: rows, highlight: chosen, remembered: name.hasPrefix("feedback-"))
                let cardFields = content.subviews.flatMap { $0.subviews.compactMap { $0 as? NSTextField } }
                if ProcessInfo.processInfo.environment["BORNO_TEST_FONT_DIRECTORY"] != nil {
                    for (index, row) in rows.enumerated() {
                        let expected = index == chosen ? "Bornomala-Bold" : "Bornomala-Regular"
                        switch row.kind {
                        case .typed, .word:
                            check(cardFields.contains { $0.stringValue == row.text && $0.font?.fontName == expected },
                                  "native candidate word uses the exact bundled Bengali face")
                        case .emoji(let title):
                            check(cardFields.contains { $0.stringValue == title && $0.font?.fontName == expected },
                                  "Bengali emoji caption uses Bornomala")
                            check(cardFields.contains { $0.stringValue == row.text
                                && !($0.font?.fontName.hasPrefix("Bornomala") ?? true) },
                                  "the emoji glyph uses a system font rather than the Bengali face")
                        }
                    }
                }
                let badges = content.subviews.flatMap { $0.subviews.flatMap { $0.subviews.compactMap { $0 as? NSTextField } } }
                check(badges.contains { $0.stringValue == "Preview" && $0.font?.fontName.hasPrefix("Bornomala") == false },
                      "the same right-aligned Preview badge uses native labels with or without results")
                check(content.accessibilityLabel() == "Borno word choices", "panel accessibility identity is stable")
                window.setContentSize(content.frame.size)
                window.contentView = content
                content.layoutSubtreeIfNeeded()
                guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)
                else { fatalError("candidate preview bitmap unavailable") }
                content.cacheDisplay(in: content.bounds, to: bitmap)
                rendered = bitmap.representation(using: .png, properties: [:])
            }
            guard let rendered else { fatalError("candidate preview PNG unavailable") }
            try rendered.write(to: directory.appendingPathComponent("candidates-\(name).png"))
        }
        print("PASS offscreen AppKit panel previews: light and dark")
    }
}

do {
    var clock: TimeInterval = 8_000
    var clockReads = 0
    let audit = BornoDiagnostics(clock: { clockReads += 1; return clock }, usesTimers: false)
    audit.listenerReady()
    audit.record(.keyDelivered)
    check(!audit.recording && audit.report() == nil && clockReads == 0,
          "default-off diagnostics don't even sample a clock for delivered events")
    audit.start(bindingActive: false)
    clock += 0.145
    audit.record(.keyDelivered)
    let header = audit.report()
    check(header?.contains("0 ms  listener-ready") == true
          && header?.contains("100 ms  key-delivered") == true, "only coarse relative time is reported")
    for _ in 0..<600 { audit.record(.keyPassed) }
    check(!audit.recording && audit.report()?.split(separator: "\n").count == 256
          && audit.report()?.hasSuffix("capture-limit") == true, "diagnostics have a fixed memory/entry bound")
    audit.start(bindingActive: true)
    clock += 45.25
    audit.record(.keyDelivered)
    check(!audit.recording && audit.report()?.hasSuffix("capture-expired") == true,
          "deadline prevents further delivered-event recording")
    clock += 135
    check(audit.report() == nil, "completed diagnostics are cleared after the retention window")
}

do {
    let audit = BornoDiagnostics.shared
    audit.clear()
    let rig = Rig("fixture label not written into diagnostics", prefix: "SyntheticPrefix")
    rig.client.candidateRect = syntheticCaret
    let commands = rig.controller.menu()!.item(withTitle: "Test diagnostics")!.submenu!
    check(commands.items[0].isEnabled && !commands.items[1].isEnabled, "input menu starts off by default")
    let invoked = NSApplication.shared.sendAction(commands.items[0].action!, to: rig.controller, from: nil)
    check(invoked && audit.recording, "the actual input-menu selector opts into diagnostics")
    rig.type("bhalo")
    check(pendingOptions(rig) != nil, "candidate lifecycle passes through the audited controller")
    let normal = audit.report() ?? ""
    check(normal.contains("key-delivered") && normal.contains("key-consumed") && normal.contains("alternates-ready"),
          "only the fixed event/disposition labels describe the trace")
    check(!normal.contains("bhalo") && !normal.contains("ভাল") && !normal.contains("SyntheticPrefix")
          && !normal.contains(rig.client.id), "no typed text, transliteration, document content, or client name in trace")
    let priorDeliveries = normal.components(separatedBy: "key-delivered").count
    rig.controller.secureInput = { true }
    check(!rig.key("a") && !rig.key("m"), "secure input is untouched")
    let after = audit.report() ?? ""
    check(!audit.recording && after.hasSuffix("capture-stopped-secure-input")
          && after.components(separatedBy: "key-delivered").count == priorDeliveries,
          "secure fields end capture entirely, before recording any delivered events")
    audit.clear()
    check(audit.report() == nil, "clear removes the report from memory")
}


do {
    let pref = BornoPreferences.shared
    defer { pref.setLayout(.borno); pref.setSuggestions(true) }
    let old = Rig("keep old client and draft")
    old.client.candidateRect = syntheticCaret
    old.type("bhalo")
    check(pendingOptions(old) != nil, "existing layout ranks before switch")
    let menu = old.controller.menu()!
    let layouts = menu.item(withTitle: "Typing layout")!.submenu!
    check(menu.items[0].submenu === layouts && menu.items[1].title == "Borno Preferences…"
          && menu.items[2].title == "Layout Guide…" && menu.items[2].action != nil,
          "frequently used layout, preferences, and guide precede diagnostics")
    check(layouts.items.count == 7 && layouts.items.filter { $0.state == .on }.map(\.title) == [BornoLayout.borno.title],
          "exactly one checked mode, seven distinct labels")
    let avro = layouts.item(withTitle: BornoLayout.avro.title)!
    check(NSApplication.shared.sendAction(avro.action!, to: old.controller, from: nil),
          "use the actual Avro input-menu action")
    check(pref.snapshot.layout == .avro && old.client.inserts == 0 && old.shown == "ভাল",
          "a settings command changes no host text")
    check(BornoCandidateService.shared.testSnapshot(for: old.controller) == nil, "settings revoke an old row")
    old.type("ngO")
    check(old.client.inserts == 1 && old.client.view.string == "ভালঙ্গো" && old.shown == "ঙ্গো",
          "owning next key finalizes old draft once and starts independent Avro")
    check(old.key("\r", code: enter), "Avro Return commits its raw spelling")
    let later = Rig("Khipro new client")
    pref.setLayout(.khiproClassic)
    later.type("baxla")
    check(later.key("\r", code: enter) && later.client.view.string == "বাংলা", "Khipro native word")
    check(old.client.view.string == "ভালঙ্গো", "new controller never changes old client")
    later.type("ami")
    pref.setLayout(.latin)
    check(!later.key("Q") && later.client.view.string == "বাংলাআমি"
          && later.client.inserts == 2 && later.shown.isEmpty, "Latin commits own prior draft then passes key through")
    check(!later.key("x", mods: [.command]), "host shortcuts stay with the host")
}

do {
    let pref = BornoPreferences.shared
    defer { pref.setLayout(.borno) }
    let rig = Rig("fixed layouts use physical ANSI")
    pref.setLayout(.national)
    let right = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x40)
    let left = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x20)
    for (code, flags) in [
        (kVK_ANSI_F, NSEvent.ModifierFlags()), (kVK_ANSI_H, .init()),
        (kVK_ANSI_Q, .shift), (kVK_ANSI_V, .shift), (kVK_ANSI_H, .init()),
    ] {
        check(rig.key("a", code: UInt16(code), mods: flags), "National key follows physical key and Shift, not characters")
    }
    check(rig.client.view.string == "বাংলা" && rig.shown.isEmpty, "National five direct Unicode inserts")
    check(rig.key("x", code: UInt16(kVK_ANSI_4), mods: right), "National Right Option level reached")
    check(rig.client.view.string == "বাংলা৳", "National Right Option+4 is taka")
    check(!rig.key("x", code: UInt16(kVK_ANSI_4), mods: left)
          && !rig.key("x", code: UInt16(kVK_ANSI_4), mods: [.option])
          && !rig.key("x", code: UInt16(kVK_ANSI_F), mods: [.command])
          && !rig.key("x", code: UInt16(kVK_ANSI_F), mods: [.control])
          && !rig.key("x", code: UInt16(kVK_JIS_Yen)), "other modifiers, shortcuts and extra keys pass through")
    pref.setLayout(.probhat)
    for (code, flags) in [
        (kVK_ANSI_B, NSEvent.ModifierFlags()), (kVK_ANSI_A, .init()),
        (kVK_ANSI_L, .shift), (kVK_ANSI_L, .init()), (kVK_ANSI_A, .init()),
    ] {
        check(rig.key("x", code: UInt16(code), mods: flags), "Probhat key follows physical position")
    }
    check(rig.key("x", code: UInt16(kVK_ANSI_R), mods: right), "Probhat positional rupee")
    check(rig.client.view.string == "বাংলা৳বাংলা₹" && rig.shown.isEmpty, "Probhat is distinct from National")
    check(BornoCandidateService.shared.testSnapshot(for: rig.controller) == nil, "no panel for committed fixed layout")
    check(!rig.key(" ", code: UInt16(kVK_Space)) && !rig.key("\r", code: enter), "fixed layout leaves host controls alone")
}

do {
    let pref = BornoPreferences.shared
    defer { pref.setLayout(.borno); pref.setSuggestions(true); pref.setEmojiSuggestions(true) }
    pref.setLayout(.national)
    let menuRig = Rig("XKB default remains selected")
    let submenu = menuRig.controller.menu()!.item(withTitle: "Typing layout")!.submenu!
    let shortcut = submenu.item(withTitle: BornoLayout.nationalVowels.title)!
    check(submenu.item(withTitle: BornoLayout.national.title)?.state == .on && shortcut.state == .off,
          "an existing XKB preference does not opt in")
    check(NSApplication.shared.sendAction(shortcut.action!, to: menuRig.controller, from: shortcut)
          && pref.snapshot.layout == .nationalVowels, "actual menu action opts into alternate mode")
    pref.setSuggestions(true)
    pref.setEmojiSuggestions(true)
    let g = UInt16(kVK_ANSI_G)
    let h = UInt16(kVK_ANSI_H)
    let d = UInt16(kVK_ANSI_D)
    let right = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x40)
    let fixtures: [(Int, NSEvent.ModifierFlags, String)] = [
        (kVK_ANSI_H, [], "আ"), (kVK_ANSI_D, [], "ই"), (kVK_ANSI_D, .shift, "ঈ"),
        (kVK_ANSI_S, [], "উ"), (kVK_ANSI_S, .shift, "ঊ"), (kVK_ANSI_A, [], "ঋ"),
        (kVK_ANSI_C, [], "এ"), (kVK_ANSI_C, .shift, "ঐ"), (kVK_ANSI_X, [], "ও"),
    ]
    for (code, flags, expected) in fixtures {
        let rig = Rig("National independent vowel", prefix: "🧪", suffix: "Z")
        rig.client.candidateRect = syntheticCaret
        check(rig.key("x", code: g) && rig.shown == "্" && rig.client.inserts == 0, "g queues one owned native mark")
        check(rig.key("x", code: UInt16(code), mods: flags) && rig.shown.isEmpty,
              "physical layer, not event text, consumes the vowel")
        check(Array(rig.client.view.string.unicodeScalars) == Array(("🧪" + expected + "Z").unicodeScalars)
              && rig.client.inserts == 1, "exactly one independent scalar, UTF-16 neighbors unchanged")
    }
    let prefixOnly = Rig("a pending hasanta must not show a suggestion panel")
    prefixOnly.client.candidateRect = syntheticCaret
    check(prefixOnly.key("g", code: g), "hasanta is marked")
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
    check(BornoCandidateService.shared.testSnapshot(for: prefixOnly.controller) == nil,
          "National vowel shortcut never opens phonetic word, emoji, or memory suggestions")
    for code in [backspace, esc] {
        let rig = Rig("cancel only this prefix", prefix: "প🧪", suffix: "Z")
        check(rig.key("g", code: g), "stage before cancel")
        check(rig.key("x", code: code) && rig.client.view.string == "প🧪Z" && rig.client.inserts == 0,
              "plain Backspace/Escape clears only g")
        check(!rig.key("x", code: code), "second Backspace or Escape belongs to the host")
    }
    let delayed = Rig("deferred hasanta range", prefix: "🧪", suffix: "Z")
    delayed.client.deferMarkReport = true
    check(delayed.key("g", code: g), "delayed client accepts the prefix")
    delayed.client.hideMarkReads = 1
    delayed.client.returnOldCaretInMark = true
    check(delayed.key("d", code: d, mods: .shift)
          && delayed.client.view.string == "🧪ঈZ", "briefly delayed range still composes in the same caret")
    func hasScalarSuffix(_ value: String, _ suffix: String) -> Bool {
        value.unicodeScalars.suffix(suffix.unicodeScalars.count).elementsEqual(suffix.unicodeScalars)
    }
    let mapped = Rig("unchanged physical signs and conjunct")
    for code in [UInt16(kVK_ANSI_J), g, UInt16(kVK_ANSI_K)] {
        check(mapped.key("x", code: code), "valid conjunct input")
    }
    check(mapped.client.view.string == "ক্ত" && mapped.client.inserts == 2, "virama closes with the next consonant once")
    let markAccepted = mapped.key("x", code: g)
    let shiftAccepted = mapped.key("x", code: UInt16(kVK_ANSI_X), mods: .shift)
    check(markAccepted && shiftAccepted && hasScalarSuffix(mapped.client.view.string, "্ৌ"),
          "g + Shift-X remains literal; accepted \(markAccepted)/\(shiftAccepted); scalar probe: "
          + mapped.client.view.string.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " "))
    check(mapped.key("x", code: h, mods: .shift) && mapped.key("x", code: UInt16(kVK_ANSI_X), mods: [.shift, right])
          && mapped.key("x", code: g, mods: .shift) && mapped.key("x", code: g, mods: right)
          && hasScalarSuffix(mapped.client.view.string, "অঔ।॥"), "direct vowels and both danda levels stay native")
    check(mapped.key("x", code: g) && mapped.key("x", code: g, repeated: true)
          && hasScalarSuffix(mapped.client.view.string, "্্") && mapped.shown.isEmpty, "auto-repeat does not lose or duplicate g")
    let left = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x20)
    let boundaries: [(UInt16, NSEvent.ModifierFlags)] = [
        (UInt16(kVK_Space), []), (enter, []), (UInt16(kVK_Tab), []),
        (UInt16(kVK_Tab), .shift), (UInt16(kVK_LeftArrow), []),
        (UInt16(kVK_ANSI_A), .command), (UInt16(kVK_ANSI_B), right), (UInt16(kVK_ANSI_D), left),
    ]
    for (code, modifiers) in boundaries {
        let rig = Rig("boundary finalizes and forwards")
        check(rig.key("g", code: g), "stage before boundary")
        check(!rig.key("x", code: code, mods: modifiers) && rig.client.view.string == "্"
              && rig.client.inserts == 1, "boundary commits the literal g exactly once and does not consume the event")
        check(!rig.key("x", code: code, mods: modifiers) && rig.client.inserts == 1,
              "a second boundary does not resurrect g")
    }
    let selected = Rig("selected range is not the pending mark", prefix: "🧪", suffix: "KEEP")
    check(selected.key("g", code: g), "mark before unrelated selection")
    selected.client.forcedSelectionRange = NSRange(location: 0, length: 2)
    let oldSelected = selected.client.view.string
    check(!selected.key("h", code: h) && selected.client.view.string == oldSelected
          && selected.client.inserts == 0, "a moved selection cannot be replaced by a previous prefix")
    let refused = Rig("refused native mark", prefix: "🧪", suffix: "Z")
    refused.client.refuseMark = true
    check(refused.key("g", code: g) && refused.client.inserts == 0, "host may decline a mark")
    refused.client.forcedSelectionRange = NSRange(location: 0, length: 2)
    check(!refused.key("h", code: h) && refused.client.view.string == "🧪Z",
          "refused mark never guesses a replacement range")
    let gated = Rig("secure transition drops prior prefix")
    check(gated.key("g", code: g), "prefix before secure transition")
    gated.controller.secureInput = { true }
    check(!gated.key("h", code: h) && gated.client.inserts == 0 && gated.shown.isEmpty,
          "secure key passes through without composing or writing")
    gated.controller.secureInput = { false }
    gated.client.view.unmarkText()
    check(gated.key("h", code: h) && gated.client.view.string == "্া",
          "returning from secure input does not reactivate old prefix")
    let handoff = Rig("separate fields keep no shared prefix", frameworkClient: true)
    let next = Client("different field", prefix: "🧪", suffix: "Z")
    check(handoff.key("g", code: g), "stage in first field")
    handoff.controller.deactivateServer(handoff.client)
    handoff.controller.deactivateServer(handoff.client)
    check(handoff.client.view.string == "্" && handoff.client.inserts == 1,
          "deactivation finalizes only the still-owned old mark, once")
    handoff.controller.testFrameworkBoundClient = next
    handoff.controller.activateServer(next)
    check(handoff.key("h", code: h, sentBy: next) && next.view.string == "🧪াZ",
          "new field receives only its own dependent vowel, not the old prefix")
    check(!handoff.key("d", code: d, sentBy: handoff.client) && handoff.client.inserts == 1,
          "a stale event cannot reopen the old field")
    let layoutSwitch = Rig("layout switch does not carry prefix")
    check(layoutSwitch.key("g", code: g), "prefix before reverting to exact XKB")
    pref.setLayout(.national)
    check(layoutSwitch.key("h", code: h) && layoutSwitch.client.view.string == "্া"
          && layoutSwitch.client.inserts == 2, "switch commits old g once; XKB stays stateless")
    pref.setLayout(.nationalVowels)
    check(layoutSwitch.key("h", code: h) && layoutSwitch.client.view.string == "্াা",
          "reselecting the optional profile starts without a pending g")
}

do {
    let defaultsName = "org.borno.preferences.synthetic." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: defaultsName) else { fatalError("test preference suite") }
    defer { defaults.removePersistentDomain(forName: defaultsName) }
    let settings = BornoPreferences(defaults: defaults)
    check(settings.snapshot.layout == .borno && settings.snapshot.suggestions && settings.snapshot.emojiSuggestions,
          "unset defaults are Borno, words and emoji on")
    defaults.set(Int(BornoLayout.national.rawValue), forKey: "borno.layout.v1")
    check(BornoPreferences(defaults: defaults).snapshot.layout == .national, "old XKB saved choice is preserved")
    defaults.set(Int(BornoLayout.nationalVowels.rawValue), forKey: "borno.layout.v1")
    check(BornoPreferences(defaults: defaults).snapshot.layout == .nationalVowels, "new profile is a distinct choice")
    let before = settings.snapshot.generation
    settings.setLayout(.probhat)
    settings.setSuggestions(false)
    settings.setEmojiSuggestions(false)
    check(settings.snapshot.generation == before + 3, "three changes advance distinct generations")
    let reloaded = BornoPreferences(defaults: UserDefaults(suiteName: defaultsName))
    check(reloaded.snapshot.layout == .probhat && !reloaded.snapshot.suggestions
          && !reloaded.snapshot.emojiSuggestions,
          "saved preference values reload in a new instance on the isolated app domain")
    defaults.set(-5, forKey: "borno.layout.v1")
    defaults.set("malformed", forKey: "borno.suggestions.v1")
    defaults.set("malformed", forKey: "borno.emojiSuggestions.v1")
    let malformed = BornoPreferences(defaults: defaults)
    check(malformed.snapshot.layout == .borno && malformed.snapshot.suggestions && malformed.snapshot.emojiSuggestions,
          "invalid saved values use safe defaults")
    if let path = ProcessInfo.processInfo.environment["BORNO_PREVIEW_DIRECTORY"] {
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        for (name, theme) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
            guard let appearance = NSAppearance(named: theme) else { fatalError("test appearance") }
            var png: Data?
            appearance.performAsCurrentDrawingAppearance {
                let rect = NSRect(origin: .zero, size: BornoPreferences.panelSize)
                let panel = NSPanel(contentRect: rect, styleMask: [.titled, .closable, .utilityWindow],
                                    backing: .buffered, defer: false)
                panel.appearance = appearance
                let view = reloaded.content(frame: rect)
                panel.contentView = view
                view.wantsLayer = true
                view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                view.layoutSubtreeIfNeeded()
                let chooser = view.subviews.compactMap { $0 as? NSPopUpButton }.first!
                let toggle = view.subviews.compactMap { $0 as? NSButton }
                    .first { $0.title.hasPrefix("Show offline suggestions") }!
                let guide = view.subviews.compactMap { $0 as? NSButton }
                    .first { $0.title == "Layout Guide…" }!
                let emoji = view.subviews.compactMap { $0 as? NSButton }
                    .first { $0.title == "Show emoji suggestions" }!
                check(chooser.selectedItem?.title == BornoLayout.probhat.title && toggle.state == .off
                      && !emoji.isEnabled && emoji.state == .off
                      && chooser.nextKeyView === toggle && toggle.nextKeyView === emoji
                      && (emoji.nextKeyView as? NSButton)?.title == "Remember my word choices on this Mac"
                      && (emoji.nextKeyView?.nextKeyView as? NSButton)?.title == "Forget choices"
                      && emoji.nextKeyView?.nextKeyView?.nextKeyView === guide
                      && guide.nextKeyView === chooser && guide.action != nil,
                      "native preference controls and the guide are linked for keyboard navigation")
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                else { fatalError("preference bitmap unavailable") }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                png = bitmap.representation(using: .png, properties: [:])
                panel.orderOut(nil)
            }
            guard let png else { fatalError("preference PNG unavailable") }
            try png.write(to: directory.appendingPathComponent("preferences-\(name).png"))
        }
        print("PASS offscreen native preferences: light and dark")
    }
}

do {
    let name = "org.borno.learned.synthetic." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: name) else { fatalError("isolated preference suite") }
    defer { defaults.removePersistentDomain(forName: name) }
    let memory = BornoPreferences(defaults: defaults)
    let flag = "borno.choiceMemory.enabled.v1", dataKey = "borno.choiceMemory.words.v1"
    memory.rememberWord(layout: .borno, reading: "vasha", word: "ভাষা")
    check(defaults.object(forKey: flag) == nil && defaults.object(forKey: dataKey) == nil,
          "no settings or typed mappings created by default")
    memory.setChoiceMemory(true)
    for (layout, raw, result) in [(BornoLayout.latin,"test","ভাষা"), (.borno,"pass123","ভাষা"), (.borno,"kanna","😢")] {
        memory.rememberWord(layout: layout, reading: raw, word: result)
        check(memory.preferredWord(layout: layout, reading: raw, among: [result]) == nil, "invalid learning is rejected")
    }
    memory.rememberWord(layout: .borno, reading: "vasha", word: "ভাষা")
    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    guard let persisted = defaults.data(forKey: dataKey),
          let json = String(data: persisted, encoding: .utf8) else { fatalError("missing saved choices") }
    check(!json.contains("vasha") && !json.contains("ভাষা"), "local saved mappings do not store the raw reading or word")
    let reloaded = BornoPreferences(defaults: defaults)
    check(reloaded.preferredWord(layout: .borno, reading: "vasha", among: ["ভাষা"]) == "ভাষা", "explicit mapping survives a new preference instance")
    for i in 0..<BornoPreferences.choiceLimit {
        let key = "s" + String(UnicodeScalar(65 + i / 26)!) + String(UnicodeScalar(65 + i % 26)!)
        memory.rememberWord(layout: .borno, reading: key, word: "ভাষা")
    }
    check(memory.preferredWord(layout: .borno, reading: "vasha", among: ["ভাষা"]) == nil, "oldest choice evicted at the fixed cap")
    memory.clearChoices()
    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    check(defaults.object(forKey: dataKey) == nil, "a queued write cannot resurrect forgotten choices")
    memory.rememberWord(layout: .borno, reading: "vasha", word: "ভাষা")
    memory.setChoiceMemory(false)
    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    check(defaults.object(forKey: dataKey) == nil && !BornoPreferences(defaults: defaults).snapshot.choiceMemory,
          "disable immediately erases mappings and persists opt-out")
    defaults.set(true, forKey: flag)
    defaults.set(Data(repeating: 255, count: 70_000), forKey: dataKey)
    check(BornoPreferences(defaults: defaults).preferredWord(layout: .borno, reading: "vasha", among: ["ভাষা"]) == nil,
          "oversized/corrupt local persistence is ignored")
}

if let pack = ProcessInfo.processInfo.environment["BORNO_TEST_PACK"] {
    let service = BornoCandidateService.shared
    let pref = BornoPreferences.shared
    service.testUsePack(pack)
    defer { service.testUsePack(nil); pref.setLayout(.borno); pref.setSuggestions(true) }
    do {
        let raw = "matrrivasha", target = "মাতৃভাষা", literal = "মাতৃভাশা"
        let first = Rig("nearby spelling on real pack")
        first.client.candidateRect = syntheticCaret
        first.type(raw)
        check(first.shown == literal, "real phonetic reducer keeps raw matrrivasha spelling")
        let rows = pendingOptions(first, timeout: 2.6)?.0 ?? []
        check(rows.first == literal && rows.dropFirst().contains(target), "real pack offers মাতৃভাষা without rewriting the preview")
        if let index = rows.firstIndex(of: target) {
            for _ in 0..<index { check(first.key("\u{F701}", code: down), "navigate to correction") }
            check(first.key("\r", code: enter) && first.client.view.string == target, "explicit correction commits")
        }
        check(pref.preferredWord(layout: .borno, reading: raw, among: [target]) == nil, "memory is off until explicitly enabled")
        pref.setChoiceMemory(true)
        defer { pref.setChoiceMemory(false) }
        let learn = Rig("explicit dictionary acceptance")
        learn.client.candidateRect = syntheticCaret
        learn.type(raw)
        let learnedRows = pendingOptions(learn, timeout: 2)?.0 ?? []
        guard let index = learnedRows.firstIndex(of: target) else { fatalError("expected correction") }
        for _ in 0..<index { check(learn.key("\u{F701}", code: down), "choose word to learn") }
        check(learn.key("\r", code: enter) && learn.client.view.string == target, "the chosen Bengali word is inserted")
        check(pref.preferredWord(layout: .borno, reading: raw, among: [target]) == target
              && pref.preferredWord(layout: .avro, reading: raw, among: [target]) == nil
              && pref.preferredWord(layout: .borno, reading: raw.uppercased(), among: [target]) == nil,
              "phonetic memory keys are exact-case and layout-specific")
        for ending in ["space","return","escape","up"] {
            let repeated = Rig("apply learned choice " + ending)
            repeated.client.candidateRect = syntheticCaret
            repeated.type(raw)
            let selected = pendingOptions(repeated, timeout: 2)
            check(selected?.0.first == literal && selected?.1 ?? 0 > 0
                  && selected.map { $0.0[$0.1] } == target, "remembered row visibly preselected below literal")
            switch ending {
            case "space":
                check(repeated.key(" ") && repeated.client.view.string == literal + " ", "Space preserves literal despite preselection")
            case "return":
                check(repeated.key("\r", code: enter) && repeated.client.view.string == target, "Return accepts visible memory choice")
            case "escape":
                check(repeated.key("\u{1b}", code: esc) && repeated.shown == literal, "Escape dismisses learned selection without writing")
                check(repeated.key("\r", code: enter) && repeated.client.view.string == literal, "no hidden acceptance after Escape")
            default:
                for _ in 0..<(selected?.1 ?? 0) { check(repeated.key("\u{F700}", code: up), "move back to literal") }
                check(repeated.key("\r", code: enter) && repeated.client.view.string == literal, "explicitly return to literal")
            }
        }
        for secureClick in [false, true] {
            let field = Rig("secure transition with choice memory", frameworkClient: true)
            field.client.candidateRect = syntheticCaret
            service.testExerciseWindow = true
            field.type(raw)
            guard let ranked = pendingOptions(field, timeout: 2), ranked.1 > 0 else { fatalError("no visible remembered selection") }
            guard let button = service.testButtons(for: field.controller).first(where: {
                $0.accessibilityValue() as? String == "Remembered choice. Return inserts; Space keeps your spelling."
            }), let action = button.action else { fatalError("no accessible remembered control") }
            field.controller.secureInput = { true }
            if secureClick {
                _ = NSApplication.shared.sendAction(action, to: button.target, from: button)
            } else {
                check(!field.key("\r", code: enter), "secure Return passes through")
            }
            check(field.client.inserts == 0 && service.testSnapshot(for: field.controller) == nil,
                  "secure transition revokes remembered Return and stale real mouse actions")
            service.testExerciseWindow = false
        }
        let cancelled = Rig("erase invalidates a visible preselection")
        cancelled.client.candidateRect = syntheticCaret
        cancelled.type(raw)
        check(pendingOptions(cancelled, timeout: 2)?.1 ?? 0 > 0, "memory visible before erase")
        pref.clearChoices()
        check(service.testSnapshot(for: cancelled.controller) == nil && pref.preferredWord(layout: .borno, reading: raw, among: [target]) == nil,
              "forget immediately revokes visible candidate and data")
        check(cancelled.key("\r", code: enter) && cancelled.client.view.string == literal, "Return after erase never chooses stale word")
    }
    let slow = Rig("packaged cold pack and delayed readiness")
    slow.client.candidateRect = syntheticCaret
    service.testDeferReceiveUntil = ProcessInfo.processInfo.systemUptime + 0.26
    slow.type("bangla")
    check(slow.shown == "বাংলা" && pendingOptions(slow, atLeast: 1, timeout: 0.19)?.0 == ["বাংলা"],
          "literal row appears before an intentionally delayed background pack result")
    let words = pendingOptions(slow, timeout: 2.6)?.0 ?? []
    check(words.first == "বাংলা" && words.contains("বাংলাদেশের"), "real packaged pack promotes more than 240 ms later without typing")
    check(slow.key("\r", code: enter) && slow.client.view.string == "বাংলা", "raw result still wins ordinary Return")
    for (layout, raw) in [(BornoLayout.avro, "bangla"), (.khiproClassic, "baxla")] {
        pref.setLayout(layout)
        let rig = Rig("written suggestions \(layout.title)")
        rig.client.candidateRect = syntheticCaret
        rig.type(raw)
        check(rig.shown == "বাংলা", "own profile publishes the literal")
        let words = pendingOptions(rig, timeout: 2)?.0 ?? []
        check(words.first == "বাংলা" && words.contains("বাংলাদেশের"),
              "Avro/Khipro search the written Bengali spelling, not raw Borno keys")
        check(rig.key("\r", code: enter) && rig.client.view.string == "বাংলা", "no automatic spelling change")
    }
    pref.setLayout(.borno)
    let growing = Rig("retain deliberate selection as background words arrive")
    growing.client.candidateRect = syntheticCaret
    service.testDeferReceiveUntil = ProcessInfo.processInfo.systemUptime + 0.24
    growing.type("ful")
    check(pendingOptions(growing)?.0 == ["ফুল", "🌸"] && growing.key("\u{F701}", code: down),
          "emoji choice is available before a delayed dictionary result")
    let ranked = pendingOptions(growing, atLeast: 6, timeout: 2.6)
    check(ranked?.0.count == 6 && ranked?.0.first == "ফুল" && ranked?.0.contains("ফুলের") == true
          && ranked?.0.last == "🌸" && ranked?.1 == 5,
          "four dictionary suggestions stay in order and a deliberately selected emoji retains selection")
    check(growing.key("\r", code: enter) && growing.client.view.string == "🌸",
          "later dictionary promotion cannot replace explicit emoji intent")
    let stale = Rig("settings invalidation of a cold result")
    stale.client.candidateRect = syntheticCaret
    service.testDeferReceiveUntil = ProcessInfo.processInfo.systemUptime + 0.25
    stale.type("bangla")
    check(pendingOptions(stale, atLeast: 1, timeout: 0.20) != nil, "typed preview before disabling suggestions")
    pref.setSuggestions(false)
    RunLoop.current.run(until: Date().addingTimeInterval(0.30))
    check(service.testSnapshot(for: stale.controller) == nil && stale.shown == "বাংলা",
          "disabling suggestions revokes pending results without editing current draft")
    check(stale.key("\r", code: enter) && stale.client.view.string == "বাংলা", "settings preserve ordinary commits")
    service.testDeferReceiveUntil = 0
}

private func pumpUntil(timeout: TimeInterval, _ reached: () -> Bool) -> Bool {
    let until = ProcessInfo.processInfo.systemUptime + timeout
    repeat {
        if reached() { return true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.004))
    } while ProcessInfo.processInfo.systemUptime < until
    return reached()
}

private func drawnStrings(_ view: NSView) -> [String] {
    guard !view.isHidden else { return [] }
    if let field = view as? NSTextField { return [field.stringValue] }
    return view.subviews.flatMap(drawnStrings)
}

do {
    let service = BornoCandidateService.shared
    let prefs = BornoPreferences.shared
    let pack = ProcessInfo.processInfo.environment["BORNO_TEST_PACK"]
    service.testUsePack(pack)
    service.testExerciseWindow = true
    NSApplication.shared.setActivationPolicy(.accessory)
    defer {
        service.testUsePack(nil)
        service.testExerciseWindow = false
        service.testSkipWorker = false
        service.testDeferReceiveUntil = 0
        prefs.setChoiceMemory(false)
        prefs.setSuggestions(true)
        prefs.setLayout(.borno)
        NSApplication.shared.setActivationPolicy(.prohibited)
    }
    prefs.setLayout(.borno)
    prefs.setSuggestions(true)

    func ready(_ label: String, prefix: String = "", suffix: String = "") -> Rig {
        service.testSkipWorker = false
        service.testDeferReceiveUntil = 0
        let rig = Rig(label, prefix: prefix, suffix: suffix, frameworkClient: true)
        rig.client.candidateRect = syntheticCaret
        rig.type("bhalo")
        check(pendingOptions(rig, timeout: 1.1)?.0.contains("ভালো") == true,
              "known bhalo result ready as a real native panel")
        check(service.testPresentation(for: rig.controller)?.acceptsMouse == true,
              "completed choices really are interactive")
        return rig
    }

    func held(_ rig: Rig) {
        service.testDeferReceiveUntil = ProcessInfo.processInfo.systemUptime + 1.5
        rig.type("b")
        check(service.testPresentation(for: rig.controller)?.holding == true
              && service.current(for: rig.controller) == nil && service.selected(for: rig.controller) == nil,
              "same word can still show old rows, but cannot select them")
    }

    func expectLatestOnly(_ rig: Rig, within time: TimeInterval = 0.12) {
        check(pumpUntil(timeout: time) {
            guard let panel = service.testPresentation(for: rig.controller) else { return false }
            return !panel.holding && !panel.acceptsMouse && drawnStrings(panel.card).contains(rig.shown)
                && !drawnStrings(panel.card).contains("ভালো")
                && service.testSnapshot(for: rig.controller)?.0 == [rig.shown]
        }, "known empty/unpositioned/unavailable result settles to the newest owned literal without old rows")
    }

    do {
        let rig = ready("ranked to staged to ranked without a blank frame", prefix: "🧪", suffix: " Z")
        guard let before = service.testPresentation(for: rig.controller),
              let preview = before.card.accessibilityChildren()?.first as? NSTextField,
              let oldControl = service.testButtons(for: rig.controller).first,
              let oldAction = oldControl.action
        else { fatalError("missing initial native panel or action") }
        let oldWindow = service.testVisibleWindow
        let oldChoices = service.testSnapshot(for: rig.controller)!.0.dropFirst()
        var revokedBeforeHostRead = false
        rig.client.didQueryMark = {
            rig.client.didQueryMark = nil
            revokedBeforeHostRead = service.current(for: rig.controller) == nil
                && !oldControl.isEnabled && oldControl.target == nil && oldControl.action == nil
                && !oldControl.accessibilityPerformPress()
        }

        held(rig)
        check(revokedBeforeHostRead, "old actions and AX press revoked before querying the editor")
        check(!drawnStrings(before.card).contains("Updating suggestions…"),
              "a fast first edit does not flash the busy footer")
        for index in 0..<3 {
            if index > 0 { rig.type(index == 1 ? "a" : "s") }
            let panel = service.testPresentation(for: rig.controller)
            check(panel?.card === before.card && panel?.frame == before.frame
                  && service.testVisibleWindow == oldWindow && panel?.holding == true,
                  "the same panel, card and bounds persist through each edit")
            let labels = drawnStrings(before.card)
            check(preview.stringValue == rig.shown && labels.contains("Preview")
                  && oldChoices.allSatisfy { labels.contains($0) },
                  "literal updates immediately while all previous rendered lines stay visible")
            check(before.card.accessibilityChildren()?.count == 1
                  && before.card.accessibilityChildren()?.first as? NSTextField === preview
                  && service.testButtons(for: rig.controller).isEmpty && panel?.acceptsMouse == false,
                  "held rows have no mouse buttons, AX children or alternate navigation")
            let paintedRows = before.card.subviews.filter { !$0.isHidden }
            check(paintedRows.allSatisfy { $0.alphaValue == 1 }, "no rows are dimmed or faded")
            RunLoop.current.run(until: Date().addingTimeInterval(0.011))
            check(service.testPresentation(for: rig.controller)?.frame == before.frame
                  && oldChoices.allSatisfy { drawnStrings(before.card).contains($0) },
                  "the debounced geometry/submit pass does not blank or shrink the displayed rows")
        }

        _ = NSApplication.shared.sendAction(oldAction, to: oldControl, from: oldControl)
        check(rig.client.inserts == 0, "an already-captured obsolete target/action cannot insert")
        service.testDeferReceiveUntil = 0
        check(pumpUntil(timeout: 0.6) { service.testReceivedCount != nil },
              "latest real worker result is consumed after rapid superseding edits")
        let newest = service.testSnapshot(for: rig.controller)?.0 ?? []
        let after = service.testPresentation(for: rig.controller)
        check(newest.first == rig.shown && newest.contains(pack == nil ? "ভালোবাসা" : "ভালবাসা")
              && !newest.contains("ভালো")
              && !newest.contains("ভালোই") && after?.holding == false && after?.acceptsMouse == true,
              "only the current reading gets fresh word choices")
        check(after?.card === before.card && after?.card.accessibilityChildren()?.first as? NSTextField === preview
              && !drawnStrings(before.card).contains("Updating suggestions…"),
              "fresh choices replace together in the retained card, Preview identity unchanged")
        _ = NSApplication.shared.sendAction(oldAction, to: oldControl, from: oldControl)
        check(rig.client.inserts == 0 && !oldControl.accessibilityPerformPress(),
              "a cached old AX or click action remains inert after the new rows go live")
        let latest = rig.shown
        check(rig.key("\r", code: enter) && rig.client.view.string == "🧪" + latest + " Z"
              && rig.client.inserts == 1, "ordinary Return keeps the revision’s literal and neighboring text")
    }

    for (key, code, tail) in [("\r", enter, ""), (" ", UInt16(kVK_Space), " "), ("", down, "")] {
        let rig = ready("previous deliberate choice cannot be used during refresh")
        check(rig.key("\u{F701}", code: down), "old live dictionary row can be selected")
        held(rig)
        let literal = rig.shown
        let handled = rig.key(key, code: code)
        check(handled == (code != down) && rig.client.view.string == literal + tail
              && rig.client.inserts == 1 && service.testPresentation(for: rig.controller) == nil,
              "Space/Return keep the current literal; Down goes back to ordinary host navigation")
    }

    do {
        let rig = ready("no matches are a completed lookup")
        held(rig)
        rig.type("xyzzvqpx")
        service.testDeferReceiveUntil = 0
        check(pumpUntil(timeout: 0.7) { service.testReceivedCount != nil }
              && service.testReceivedCount == 1, "worker delivered a current count-one response, not a timeout")
        expectLatestOnly(rig)
    }

    do {
        let rig = ready("missing loader drops placeholder")
        held(rig)
        service.testSkipWorker = true
        expectLatestOnly(rig)
        check(service.testReceivedCount == nil, "fallback did not pretend worker returned a result")
    }

    do {
        let rig = ready("refresh watchdog not extended by repeated edits")
        held(rig)
        check(pumpUntil(timeout: 0.11) {
            guard let visible = service.testPresentation(for: rig.controller) else { return false }
            return visible.holding && drawnStrings(visible.card).contains("Updating suggestions…")
        }, "the fixed-size footer explains a longer refresh without changing the rows")
        for i in 0..<8 {
            let tick: String = i.isMultiple(of: 2) ? "\u{7F}" : "b"
            check(rig.key(tick, code: i.isMultiple(of: 2) ? backspace : 0), "still composing the same word")
            RunLoop.current.run(until: Date().addingTimeInterval(0.028))
        }
        expectLatestOnly(rig)
        check(service.testReceivedCount == nil, "unextendible visual hold expires while the current worker is stalled")
    }

    for reason in ["new caret line", "unverified marked range", "unpositioned", "moved selection",
                   "new binding", "late binding", "late caret move", "separate activated controller",
                   "secure", "settings", "layout", "Escape", "host commit"] {
        let rig = ready("staged revocation: " + reason, suffix: " Z")
        held(rig)
        let typed = rig.shown
        var shouldHide = true
        var immediate = false
        var other: Rig?
        switch reason {
        case "new caret line":
            rig.client.candidateRect.origin.y -= 36
            shouldHide = false
        case "unverified marked range":
            rig.client.unknownMarkButKnownCaret = true
            shouldHide = false
        case "unpositioned":
            rig.client.candidateRect = .zero
        case "moved selection":
            rig.client.forcedSelectionRange = NSRange(location: typed.utf16.count + 1, length: 1)
        case "new binding", "late binding", "late caret move":
            if reason != "new binding" {
                RunLoop.current.run(until: Date().addingTimeInterval(0.020))
                check(service.testPresentation(for: rig.controller)?.holding == true,
                      "first geometry/submit pass retained the visible rows before a later change")
            }
            if reason == "late caret move" {
                rig.client.forcedSelectionRange = NSRange(location: typed.utf16.count + 1, length: 1)
            } else {
                other = Rig("new binding before its callback", preactivate: false)
                rig.controller.testFrameworkBoundClient = other?.client
            }
        case "separate activated controller":
            other = Rig("other controller activates before the old deactivation")
            immediate = true
        case "secure":
            rig.controller.secureInput = { true }
            check(!rig.key("x"), "secure input passes through without reading a device key")
            immediate = true
        case "settings":
            prefs.setSuggestions(false)
            immediate = true
        case "layout":
            prefs.setLayout(.avro)
            immediate = true
        case "Escape":
            check(rig.key("", code: esc), "Escape with no selectable row cancels the draft")
            immediate = true
        default:
            rig.controller.commitComposition(rig.client)
            check(rig.client.view.string == typed + " Z" && rig.client.inserts == 1,
                  "a host commit during refresh only writes its own literal")
            immediate = true
        }
        if shouldHide {
            if immediate {
                check(service.testPresentation(for: rig.controller) == nil, "invalid scope hides on the same callback")
            } else {
                check(pumpUntil(timeout: 0.11) { service.testPresentation(for: rig.controller) == nil },
                      "unconfirmed or wrong editor removes the retained window at the next geometry check")
            }
            if reason == "late binding" || reason == "new binding" {
                rig.controller.testFrameworkBoundClient = rig.client
                service.testDeferReceiveUntil = 0
                RunLoop.current.run(until: Date().addingTimeInterval(0.070))
                check(service.testPresentation(for: rig.controller) == nil,
                      "a known A → B → A poll cannot reopen the abandoned result without a new edit")
            }
            check(other?.client.inserts ?? 0 == 0
                  && rig.client.inserts == (reason == "host commit" ? 1 : 0),
                  "revocation never selects or writes an earlier recommendation")
        } else {
            expectLatestOnly(rig)
        }
        prefs.setLayout(.borno)
        prefs.setSuggestions(true)
    }

    do {
        prefs.setChoiceMemory(true)
        prefs.rememberWord(layout: .borno, reading: "bhalo", word: "ভালো")
        let rig = ready("remembered highlight is tied to its exact revision")
        check(service.selected(for: rig.controller)?.text == "ভালো"
              && drawnStrings(service.testPresentation(for: rig.controller)!.card).contains("Remembered"),
              "the exact live remembered choice is highlighted")
        held(rig)
        check(!drawnStrings(service.testPresentation(for: rig.controller)!.card).contains("Remembered"),
              "the retained labels no longer suggest a stale choice is selected")
        let typed = rig.shown
        check(rig.key("\r", code: enter) && rig.client.view.string == typed
              && prefs.preferredWord(layout: .borno, reading: "bhalob", among: ["ভালো"]) == nil,
              "Return during refresh does not pick or learn the earlier remembered word")
        let repeated = ready("same exact reading can still use the real remembered choice")
        check(repeated.key("\r", code: enter) && repeated.client.view.string == "ভালো",
              "a fresh live remembered result still accepts Return")
        prefs.setChoiceMemory(false)
    }

    do {
        service.testSkipWorker = true
        service.testDeferReceiveUntil = 0
        let rig = Rig("old emoji remains visible but not selectable", frameworkClient: true)
        rig.client.candidateRect = syntheticCaret
        rig.type("kanna")
        check(pendingOptions(rig)?.0 == ["কান্না", "😢"], "exact emoji can be available independently")
        held(rig)
        let panel = service.testPresentation(for: rig.controller)
        check(panel?.acceptsMouse == false && panel.map { drawnStrings($0.card).contains("😢") } == true,
              "old emoji is decorative only in the same pending card")
        check(pumpUntil(timeout: 0.11) { service.testPresentation(for: rig.controller)?.holding == false },
              "failed worker and nonmatching new literal promptly remove the old emoji")
        check(service.testSnapshot(for: rig.controller)?.0 == [rig.shown]
              && service.testPresentation(for: rig.controller).map { !drawnStrings($0.card).contains("😢") } == true,
              "only an exact emoji for the current literal can become a choice")
    }
}

do {
    if let folder = ProcessInfo.processInfo.environment["BORNO_PREVIEW_DIRECTORY"],
       let screen = NSScreen.screens.first {
        let caret = NSRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY, width: 1, height: 20)
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        for (theme, label) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            NSAppearance(named: theme)!.performAsCurrentDrawingAppearance {
                let panel = BornoCandidateWindow()
                panel.appearance = NSAppearance(named: theme)
                panel.alphaValue = 0
                defer { panel.orderOut(nil) }

                func capture(_ step: String) {
                    let card = panel.contentView!
                    card.layoutSubtreeIfNeeded()
                    guard let image = card.bitmapImageRepForCachingDisplay(in: card.bounds)
                    else { fatalError("missing refresh bitmap") }
                    card.cacheDisplay(in: card.bounds, to: image)
                    guard let bytes = image.representation(using: .png, properties: [:])
                    else { fatalError("missing refresh PNG") }
                    try! bytes.write(to: directory.appendingPathComponent("candidate-refresh-\(label)-\(step).png"))
                }
                var commits = 0
                let initial: [BornoCandidateRow] = [.typed("ভাল"), .word("ভালো"), .word("ভালোবাসা"),
                                                   .word("ভালোবাসি"), .word("ভালোই")]
                check(panel.present(rows: initial, highlight: 0, caret: caret) { _ in commits += 1 },
                      "the actual AppKit panel opens in both appearances")
                let view = panel.contentView!
                let frame = panel.frame
                let first = view.accessibilityChildren()?.first as? NSTextField
                capture("01-ready")

                panel.revokeChoices(holding: true)
                panel.stageLiteral("ভালবাস")
                panel.showRefreshHint() // the same card after the busy-footer delay
                check(view === panel.contentView && panel.frame == frame && panel.ignoresMouseEvents
                      && first?.stringValue == "ভালবাস" && drawnStrings(view).contains("ভালোই")
                      && view.accessibilityChildren()?.count == 1,
                      "both appearances preserve geometry, old text and only one AX row mid-refresh")
                capture("02-refreshing")

                let fresh: [BornoCandidateRow] = [.typed("ভালবাস"), .word("ভালবাসা"), .word("ভালোবাসা"),
                                                 .word("ভালবাসি"), .word("ভালোবাসি")]
                check(panel.present(rows: fresh, highlight: 0, caret: caret) { _ in commits += 1 }
                      && view === panel.contentView && panel.frame == frame && !panel.ignoresMouseEvents
                      && view.accessibilityChildren()?.count == fresh.count && commits == 0,
                      "both appearances replace all rows at once without reordering the native panel")
                capture("03-current")
            }
        }
    }
}

print("PASS native controller: \(checks) assertions against synthetic IMK clients with AppKit NSTextView")
