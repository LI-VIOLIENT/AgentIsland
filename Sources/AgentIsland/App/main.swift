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

// Single-instance guard: if launched again from Launchpad or Spotlight, wake up the running island.
if let bundleId = Bundle.main.bundleIdentifier {
    let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
        .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    if !existing.isEmpty {
        DistributedNotificationCenter.default().postNotificationName(
            agentIslandActivateNotificationName,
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
