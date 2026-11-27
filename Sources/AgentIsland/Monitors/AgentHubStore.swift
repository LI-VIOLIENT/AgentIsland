import AppKit
import Combine
import Foundation

public struct AgentTransitionEvent: Equatable {
    public let session: MonitoredSession
    public let from: SessionPhase
    public let to: SessionPhase
}

public struct DataSourceHealth: Equatable {
    public let agyAvailable: Bool
    public let codexAvailable: Bool
    public let claudeAvailable: Bool
}

@MainActor
public final class AgentHubStore: ObservableObject {
    @Published public private(set) var sessions: [MonitoredSession] = []
    @Published public private(set) var unreadSessionIds: Set<String> = []
    @Published public private(set) var selectedFilter: AgentFilter = .all
    @Published public var inspectedSessionId: String?
    @Published public private(set) var lastUpdatedAt: Date = Date()
    @Published public private(set) var health: DataSourceHealth = DataSourceHealth(
        agyAvailable: false,
        codexAvailable: false,
        claudeAvailable: false
    )

    public var onSessionTransition: ((AgentTransitionEvent) -> Void)?

    private let settings: AppSettings
    private let agyMonitor: AgyMonitor
    private let codexMonitor: CodexMonitor
    private let claudeMonitor: ClaudeCodeMonitor

    private var lastSessionsByAgent: [AgentKind: [MonitoredSession]] = [:]
    private var previousPhaseById: [String: SessionPhase] = [:]
    private var pendingAcknowledgeOnExitId: String?
    private var hasSeededInitialState = false
    private var pollTimer: Timer?
    private var currentPollInterval: TimeInterval = 5.0
    private var watchSources: [DispatchSourceFileSystemObject] = []
    private var pendingDebounceWork: DispatchWorkItem?
    private var isRefreshing = false

    public init(
        settings: AppSettings = .shared,
        agyMonitor: AgyMonitor = AgyMonitor(),
        codexMonitor: CodexMonitor = CodexMonitor(),
        claudeMonitor: ClaudeCodeMonitor = ClaudeCodeMonitor()
    ) {
        self.settings = settings
        self.agyMonitor = agyMonitor
        self.codexMonitor = codexMonitor
        self.claudeMonitor = claudeMonitor
    }

    public func start() {
        refreshNow()
        installFilesystemWatchers()
        schedulePollTimer(interval: 3.0)
    }

    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        pendingDebounceWork?.cancel()
        pendingDebounceWork = nil
        for src in watchSources {
            src.cancel()
        }
        watchSources.removeAll()
    }

    private func schedulePollTimer(interval: TimeInterval) {
        if pollTimer != nil && abs(currentPollInterval - interval) < 0.1 {
            return
        }
        currentPollInterval = interval
        pollTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshNow()
            }
        }
        pollTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func isUnacknowledged(_ session: MonitoredSession) -> Bool {
        guard let ackAt = settings.acknowledgedActivityById[session.id] else {
            return true
        }
        return session.lastActivityAt.timeIntervalSince1970 > ackAt + 1.0
    }

    /// Strict Cindy-parity island visibility:
    /// Only running tasks, unacknowledged recent completions (<= 24h), unacknowledged recent errors (<= 4h),
    /// or the session currently being inspected in detail view.
    /// Viewed or dismissed completed/error sessions disappear immediately until new activity arrives.
    public var visibleSessions: [MonitoredSession] {
        let now = lastUpdatedAt
        let activeOnly = sessions.filter { session in
            if session.id == inspectedSessionId {
                return true
            }
            switch session.phase {
            case .running:
                return true
            case .completed:
                return isUnacknowledged(session)
                    && unreadSessionIds.contains(session.id)
                    && now.timeIntervalSince(session.lastActivityAt) <= 24 * 3600
            case .error:
                return isUnacknowledged(session)
                    && now.timeIntervalSince(session.lastActivityAt) <= 4 * 3600
            case .idle:
                return false
            }
        }
        if settings.displayMode == .primary {
            return Array(activeOnly.prefix(1))
        }
        return activeOnly
    }

    /// All non-dismissed 7-day sessions for the Menu Bar Popover's secondary "历史" tab.
    public var recentHistorySessions: [MonitoredSession] {
        sessions
    }

    public var filteredVisibleSessions: [MonitoredSession] {
        visibleSessions.filter { selectedFilter.matches($0.agent) }
    }

    public func count(for filter: AgentFilter) -> Int {
        visibleSessions.filter { filter.matches($0.agent) }.count
    }

    public func runningCount(for filter: AgentFilter = .all) -> Int {
        visibleSessions.filter { filter.matches($0.agent) && $0.phase == .running }.count
    }

    public var unacknowledgedTerminalCount: Int {
        visibleSessions.filter { $0.phase == .completed || $0.phase == .error }.count
    }

    public var inspectedSession: MonitoredSession? {
        guard let id = inspectedSessionId else { return nil }
        return sessions.first { $0.id == id }
    }

    public func setFilter(_ filter: AgentFilter) {
        selectedFilter = filter
    }

    public func inspectSession(_ sessionId: String?) {
        if let prevId = pendingAcknowledgeOnExitId, prevId != sessionId {
            acknowledgeAndHide(prevId)
            pendingAcknowledgeOnExitId = nil
        }

        inspectedSessionId = sessionId
        if let sessionId,
           let session = sessions.first(where: { $0.id == sessionId }),
           session.phase == .completed || session.phase == .error {
            // Keep visible while the user is reading its detail view, then auto-hide on exit.
            unreadSessionIds.remove(sessionId)
            pendingAcknowledgeOnExitId = sessionId
        }
    }

    /// Called when exiting detail view (`back-to-list`) or collapsing the island.
    public func finishInspectingSession() {
        let currentId = inspectedSessionId
        inspectedSessionId = nil
        if let ackId = pendingAcknowledgeOnExitId ?? currentId,
           let session = sessions.first(where: { $0.id == ackId }),
           session.phase == .completed || session.phase == .error {
            acknowledgeAndHide(ackId)
        }
        pendingAcknowledgeOnExitId = nil
    }

    public func acknowledgeAndHide(_ sessionId: String) {
        unreadSessionIds.remove(sessionId)
        if pendingAcknowledgeOnExitId == sessionId {
            pendingAcknowledgeOnExitId = nil
        }
        if inspectedSessionId == sessionId {
            inspectedSessionId = nil
        }
        let timestamp = sessions.first(where: { $0.id == sessionId })?.lastActivityAt.timeIntervalSince1970
            ?? Date().timeIntervalSince1970
        settings.recordAcknowledged(sessionId: sessionId, activityTimestamp: timestamp)
    }

    public func acknowledgeAllTerminal() {
        for session in visibleSessions where session.phase == .completed || session.phase == .error {
            acknowledgeAndHide(session.id)
        }
    }

    public func refreshNow() {
        guard !isRefreshing else { return }
        isRefreshing = true

        let monitorAgy = settings.monitorAgy
        let monitorCodex = settings.monitorCodex
        let monitorClaude = settings.monitorClaude
        let hideCindyBots = settings.hideCindyInternalBots
        let agy = agyMonitor
        let codex = codexMonitor
        let claude = claudeMonitor

        Task.detached(priority: .utility) { [weak self] in
            let agyResult: [MonitoredSession]? = monitorAgy ? agy.fetchSessions(limit: 20) : []
            let codexResult: [MonitoredSession]? = monitorCodex ? codex.fetchSessions(limit: 20) : []
            let claudeResult: [MonitoredSession] = monitorClaude
                ? claude.fetchSessions(limit: 20, hideCindyInternalBots: hideCindyBots)
                : []

            let health = DataSourceHealth(
                agyAvailable: agy.databaseExists,
                codexAvailable: codex.dataSourceExists,
                claudeAvailable: claude.dataSourceExists
            )

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.mergeMonitorResults(
                    agyResult: agyResult,
                    codexResult: codexResult,
                    claudeResult: claudeResult,
                    health: health
                )
                self.isRefreshing = false
            }
        }
    }

    public func mergeMonitorResults(
        agyResult: [MonitoredSession]?,
        codexResult: [MonitoredSession]?,
        claudeResult: [MonitoredSession]?,
        health: DataSourceHealth? = nil,
        now: Date = Date()
    ) {
        if let agyResult {
            lastSessionsByAgent[.agy] = agyResult
        }
        if let codexResult {
            lastSessionsByAgent[.codex] = codexResult
        }
        if let claudeResult {
            lastSessionsByAgent[.claude] = claudeResult
        }

        var merged: [MonitoredSession] = []
        if settings.monitorAgy, let list = lastSessionsByAgent[.agy] { merged.append(contentsOf: list) }
        if settings.monitorCodex, let list = lastSessionsByAgent[.codex] { merged.append(contentsOf: list) }
        if settings.monitorClaude, let list = lastSessionsByAgent[.claude] { merged.append(contentsOf: list) }

        applyScannedSessions(merged, health: health, now: now)
    }

    public func applyScannedSessions(_ scanned: [MonitoredSession], health: DataSourceHealth? = nil, now: Date = Date()) {
        if let health, self.health != health {
            self.health = health
        }

        var transitions: [AgentTransitionEvent] = []
        for session in scanned {
            let unacked = isUnacknowledged(session)
            if !hasSeededInitialState {
                // On initial app launch: seed only very recent unacknowledged completions (<= 30 min)
                // and recent unacknowledged errors (<= 4h) so we don't flood the island with stale history.
                if session.phase == .completed && unacked && now.timeIntervalSince(session.lastActivityAt) <= 30 * 60 {
                    unreadSessionIds.insert(session.id)
                }
            } else {
                let prev = previousPhaseById[session.id]
                if prev == .running && (session.phase == .completed || session.phase == .error) {
                    if session.phase == .completed {
                        unreadSessionIds.insert(session.id)
                    }
                    // If user had previously dismissed this session, newer terminal activity clears ack automatically
                    transitions.append(AgentTransitionEvent(session: session, from: .running, to: session.phase))
                } else if (session.phase == .completed || session.phase == .error) && unacked && prev != session.phase {
                    // New activity on a previously dismissed/idle session
                    if session.phase == .completed {
                        unreadSessionIds.insert(session.id)
                    }
                    transitions.append(AgentTransitionEvent(session: session, from: prev ?? .idle, to: session.phase))
                } else if prev == nil && session.phase == .running {
                    transitions.append(AgentTransitionEvent(session: session, from: .idle, to: session.phase))
                } else if session.phase == .running {
                    // Running session has fresh activity; if it was pendingAcknowledgeOnExit, cancel pending ack
                    if pendingAcknowledgeOnExitId == session.id {
                        pendingAcknowledgeOnExitId = nil
                    }
                }
            }
            previousPhaseById[session.id] = session.phase
        }
        hasSeededInitialState = true

        let unread = unreadSessionIds
        let sorted = scanned.sorted { lhs, rhs in
            let lRunning = lhs.phase == .running
            let rRunning = rhs.phase == .running
            if lRunning != rRunning { return lRunning }

            let lAttention = unread.contains(lhs.id) || lhs.phase == .error
            let rAttention = unread.contains(rhs.id) || rhs.phase == .error
            if lAttention != rAttention { return lAttention }

            if lhs.lastActivityAt != rhs.lastActivityAt {
                return lhs.lastActivityAt > rhs.lastActivityAt
            }
            return lhs.phase.sortRank < rhs.phase.sortRank
        }

        let hasChanges = sorted != self.sessions
        if hasChanges {
            self.sessions = sorted
            self.lastUpdatedAt = now
        }

        let anyRunning = sorted.contains { $0.phase == .running }
        if pollTimer != nil {
            schedulePollTimer(interval: anyRunning ? 2.0 : 5.0)
        }

        for event in transitions {
            onSessionTransition?(event)
        }
    }

    // MARK: - Read-Only OS Helpers

    @MainActor
    public func activateHostApp(for session: MonitoredSession) {
        HostAppNavigator.openSession(session)
        if session.phase == .completed || session.phase == .error {
            acknowledgeAndHide(session.id)
        }
    }

    public func revealWorkspaceInFinder(for session: MonitoredSession) {
        if let workspace = session.workspacePath, FileManager.default.fileExists(atPath: workspace) {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: workspace)
        } else if let sourceFile = session.sourceFilePath, FileManager.default.fileExists(atPath: sourceFile) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: sourceFile)])
        }
    }

    // MARK: - Filesystem Wakeup Watchers

    private func installFilesystemWatchers() {
        let pathsToWatch = [
            agyMonitor.baseDirectory.appendingPathComponent("conversation_summaries.db-wal").path,
            agyMonitor.databaseURL.path,
            codexMonitor.baseDirectory.appendingPathComponent("state_5.sqlite-wal").path,
            codexMonitor.databaseURL.path,
            codexMonitor.sessionsDirectoryURL.path,
            claudeMonitor.projectsDirectoryURL.path,
        ]

        for path in pathsToWatch {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .extend, .rename, .attrib],
                queue: DispatchQueue.global(qos: .utility)
            )
            source.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scheduleDebouncedRefresh()
                }
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            watchSources.append(source)
        }
    }

    private func scheduleDebouncedRefresh() {
        pendingDebounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.refreshNow()
        }
        pendingDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}
