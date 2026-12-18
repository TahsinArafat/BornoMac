import AppKit
import InputMethodKit

enum StartupError: Error { case invalidBundle, bridge, server }

do {
    try autoreleasepool {
        let bundle = Bundle.main
        let controller = BornoInputController.self
        guard let identifier = bundle.bundleIdentifier,
              let service = bundle.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String,
              let name = bundle.object(forInfoDictionaryKey: "InputMethodServerControllerClass") as? String,
              NSClassFromString(name) == controller else { throw StartupError.invalidBundle }
        guard BornoBridge.abiAvailable else { throw StartupError.bridge }

        let smoke = Array(CommandLine.arguments.dropFirst()) == ["--smoke-server"]
        // Use the same native initializer as release, but only a separately
        // named test bundle may run the short smoke. IMK reads its legacy
        // connection name from that bundle, so it cannot claim the installed
        // keyboard's listener. No input source is registered or selected.
        let smokeName = "org.borno.inputmethod.Borno.Smoke"
        if smoke && (identifier != smokeName || service != smokeName + "_Connection") {
            throw StartupError.invalidBundle
        }
        // Register the input listener before optional suggestion setup.
        guard let server = IMKServer(name: service, bundleIdentifier: identifier) else {
            throw StartupError.server
        }
        BornoDiagnostics.shared.listenerReady()
        withExtendedLifetime(server) {
            if smoke {
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
                print("PASS native app: bundle, compiled controller, Rust ABI and IMKServer startup")
            } else {
                NSApplication.shared.run()
            }
        }
    }
} catch {
    // Startup diagnostics only. Never log a key, client identifier or text.
    FileHandle.standardError.write(Data("Borno startup failed: \(error)\n".utf8))
    exit(1)
}
