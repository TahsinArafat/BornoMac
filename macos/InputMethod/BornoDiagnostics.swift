import AppKit
import Foundation

/// Optional, in-process only. The type intentionally accepts no payload:
/// neither event, input word, document, client identity nor native geometry.
enum BornoTraceEvent: String {
    case captureStarted = "capture-started"
    case captureStopped = "capture-stopped"
    case captureExpired = "capture-expired"
    case captureLimit = "capture-limit"
    case captureStoppedSecure = "capture-stopped-secure-input"
    case listenerReady = "listener-ready"
    case bindingActive = "binding-active-at-start"
    case bindingInactive = "binding-inactive-at-start"
    case activationCalled = "activation-callback"
    case bindingConfirmed = "binding-confirmed"
    case bindingPending = "binding-pending"
    case deactivated = "deactivation-callback"
    case hostCommit = "host-commit"
    case keyDelivered = "key-delivered"
    case keyConsumed = "key-consumed"
    case keyPassed = "key-passed-through"
    case editReentrant = "reentry-during-host-edit"
    case noCurrentClient = "client-unavailable"
    case wrongBinding = "client-not-bound"
    case unsupportedHost = "client-not-unicode"
    case foreignMark = "foreign-mark-refused"
    case unknownSelection = "selection-unverified"
    case clientChanged = "client-changed-during-read"
    case reducerFailure = "edit-engine-unavailable"
    case composing = "marked-text-updated"
    case compositionCleared = "marked-text-cleared"
    case literalCommit = "literal-committed"
    case alternateCommit = "alternate-committed"
    case candidateScheduled = "preview-scheduled"
    case candidateUnpositioned = "preview-no-safe-position"
    case candidateLiteral = "typed-preview-ready"
    case candidateRanked = "alternates-ready"
    case candidateWorkerUnavailable = "alternates-unavailable"
    case candidateTimeout = "alternates-timeout"
    case candidateWindowRejected = "window-not-ordered"
    case candidateHidden = "preview-hidden"
}

/// Development capture. Opt in via the input-source menu; default is off.
/// At most 255 records plus a terminal reason. Relative 100 ms buckets only.
/// No disk, preferences, Console, network, or clipboard integration.
final class BornoDiagnostics: NSObject {
    static let shared = BornoDiagnostics()

    private static let captureLength: TimeInterval = 45
    private static let reportLifetime: TimeInterval = 180
    private static let capacity = 256

    private struct Row {
        let bucket: UInt16
        let event: BornoTraceEvent
    }

    private let clock: () -> TimeInterval
    private let usesTimers: Bool
    private var rows: [Row] = []
    private var started: TimeInterval?
    private(set) var recording = false
    private var listenerDidStart = false
    private var captureTimer: Timer?
    private var reportTimer: Timer?
    private var reportWindow: NSPanel?
    private weak var outputView: NSTextView?

    init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         usesTimers: Bool = true) {
        self.clock = clock
        self.usesTimers = usesTimers
        super.init()
    }

    var hasReport: Bool {
        discardExpired()
        return started != nil
    }

    func listenerReady() {
        listenerDidStart = true
        record(.listenerReady)
    }

    func start(bindingActive: Bool) {
        clear()
        started = clock()
        recording = true
        record(.captureStarted)
        if listenerDidStart { record(.listenerReady) }
        record(bindingActive ? .bindingActive : .bindingInactive)
        if usesTimers {
            captureTimer = addTimer(Self.captureLength, selector: #selector(expireCapture(_:)))
            reportTimer = addTimer(Self.reportLifetime, selector: #selector(expireReport(_:)))
        }
    }

    private func addTimer(_ interval: TimeInterval, selector: Selector) -> Timer {
        let timer = Timer(timeInterval: interval, target: self, selector: selector, userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    @objc private func expireCapture(_ timer: Timer) {
        if captureTimer === timer { stop(.captureExpired) }
    }

    @objc private func expireReport(_ timer: Timer) {
        if reportTimer === timer { clear() }
    }

    func record(_ event: BornoTraceEvent) {
        guard recording, let started else { return } // no clocks or allocations when off
        let elapsed = clock() - started
        if elapsed >= Self.captureLength {
            stop(.captureExpired)
        } else if rows.count >= Self.capacity - 1 {
            stop(.captureLimit)
        } else {
            append(event, elapsed: elapsed)
        }
    }

    func stop(_ reason: BornoTraceEvent = .captureStopped) {
        guard recording, let started else { return }
        recording = false
        captureTimer?.invalidate()
        captureTimer = nil
        append(reason, elapsed: clock() - started)
    }

    func clear() {
        captureTimer?.invalidate()
        reportTimer?.invalidate()
        captureTimer = nil
        reportTimer = nil
        rows.removeAll(keepingCapacity: false)
        started = nil
        recording = false
        outputView?.string = ""
        reportWindow?.orderOut(nil)
        reportWindow = nil
    }

    private func append(_ event: BornoTraceEvent, elapsed: TimeInterval) {
        let bucket = UInt16(max(0, min(Self.captureLength, elapsed)) * 10)
        rows.append(Row(bucket: bucket, event: event))
    }

    private func discardExpired() {
        if let started, clock() - started >= Self.reportLifetime { clear() }
    }

    func report() -> String? {
        discardExpired()
        guard started != nil else { return nil }
        return rows.map { "\($0.bucket * 100) ms  \($0.event.rawValue)" }.joined(separator: "\n")
    }

    func showReport() {
        stop()
        guard let text = report() else { return }
        if let reportWindow {
            outputView?.string = text
            reportWindow.orderFrontRegardless()
            return
        }
        let frame = NSRect(x: 0, y: 0, width: 470, height: 326)
        let window = NSPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable,
                                                           .utilityWindow, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.title = "Borno · Test diagnostics"
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        let scroll = NSScrollView(frame: frame)
        scroll.hasVerticalScroller = true
        scroll.autoresizingMask = [.width, .height]
        let output = NSTextView(frame: scroll.bounds)
        output.autoresizingMask = [.width, .height]
        output.textContainerInset = NSSize(width: 14, height: 12)
        output.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        output.isEditable = false
        output.isSelectable = true
        output.string = text
        scroll.documentView = output
        window.contentView = scroll
        window.center()
        outputView = output
        reportWindow = window
        window.orderFrontRegardless()
    }
}
