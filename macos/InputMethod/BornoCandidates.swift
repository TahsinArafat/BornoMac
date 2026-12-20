import AppKit
import BornoFFI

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
        case .typed: "Typed: \(text)"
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
    private var rows: [BornoCandidateRow] = []
    private var highlight = 0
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
    #endif

    private override init() { super.init() }

    deinit {
        request?.invalidate()
        if let worker { borno_candidates_destroy(worker) }
    }

    func allocateSession() -> UInt64 {
        guard sessionCounter < UInt64.max else { return 0 }
        sessionCounter += 1
        return sessionCounter
    }

    /// Revoke the selectable snapshot before an ordinary edit. Keep the
    /// window in place until that same composition renders its next mark.
    func beginEdit(for controller: BornoInputController) {
        guard owner === controller else { return }
        cancelRanking()
        stamp = nil
        highlight = 0
        if rows.count > 1 { rows.removeSubrange(1...) }
    }

    func endEdit(for controller: BornoInputController) {
        if owner === controller, stamp == nil { clear() }
    }

    func schedule(for controller: BornoInputController, snapshot: BornoCandidateStamp,
                  literal: String, sameDraftAnchor: Bool) {
        guard snapshot.session != 0 else { return }
        let previousCaret = sameDraftAnchor && owner === controller && !rows.isEmpty ? caret : nil
        if previousCaret == nil { clear() }
        owner = controller
        stamp = snapshot
        if let previousCaret {
            // Revoke old buttons and update the existing literal label
            // without allocating a view or doing positioning in a key callback.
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

    func dismissIfOrphaned() {
        if owner == nil, stamp != nil { clear() }
    }

    /// Keyboard candidate handling applies only when there are real choices.
    func current(for controller: BornoInputController) -> BornoCandidateStamp? {
        guard owner === controller, rows.count > 1 else { return nil }
        return stamp
    }

    func move(for controller: BornoInputController, delta: Int, at rect: NSRect) -> Bool {
        guard current(for: controller) != nil else { return false }
        guard delta > 0 || highlight > 0 else { return false }
        let oldHighlight = highlight
        highlight = max(0, min(highlight + delta, rows.count - 1))
        caret = rect
        guard paint() else { clear(); return false }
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
        return BornoCandidateChoice(stamp: stamp, text: rows[highlight].text)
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

    private func hideVisible() {
        if !rows.isEmpty { trace.record(.candidateHidden) }
        rows = []
        caret = nil
        needsPanelPaint = false
        highlight = 0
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
            let literal = BornoCandidateRow.typed(input.literal)
            let emoji = geometry.alternatesAllowed && input.emojiEnabled
                ? BornoEmoji.suggestion(for: input.literal) : nil
            let preview: [BornoCandidateRow] = if let emoji { [literal, emoji] } else { [literal] }
            if needsPanelPaint || rows != preview || caret != geometry.rect {
                guard show(preview, at: geometry.rect, keepingSelection: true)
                    || show([literal], at: geometry.rect) else { clear(); return }
            }
            if geometry.alternatesAllowed { arm(.submit(3), after: 0.001) }
            else if Self.caretRetry.indices.contains(step) {
                arm(.preview(step + 1), after: Self.caretRetry[step])
            }

        case .submit(let retries):
            // No key-handler wait. Typed preview above does not depend on
            // worker allocation, supported query vocabulary, or a ready index.
            guard let worker = prepareWorker() else { trace.record(.candidateWorkerUnavailable); return }
            switch input.bridge.submitCandidates(to: worker, stamp: stamp) {
            case BORNO_OK: arm(.receive(Self.workerPollLimit), after: 0.006)
            case BORNO_CANDIDATE_BUSY where retries > 0: arm(.submit(retries - 1), after: 0.006)
            default: trace.record(.candidateWorkerUnavailable)
            }

        case .receive(let retries):
            guard let worker else { return }
            let delay: TimeInterval = retries > 40 ? 0.008 : (retries > 20 ? 0.028 : 0.065)
            #if BORNO_TESTING
            if ProcessInfo.processInfo.systemUptime < testDeferReceiveUntil, retries > 0 {
                arm(.receive(retries - 1), after: delay)
                return
            }
            #endif
            guard let result = borno_candidates_take(worker) else {
                if retries > 0 { arm(.receive(retries - 1), after: delay) }
                else { trace.record(.candidateTimeout); borno_candidates_invalidate(worker) }
                return
            }
            defer { borno_candidates_release(result) }
            let count = borno_candidates_count(result)
            guard BornoCandidateStamp(borno_candidates_token(result),
                                      settings: borno_candidates_result_settings(result)) == stamp,
                  (2...5).contains(count) else { return } // leave the typed row visible
            let literalBytes = borno_candidates_text(result, 0)
            guard (1...192).contains(literalBytes.len), let literalPtr = literalBytes.data,
                  UnsafeBufferPointer(start: literalPtr, count: literalBytes.len)
                    .elementsEqual(input.literal.utf8) else { return }
            var options = [BornoCandidateRow.typed(input.literal)]
            for i in 1..<count {
                let bytes = borno_candidates_text(result, i)
                guard (1...192).contains(bytes.len), let pointer = bytes.data,
                      let word = String(bytes: UnsafeBufferPointer(start: pointer, count: bytes.len),
                                        encoding: .utf8) else { return }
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
        if geometry.alternatesAllowed {
            if show(options, at: geometry.rect, keepingSelection: true) { return }
            // Keep every word if the sixth, optional row cannot fit.
            if let last = options.last, case .emoji = last.kind,
               show(Array(options.dropLast()), at: geometry.rect, keepingSelection: true) { return }
        }
        // A caret-only report retains a literal until the mark is verified.
        if rows.count != 1 || caret != geometry.rect || panel?.isVisible == false {
            if !show([options[0]], at: geometry.rect) { clear(); return }
        }
        if !geometry.alternatesAllowed && retries > 0 {
            arm(.promote(options, retries - 1), after: 0.009)
        }
    }

    private func show(_ next: [BornoCandidateRow], at rect: NSRect, keepingSelection: Bool = false) -> Bool {
        let priorRows = rows
        let priorHighlight = highlight
        let priorCaret = caret
        let deliberate = keepingSelection && highlight > 0 && rows.indices.contains(highlight)
            ? rows[highlight] : nil
        rows = next
        caret = rect
        highlight = deliberate.flatMap { next.firstIndex(of: $0) } ?? 0
        guard paint() else {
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
        return panel?.present(rows: drawn, highlight: highlight, caret: caret) { [weak self] index in
            guard let self, let drawnStamp, self.stamp == drawnStamp,
                  let owner = self.owner, drawn.indices.contains(index), index > 0,
                  self.rows.dropFirst().contains(drawn[index]) else { return }
            let choice = BornoCandidateChoice(stamp: drawnStamp, text: drawn[index].text)
            if !owner.commitClickedCandidate(choice) { self.dismiss(for: owner) }
        } == true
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

    func stageLiteral(_ text: String) {
        ignoresMouseEvents = true
        (contentView as? BornoCandidateCard)?.stageLiteral(text)
    }

    func present(rows: [BornoCandidateRow], highlight: Int, caret: NSRect,
                 onChoose: @escaping (Int) -> Void) -> Bool {
        let content = Self.content(rows: rows, highlight: highlight, onChoose: onChoose)
        let at = NSPoint(x: caret.midX, y: caret.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(at) }),
              let frame = Self.placement(caret: caret, size: content.frame.size, within: screen.visibleFrame)
        else { orderOut(nil); return false }
        ignoresMouseEvents = rows.count < 2
        contentView = content
        setFrame(frame, display: false)
        if !isVisible { orderFrontRegardless() }
        return isVisible
    }

    static func content(rows: [BornoCandidateRow], highlight: Int,
                        onChoose: (@MainActor (Int) -> Void)? = nil) -> NSView {
        let width: CGFloat = 306
        let rowHeight: CGFloat = 35
        let hasChoices = rows.count > 1
        let bottom: CGFloat = hasChoices ? 35 : 8
        let height = CGFloat(rows.count) * rowHeight + 34 + bottom
        let panel = BornoCandidateCard(frame: NSRect(x: 0, y: 0, width: width, height: height))
        panel.wantsLayer = true
        panel.layer?.cornerRadius = 12
        panel.layer?.borderWidth = 1
        panel.layer?.borderColor = NSColor.separatorColor.cgColor
        panel.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        panel.setAccessibilityElement(true)
        panel.setAccessibilityRole(.group)
        panel.setAccessibilityLabel(hasChoices ? "Borno recommendations" : "Borno phonetic preview")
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

        let heading = label(hasChoices ? "Recommendations" : "Phonetic preview",
                            NSRect(x: 14, y: height - 26, width: 278, height: 18),
                            .systemFont(ofSize: 12, weight: .semibold), .secondaryLabelColor,
                            decorative: true)
        panel.heading = heading
        panel.addSubview(heading)
        var accessibilityRows: [Any] = []
        for (i, entry) in rows.enumerated() {
            let y = height - 34 - rowHeight * CGFloat(i + 1)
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
            }
            let bengali = BornoTypography.bengali(size: 18, emphasis: selected)
            switch entry.kind {
            case .typed:
                let text = label(entry.text, NSRect(x: 13, y: 3, width: 216, height: 26),
                                 bengali, .labelColor)
                text.setAccessibilityLabel(entry.spoken)
                row.addSubview(text)
                row.addSubview(badge("Typed", at: NSRect(x: 236, y: 7, width: 45, height: 20)))
                accessibilityRows.append(text)
                panel.literalField = text
            case .word:
                row.addSubview(label(entry.text, NSRect(x: 13, y: 3, width: 268, height: 26),
                                     bengali, .labelColor, decorative: true))
            case .emoji(let title):
                row.addSubview(label(entry.text, NSRect(x: 13, y: 4, width: 39, height: 26),
                                     .systemFont(ofSize: 20), .labelColor, decorative: true))
                row.addSubview(label(title, NSRect(x: 57, y: 6, width: 171, height: 22),
                                     BornoTypography.bengali(size: 15, emphasis: selected),
                                     .labelColor, decorative: true))
                row.addSubview(badge("Emoji", at: NSRect(x: 236, y: 7, width: 45, height: 20)))
            }
            if i > 0 {
                panel.hideDuringEdit.append(row)
                let action = BornoCandidateButton(frame: row.bounds) { onChoose?(i) }
                action.setAccessibilityLabel(entry.spoken)
                action.setAccessibilityHelp("Inserts this recommendation into the current composing word.")
                if selected { action.setAccessibilityValue("Selected") }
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
            panel.hideDuringEdit.append(contentsOf: [separator, hint])
        }
        return panel
    }
}

private final class BornoCandidateCard: NSView {
    weak var heading: NSTextField?
    weak var literalField: NSTextField?
    var hideDuringEdit: [NSView] = []
    private var staged = false

    func stageLiteral(_ text: String) {
        if !staged {
            staged = true
            heading?.stringValue = "Phonetic preview"
            hideDuringEdit.forEach { $0.isHidden = true }
            setAccessibilityHelp(nil)
            setAccessibilityLabel("Borno phonetic preview")
            if let field = literalField { setAccessibilityChildren([field]) }
        }
        literalField?.stringValue = text
        literalField?.setAccessibilityLabel("Typed: \(text)")
    }
}

/// A real AppKit control for VoiceOver and mouse activation without making
/// the suggestion window the key window or stealing a client's focus.
private final class BornoCandidateButton: NSButton {
    private let choose: @MainActor () -> Void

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

    @objc private func invoke(_ sender: Any?) { choose() }
}
