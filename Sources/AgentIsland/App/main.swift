import AppKit
import Foundation

if CommandLine.arguments.dropFirst().contains("--dump-sessions") {
    let agy = AgyMonitor().fetchSessions(limit: 10) ?? []
    let codex = CodexMonitor().fetchSessions(limit: 10) ?? []
    let claude = ClaudeCodeMonitor().fetchSessions(limit: 10, hideCindyInternalBots: true)
    let all = agy + codex + claude

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    if let data = try? encoder.encode(all), let json = String(data: data, encoding: .utf8) {
        print(json)
    }
    exit(0)
}

// Single-instance guard: if launched again from Launchpad, Spotlight, or Applications,
// activate the running app and directly open Settings.
if let bundleId = Bundle.main.bundleIdentifier {
    let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
        .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    if let running = existing.first {
        running.activate(options: [.activateAllWindows])
        DistributedNotificationCenter.default().postNotificationName(
            agentIslandOpenSettingsNotificationName,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        exit(0)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
