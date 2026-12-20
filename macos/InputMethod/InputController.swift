import AppKit
import BornoFFI
import Carbon
import InputMethodKit

/// IMK supplies a controller per input session. Keep unfinished Rust text and
/// native mark ownership together; never write to another input client.
@objc(BornoInputController)
final class BornoInputController: IMKInputController {
    private struct MarkHistory {
        // Exact spans sent to this client at this anchor. A value packs the
        // original and canonically decomposed UTF-16 widths. Fixed storage
        // keeps this guard off the heap and limits how old its evidence is.
        private var recent = SIMD16<UInt32>(repeating: 0)
        private var head = 0
        private var latest: UInt32 = 0
        private(set) var observed = 0

        var maxCurrentWidth: Int { max(Int(latest & 0xFFFF), Int(latest >> 16)) }

        static func widths(_ text: String) -> (exact: Int, decomposed: Int) {
            // Only Bengali output, ASCII literals and explicit joiners are
            // kept in a draft. The five Bengali scalars below are the only
            // Bengali canonical decompositions that expand UTF-16 length.
            var width = 0
            var extra = 0
            for scalar in text.unicodeScalars {
                width += scalar.value > 0xFFFF ? 2 : 1
                switch scalar.value {
                case 0x09CB, 0x09CC, 0x09DC, 0x09DD, 0x09DF: extra += 1
                default: break
                }
            }
            return (width, width + extra)
        }

        mutating func record(_ text: String) -> Int {
            let width = Self.widths(text)
            if let exact = UInt16(exactly: width.exact),
               let decomposed = UInt16(exactly: width.decomposed), exact > 0 {
                let packed = UInt32(exact) | (UInt32(decomposed) << 16)
                if latest != packed {
                    latest = packed
                    recent[head] = packed
                    head = (head + 1) & 15
                }
            }
            return width.exact
        }

        mutating func acknowledge(_ width: Int) { observed = width }

        func knows(_ width: Int) -> Bool {
            guard let length = UInt16(exactly: width), length != 0 else { return false }
            if observed == width || Self.matches(length, in: latest) { return true }
            for index in 0..<16 {
                if Self.matches(length, in: recent[index]) { return true }
            }
            return false
        }

        private static func matches(_ width: UInt16, in packed: UInt32) -> Bool {
            UInt32(width) == packed & 0xFFFF || UInt32(width) == packed >> 16
        }
    }

    private struct Draft {
        var anchor: Int?
        var text: String = ""
        var history = MarkHistory()
        var provisionalUpdates = 0
        var revision: UInt64 = 0
    }

    private struct RetiredMark {
        let anchor: Int
        let oldWidths: MarkHistory
        let nextStart: Int
        let decomposedNextStart: Int
        // A short hand-off only: a new/missing report or different selection
        // invalidates the evidence immediately, and focus changes clear it.
        var readsLeft = 4
        let committed: Bool
        let retiredAt: TimeInterval

        func beginsAt(_ position: Int) -> Bool {
            position == nextStart || position == decomposedNextStart
        }
    }

    /// Geometry only, retained briefly across explicit reactivation of this
    /// very same IMK client object. Neither a draft nor a search survives.
    private struct SuspendedHandoff {
        let client: AnyObject
        let mark: RetiredMark
        let expiry: TimeInterval
    }

    private static let resumeWindow: TimeInterval = 0.45
    private enum State { case awaitingClient, awaitingConfirmedBinding, active, suspended, closed }
    private enum MarkReport { case none, unavailable, range(NSRange) }

    private static let currentMarkOrCaret = NSRange(location: NSNotFound, length: NSNotFound)
    private var state = State.awaitingClient
    // Keep the same proxy alive while active, then release it on deactivate.
    private var clientObject: AnyObject?
    private let preferences = BornoPreferences.shared
    private var activeLayout = BornoPreferences.shared.snapshot.layout
    private var bridge = BornoBridge(layout: BornoPreferences.shared.snapshot.layout)
    private var draft: Draft?
    private var retiredMark: RetiredMark?
    private var handoff: SuspendedHandoff?
    private var handoffTimer: Timer?
    private var epoch: UInt64 = 0
    private var inHostTransaction = false
    // A host can deliver another key while answering a read-only geometry
    // request. The read is expendable; that key is not. True edit/commit
    // calls still keep their original reentrancy guard.
    private var readingCandidateGeometry = false
    private let candidates = BornoCandidateService.shared
    private let trace = BornoDiagnostics.shared
    private lazy var candidateSession = candidates.allocateSession()

    // A conservative fallback when macOS reports Secure Event Input. The
    // public signal is session-wide; no field contents are queried.
    #if BORNO_TESTING
    var secureInput: () -> Bool = { false }
    var testFrameworkBoundClient: AnyObject?
    var handoffClock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    #else
    private let handoffClock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private let secureInput: () -> Bool = { IsSecureEventInputEnabled() }
    #endif

    deinit {
        if Thread.isMainThread { candidates.dismissIfOrphaned() }
    }

    override func menu() -> NSMenu! {
        let menu = NSMenu(title: "Borno")
        menu.autoenablesItems = false
        func item(_ text: String, action: Selector, enabled: Bool = true) {
            let entry = NSMenuItem(title: text, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled
            menu.addItem(entry)
        }
        let layouts = NSMenu(title: "Typing layout")
        layouts.autoenablesItems = false
        let options: [(BornoLayout, Selector)] = [
            (.borno, #selector(pickBorno(_:))), (.avro, #selector(pickAvro(_:))),
            (.khiproClassic, #selector(pickKhipro(_:))), (.national, #selector(pickNational(_:))),
            (.nationalVowels, #selector(pickNationalVowels(_:))),
            (.probhat, #selector(pickProbhat(_:))), (.latin, #selector(pickLatin(_:))),
        ]
        for (profile, action) in options {
            let entry = NSMenuItem(title: profile.title, action: action, keyEquivalent: "")
            entry.target = self
            entry.state = preferences.snapshot.layout == profile ? .on : .off
            layouts.addItem(entry)
        }
        let grouping = NSMenuItem(title: "Typing layout", action: nil, keyEquivalent: "")
        grouping.submenu = layouts
        menu.addItem(grouping)
        item("Borno Preferences…", action: #selector(openPreferences(_:)))
        item("Layout Guide…", action: #selector(openLayoutGuide(_:)))
        let emoji = NSMenuItem(title: "Emoji suggestions", action: #selector(toggleEmojiSuggestions(_:)),
                               keyEquivalent: "")
        emoji.target = self
        emoji.isEnabled = preferences.snapshot.suggestions
        emoji.state = preferences.snapshot.emojiSuggestions ? .on : .off
        menu.addItem(emoji)
        menu.addItem(.separator())
        let diagnostics = NSMenu(title: "Test diagnostics")
        diagnostics.autoenablesItems = false
        func diagnostic(_ title: String, _ action: Selector, _ enabled: Bool) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled
            diagnostics.addItem(entry)
        }
        diagnostic("Start 45-Second Test Diagnostics", #selector(startTestDiagnostics(_:)), !trace.recording)
        diagnostic(trace.recording ? "Stop and View Test Diagnostics…" : "View Test Diagnostics…",
                   #selector(viewTestDiagnostics(_:)), trace.hasReport)
        diagnostic("Clear Test Diagnostics", #selector(clearTestDiagnostics(_:)), trace.hasReport)
        let tools = NSMenuItem(title: "Test diagnostics", action: nil, keyEquivalent: "")
        tools.submenu = diagnostics
        menu.addItem(tools)
        return menu
    }

    // IMK may pass a command dictionary. Do not inspect its client identity.
    @objc private func pickBorno(_ sender: Any?) { chooseLayout(.borno) }
    @objc private func pickAvro(_ sender: Any?) { chooseLayout(.avro) }
    @objc private func pickKhipro(_ sender: Any?) { chooseLayout(.khiproClassic) }
    @objc private func pickNational(_ sender: Any?) { chooseLayout(.national) }
    @objc private func pickNationalVowels(_ sender: Any?) { chooseLayout(.nationalVowels) }
    @objc private func pickProbhat(_ sender: Any?) { chooseLayout(.probhat) }
    @objc private func pickLatin(_ sender: Any?) { chooseLayout(.latin) }

    private func chooseLayout(_ layout: BornoLayout) {
        if Thread.isMainThread { preferences.setLayout(layout) }
    }

    @objc private func openPreferences(_ sender: Any?) {
        if Thread.isMainThread { preferences.show() }
    }

    @objc private func openLayoutGuide(_ sender: Any?) {
        if Thread.isMainThread {
            BornoGuideWindows.fromInputMenu(layout: preferences.snapshot.layout)
        }
    }

    @objc private func toggleEmojiSuggestions(_ sender: Any?) {
        guard Thread.isMainThread, preferences.snapshot.suggestions else { return }
        preferences.setEmojiSuggestions(!preferences.snapshot.emojiSuggestions)
    }

    // IMK can pass a command dictionary here. Do not inspect it.
    @objc private func startTestDiagnostics(_ sender: Any?) {
        guard Thread.isMainThread, !secureInput() else { return }
        trace.start(bindingActive: state == .active)
    }

    @objc private func viewTestDiagnostics(_ sender: Any?) {
        if Thread.isMainThread { trace.showReport() }
    }

    @objc private func clearTestDiagnostics(_ sender: Any?) {
        if Thread.isMainThread { trace.clear() }
    }

    override func activateServer(_ sender: Any!) {
        guard Thread.isMainThread, state != .closed else { return }
        if secureInput() {
            trace.stop(.captureStoppedSecure)
            candidates.secureInputBegan()
        }
        trace.record(.activationCalled)
        let requested = host(from: sender)?.object
        // Sender-less activations can still bind a different current client.
        // An unbound explicit activation may wait for IMK to confirm the
        // first event's target, but a suspended callback cannot self-activate.
        guard let object = requested ?? frameworkBoundClient() else {
            if state == .suspended { state = .awaitingConfirmedBinding }
            trace.record(.bindingPending)
            return
        }
        candidates.activated(self)
        if state == .active, clientObject === object { return }
        let ownRetiredMark: RetiredMark?
        if (state == .suspended || state == .awaitingConfirmedBinding), let handoff,
           handoff.client === object, handoffClock() <= handoff.expiry, !secureInput() {
            ownRetiredMark = handoff.mark
        } else {
            ownRetiredMark = nil
        }
        clearHandoff()
        invalidateComposition()
        epoch &+= 1
        clientObject = object
        state = .active
        retiredMark = ownRetiredMark
        trace.record(.bindingConfirmed)
    }

    private func frameworkBoundClient() -> AnyObject? {
        #if BORNO_TESTING
        if let tested = host(from: testFrameworkBoundClient) { return tested.object }
        #endif
        return host(from: client())?.object
    }

    override func deactivateServer(_ sender: Any!) {
        guard Thread.isMainThread,
              let host = host(from: sender) ?? host(from: frameworkBoundClient()),
              isOwner(host.object, epoch: epoch) else { return }
        let endingEpoch = epoch
        if secureInput() { trace.stop(.captureStoppedSecure) }
        trace.record(.deactivated)
        candidates.dismiss(for: self)
        if !inHostTransaction {
            _ = transact(.finalize, client: host.client, object: host.object)
        }
        if isOwner(host.object, epoch: endingEpoch) {
            let lastCommit = !secureInput() ? retiredMark : nil
            stop(as: .suspended)
            if let lastCommit, lastCommit.committed, lastCommit.readsLeft > 0 {
                keepHandoff(lastCommit, client: host.object)
            }
        }
    }

    private func keepHandoff(_ mark: RetiredMark, client: AnyObject) {
        let expiry = mark.retiredAt + Self.resumeWindow
        let remaining = expiry - handoffClock()
        guard remaining > 0 else { return }
        handoff = SuspendedHandoff(client: client, mark: mark, expiry: expiry)
        let timer = Timer(timeInterval: remaining, target: self, selector: #selector(expireHandoff(_:)),
                          userInfo: nil, repeats: false)
        handoffTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func expireHandoff(_ timer: Timer) {
        if handoffTimer === timer { clearHandoff() }
    }

    private func clearHandoff() {
        handoffTimer?.invalidate()
        handoffTimer = nil
        handoff = nil
    }

    override func inputControllerWillClose() {
        guard Thread.isMainThread else { return }
        stop(as: .closed)
    }

    override func commitComposition(_ sender: Any!) {
        guard Thread.isMainThread, let host = host(from: sender),
              isOwner(host.object, epoch: epoch) else { return }
        if secureInput() { trace.stop(.captureStoppedSecure) }
        trace.record(.hostCommit)
        candidates.dismiss(for: self)
        _ = transact(.finalize, client: host.client, object: host.object)
    }

    override func cancelComposition() {
        guard Thread.isMainThread, let host = host(from: clientObject),
              isOwner(host.object, epoch: epoch) else { return }
        candidates.dismiss(for: self)
        _ = transact(.escape, client: host.client, object: host.object)
    }

    override func composedString(_ sender: Any!) -> Any! {
        guard Thread.isMainThread, !secureInput(), let object = host(from: sender)?.object,
              isOwner(object, epoch: epoch) else { return "" as NSString }
        return (draft?.text ?? "") as NSString
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard Thread.isMainThread, let event, event.type == .keyDown else { return false }
        if secureInput() {
            trace.stop(.captureStoppedSecure)
            candidates.secureInputBegan()
            if !inHostTransaction, let host = host(from: sender), isOwner(host.object, epoch: epoch) {
                invalidateComposition()
            }
            return false
        }
        trace.record(.keyDelivered)
        var consumed = false
        defer { trace.record(consumed ? .keyConsumed : .keyPassed) }
        guard !inHostTransaction else { trace.record(.editReentrant); return false }
        guard let host = host(from: sender) else { trace.record(.noCurrentClient); return false }
        // A first event may precede explicit activation; a late event after
        // deactivation never implicitly opens a new session.
        if state == .awaitingClient {
            activateServer(sender)
        } else if state == .awaitingConfirmedBinding || (state == .active && clientObject !== host.object) {
            // Accept only the exact new endpoint already bound by IMK, never
            // a sender claiming the same bundle ID, field name, or geometry.
            guard frameworkBoundClient() === host.object else { trace.record(.wrongBinding); return false }
            activateServer(sender)
        }
        guard isOwner(host.object, epoch: epoch) else { trace.record(.wrongBinding); return false }
        if secureInput() {
            trace.stop(.captureStoppedSecure)
            invalidateComposition()
            return false
        }
        guard synchronizeLayout(client: host.client, object: host.object) else { return false }
        if activeLayout == .latin { return false }
        let expectedEpoch = epoch
        let key = normalize(event)
        if event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
           let shown = candidates.current(for: self) {
            switch event.keyCode {
            case UInt16(kVK_DownArrow), UInt16(kVK_UpArrow):
                let direction = event.keyCode == UInt16(kVK_DownArrow) ? 1 : -1
                if let geometry = candidateAnchor(for: shown), geometry.alternatesAllowed,
                   isOwner(host.object, epoch: shown.activation),
                   candidates.move(for: self, delta: direction, at: geometry.rect) {
                    consumed = true
                    return true
                }
            case UInt16(kVK_Escape):
                if candidates.selected(for: self) != nil {
                    // First Escape exits deliberate candidate browsing. The
                    // word remains under composition. Another Escape cancels it.
                    candidates.dismiss(for: self)
                    consumed = true
                    return true
                }
            case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
                if case .enter = key, let choice = candidates.selected(for: self) {
                    candidates.dismiss(for: self)
                    consumed = transact(key, client: host.client, object: host.object,
                                        securedAtEntry: true, candidate: choice)
                    return consumed
                }
            default: break
            }
        }
        guard isOwner(host.object, epoch: expectedEpoch) else { return false }
        switch key {
        case .text where Self.couldBePhonetic(key), .physical, .backspace:
            candidates.beginEdit(for: self)
            defer { candidates.endEdit(for: self) }
            consumed = transact(key, client: host.client, object: host.object, securedAtEntry: true)
        default:
            candidates.dismiss(for: self)
            consumed = transact(key, client: host.client, object: host.object, securedAtEntry: true)
        }
        return consumed
    }

    /// Reconcile on the owning event, not from a global preferences handler.
    /// A word already displayed by the old layout can only be finalized in
    /// its original client. Never reinterpret its stored keys in the new mode.
    private func synchronizeLayout(client: any IMKTextInput, object: AnyObject) -> Bool {
        let wanted = preferences.snapshot.layout
        if activeLayout == wanted { return true }
        let savedEpoch = epoch
        if draft != nil { _ = transact(.finalize, client: client, object: object) }
        guard isOwner(object, epoch: savedEpoch), !secureInput(),
              preferences.snapshot.layout == wanted, let replacement = BornoBridge(layout: wanted)
        else { return false }
        candidates.dismiss(for: self)
        draft = nil
        activeLayout = wanted
        bridge = replacement
        // A fresh Rust handle starts its revision at zero; it must not share
        // candidate identity with the previous handle of this native client.
        epoch &+= 1
        return true
    }

    /// The optional worker sees the Rust snapshot, never a host object or any
    /// value read from the document. English/mixed drafts are not previews.
    func candidateSource(for stamp: BornoCandidateStamp) -> BornoCandidateInput? {
        if secureInput() { trace.stop(.captureStoppedSecure); return nil }
        let settings = preferences.snapshot
        guard !activeLayout.isFixed, settings.suggestions, settings.layout == activeLayout,
              settings.generation == stamp.settings,
              !inHostTransaction, state == .active, clientObject != nil,
              candidateSession == stamp.session, epoch == stamp.activation, let bridge,
              let draft, draft.revision == stamp.composition, Self.canPreview(draft.text)
        else { return nil }
        return BornoCandidateInput(bridge: bridge, literal: draft.text, emojiEnabled: settings.emojiSuggestions)
    }

    /// A panel button has no IMK event sender. Reconfirm the exact bound
    /// client and require a valid, live owned mark, or write nothing.
    func commitClickedCandidate(_ choice: BornoCandidateChoice) -> Bool {
        guard Thread.isMainThread, candidateSource(for: choice.stamp) != nil,
              let host = host(from: clientObject), frameworkBoundClient() === host.object,
              isOwner(host.object, epoch: choice.stamp.activation) else { return false }
        let applied = transact(.enter, client: host.client, object: host.object,
                               candidate: choice, requireCandidate: true)
        if applied { candidates.dismiss(for: self) }
        return applied
    }

    private static func canPreview(_ text: String) -> Bool {
        var bengali = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0980...0x09FF: bengali = true
            case 0x0964, 0x0965, 0x200C, 0x200D: continue
            default: return false
            }
        }
        return bengali
    }

    func candidateAnchor(for stamp: BornoCandidateStamp) -> BornoCandidateGeometry? {
        guard !readingCandidateGeometry, candidateSource(for: stamp) != nil,
              let host = host(from: clientObject), var prior = draft else { return nil }
        readingCandidateGeometry = true
        defer { readingCandidateGeometry = false }
        func current() -> Bool {
            !secureInput() && isOwner(host.object, epoch: stamp.activation)
                && draft?.revision == stamp.composition
                && preferences.snapshot.generation == stamp.settings
        }
        func sameBinding() -> Bool {
            let bound = frameworkBoundClient()
            // A known new platform binding revokes the panel even if its
            // normal activation callback has not arrived yet.
            guard current() else { return false }
            if let bound, bound !== host.object {
                // A confirmed rebind is not a missing rectangle. Do not
                // leave a result alive through a quick A → B → A switch.
                candidates.dismiss(for: self)
                return false
            }
            return true
        }
        guard sameBinding() else { return nil }

        let report = Self.report(host.client.markedRange())
        guard current() else { return nil }
        let rawSelection = host.client.selectedRange()
        guard current() else { return nil }
        let selection = Self.valid(rawSelection) ? rawSelection : nil
        guard selection != nil || rawSelection.location == NSNotFound else { return nil }

        let verifiedSpan: NSRange?
        switch report {
        case .range(let span):
            // Some AppKit clients select their whole unfinished word. Only
            // that exact, independently owned marked span may count.
            guard Self.candidateSelection(selection, equalsOrWithin: span),
                  Self.stillOwned(&prior, report: report, selection: selection, canContinue: false)
            else { return nil }
            draft?.history.acknowledge(span.length)
            verifiedSpan = span
        case .unavailable:
            // A native current caret at our known endpoint can anchor a
            // literal-only preview, but cannot authorize an alternate edit.
            guard let selection, selection.length == 0, let start = prior.anchor, selection.location >= start,
                  selection.location == start || prior.history.knows(selection.location - start)
            else { return nil }
            verifiedSpan = nil
        case .none:
            // Some bridges initially answer "no mark" even though their
            // caret already moved to the exact endpoint we just rendered.
            // Preview only while that mark has never been acknowledged.
            guard prior.history.observed == 0, let selection, selection.length == 0, let start = prior.anchor,
                  selection.location > start, prior.history.knows(selection.location - start) else { return nil }
            verifiedSpan = nil
        }

        var ranges: [NSRange] = []
        if let span = verifiedSpan {
            ranges.append(NSRange(location: NSMaxRange(span), length: 0))
            ranges.append(span)
        }
        if let selection, !ranges.contains(selection) { ranges.append(selection) }
        for range in ranges {
            let rect = host.client.firstRect(forCharacterRange: range, actualRange: nil)
            guard current() else { return nil }
            if Self.usableCaret(rect) {
                guard sameBinding() else { return nil }
                return BornoCandidateGeometry(rect: rect.standardized, alternatesAllowed: verifiedSpan != nil)
            }
        }

        // Unlike firstRect(forCharacterRange:), this IMK index is relative
        // to the inline composition. Zero is also the prescribed fallback
        // when there is no inline range. An absolute index fails after text.
        var line = NSRect.zero
        _ = host.client.attributes(forCharacterIndex: 0, lineHeightRectangle: &line)
        guard Self.usableCaret(line), sameBinding() else { return nil }
        return BornoCandidateGeometry(rect: line.standardized, alternatesAllowed: verifiedSpan != nil)
    }

    private static func candidateSelection(_ selection: NSRange?, equalsOrWithin owned: NSRange) -> Bool {
        guard let selection else { return true } // still requires independent mark ownership
        return selection.length == 0 || selection == owned
    }

    private static func usableCaret(_ rect: NSRect) -> Bool {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.width.isFinite, rect.height.isFinite,
              !rect.origin.x.isSubnormal, !rect.origin.y.isSubnormal, !rect.width.isSubnormal,
              rect.height >= 1, rect.height <= 256, abs(rect.width) <= 4096 else { return false }
        let coordinate = NSPoint(x: rect.midX, y: rect.midY)
        return NSScreen.screens.contains { $0.frame.contains(coordinate) }
    }


    private func normalize(_ event: NSEvent) -> BornoKey {
        let modifiers = event.modifierFlags
        if !modifiers.intersection([.command, .control, .function]).isEmpty { return .finalize }
        if activeLayout.isFixed {
            if activeLayout == .nationalVowels && modifiers.intersection([.option, .shift]).isEmpty {
                switch event.keyCode {
                case UInt16(kVK_Delete): return .backspace
                case UInt16(kVK_Escape): return .escape
                default: break // Remaining controls finalize and still reach the host.
                }
            }
            if !modifiers.contains(.option) && server()?.lastKeyEventWasDeadKey() == true { return .finalize }
            guard let stroke = BornoPhysicalKey.stroke(for: event) else { return .finalize }
            return .physical(stroke.key, stroke.layer)
        }
        if modifiers.contains(.option) || server()?.lastKeyEventWasDeadKey() == true { return .finalize }
        switch event.keyCode {
        case UInt16(kVK_Delete): return .backspace
        case UInt16(kVK_Escape): return .escape
        case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter): return .enter
        case UInt16(kVK_Tab), UInt16(kVK_LeftArrow), UInt16(kVK_RightArrow),
             UInt16(kVK_UpArrow), UInt16(kVK_DownArrow), UInt16(kVK_Home),
             UInt16(kVK_End), UInt16(kVK_PageUp), UInt16(kVK_PageDown), UInt16(kVK_ForwardDelete):
            return .finalize
        default:
            guard let characters = event.characters, !characters.isEmpty,
                  characters.utf8.prefix(Int(BORNO_MAX_EVENT_BYTES) + 1).count <= Int(BORNO_MAX_EVENT_BYTES)
            else { return .finalize }
            return .text(characters)
        }
    }

    private func transact(_ key: BornoKey, client: any IMKTextInput, object: AnyObject,
                          securedAtEntry: Bool = false, candidate: BornoCandidateChoice? = nil,
                          requireCandidate: Bool = false) -> Bool {
        guard !inHostTransaction, let bridge, isOwner(object, epoch: epoch) else { return false }
        guard securedAtEntry || !secureInput() else {
            invalidateComposition()
            return false
        }
        let canStart = Self.couldBePhonetic(key)
        guard draft != nil || canStart else { return false }
        inHostTransaction = true
        defer { inHostTransaction = false }
        let expectedEpoch = epoch

        // Query only BEFORE a text mutation. IMK can queue a mark update
        // until we return from handle(_:client:). Reading it back in this
        // same callback originally stranded the first mark and lost the word.
        let rawReport = Self.report(client.markedRange())
        guard isOwner(object, epoch: expectedEpoch) else { trace.record(.clientChanged); return false }
        let rawSelection = client.selectedRange()
        guard isOwner(object, epoch: expectedEpoch) else { trace.record(.clientChanged); return false }
        let selection = Self.valid(rawSelection) ? rawSelection : nil
        let reported = resolveRetiredReport(rawReport, selection: selection)

        var before = draft
        if var prior = before {
            if Self.stillOwned(&prior, report: reported, selection: selection, canContinue: canStart) {
                before = prior
            } else {
                invalidateComposition()
                if activeLayout == .nationalVowels, let selection, selection.length > 0 {
                    // A moved selection is not the destination of a refused or
                    // retired hasanta. Let the host handle this event.
                    trace.record(.unknownSelection)
                    return false
                }
                before = nil
            }
        }
        if before == nil {
            // If the host removed our old mark, a valid incoming letter can
            // begin a fresh word instead of leaking out as raw Latin.
            guard canStart else { return false }
            if case .range = reported { trace.record(.foreignMark); return false }
            if let selection, selection.length > 0 {
                // Normal typing replaces a selected range when the host
                // confirms there is no mark; don't guess if it's unknown.
                guard case .none = reported else { trace.record(.unknownSelection); return false }
            }
            guard client.supportsUnicode() else { trace.record(.unsupportedHost); return false }
            guard isOwner(object, epoch: expectedEpoch) else { trace.record(.clientChanged); return false }
        }

        guard !secureInput() else {
            trace.stop(.captureStoppedSecure)
            invalidateComposition()
            return false
        }
        if requireCandidate {
            // The platform read can itself switch focus. For a click, no
            // delivered IMK event establishes the target, so confirm again
            // after the range reads, before touching even the reducer.
            guard frameworkBoundClient() === object, isOwner(object, epoch: expectedEpoch),
                  !secureInput() else { return false }
        }
        let explicitChoice: String?
        if let candidate, candidate.stamp.session == candidateSession,
           candidate.stamp.activation == expectedEpoch,
           candidate.stamp.composition == before?.revision,
           preferences.snapshot.suggestions, candidate.stamp.settings == preferences.snapshot.generation,
           case .enter = key,
           case .range(let owned) = reported,
           selection != nil || rawSelection.location == NSNotFound,
           Self.candidateSelection(selection, equalsOrWithin: owned) {
            explicitChoice = candidate.text
        } else {
            guard !requireCandidate else { return false }
            explicitChoice = nil
        }
        // Capture only the accepted candidate's own reading, before the
        // reducer consumes it. Ordinary typing never enters a persistent map.
        let learnReading = preferences.snapshot.choiceMemory && candidate?.learnable == true
            && explicitChoice != nil ? before.flatMap { bridge.choiceReading(revision: $0.revision) } : nil
        guard let edit = bridge.step(key) else {
            trace.record(.reducerFailure)
            self.bridge = nil
            draft = nil
            retiredMark = nil
            return false
        }
        let anchor = before?.anchor ?? selection?.location
        switch edit.operation {
        case BORNO_EDIT_NONE:
            draft = edit.pending ? (before ?? Draft(anchor: anchor)) : nil
        case BORNO_EDIT_MARK:
            var next = before ?? Draft(anchor: anchor)
            let units = next.history.record(edit.text)
            guard edit.pending, units > 0, (anchor ?? 0) < Int.max - next.history.maxCurrentWidth else {
                invalidateComposition()
                return false
            }
            next.anchor = anchor
            next.text = edit.text
            next.revision = edit.revision
            draft = next
            trace.record(.composing)
            client.setMarkedText(edit.text as NSString, selectionRange: NSRange(location: units, length: 0),
                                 replacementRange: Self.currentMarkOrCaret)
            // Never query geometry or run a lookup inside this host callback.
            let settings = preferences.snapshot
            if isOwner(object, epoch: expectedEpoch), draft?.revision == edit.revision,
               !activeLayout.isFixed, settings.suggestions, settings.layout == activeLayout,
               Self.canPreview(edit.text) {
                let sameAnchor = before?.anchor != nil && before?.anchor == anchor && before?.text.isEmpty == false
                candidates.schedule(for: self, snapshot: BornoCandidateStamp(
                    session: candidateSession, activation: expectedEpoch, composition: edit.revision,
                    settings: settings.generation),
                    literal: edit.text, sameDraftAnchor: sameAnchor)
            }
        case BORNO_EDIT_CLEAR_MARK:
            candidates.dismiss(for: self)
            if draft?.text.isEmpty == false {
                // With neither an observed mark nor a known collapsed caret,
                // an empty replacement could delete an unrelated selection.
                guard Self.canClear(report: reported, selection: selection) else {
                    invalidateComposition()
                    return false
                }
                rememberRetiredMark(before, committed: "")
                draft = edit.pending ? Draft(anchor: anchor) : nil
                trace.record(.compositionCleared)
                client.setMarkedText("" as NSString, selectionRange: NSRange(location: 0, length: 0),
                                     replacementRange: Self.currentMarkOrCaret)
            } else {
                draft = edit.pending ? Draft(anchor: anchor) : nil
            }
        case BORNO_EDIT_INSERT:
            guard !edit.text.isEmpty else { invalidateComposition(); return false }
            candidates.dismiss(for: self)
            // Reset before invoking the client in case it asks for another commit.
            let finalText: String
            if let explicitChoice {
                finalText = explicitChoice
                trace.record(.alternateCommit)
            } else {
                finalText = edit.text
                trace.record(.literalCommit)
            }
            rememberRetiredMark(before, committed: finalText)
            draft = nil
            client.insertText(finalText as NSString, replacementRange: Self.currentMarkOrCaret)
            if let reading = learnReading, let candidate, explicitChoice == finalText,
               !secureInput(), isOwner(object, epoch: expectedEpoch),
               preferences.snapshot.generation == candidate.stamp.settings {
                preferences.rememberWord(layout: activeLayout, reading: reading, word: finalText)
            }
        default:
            invalidateComposition()
            return false
        }
        return edit.consumed
    }

    private func rememberRetiredMark(_ previous: Draft?, committed: String) {
        guard let previous, !previous.text.isEmpty, let anchor = previous.anchor else {
            retiredMark = nil
            return
        }
        let widths = MarkHistory.widths(committed)
        guard anchor <= Int.max - widths.decomposed else {
            retiredMark = nil
            return
        }
        retiredMark = RetiredMark(anchor: anchor, oldWidths: previous.history,
                                  nextStart: anchor + widths.exact,
                                  decomposedNextStart: anchor + widths.decomposed,
                                  committed: !committed.isEmpty, retiredAt: handoffClock())
    }

    private func resolveRetiredReport(_ report: MarkReport, selection: NSRange?) -> MarkReport {
        guard var old = retiredMark else { return report }
        guard old.readsLeft > 0, case .range(let span) = report,
              span.location == old.anchor, old.oldWidths.knows(span.length),
              let selection, selection.length == 0 else {
            retiredMark = nil
            return report
        }
        let atNextStart = old.beginsAt(selection.location)
        let inNextDraft: Bool
        if let draft, let start = draft.anchor, old.beginsAt(start) {
            inNextDraft = Self.consistentCaret(selection, anchor: start,
                                               width: draft.history.maxCurrentWidth, history: draft.history)
        } else {
            inNextDraft = false
        }
        guard atNextStart || inNextDraft else {
            retiredMark = nil
            return report
        }
        old.readsLeft -= 1
        retiredMark = old.readsLeft == 0 ? nil : old
        // The exact old mark was retired by our own insert/clear in this
        // active session. Treat this stale report as unavailable geometry.
        // The native host still controls the actual replacement range.
        return .unavailable
    }

    private static func stillOwned(
        _ prior: inout Draft, report: MarkReport, selection: NSRange?, canContinue: Bool
    ) -> Bool {
        if prior.text.isEmpty {
            if case .range = report { return false }
            guard let selection else { return true }
            return selection.length == 0 && (prior.anchor == nil || selection.location == prior.anchor)
        }
        switch report {
        case .range(let span):
            guard (prior.anchor == nil || prior.anchor == span.location),
                  prior.history.knows(span.length) else { return false }
            // The mark and caret can be reported asynchronously. Accept a
            // previous collapsed caret only at an exact known mark endpoint;
            // an unrelated selection or guessed replacement is not allowed.
            guard consistentCaret(selection, anchor: span.location,
                                  width: max(span.length, prior.history.maxCurrentWidth),
                                  history: prior.history) else { return false }
            prior.anchor = span.location
            prior.history.acknowledge(span.length)
            prior.provisionalUpdates = 0
            return true
        case .unavailable:
            // Hosts can omit TSM range reporting altogether. Stay bound to
            // this controller/client and use only its native mark sentinel,
            // never a guessed document replacement range.
            guard let selection else { return true }
            guard selection.length == 0 else { return false }
            guard let anchor = prior.anchor else { return true }
            return consistentCaret(selection, anchor: anchor,
                                   width: prior.history.maxCurrentWidth, history: prior.history)
        case .none:
            // An absent verified mark was removed by the host. Also never
            // commit or erase an invisible, never-confirmed mark. Admit one
            // extra content update if the host still reports the old anchor.
            guard prior.history.observed == 0, prior.provisionalUpdates == 0, canContinue,
                  let selection, selection.length == 0, selection.location == prior.anchor else { return false }
            prior.provisionalUpdates += 1
            return true
        }
    }

    private static func consistentCaret(_ selection: NSRange?, anchor: Int, width: Int, history: MarkHistory) -> Bool {
        guard let selection else { return true }
        guard selection.location >= anchor, anchor <= Int.max - width else { return false }
        if NSMaxRange(selection) <= anchor + width { return true }
        return selection.length == 0 && history.knows(selection.location - anchor)
    }

    private static func canClear(report: MarkReport, selection: NSRange?) -> Bool {
        if case .range = report { return true }
        return selection?.length == 0
    }

    private static func report(_ range: NSRange) -> MarkReport {
        // The SDK distinguishes no mark from unavailable document access.
        if range.location == NSNotFound, range.length == 0 { return .none }
        guard valid(range) else { return .unavailable }
        return range.length == 0 ? .none : .range(range)
    }

    private func host(from sender: Any?) -> (object: AnyObject, client: any IMKTextInput)? {
        guard let client = sender as? any IMKTextInput else { return nil }
        return (client as AnyObject, client)
    }

    private func isOwner(_ object: AnyObject, epoch expected: UInt64) -> Bool {
        state == .active && clientObject === object && epoch == expected
    }

    private func invalidateComposition() {
        candidates.dismiss(for: self)
        draft = nil
        retiredMark = nil
        if let bridge, bridge.step(.reset) == nil { self.bridge = nil }
    }

    private func stop(as next: State) {
        clearHandoff()
        invalidateComposition()
        epoch &+= 1
        clientObject = nil
        state = next
    }

    private static func valid(_ range: NSRange) -> Bool {
        range.location >= 0 && range.length >= 0
            && range.location != NSNotFound && range.length < NSNotFound
            && range.location <= Int.max - range.length
    }

    private static func couldBePhonetic(_ key: BornoKey) -> Bool {
        if case .physical = key { return true }
        guard case .text(let text) = key, text.utf8.count == 1, let byte = text.utf8.first else {
            return false
        }
        // Rust alone determines which letters, digits and operators are phonetic.
        return (0x21...0x7E).contains(byte)
    }
}
