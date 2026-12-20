import AppKit

final class BornoGuideApp: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let guide = BornoGuideWindows.standalone()
        guide.makeKeyAndOrderFront(nil)
        window = guide
        if #available(macOS 14.0, *) {
            NSApplication.shared.activate()
        } else {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { window?.makeKeyAndOrderFront(nil) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
if CommandLine.arguments.dropFirst().elementsEqual(["--smoke-guide"]) {
    guard Bundle.main.bundleIdentifier == "org.borno.guide.Borno", BornoBridge.abiAvailable else { exit(1) }
    app.setActivationPolicy(.prohibited)
    let window = BornoGuideWindows.standalone()
    guard window.contentView is BornoGuideView, !window.isVisible else { exit(1) }
    print("PASS standalone Borno Guide: bundle, real engine bridge, and native view; no IMK listener")
} else {
    app.setActivationPolicy(.regular)
    let menu = NSMenu()

    func addMenu(_ name: String, items: [(String, Selector, String)]) -> NSMenu {
        let title = NSMenuItem()
        let submenu = NSMenu(title: name)
        for (label, action, shortcut) in items {
            submenu.addItem(withTitle: label, action: action, keyEquivalent: shortcut)
        }
        title.submenu = submenu
        menu.addItem(title)
        return submenu
    }

    _ = addMenu("Borno Guide", items: [
        ("Quit Borno Guide", #selector(NSApplication.terminate(_:)), "q"),
    ])
    _ = addMenu("File", items: [
        ("Close Window", #selector(NSWindow.performClose(_:)), "w"),
    ])
    let edit = addMenu("Edit", items: [
        ("Undo", Selector(("undo:")), "z"),
        ("Redo", Selector(("redo:")), "z"),
        ("Cut", #selector(NSText.cut(_:)), "x"),
        ("Copy", #selector(NSText.copy(_:)), "c"),
        ("Paste", #selector(NSText.paste(_:)), "v"),
        ("Select All", #selector(NSText.selectAll(_:)), "a"),
    ])
    edit.item(at: 1)?.keyEquivalentModifierMask = [.command, .shift]
    edit.insertItem(.separator(), at: 2)
    app.mainMenu = menu

    let delegate = BornoGuideApp()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
