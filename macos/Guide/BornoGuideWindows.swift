import AppKit

enum BornoGuideWindows {
    private static var panel: NSPanel?

    static func fromInputMenu(layout: BornoLayout) {
        if let existing = panel, existing.isVisible {
            (existing.contentView as? BornoGuideView)?.showLayout(layout)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: BornoGuideView.size),
                             styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.title = "Borno Layout Guide"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.becomesKeyOnlyIfNeeded = false
        setContents(of: window, layout: layout, page: .layouts)
        panel = window
        window.makeKeyAndOrderFront(nil)
    }

    static func standalone() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: BornoGuideView.size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Borno Guide"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        setContents(of: window, layout: .borno, page: .overview)
        return window
    }

    private static func setContents(of window: NSWindow, layout: BornoLayout, page: BornoGuideView.Page) {
        window.contentMinSize = BornoGuideView.minimumSize
        window.contentView = BornoGuideView(layout: layout, startAt: page)
        if let available = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            window.setContentSize(NSSize(
                width: min(BornoGuideView.size.width, max(BornoGuideView.minimumSize.width, available.width - 36)),
                height: min(BornoGuideView.size.height, max(BornoGuideView.minimumSize.height, available.height - 62))))
        }
        window.center()
    }
}
