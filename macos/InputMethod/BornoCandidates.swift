import AppKit
import BornoFFI
import QuartzCore

struct BornoCandidateInput {
    let bridge: BornoBridge
    let literal: String
    let emojiEnabled: Bool
}

struct BornoCandidateRow: Equatable {
    enum Kind: Equatable {
        case typed, word, emoji(String)
    }

    let text: String
    let kind: Kind

    static func typed(_ text: String) -> Self { Self(text: text, kind: .typed) }
    static func word(_ text: String) -> Self { Self(text: text, kind: .word) }

    var spoken: String {
        switch kind {
        case .typed: "Preview: \(text)"
        case .word: text
        case .emoji(let title): "Emoji: \(title), \(text)"
        }
    }
}

struct BornoCandidateGeometry {
    let rect: NSRect
    let alternatesAllowed: Bool
}

struct BornoCandidateChoice {
    let stamp: BornoCandidateStamp
    let text: String
    let learnable: Bool // deliberate click/arrow acceptance of a word, never mere preselection
}

/// One mailbox and one panel. The pending query holds only a revision, and
/// the controller reference is weak. Optional worker startup happens after
/// the first verified literal preview, not during IMK or Swift startup.
final class BornoCandidateService: NSObject {
    static let shared = BornoCandidateService()

    private let trace = BornoDiagnostics.shared
    private var worker: OpaquePointer?
    private var triedWorker = false
    private weak var owner: BornoInputController?
    private var stamp: BornoCandidateStamp?
    private var request: Timer?
    private var sessionCounter: UInt64 = 0
    // Only current, actionable rows live here. A short-lived visual
    // placeholder retains the previous views, with no action or AX children.
    private var rows: [BornoCandidateRow] = []
    private struct HeldRows {
        let source: BornoCandidateStamp
        let line: NSRect
        let expiry: Timer
        let deadline: TimeInterval
        var recheckAfter: TimeInterval

        func permits(_ snapshot: BornoCandidateStamp) -> Bool {
            source.session == snapshot.session && source.activation == snapshot.activation
                && source.settings == snapshot.settings
        }
    }
    private var held: HeldRows?
    private static let holdLimit: TimeInterval = 0.180
    private static let holdRecheck: TimeInterval = 0.035
    private var highlight = 0
    private var navigated = false
    private var announcedChoice: BornoCandidateStamp?
    private var caret: NSRect?
    private var needsPanelPaint = false
    private var panel: BornoCandidateWindow?
    private enum Phase {
        case preview(Int), submit(Int), receive(Int), promote([BornoCandidateRow], Int)
    }
    private var phase = Phase.preview(0)
    // A paused first word can still get its rankings after a cold index load.
    // Poll briefly at fast cadence, then back off. Invalidating the stamp
    // cancels immediately, independent of any I/O on the worker.
    private static let workerPollLimit = 50
    private static let caretRetry: [TimeInterval] = [0.009, 0.015, 0.024, 0.036, 0.048, 0.065, 0.085]

    #if BORNO_TESTING
    var testSkipWorker = false
    var testExerciseWindow = false
    var testPackPath: String?
    var testDeferReceiveUntil: TimeInterval = 0
    private(set) var testReceivedCount: UInt32?

    func testUsePack(_ path: String?) {
        clear()
        if let worker { borno_candidates_destroy(worker) }
        worker = nil
        triedWorker = false
        testPackPath = path
    }

    var testVisibleWindow: Int? {
        guard let panel, panel.isVisible, !panel.isKeyWindow else { return nil }
        return panel.windowNumber
    }

    func testPresentation(for controller: BornoInputController)
        -> (card: NSView, frame: NSRect, acceptsMouse: Bool, holding: Bool)? {
        guard owner === controller, let panel, panel.isVisible, let card = panel.contentView else { return nil }
        return (card, panel.frame, !panel.ignoresMouseEvents, held != nil)
    }
    #endif

    private override init() { super.init() }

    deinit {
        request?.invalidate()
        held?.expiry.invalidate()
        if let worker { borno_candidates_destroy(worker) }
    }

    func allocateSession() -> UInt64 {
        guard sessionCounter < UInt64.max else { return 0 }
        sessionCounter += 1
        return sessionCounter
    }

    /// Revoke the selectable snapshot before any host callback. Keep the
    /// views only as a visual placeholder, never as rows for a newer stamp.
    func beginEdit(for controller: BornoInputController) {
        guard owner === controller else { return }
        let previous = stamp
        stamp = nil
        cancelRanking()
        announcedChoice = nil
        highlight = 0
        navigated = false
        if rows.count > 1 {
            rows.removeSubrange(1...)
            if held == nil, let previous, let caret, panel?.isVisible == true {
                let timer = Timer(timeInterval: Self.holdLimit, target: self,
                                  selector: #selector(expireHeldRows(_:)), userInfo: nil, repeats: false)
                let now = ProcessInfo.processInfo.systemUptime
                held = HeldRows(source: previous, line: caret, expiry: timer,
                               deadline: now + Self.holdLimit, recheckAfter: now + Self.holdRecheck)
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        panel?.revokeChoices(holding: held != nil)
    }

    func endEdit(for controller: BornoInputController) {
        if owner === controller, stamp == nil { clear() }
    }

    func schedule(for controller: BornoInputController, snapshot: BornoCandidateStamp,
                  literal: String, sameDraftAnchor: Bool) {
        guard snapshot.session != 0 else { return }
        let previousCaret = sameDraftAnchor && owner === controller && !rows.isEmpty
            && (held?.permits(snapshot) ?? true) ? caret : nil
        if previousCaret == nil { clear() }
        owner = controller
        stamp = snapshot
        #if BORNO_TESTING
        testReceivedCount = nil
        #endif
        if let previousCaret {
            // Update the existing literal label immediately without
            // allocating a card, resizing, or positioning in a key callback.
            rows = [.typed(literal)]
            caret = previousCaret
            highlight = 0
            needsPanelPaint = true
            panel?.stageLiteral(literal)
        }
        trace.record(.candidateScheduled)
        arm(.preview(0), after: 0.004)
    }

    func dismiss(for controller: BornoInputController) {
        if owner === controller { clear() }
    }

    func preferencesChanged() { clear() }
    func secureInputBegan() {
        if owner != nil || stamp != nil || held != nil { clear() }
    }

    func activated(_ controller: BornoInputController) {
        if owner !== controller, owner != nil || stamp != nil || held != nil { clear() }
    }

    func dismissIfOrphaned() {
        if owner == nil, stamp != nil || held != nil { clear() }
    }

    /// Keyboard candidate handling applies only when there are real choices.
    func current(for controller: BornoInputController) -> BornoCandidateStamp? {
        guard owner === controller, rows.count > 1 else { return nil }
        return stamp
    }

    func move(for controller: BornoInputController, delta: Int, at rect: NSRect) -> Bool {
        guard let expected = current(for: controller) else { return false }
        guard delta > 0 || highlight > 0 else { return false }
        let oldHighlight = highlight
        navigated = true
        highlight = max(0, min(highlight + delta, rows.count - 1))
        caret = rect
        let painted = paint()
        guard current(for: controller) == expected else { return true }
        guard painted else { clear(); return false }
        if oldHighlight != highlight, let element = panel?.contentView {
            let announcement = "\(highlight + 1) of \(rows.count): \(rows[highlight].spoken)"
            NSAccessibility.post(element: element, notification: .announcementRequested,
                                 userInfo: [.announcement: announcement,
                                            .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        return true
    }

    func selected(for controller: BornoInputController) -> BornoCandidateChoice? {
        guard let stamp = current(for: controller), highlight > 0 else { return nil }
        return BornoCandidateChoice(stamp: stamp, text: rows[highlight].text,
                                    learnable: navigated && rows[highlight].kind == .word)
    }

    private func prepareWorker() -> OpaquePointer? {
        #if BORNO_TESTING
        if testSkipWorker { return nil }
        #endif
        if !triedWorker {
            triedWorker = true
            var handle: OpaquePointer?
            #if BORNO_TESTING
            let path = testPackPath
            #else
            let path = Bundle.main.resourceURL?.appendingPathComponent("Lexicon/borno-bn-v1.tsv").path
            #endif
            var status: Int32 = BORNO_INVALID
            if var path {
                status = path.withUTF8 { bytes in
                    borno_candidates_create_pack(BORNO_ABI_VERSION,
                        BornoBytes(data: bytes.baseAddress, len: bytes.count), &handle)
                }
            }
            if status != BORNO_OK { status = borno_candidates_create(BORNO_ABI_VERSION, &handle) }
            if status == BORNO_OK { worker = handle }
        }
        return worker
    }

    private func cancelRanking() {
        request?.invalidate()
        request = nil
        phase = .preview(0)
        if let worker { borno_candidates_invalidate(worker) }
    }

    private func clear() {
        cancelRanking()
        owner = nil
        stamp = nil
        hideVisible()
    }

    private func stopHolding() {
        held?.expiry.invalidate()
        held = nil
    }

    @objc private func expireHeldRows(_ timer: Timer) {
        guard held?.expiry === timer else { return }
        guard let owner, let stamp, let input = owner.candidateSource(for: stamp) else {
            clear()
            return
        }
        // This watchdog is independent of edits and worker polling. Let a
        // still-pending current result arrive, but no longer display old rows.
        finishRefresh(with: input, for: owner, stamp: stamp)
    }

    private func hideVisible() {
        stopHolding()
        if !rows.isEmpty { trace.record(.candidateHidden) }
        rows = []
        caret = nil
        needsPanelPaint = false
        highlight = 0
        navigated = false
        announcedChoice = nil
        panel?.revokeChoices(holding: false)
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    private func arm(_ step: Phase, after delay: TimeInterval) {
        request?.invalidate()
        phase = step
        let timer = Timer(timeInterval: delay, target: self, selector: #selector(onTimer(_:)),
                          userInfo: nil, repeats: false)
        request = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func onTimer(_ timer: Timer) {
        guard request === timer else { return }
        request = nil
        guard let owner, let stamp, let input = owner.candidateSource(for: stamp) else {
            clear()
            return
        }
        let step = phase
        phase = .preview(0)
        switch step {
        case .preview(let step):
            let geometry = owner.candidateAnchor(for: stamp)
            guard self.owner === owner, self.stamp == stamp else { return }
            guard let geometry else {
                hideVisible()
                if Self.caretRetry.indices.contains(step) { arm(.preview(step + 1), after: Self.caretRetry[step]) }
                else { trace.record(.candidateUnpositioned); clear() }
                return
            }
            guard showOrHoldPreview(input, stamp: stamp, at: geometry) else { clear(); return }
            if self.owner !== owner || self.stamp != stamp { return }
            if geometry.alternatesAllowed { arm(.submit(3), after: 0.001) }
            else if Self.caretRetry.indices.contains(step) {
                arm(.preview(step + 1), after: Self.caretRetry[step])
            }

        case .submit(let retries):
            // No key-handler wait. Typed preview above does not depend on
            // worker allocation, supported query vocabulary, or a ready index.
            guard let worker = prepareWorker() else {
                trace.record(.candidateWorkerUnavailable)
                finishRefresh(with: input, for: owner, stamp: stamp)
                return
            }
            switch input.bridge.submitCandidates(to: worker, stamp: stamp) {
            case BORNO_OK: arm(.receive(Self.workerPollLimit), after: 0.006)
            case BORNO_CANDIDATE_BUSY where retries > 0: arm(.submit(retries - 1), after: 0.006)
            default:
                trace.record(.candidateWorkerUnavailable)
                finishRefresh(with: input, for: owner, stamp: stamp)
            }

        case .receive(let retries):
            guard let worker else { finishRefresh(with: input, for: owner, stamp: stamp); return }
            if let held, ProcessInfo.processInfo.systemUptime >= held.recheckAfter {
                // A slow search must not leave its placeholder over a field
                // that moved in place without giving IMK another key event.
                // Reuse the existing timer; a fast result needs no extra read.
                let geometry = owner.candidateAnchor(for: stamp)
                guard self.owner === owner, self.stamp == stamp else { return }
                if let geometry {
                    guard showOrHoldPreview(input, stamp: stamp, at: geometry) else { clear(); return }
                } else {
                    hideVisible()
                }
                guard self.owner === owner, self.stamp == stamp else { return }
            }
            let delay: TimeInterval = retries > 40 ? 0.008 : (retries > 20 ? 0.028 : 0.065)
            #if BORNO_TESTING
            if ProcessInfo.processInfo.systemUptime < testDeferReceiveUntil, retries > 0 {
                arm(.receive(retries - 1), after: delay)
                return
            }
            #endif
            func pollAgain() {
                if retries > 0 { arm(.receive(retries - 1), after: delay) }
                else {
                    trace.record(.candidateTimeout)
                    borno_candidates_invalidate(worker)
                    finishRefresh(with: input, for: owner, stamp: stamp)
                }
            }
            guard let result = borno_candidates_take(worker) else { pollAgain(); return }
            defer { borno_candidates_release(result) }
            guard BornoCandidateStamp(borno_candidates_token(result),
                                      settings: borno_candidates_result_settings(result)) == stamp
            else { pollAgain(); return } // a stale result is not an empty current result
            let count = borno_candidates_count(result)
            let literalBytes = borno_candidates_text(result, 0)
            guard (1...5).contains(count), (1...192).contains(literalBytes.len), let literalPtr = literalBytes.data,
                  UnsafeBufferPointer(start: literalPtr, count: literalBytes.len)
                    .elementsEqual(input.literal.utf8) else {
                finishRefresh(with: input, for: owner, stamp: stamp)
                return
            }
            #if BORNO_TESTING
            testReceivedCount = count
            #endif
            // Count one is a real completed lookup with no dictionary extras.
            var options = [BornoCandidateRow.typed(input.literal)]
            for i in 1..<count {
                let bytes = borno_candidates_text(result, i)
                guard (1...192).contains(bytes.len), let pointer = bytes.data,
                      let word = String(bytes: UnsafeBufferPointer(start: pointer, count: bytes.len),
                                        encoding: .utf8) else {
                    finishRefresh(with: input, for: owner, stamp: stamp)
                    return
                }
                if !options.contains(where: { $0.text == word }) { options.append(.word(word)) }
            }
            // Retain the four dictionary slots. The optional emoji is a
            // separate final choice, never a replacement for a ranked word.
            if input.emojiEnabled, let emoji = BornoEmoji.suggestion(for: input.literal) {
                options.append(emoji)
            }
            promote(options, for: owner, stamp: stamp, retries: 3)
        case .promote(let options, let retries):
            promote(options, for: owner, stamp: stamp, retries: retries)
        }
    }

    private func finishRefresh(with input: BornoCandidateInput, for owner: BornoInputController,
                               stamp: BornoCandidateStamp) {
        // Normally the verified current preview still stands if no rows
        // were held. Only a visible placeholder needs a second geometry read.
        guard held != nil else { return }
        let geometry = owner.candidateAnchor(for: stamp)
        guard self.owner === owner, self.stamp == stamp else { return }
        guard let geometry else { hideVisible(); return }
        if !showPreview(input, at: geometry) { clear() }
    }

    private func showOrHoldPreview(_ input: BornoCandidateInput, stamp: BornoCandidateStamp,
                                   at geometry: BornoCandidateGeometry) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if var held, geometry.alternatesAllowed, held.permits(stamp), now < held.deadline,
           BornoCandidateWindow.sameCaretLine(held.line, geometry.rect), panel?.isVisible == true {
            // The staged literal is already visible. Keep the card’s exact
            // geometry and original deadline, even across another key.
            held.recheckAfter = now + Self.holdRecheck
            self.held = held
            caret = geometry.rect
            if now >= held.deadline - Self.holdLimit + Self.holdRecheck {
                // Do not flash a busy label for an ordinary one-frame lookup.
                panel?.showRefreshHint()
            }
            return true
        }
        return showPreview(input, at: geometry)
    }

    private func showPreview(_ input: BornoCandidateInput, at geometry: BornoCandidateGeometry) -> Bool {
        let wasHolding = held != nil
        stopHolding()
        let literal = BornoCandidateRow.typed(input.literal)
        let emoji = geometry.alternatesAllowed && input.emojiEnabled
            ? BornoEmoji.suggestion(for: input.literal) : nil
        let preview = [literal] + (emoji.map { [$0] } ?? [])
        return (!wasHolding && !needsPanelPaint && rows == preview && caret == geometry.rect)
            || show(preview, at: geometry.rect, keepingSelection: true)
            || (preview.count > 1 && show([literal], at: geometry.rect))
    }

    private func promote(_ options: [BornoCandidateRow], for owner: BornoInputController,
                         stamp: BornoCandidateStamp, retries: Int) {
        let geometry = owner.candidateAnchor(for: stamp)
        // A host call can reenter the controller and switch focus.
        guard self.owner === owner, self.stamp == stamp else { return }
        guard let geometry else {
            hideVisible()
            if retries > 0 { arm(.promote(options, retries - 1), after: 0.009) }
            else { trace.record(.candidateUnpositioned); clear() }
            return
        }
        let wasHolding = held != nil
        stopHolding()
        if geometry.alternatesAllowed {
            var preferred: String?
            let prefs = BornoPreferences.shared
            if prefs.snapshot.choiceMemory && !navigated, let input = owner.candidateSource(for: stamp),
               let reading = input.bridge.choiceReading(revision: stamp.composition) {
                preferred = prefs.preferredWord(layout: prefs.snapshot.layout, reading: reading,
                                                 among: options.filter { $0.kind == .word }.map(\.text))
            }
            if show(options, at: geometry.rect, keepingSelection: true, preferred: preferred) { return }
            // Prefer real choices that fit over collapsing the panel to literal-only.
            if options.count > 2 {
                for count in stride(from: options.count - 1, through: 2, by: -1) {
                    if show(Array(options.prefix(count)), at: geometry.rect, keepingSelection: true, preferred: preferred) { return }
                }
            }
        }
        // A caret-only report retains a literal until the mark is verified.
        if wasHolding || needsPanelPaint || rows.count != 1 || caret != geometry.rect || panel?.isVisible == false {
            if !show([options[0]], at: geometry.rect) { clear(); return }
        }
        if !geometry.alternatesAllowed && retries > 0 {
            arm(.promote(options, retries - 1), after: 0.009)
        }
    }

    private func show(_ next: [BornoCandidateRow], at rect: NSRect, keepingSelection: Bool = false, preferred: String? = nil) -> Bool {
        let expected = stamp
        let priorRows = rows
        let priorHighlight = highlight
        let priorCaret = caret
        let deliberate = keepingSelection && highlight > 0 && rows.indices.contains(highlight)
            ? rows[highlight] : nil
        rows = next
        caret = rect
        highlight = deliberate.flatMap { next.firstIndex(of: $0) }
            ?? preferred.flatMap { value in next.firstIndex(where: { $0.kind == .word && $0.text == value }) }
            ?? 0
        let painted = paint()
        // A superseding callback already owns the card and timer. Neither a
        // fallback paint nor state rollback may fight that new composition.
        guard stamp == expected else { return true }
        guard painted else {
            rows = priorRows
            highlight = priorHighlight
            caret = priorCaret
            trace.record(.candidateWindowRejected)
            return false
        }
        needsPanelPaint = false
        trace.record(next.count == 1 ? .candidateLiteral : .candidateRanked)
        return true
    }

    private func paint() -> Bool {
        guard let caret, !rows.isEmpty else { return false }
        #if BORNO_TESTING
        if !testExerciseWindow { return caret.height > 0 }
        // Exercise the real window ordering without covering the user's
        // desktop. The offscreen render checks appearance separately.
        if panel == nil { panel = BornoCandidateWindow() }
        panel?.alphaValue = 0
        #else
        if panel == nil { panel = BornoCandidateWindow() }
        #endif
        let drawn = rows
        let drawnStamp = stamp
        let drawnIndex = highlight
        let remembered = !navigated && drawnIndex > 0 && drawn[drawnIndex].kind == .word
        let visible = panel?.present(rows: drawn, highlight: drawnIndex, caret: caret, remembered: remembered) { [weak self] index in
            guard let self, let drawnStamp, self.stamp == drawnStamp,
                  let owner = self.owner, drawn.indices.contains(index), index > 0,
                  self.rows.dropFirst().contains(drawn[index]) else { return }
            let choice = BornoCandidateChoice(stamp: drawnStamp, text: drawn[index].text,
                                              learnable: drawn[index].kind == .word)
            if !owner.commitClickedCandidate(choice) { self.dismiss(for: owner) }
        } == true
        if visible, remembered, let drawnStamp, self.stamp == drawnStamp, drawnStamp != announcedChoice,
           self.highlight == drawnIndex, self.rows == drawn, let card = panel?.contentView {
            announcedChoice = drawnStamp
            NSAccessibility.post(element: card, notification: .announcementRequested,
                userInfo: [.announcement: "Remembered choice: " + drawn[drawnIndex].text
                    + ". Return inserts; Space keeps your spelling.",
                           .priority: NSAccessibilityPriorityLevel.low.rawValue])
        }
        return visible
    }

    #if BORNO_TESTING
    func testSnapshot(for controller: BornoInputController) -> ([String], Int)? {
        owner === controller && !rows.isEmpty ? (rows.map(\.text), highlight) : nil
    }

    func testButtons(for controller: BornoInputController) -> [NSButton] {
        guard owner === controller, let panel, panel.isVisible else { return [] }
        return panel.contentView?.subviews.flatMap { $0.subviews.compactMap { $0 as? NSButton } } ?? []
    }
    #endif
}

final class BornoCandidateWindow: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        hidesOnDeactivate = false // the IMK process itself never becomes active
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        isExcludedFromWindowsMenu = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    static func placement(caret: NSRect, size: NSSize, within screen: NSRect) -> NSRect? {
        guard screen.width > size.width + 16, screen.height > size.height + 16 else { return nil }
        let inset = screen.insetBy(dx: 8, dy: 8)
        let below = caret.minY - 5 - size.height
        let above = caret.maxY + 5
        let y: CGFloat
        if below >= inset.minY { y = below }
        else if above + size.height <= inset.maxY { y = above }
        else { return nil } // do not cover the host's active line
        return NSRect(x: max(inset.minX, min(caret.minX, inset.maxX - size.width)),
                      y: y, width: size.width, height: size.height)
    }

    /// Pick a consistent side for draft and ranked states. Keep the card
    /// next to the caret (including when a short preview opens above the Dock).
    static func stablePlacement(caret: NSRect, size: NSSize, within screen: NSRect) -> NSRect? {
        let inset = screen.insetBy(dx: 8, dy: 8)
        let below = max(0, caret.minY - 5 - inset.minY)
        let above = max(0, inset.maxY - (caret.maxY + 5))
        let fullHeight: CGFloat = 7 + 6 * 35 + 35
        let preferBelow = below >= fullHeight || below >= above
        let capacity = preferBelow ? below : above
        guard screen.width > size.width + 16, size.height <= capacity else { return nil }
        let top = preferBelow ? caret.minY - 5 : caret.maxY + 5 + size.height
        let x = max(inset.minX, min(caret.minX, inset.maxX - size.width))
        return NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }

    static func sameCaretLine(_ from: NSRect, _ to: NSRect) -> Bool {
        guard abs(from.minY - to.minY) <= 2, abs(from.maxY - to.maxY) <= 2,
              abs(from.midX - to.midX) <= 110 else { return false }
        return NSScreen.screens.contains {
            $0.frame.contains(NSPoint(x: from.midX, y: from.midY))
                && $0.frame.contains(NSPoint(x: to.midX, y: to.midY))
        }
    }

    func revokeChoices(holding: Bool) {
        if !ignoresMouseEvents { ignoresMouseEvents = true }
        (contentView as? BornoCandidateCard)?.revokeChoices(holding: holding)
    }

    func stageLiteral(_ text: String) {
        (contentView as? BornoCandidateCard)?.stageLiteral(text)
    }

    func showRefreshHint() {
        (contentView as? BornoCandidateCard)?.showRefreshHint()
    }

    func present(rows: [BornoCandidateRow], highlight: Int, caret: NSRect, remembered: Bool = false,
                 onChoose: @escaping (Int) -> Void) -> Bool {
        let content = Self.content(rows: rows, highlight: highlight, remembered: remembered, onChoose: onChoose)
        let at = NSPoint(x: caret.midX, y: caret.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(at) }),
              let frame = Self.stablePlacement(caret: caret, size: content.frame.size, within: screen.visibleFrame)
        else { return false }
        ignoresMouseEvents = rows.count < 2
        if let existing = contentView as? BornoCandidateCard, let next = content as? BornoCandidateCard {
            existing.update(from: next)
        } else {
            contentView = content
        }
        setFrame(frame, display: false)
        if !isVisible { orderFrontRegardless() }
        return isVisible
    }

    static func content(rows: [BornoCandidateRow], highlight: Int, remembered: Bool = false,
                        onChoose: (@MainActor (Int) -> Void)? = nil) -> NSView {
        let width: CGFloat = 306
        let rowHeight: CGFloat = 35
        let hasChoices = rows.count > 1
        let bottom: CGFloat = hasChoices ? 35 : 8
        let height = CGFloat(rows.count) * rowHeight + 7 + bottom
        let panel = BornoCandidateCard(frame: NSRect(x: 0, y: 0, width: width, height: height))
        panel.wantsLayer = true
        panel.layer?.cornerRadius = 12
        panel.layer?.borderWidth = 1
        panel.layer?.borderColor = NSColor.separatorColor.cgColor
        panel.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        panel.setAccessibilityElement(true)
        panel.setAccessibilityRole(.group)
        panel.setAccessibilityLabel("Borno word choices")
        if hasChoices {
            panel.setAccessibilityHelp(
                "Use Up and Down to select, Return to insert, or click a suggestion. Escape clears an active recommendation selection."
            )
        }

        func label(_ string: String, _ rect: NSRect, _ font: NSFont, _ color: NSColor,
                   decorative: Bool = false) -> NSTextField {
            let field = NSTextField(labelWithString: string)
            field.frame = rect
            field.font = font
            field.textColor = color
            field.lineBreakMode = .byTruncatingTail
            field.usesSingleLineMode = true
            if decorative { field.setAccessibilityElement(false) }
            return field
        }

        func badge(_ text: String, at rect: NSRect) -> NSView {
            let pill = NSView(frame: rect)
            pill.wantsLayer = true
            pill.layer?.cornerRadius = 6
            pill.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
            let caption = label(text, NSRect(x: 0, y: 3, width: rect.width, height: 14),
                                .systemFont(ofSize: 10, weight: .semibold), .secondaryLabelColor,
                                decorative: true)
            caption.alignment = .center
            pill.addSubview(caption)
            return pill
        }

        var accessibilityRows: [Any] = []
        for (i, entry) in rows.enumerated() {
            let y = height - 7 - rowHeight * CGFloat(i + 1)
            let row = NSView(frame: NSRect(x: 7, y: y + 1, width: width - 14, height: rowHeight - 2))
            row.wantsLayer = true
            row.layer?.cornerRadius = 7
            let selected = i == highlight
            if selected {
                row.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
                let marker = NSView(frame: NSRect(x: 2, y: 7, width: 3, height: 19))
                marker.wantsLayer = true
                marker.layer?.cornerRadius = 1.5
                marker.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
                row.addSubview(marker)
                if i == 0 { panel.previewMarker = marker }
                else {
                    panel.selectedAlternate = row
                    panel.selectedAlternateMarker = marker
                }
            }
            let bengali = BornoTypography.bengali(size: 18, emphasis: selected)
            switch entry.kind {
            case .typed:
                let text = label(entry.text, NSRect(x: 13, y: 3, width: 216, height: 26),
                                 bengali, .labelColor)
                text.setAccessibilityLabel(entry.spoken)
                row.addSubview(text)
                row.addSubview(badge("Preview", at: NSRect(x: 228, y: 7, width: 53, height: 20)))
                accessibilityRows.append(text)
                panel.literalField = text
                panel.previewRow = row
            case .word:
                let picked = remembered && selected
                let text = label(entry.text, NSRect(x: 13, y: 3, width: picked ? 180 : 268, height: 26),
                                 bengali, .labelColor, decorative: true)
                row.addSubview(text)
                if selected { panel.selectedAlternateLabel = text }
                if picked {
                    let mark = badge("Remembered", at: NSRect(x: 202, y: 7, width: 79, height: 20))
                    row.addSubview(mark)
                    panel.rememberedBadge = mark
                }
            case .emoji(let title):
                row.addSubview(label(entry.text, NSRect(x: 13, y: 4, width: 39, height: 26),
                                     .systemFont(ofSize: 20), .labelColor, decorative: true))
                let caption = label(title, NSRect(x: 57, y: 6, width: 171, height: 22),
                                    BornoTypography.bengali(size: 15, emphasis: selected),
                                    .labelColor, decorative: true)
                row.addSubview(caption)
                if selected { panel.selectedAlternateLabel = caption }
                row.addSubview(badge("Emoji", at: NSRect(x: 236, y: 7, width: 45, height: 20)))
            }
            if i > 0 {
                let action = BornoCandidateButton(frame: row.bounds) { onChoose?(i) }
                panel.alternateButtons.append(action)
                action.setAccessibilityLabel(entry.spoken)
                action.setAccessibilityHelp("Inserts this recommendation into the current composing word.")
                if selected { action.setAccessibilityValue(remembered ? "Remembered choice. Return inserts; Space keeps your spelling." : "Selected") }
                accessibilityRows.append(action)
                row.addSubview(action)
            }
            panel.addSubview(row)
        }
        panel.setAccessibilityChildren(accessibilityRows)
        if hasChoices {
            let separator = NSBox(frame: NSRect(x: 14, y: 29, width: 278, height: 1))
            separator.boxType = .separator
            separator.setAccessibilityElement(false)
            let hint = label("↑ ↓ Select    ↩ Insert    Esc Back",
                             NSRect(x: 14, y: 9, width: 278, height: 15),
                             .systemFont(ofSize: 11), .secondaryLabelColor, decorative: true)
            panel.addSubview(separator)
            panel.addSubview(hint)
            panel.navigationHint = hint
        }
        return panel
    }
}

private final class BornoCandidateCard: NSView {
    weak var previewRow: NSView?
    weak var previewMarker: NSView?
    weak var literalField: NSTextField?
    var alternateButtons: [BornoCandidateButton] = []
    weak var navigationHint: NSTextField?
    weak var selectedAlternate: NSView?
    weak var selectedAlternateMarker: NSView?
    weak var selectedAlternateLabel: NSTextField?
    weak var rememberedBadge: NSView?

    /// Reuse the card, first row, badge and accessible literal throughout one
    /// composition. Only the alternate controls belong to a new stamped result.
    func update(from next: BornoCandidateCard) {
        guard let row = previewRow, let literal = literalField,
              let incoming = next.previewRow, let field = next.literalField else { return }
        revokeChoices(holding: false)
        let children = next.accessibilityChildren() ?? []
        subviews.filter { $0 !== row }.forEach { $0.removeFromSuperview() }
        frame.size = next.frame.size
        row.frame = incoming.frame
        row.layer?.backgroundColor = incoming.layer?.backgroundColor
        previewMarker?.removeFromSuperview()
        if let marker = next.previewMarker {
            marker.removeFromSuperview()
            row.addSubview(marker)
            previewMarker = marker
        }
        literal.stringValue = field.stringValue
        literal.font = field.font
        literal.setAccessibilityLabel(field.accessibilityLabel())
        alternateButtons = next.alternateButtons
        navigationHint = next.navigationHint
        selectedAlternate = next.selectedAlternate
        selectedAlternateMarker = next.selectedAlternateMarker
        selectedAlternateLabel = next.selectedAlternateLabel
        rememberedBadge = next.rememberedBadge
        for item in next.subviews where item !== incoming {
            item.removeFromSuperview()
            addSubview(item)
        }
        setAccessibilityHelp(next.accessibilityHelp())
        setAccessibilityChildren([literal] + children.dropFirst())
    }

    /// The frozen labels are still drawn at their ordinary opacity and
    /// position. Remove the controls and stale selection cues entirely.
    func revokeChoices(holding: Bool) {
        guard !alternateButtons.isEmpty else { return }
        alternateButtons.forEach {
            $0.revoke()
            $0.removeFromSuperview()
        }
        alternateButtons.removeAll(keepingCapacity: true)
        setAccessibilityHelp(nil)
        if let field = literalField { setAccessibilityChildren([field]) }
        if holding {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            selectedAlternate?.layer?.backgroundColor = nil
            selectedAlternateMarker?.removeFromSuperview()
            if let field = selectedAlternateLabel, let size = field.font?.pointSize {
                field.font = BornoTypography.bengali(size: size)
            }
            rememberedBadge?.removeFromSuperview()
        }
    }

    func showRefreshHint() {
        if let navigationHint, navigationHint.stringValue != "Updating suggestions…" {
            navigationHint.stringValue = "Updating suggestions…"
        }
    }

    func stageLiteral(_ text: String) {
        literalField?.stringValue = text
        literalField?.setAccessibilityLabel("Preview: \(text)")
    }
}

/// A real AppKit control for VoiceOver and mouse activation without making
/// the suggestion window the key window or stealing a client's focus.
private final class BornoCandidateButton: NSButton {
    private var choose: (@MainActor () -> Void)?

    init(frame: NSRect, choose: @escaping @MainActor () -> Void) {
        self.choose = choose
        super.init(frame: frame)
        title = ""
        isBordered = false
        focusRingType = .none
        target = self
        action = #selector(invoke(_:))
    }

    required init?(coder: NSCoder) { return nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func revoke() {
        choose = nil
        target = nil
        action = nil
        isEnabled = false
        setAccessibilityElement(false)
        setAccessibilityLabel(nil)
        setAccessibilityHelp(nil)
        setAccessibilityValue(nil)
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, let choose else { return false }
        choose()
        return true
    }

    @objc private func invoke(_ sender: Any?) {
        if isEnabled { choose?() }
    }
}
