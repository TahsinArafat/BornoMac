import AppKit

enum BornoGuideWindows {
    private static var panel: NSPanel?

    static func fromInputMenu(layout: BornoLayout) {
        if let existing = panel, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: BornoGuideView.size),
                             styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.title = "Borno Layout Guide"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.becomesKeyOnlyIfNeeded = false
        window.contentView = BornoGuideView(layout: layout)
        panel = window
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    static func standalone() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: BornoGuideView.size),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Borno Guide"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentView = BornoGuideView(layout: .borno)
        window.center()
        return window
    }
}
