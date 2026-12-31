// Usage: PhoneCheck <folder for screen pictures>. See scripts/check.sh.
#if DEBUG && os(macOS)
import AppKit
import MoneyJarPhone

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    await PhoneCheck.run(into: URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? NSTemporaryDirectory()))
    exit(0)
}
app.run()
#endif
