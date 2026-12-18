import AppKit
import BornoFFI

struct BornoCandidateStamp: Equatable {
    let session: UInt64
    let activation: UInt64
    let composition: UInt64

    var ffi: BornoCandidateToken {
        BornoCandidateToken(session: session, activation: activation, composition: composition)
    }

    init(session: UInt64, activation: UInt64, composition: UInt64) {
        self.session = session
        self.activation = activation
        self.composition = composition
    }

    init(_ value: BornoCandidateToken) {
        self.init(session: value.session, activation: value.activation, composition: value.composition)
    }
}

struct BornoCandidateChoice {
    let stamp: BornoCandidateStamp
    let text: String
}

/// One mailbox and one panel per IME process. The pending query holds only a
/// revision, and the controller reference is weak. None of these methods writes
/// to a native client; the owning controller alone can commit a validated row.
final class BornoCandidateService: NSObject {
    static let shared = BornoCandidateService()

    private var worker: OpaquePointer?
    private weak var owner: BornoInputController?
    private var stamp: BornoCandidateStamp?
    private var request: Timer?
    private var sessionCounter: UInt64 = 0
    private var words: [String] = []
    private var highlight = 0
    private var caret: NSRect?
    private var panel: BornoCandidateWindow?
    private enum Phase { case submit(Int), receive(Int) }
    private var phase = Phase.submit(0)

    // Production creates this at server startup, never from the key reducer.
    private override init() {
        super.init()
        var handle: OpaquePointer?
        if borno_candidates_create(BORNO_ABI_VERSION, &handle) == BORNO_OK {
            worker = handle
        }
    }

    deinit {
        request?.invalidate()
        if let worker { borno_candidates_destroy(worker) }
    }

    func allocateSession() -> UInt64 {
        guard sessionCounter < UInt64.max else { return 0 }
        sessionCounter += 1
        return sessionCounter
    }

    func schedule(for controller: BornoInputController, snapshot: BornoCandidateStamp) {
        guard worker != nil, snapshot.session != 0 else { return }
        if owner !== controller { clear() }
        owner = controller
        stamp = snapshot
        arm(.submit(3), after: 0.014)
    }

    func dismiss(for controller: BornoInputController) {
        if owner === controller { clear() }
    }

    func current(for controller: BornoInputController) -> BornoCandidateStamp? {
        guard owner === controller, words.count > 1 else { return nil }
        return stamp
    }

    func move(for controller: BornoInputController, delta: Int) -> Bool {
        guard current(for: controller) != nil else { return false }
        guard delta > 0 || highlight > 0 else { return false }
        let oldHighlight = highlight
        highlight = max(0, min(highlight + delta, words.count - 1))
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

    private func clear() {
        request?.invalidate()
        request = nil
        if let worker { borno_candidates_invalidate(worker) }
        owner = nil
        stamp = nil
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
        guard let owner, let stamp, let worker, let bridge = owner.candidateSource(for: stamp) else {
            clear()
            return
        }
        switch phase {
        case .submit(let retries):
            switch bridge.submitCandidates(to: worker, stamp: stamp) {
            case BORNO_OK: arm(.receive(9), after: 0.008)
            case BORNO_CANDIDATE_BUSY where retries > 0: arm(.submit(retries - 1), after: 0.006)
            default: clear()
            }
        case .receive(let retries):
            guard let result = borno_candidates_take(worker) else {
                if retries > 0 { arm(.receive(retries - 1), after: 0.008) } else { clear() }
                return
            }
            defer { borno_candidates_release(result) }
            guard BornoCandidateStamp(borno_candidates_token(result)) == stamp,
                  (2...5).contains(borno_candidates_count(result)) else { clear(); return }
            var next: [String] = []
            for i in 0..<borno_candidates_count(result) {
                let bytes = borno_candidates_text(result, i)
                guard (1...192).contains(bytes.len), let pointer = bytes.data,
                      let word = String(bytes: UnsafeBufferPointer(start: pointer, count: bytes.len),
                                        encoding: .utf8) else { clear(); return }
                next.append(word)
            }
            guard let anchor = owner.candidateAnchor(for: stamp),
                  owner.candidateSource(for: stamp) != nil,
                  self.owner === owner, self.stamp == stamp else {
                // A host call can cause reentrancy: do not clear another
                // controller's valid pending snapshot.
                if self.owner === owner, self.stamp == stamp { clear() }
                return
            }
            words = next
            caret = anchor
            highlight = 0
            if !paint() { clear() }
        }
    }

    private func paint() -> Bool {
        guard let caret, words.count > 1 else { return false }
        #if BORNO_TESTING
        return !caret.isEmpty || caret.height > 0 // do not order a desktop window in tests
        #else
        if panel == nil { panel = BornoCandidateWindow() }
        return panel?.present(words: words, highlight: highlight, caret: caret) == true
        #endif
    }

    #if BORNO_TESTING
    func testSnapshot(for controller: BornoInputController) -> ([String], Int)? {
        current(for: controller) == nil ? nil : (words, highlight)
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
        setFrame(frame, display: true)
        orderFrontRegardless()
        return isVisible
    }

    static func content(words: [String], highlight: Int) -> NSView {
        let width: CGFloat = 254
        let rowHeight: CGFloat = 31
        let height: CGFloat = CGFloat(words.count) * rowHeight + 49
        let panel = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        panel.wantsLayer = true
        panel.layer?.cornerRadius = 11
        panel.layer?.borderWidth = 1
        panel.layer?.borderColor = NSColor.separatorColor.cgColor
        panel.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        panel.setAccessibilityElement(true)
        panel.setAccessibilityRole(.group)
        panel.setAccessibilityLabel("Borno word suggestions")
        panel.setAccessibilityHelp("Down chooses a suggestion. Return applies it. Escape cancels selection.")

        func label(_ string: String, _ rect: NSRect, _ font: NSFont, _ color: NSColor) -> NSTextField {
            let field = NSTextField(labelWithString: string)
            field.frame = rect
            field.font = font
            field.textColor = color
            field.lineBreakMode = .byTruncatingTail
            field.usesSingleLineMode = true
            return field
        }

        panel.addSubview(label("Suggestions", NSRect(x: 13, y: height - 24, width: 224, height: 15),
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
        panel.addSubview(label("↓ Choose   ·   ↩ Apply", NSRect(x: 13, y: 7, width: 224, height: 13),
                               .systemFont(ofSize: 10, weight: .regular), .secondaryLabelColor))
        return panel
    }
}
