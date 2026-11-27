import AppKit
import ApplicationServices
import Foundation

/// Navigates directly to a specific conversation/session inside Codex, Claude Code, or Antigravity
/// using read-only inspection, official deep links, live terminal tab matching, or CLI `--resume`.
public enum HostAppNavigator {
    private struct ProcessEntry {
        let pid: pid_t
        let ppid: pid_t
        let tty: String
        let args: String
        let executableName: String
    }

    private struct CLIHostMatch {
        let cliPid: pid_t
        let ttyPath: String?
        let ownerPid: pid_t
        let ownerBundleId: String?
    }

    // MARK: - Pure Helpers

    public static func codexDeepLinkURL(sessionId: String) -> URL? {
        let trimmed = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: allowed) ?? trimmed
        return URL(string: "codex://threads/\(encoded)")
    }

    public static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func resumeCommand(for session: MonitoredSession) -> String? {
        let sessionId = session.rawSessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sessionId.isEmpty else { return nil }

        let binaryCommand: String
        switch session.agent {
        case .claude:
            binaryCommand = "claude --resume \(shellQuoted(sessionId))"
        case .codex:
            binaryCommand = "codex resume \(shellQuoted(sessionId))"
        case .agy:
            return nil
        }

        let pathExport = #"export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:/opt/homebrew/bin:/usr/local/bin:$PATH""#
        if let workspace = session.workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !workspace.isEmpty {
            return "\(pathExport) && cd \(shellQuoted(workspace)) && \(binaryCommand)"
        }
        return "\(pathExport) && \(binaryCommand)"
    }

    // MARK: - Public Entrypoint

    @MainActor
    public static func openSession(_ session: MonitoredSession) {
        switch session.agent {
        case .codex:
            openCodexSession(session)
        case .claude:
            openClaudeSession(session)
        case .agy:
            openAntigravitySession(session)
        }
    }

    // MARK: - Agent-Specific Strategies

    @MainActor
    private static func openCodexSession(_ session: MonitoredSession) {
        let prefersDesktop = session.sourceLabel == "Codex Desktop"
            || session.sourceLabel == "Codex App"
            || session.sourceLabel == "T3 Code"

        if prefersDesktop, openCodexDeepLink(session.rawSessionId) {
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            if let liveHost = findRunningCLIHost(binaryNames: ["codex"], session: session) {
                DispatchQueue.main.async {
                    focusCLIHost(liveHost, session: session, fallbackNames: ["codex"])
                }
                return
            }

            DispatchQueue.main.async {
                if openCodexDeepLink(session.rawSessionId) {
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    if let cmd = resumeCommand(for: session), launchTerminalResume(command: cmd) {
                        return
                    }
                    DispatchQueue.main.async {
                        activateFallbackApp(bundleIds: [
                            "com.openai.codex",
                            "com.mitchellh.ghostty",
                            "dev.warp.Warp-Stable",
                            "com.googlecode.iterm2",
                            "com.microsoft.VSCode",
                            "com.apple.Terminal",
                        ])
                    }
                }
            }
        }
    }

    @MainActor
    private static func openClaudeSession(_ session: MonitoredSession) {
        DispatchQueue.global(qos: .userInitiated).async {
            if let liveHost = findRunningCLIHost(binaryNames: ["claude"], session: session) {
                DispatchQueue.main.async {
                    focusCLIHost(liveHost, session: session, fallbackNames: ["claude"])
                }
                return
            }

            if let cmd = resumeCommand(for: session), launchTerminalResume(command: cmd) {
                return
            }

            DispatchQueue.main.async {
                activateFallbackApp(bundleIds: [
                    "com.mitchellh.ghostty",
                    "dev.warp.Warp-Stable",
                    "com.googlecode.iterm2",
                    "com.microsoft.VSCode",
                    "com.todesktop.230313mzl4w4u92",
                    "com.apple.Terminal",
                ])
            }
        }
    }

    @MainActor
    private static func openAntigravitySession(_ session: MonitoredSession) {
        let running = NSWorkspace.shared.runningApplications
        let desktopAppURL = URL(fileURLWithPath: "/Applications/Antigravity.app")
        let ideAppURL = URL(fileURLWithPath: "/Applications/Antigravity IDE.app")
        let desktopRunning = running.first { $0.bundleIdentifier == "com.google.antigravity" }
        let ideRunning = running.first { $0.bundleIdentifier == "com.google.antigravity-ide" }

        let desktopExists = FileManager.default.fileExists(atPath: desktopAppURL.path)
        let ideExists = FileManager.default.fileExists(atPath: ideAppURL.path)

        if desktopRunning != nil || (desktopExists && ideRunning == nil) {
            if let app = desktopRunning {
                app.activate(options: [.activateAllWindows])
                if AXIsProcessTrusted() {
                    raiseMatchingAXWindow(pid: app.processIdentifier, hints: windowHints(for: session))
                }
            } else if desktopExists {
                NSWorkspace.shared.openApplication(at: desktopAppURL, configuration: NSWorkspace.OpenConfiguration()) { app, _ in
                    guard let app else { return }
                    DispatchQueue.main.async {
                        app.activate(options: [.activateAllWindows])
                        if AXIsProcessTrusted() {
                            raiseMatchingAXWindow(pid: app.processIdentifier, hints: windowHints(for: session))
                        }
                    }
                }
            }
            return
        }

        if ideRunning != nil || ideExists {
            if let workspace = session.workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines),
               !workspace.isEmpty,
               FileManager.default.fileExists(atPath: workspace) {
                let cliPath = "/Applications/Antigravity IDE.app/Contents/Resources/app/bin/antigravity-ide"
                if FileManager.default.isExecutableFile(atPath: cliPath) {
                    DispatchQueue.global(qos: .userInitiated).async {
                        _ = runCommand(executable: cliPath, arguments: ["-r", workspace])
                    }
                }
            }

            if let app = ideRunning {
                app.activate(options: [.activateAllWindows])
                if AXIsProcessTrusted() {
                    raiseMatchingAXWindow(pid: app.processIdentifier, hints: windowHints(for: session))
                }
            } else if ideExists {
                NSWorkspace.shared.openApplication(at: ideAppURL, configuration: NSWorkspace.OpenConfiguration()) { app, _ in
                    guard let app else { return }
                    DispatchQueue.main.async {
                        app.activate(options: [.activateAllWindows])
                    }
                }
            }
        }
    }

    // MARK: - Deep Link & Terminal Launching

    @MainActor
    private static func openCodexDeepLink(_ sessionId: String) -> Bool {
        guard let url = codexDeepLinkURL(sessionId: sessionId),
              NSWorkspace.shared.urlForApplication(toOpen: url) != nil else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    private static func launchTerminalResume(command: String) -> Bool {
        let runningBundleIds = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let ghosttyPath = "/Applications/Ghostty.app"
        let itermPath = "/Applications/iTerm.app"

        let ghosttyInstalled = FileManager.default.fileExists(atPath: ghosttyPath)
        let itermInstalled = FileManager.default.fileExists(atPath: itermPath)

        // Prefer iTerm2 when already running and Ghostty is not running; otherwise prefer Ghostty if installed.
        if itermInstalled && runningBundleIds.contains("com.googlecode.iterm2") && !runningBundleIds.contains("com.mitchellh.ghostty") {
            if launchInITerm(command: command) { return true }
        }
        if ghosttyInstalled {
            if launchInGhostty(command: command) { return true }
        }
        if itermInstalled {
            if launchInITerm(command: command) { return true }
        }
        return launchInAppleTerminal(command: command)
    }

    private static func launchInGhostty(command: String) -> Bool {
        let interactiveShell = "\(command); exec /bin/zsh -il"
        let result = runCommand(
            executable: "/usr/bin/open",
            arguments: ["-na", "/Applications/Ghostty.app", "--args", "-e", "/bin/zsh", "-lc", interactiveShell]
        )
        return result.exitCode == 0
    }

    private static func launchInITerm(command: String) -> Bool {
        let escaped = appleScriptEscaped(command)
        let script = """
        tell application "iTerm"
            activate
            if (count of windows) = 0 then
                create window with default profile
            else
                tell current window to create tab with default profile
            end if
            tell current session of current window to write text "\(escaped)"
        end tell
        """
        return runCommand(executable: "/usr/bin/osascript", arguments: ["-e", script]).exitCode == 0
    }

    private static func launchInAppleTerminal(command: String) -> Bool {
        let escaped = appleScriptEscaped(command)
        let script = """
        tell application "Terminal"
            do script "\(escaped)"
            activate
        end tell
        """
        return runCommand(executable: "/usr/bin/osascript", arguments: ["-e", script]).exitCode == 0
    }

    // MARK: - Live Process & Terminal Tab Matching

    private static func findRunningCLIHost(binaryNames: [String], session: MonitoredSession) -> CLIHostMatch? {
        let psOut = runCommand(executable: "/bin/ps", arguments: ["-axww", "-o", "pid=,ppid=,tty=,args="])
        guard psOut.exitCode == 0, !psOut.stdout.isEmpty else { return nil }

        var byPid: [pid_t: ProcessEntry] = [:]
        var candidates: [ProcessEntry] = []
        let targets = Set(binaryNames.map { $0.lowercased() })

        for rawLine in psOut.stdout.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            guard let entry = parseProcessLine(line) else { continue }
            byPid[entry.pid] = entry

            guard targets.contains(entry.executableName) else { continue }
            // Skip Codex helper/daemon processes that are not interactive sessions
            if entry.executableName == "codex",
               entry.args.contains("exec-server") || entry.args.contains("app-server") {
                continue
            }
            candidates.append(entry)
        }

        guard !candidates.isEmpty else { return nil }

        // 1. Direct UUID match on CLI arguments (e.g. `claude --resume <id>` / `codex resume <id>`)
        let rawId = session.rawSessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        var chosen: ProcessEntry?
        if !rawId.isEmpty {
            chosen = candidates
                .filter { $0.args.localizedCaseInsensitiveContains(rawId) }
                .max { $0.pid < $1.pid }
        }

        // 2. Match working directory via read-only `lsof -a -d cwd`
        if chosen == nil,
           let workspace = session.workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !workspace.isEmpty {
            let canonicalWorkspace = canonicalPath(workspace)
            let pidList = candidates.map { String($0.pid) }.joined(separator: ",")
            let lsofOut = runCommand(executable: "/usr/sbin/lsof", arguments: ["-a", "-d", "cwd", "-Fn", "-p", pidList])
            let cwdByPid = parseLsofCwdOutput(lsofOut.stdout)
            chosen = candidates
                .filter { entry in
                    guard let cwd = cwdByPid[entry.pid] else { return false }
                    return canonicalPath(cwd) == canonicalWorkspace
                }
                .max { $0.pid < $1.pid }
        }

        guard let matched = chosen else { return nil }
        guard let owner = findOwningGUIApplication(startingAt: matched.pid, table: byPid) else {
            return nil
        }

        let ttyPath: String? = (matched.tty == "??" || matched.tty.isEmpty) ? nil : "/dev/\(matched.tty)"
        return CLIHostMatch(
            cliPid: matched.pid,
            ttyPath: ttyPath,
            ownerPid: owner.processIdentifier,
            ownerBundleId: owner.bundleIdentifier
        )
    }

    @MainActor
    private static func focusCLIHost(_ host: CLIHostMatch, session: MonitoredSession, fallbackNames: [String]) {
        if let app = NSRunningApplication(processIdentifier: host.ownerPid) {
            app.activate(options: [.activateAllWindows])
        }

        if let tty = host.ttyPath {
            if host.ownerBundleId == "com.apple.Terminal" {
                DispatchQueue.global(qos: .userInitiated).async {
                    let escapedTTY = appleScriptEscaped(tty)
                    let script = """
                    tell application "Terminal"
                        repeat with w in windows
                            repeat with t in tabs of w
                                if tty of t is "\(escapedTTY)" then
                                    set selected of t to true
                                    set index of w to 1
                                    activate
                                    return
                                end if
                            end repeat
                        end repeat
                    end tell
                    """
                    _ = runCommand(executable: "/usr/bin/osascript", arguments: ["-e", script])
                }
                return
            } else if host.ownerBundleId == "com.googlecode.iterm2" {
                DispatchQueue.global(qos: .userInitiated).async {
                    let escapedTTY = appleScriptEscaped(tty)
                    let script = """
                    tell application "iTerm"
                        repeat with w in windows
                            repeat with t in tabs of w
                                repeat with s in sessions of t
                                    if tty of s is "\(escapedTTY)" then
                                        select t
                                        select w
                                        activate
                                        return
                                    end if
                                end repeat
                            end repeat
                        end repeat
                    end tell
                    """
                    _ = runCommand(executable: "/usr/bin/osascript", arguments: ["-e", script])
                }
                return
            }
        }

        if AXIsProcessTrusted() {
            raiseMatchingAXWindow(pid: host.ownerPid, hints: windowHints(for: session) + fallbackNames)
        }
    }

    private static func parseProcessLine(_ line: String) -> ProcessEntry? {
        let parts = line.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
        guard parts.count == 4,
              let pid = pid_t(parts[0]),
              let ppid = pid_t(parts[1]) else {
            return nil
        }
        let tty = String(parts[2])
        let args = String(parts[3])
        let firstToken = String(args.split(maxSplits: 1, whereSeparator: \.isWhitespace).first ?? "")
        let exeName = URL(fileURLWithPath: firstToken).lastPathComponent.lowercased()
        return ProcessEntry(pid: pid, ppid: ppid, tty: tty, args: args, executableName: exeName)
    }

    private static func parseLsofCwdOutput(_ stdout: String) -> [pid_t: String] {
        var result: [pid_t: String] = [:]
        var currentPid: pid_t?
        for rawLine in stdout.split(separator: "\n") {
            guard let prefix = rawLine.first else { continue }
            let rest = String(rawLine.dropFirst())
            if prefix == "p", let pid = pid_t(rest) {
                currentPid = pid
            } else if prefix == "n", let pid = currentPid, !rest.isEmpty {
                result[pid] = rest
            }
        }
        return result
    }

    private static func findOwningGUIApplication(startingAt pid: pid_t, table: [pid_t: ProcessEntry]) -> NSRunningApplication? {
        let guiByPid: [pid_t: NSRunningApplication] = Dictionary(
            uniqueKeysWithValues: NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
                .map { ($0.processIdentifier, $0) }
        )

        var cursor = pid
        for _ in 0..<14 {
            if let app = guiByPid[cursor] {
                return app
            }
            guard let entry = table[cursor], entry.ppid > 1, entry.ppid != cursor else {
                break
            }
            cursor = entry.ppid
        }
        return nil
    }

    // MARK: - Accessibility & Fallbacks

    private static func windowHints(for session: MonitoredSession) -> [String] {
        var hints: [String] = []
        if let project = session.projectName, !project.isEmpty {
            hints.append(project)
        }
        if !session.title.isEmpty {
            hints.append(session.title)
        }
        return hints
    }

    private static func raiseMatchingAXWindow(pid: pid_t, hints: [String]) {
        guard !hints.isEmpty else { return }
        let appElement = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else {
            return
        }

        for window in windows {
            var titleRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleRef) == .success,
                  let title = titleRef as? String, !title.isEmpty else {
                continue
            }
            if hints.contains(where: { !$0.isEmpty && title.localizedCaseInsensitiveContains($0) }) {
                AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                break
            }
        }
    }

    @MainActor
    private static func activateFallbackApp(bundleIds: [String]) {
        let running = NSWorkspace.shared.runningApplications
        for bundleId in bundleIds {
            if let app = running.first(where: { $0.bundleIdentifier == bundleId }) {
                app.activate(options: [.activateAllWindows])
                return
            }
        }
    }

    private static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func appleScriptEscaped(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func runCommand(executable: String, arguments: [String]) -> (exitCode: Int32, stdout: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = Pipe()

        do {
            try process.run()
        } catch {
            return (-1, "")
        }

        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(data: data, encoding: .utf8) ?? ""
        return (process.terminationStatus, output)
    }
}
