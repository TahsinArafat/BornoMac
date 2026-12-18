import AppKit
import BornoFFI

struct BornoCandidateStamp: Equatable {
    let session: UInt64
    let activation: UInt64
    let composition: UInt64
    let settings: UInt64

    var ffi: BornoCandidateToken {
        BornoCandidateToken(session: session, activation: activation, composition: composition)
    }

    init(session: UInt64, activation: UInt64, composition: UInt64, settings: UInt64) {
        self.session = session
        self.activation = activation
        self.composition = composition
        self.settings = settings
    }

    init(_ value: BornoCandidateToken, settings: UInt64) {
        self.init(session: value.session, activation: value.activation,
                  composition: value.composition, settings: settings)
    }
}

struct BornoCandidateInput {
    let bridge: BornoBridge
    let literal: String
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
    private var words: [String] = []
    private var highlight = 0
    private var caret: NSRect?
    private var panel: BornoCandidateWindow?
    private enum Phase {
        case preview(Int), submit(Int), receive(Int), promote([String], Int)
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
        if words.count > 1 { words.removeSubrange(1...) }
    }

    func endEdit(for controller: BornoInputController) {
        if owner === controller, stamp == nil { clear() }
    }

    func schedule(for controller: BornoInputController, snapshot: BornoCandidateStamp,
                  literal: String, sameDraftAnchor: Bool) {
        guard snapshot.session != 0 else { return }
        let previousCaret = sameDraftAnchor && owner === controller && !words.isEmpty ? caret : nil
        if previousCaret == nil { clear() }
        owner = controller
        stamp = snapshot
        if let previousCaret, !show([literal], at: previousCaret) { hideVisible() }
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
        guard owner === controller, words.count > 1 else { return nil }
        return stamp
    }

    func move(for controller: BornoInputController, delta: Int, at rect: NSRect) -> Bool {
        guard current(for: controller) != nil else { return false }
        guard delta > 0 || highlight > 0 else { return false }
        let oldHighlight = highlight
        highlight = max(0, min(highlight + delta, words.count - 1))
        caret = rect
        guard paint() else { clear(); return false }
        if oldHighlight != highlight, let element = panel?.contentView {
            let rowType = highlight == 0 ? "Typed, " : ""
            let announcement = "\(rowType)\(highlight + 1) of \(words.count): \(words[highlight])"
            NSAccessibility.post(element: element, notification: .announcementRequested,
                                 userInfo: [.announcement: announcement,
                                            .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        return true
    }

    func selected(for controller: BornoInputController) -> BornoCandidateChoice? {
        guard let stamp = current(for: controller), highlight > 0 else { return nil }
        return BornoCandidateChoice(stamp: stamp, text: words[highlight])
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
        if !words.isEmpty { trace.record(.candidateHidden) }
        words = []
        caret = nil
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
            if words.isEmpty || caret != geometry.rect {
                guard show([input.literal], at: geometry.rect) else { clear(); return }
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
            var options = [input.literal]
            for i in 1..<count {
                let bytes = borno_candidates_text(result, i)
                guard (1...192).contains(bytes.len), let pointer = bytes.data,
                      let word = String(bytes: UnsafeBufferPointer(start: pointer, count: bytes.len),
                                        encoding: .utf8) else { return }
                options.append(word)
            }
            promote(options, for: owner, stamp: stamp, retries: 3)
        case .promote(let options, let retries):
            promote(options, for: owner, stamp: stamp, retries: retries)
        }
    }

    private func promote(_ options: [String], for owner: BornoInputController,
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
        if geometry.alternatesAllowed && show(options, at: geometry.rect) { return }
        // Five rows may not fit where one row does. A caret-only report
        // retains the typed preview until the exact mark becomes available.
        if words.count != 1 || caret != geometry.rect {
            if !show([options[0]], at: geometry.rect) { clear(); return }
        }
        if !geometry.alternatesAllowed && retries > 0 {
            arm(.promote(options, retries - 1), after: 0.009)
        }
    }

    private func show(_ next: [String], at rect: NSRect) -> Bool {
        words = next
        caret = rect
        highlight = 0
        guard paint() else { trace.record(.candidateWindowRejected); return false }
        trace.record(next.count == 1 ? .candidateLiteral : .candidateRanked)
        return true
    }

    private func paint() -> Bool {
        guard let caret, !words.isEmpty else { return false }
        #if BORNO_TESTING
        if !testExerciseWindow { return caret.height > 0 }
        // Exercise the real window ordering without covering the user's
        // desktop. The offscreen render checks appearance separately.
        if panel == nil { panel = BornoCandidateWindow() }
        panel?.alphaValue = 0
        #else
        if panel == nil { panel = BornoCandidateWindow() }
        #endif
        return panel?.present(words: words, highlight: highlight, caret: caret) == true
    }

    #if BORNO_TESTING
    func testSnapshot(for controller: BornoInputController) -> ([String], Int)? {
        owner === controller && !words.isEmpty ? (words, highlight) : nil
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

    func present(words: [String], highlight: Int, caret: NSRect) -> Bool {
        let content = Self.content(words: words, highlight: highlight)
        let at = NSPoint(x: caret.midX, y: caret.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(at) }),
              let frame = Self.placement(caret: caret, size: content.frame.size, within: screen.visibleFrame)
        else { orderOut(nil); return false }
        contentView = content
        setFrame(frame, display: false)
        if !isVisible { orderFrontRegardless() }
        return isVisible
    }

    static func content(words: [String], highlight: Int) -> NSView {
        let width: CGFloat = 254
        let rowHeight: CGFloat = 31
        let hasChoices = words.count > 1
        let height: CGFloat = CGFloat(words.count) * rowHeight + (hasChoices ? 49 : 37)
        let panel = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        panel.wantsLayer = true
        panel.layer?.cornerRadius = 11
        panel.layer?.borderWidth = 1
        panel.layer?.borderColor = NSColor.separatorColor.cgColor
        panel.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        panel.setAccessibilityElement(true)
        panel.setAccessibilityRole(.group)
        panel.setAccessibilityLabel(hasChoices ? "Borno word suggestions" : "Borno phonetic preview")
        if hasChoices {
            panel.setAccessibilityHelp("Down chooses a suggestion. Return applies it. Escape cancels selection.")
        }

        func label(_ string: String, _ rect: NSRect, _ font: NSFont, _ color: NSColor) -> NSTextField {
            let field = NSTextField(labelWithString: string)
            field.frame = rect
            field.font = font
            field.textColor = color
            field.lineBreakMode = .byTruncatingTail
            field.usesSingleLineMode = true
            return field
        }

        panel.addSubview(label(hasChoices ? "Suggestions" : "Phonetic preview", NSRect(x: 13, y: height - 24, width: 224, height: 15),
                               .systemFont(ofSize: 10, weight: .semibold), .secondaryLabelColor))
        for (i, word) in words.enumerated() {
            let y = height - 28 - rowHeight * CGFloat(i + 1)
            let row = NSView(frame: NSRect(x: 7, y: y + 1, width: width - 14, height: rowHeight - 2))
            row.wantsLayer = true
            row.layer?.cornerRadius = 6
            if i == highlight {
                row.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.13).cgColor
            }
            row.addSubview(label(word, NSRect(x: 7, y: 2, width: i == 0 ? 179 : 218, height: 24),
                                 .systemFont(ofSize: 17, weight: i == highlight ? .semibold : .regular),
                                 .labelColor))
            if i == 0 {
                row.addSubview(label("Typed", NSRect(x: 194, y: 7, width: 38, height: 14),
                                     .systemFont(ofSize: 10, weight: .medium), .secondaryLabelColor))
            }
            panel.addSubview(row)
        }
        if hasChoices {
            panel.addSubview(label("↓ Choose   ·   ↩ Apply", NSRect(x: 13, y: 7, width: 224, height: 13),
                                   .systemFont(ofSize: 10, weight: .regular), .secondaryLabelColor))
        }
        return panel
    }
}
