import Combine
import Foundation

@MainActor
public final class IslandCoordinator: ObservableObject {
    @Published public private(set) var isExpanded = false

    private let store: AgentHubStore
    private let settings: AppSettings
    private let notifications: NotificationService
    private let controllerManager = AgentIslandDisplayControllerManager()

    public var onOpenSettings: (() -> Void)?
    public var onOpenDetailWindow: ((MonitoredSession) -> Void)?

    private var cancellables = Set<AnyCancellable>()
    private var screens: [AgentIslandScreenMetrics] = []
    private var measuredContentHeight: Double = 0
    private var compactReminder: AgentIslandCompactReminder?
    private var transientRevealSessionId: String?
    private var transientRevealTimer: Timer?
    private var reminderTimer: Timer?
    private var hoverExpandTimer: Timer?
    private var hoverCollapseTimer: Timer?
    private var elapsedRefreshTimer: Timer?
    private var expandedViaHover = false
    private var expandedDisplayId: Int?
    private var dragActive = false
    private var hoverCooldownUntil: Date = .distantPast
    private var outsideClickProtectedUntil: Date = .distantPast

    // Cindy timing constants (state.ts)
    private let hoverExpandDelay: TimeInterval = 0.45
    private let mouseLeaveCollapseDelay: TimeInterval = 0.18
    private let hoverCooldownDuration: TimeInterval = 0.35
    private let outsideClickProtectionDuration: TimeInterval = 0.30

    public init(
        store: AgentHubStore,
        settings: AppSettings = .shared,
        notifications: NotificationService? = nil
    ) {
        self.store = store
        self.settings = settings
        self.notifications = notifications ?? .shared

        self.screens = AgentIslandScreenMetricsProvider.allMetrics()
        setupCallbacks()
        setupBindings()
        startElapsedRefreshTimer()
        publishState()
    }

    public func stop() {
        reminderTimer?.invalidate()
        transientRevealTimer?.invalidate()
        hoverExpandTimer?.invalidate()
        hoverCollapseTimer?.invalidate()
        elapsedRefreshTimer?.invalidate()
        controllerManager.closeAll()
    }

    public func expand(toSessionId sessionId: String? = nil, displayId: Int? = nil, viaHover: Bool = false) {
        hoverExpandTimer?.invalidate()
        hoverCollapseTimer?.invalidate()
        dismissTransientReveal(acknowledge: false)
        expandedViaHover = viaHover
        if let displayId {
            expandedDisplayId = displayId
        } else if expandedDisplayId == nil {
            expandedDisplayId = AgentIslandScreenMetricsProvider.preferredDisplayId()
        }
        if let sessionId {
            store.inspectSession(sessionId)
        }
        isExpanded = true
        outsideClickProtectedUntil = Date().addingTimeInterval(outsideClickProtectionDuration)
        measuredContentHeight = 0
        publishState()
    }

    public func collapse(setCooldown: Bool = true) {
        hoverExpandTimer?.invalidate()
        hoverCollapseTimer?.invalidate()
        expandedViaHover = false
        expandedDisplayId = nil
        isExpanded = false
        if setCooldown {
            hoverCooldownUntil = Date().addingTimeInterval(hoverCooldownDuration)
        }
        store.finishInspectingSession()
        measuredContentHeight = 0
        publishState()
    }

    public func toggleExpanded() {
        if isExpanded { collapse() } else { expand() }
    }

    public func triggerReminderAndAlerts(for transition: AgentTransitionEvent) {
        let session = transition.session
        if transition.to == .completed {
            if settings.soundEnabled {
                AgentIslandSoundPlayer.shared.play(soundId: settings.soundComplete)
            }
            if settings.subtleReminders || isExpanded {
                showCompactReminder(phase: "completed", duration: 3.5)
            } else {
                showTransientReveal(sessionId: session.id, duration: 6.0)
            }
            if settings.notificationsEnabled {
                notifications.postSessionAlert(session: session, isError: false)
            }
        } else if transition.to == .error {
            if settings.soundEnabled {
                AgentIslandSoundPlayer.shared.play(soundId: settings.soundError)
            }
            if settings.subtleReminders || isExpanded {
                showCompactReminder(phase: "error", duration: 4.5)
            } else {
                showTransientReveal(sessionId: session.id, duration: 10.0)
            }
            if settings.notificationsEnabled {
                notifications.postSessionAlert(session: session, isError: true)
            }
        } else if transition.to == .running && transition.from != .running {
            if transientRevealSessionId == session.id {
                dismissTransientReveal(acknowledge: false)
            }
            if settings.soundEnabled && settings.soundStart != "none" {
                AgentIslandSoundPlayer.shared.play(soundId: settings.soundStart)
            }
        }
    }

    private func showTransientReveal(sessionId: String, duration: TimeInterval) {
        transientRevealTimer?.invalidate()
        transientRevealSessionId = sessionId
        measuredContentHeight = 0
        publishState()

        transientRevealTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dismissTransientReveal(acknowledge: false)
            }
        }
    }

    private func dismissTransientReveal(acknowledge: Bool) {
        transientRevealTimer?.invalidate()
        transientRevealTimer = nil
        if let id = transientRevealSessionId {
            transientRevealSessionId = nil
            if acknowledge {
                store.acknowledgeAndHide(id)
            }
            measuredContentHeight = 0
            publishState()
        }
    }

    private func showCompactReminder(phase: String, duration: TimeInterval) {
        reminderTimer?.invalidate()
        let until = Date().addingTimeInterval(duration).timeIntervalSince1970 * 1000.0
        compactReminder = AgentIslandCompactReminder(phase: phase, until: until)
        publishState()

        reminderTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.compactReminder = nil
                self?.publishState()
            }
        }
    }

    private func startElapsedRefreshTimer() {
        elapsedRefreshTimer?.invalidate()
        elapsedRefreshTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isExpanded else { return }
                self.publishState()
            }
        }
    }

    private func setupCallbacks() {
        controllerManager.onEvent = { [weak self] payload in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleIslandEvent(payload)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleIslandEvent(payload)
                }
            }
        }

        store.onSessionTransition = { [weak self] transition in
            self?.triggerReminderAndAlerts(for: transition)
        }
    }

    private func setupBindings() {
        Publishers.CombineLatest4(
            store.$sessions,
            store.$unreadSessionIds,
            store.$selectedFilter,
            store.$inspectedSessionId
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _, _, _ in
            self?.publishState()
        }
        .store(in: &cancellables)

        Publishers.CombineLatest4(
            settings.$mascotSkin,
            settings.$soundEnabled,
            settings.$islandVisible,
            settings.$displayMode
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _, _, _ in
            self?.publishState()
        }
        .store(in: &cancellables)

        Publishers.CombineLatest3(
            settings.$layoutByDisplayId,
            settings.$displayTarget,
            settings.$acknowledgedActivityById
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _, _ in
            self?.publishState()
        }
        .store(in: &cancellables)

        Publishers.CombineLatest(
            settings.$contextWarningTokens,
            settings.$contextDangerTokens
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _ in
            self?.publishState()
        }
        .store(in: &cancellables)
    }

    private func handleIslandEvent(_ payload: [String: Any]) {
        guard let type = payload["type"] as? String else { return }
        let displayId = payload["displayId"] as? Int

        switch type {
        case "expand":
            expand(displayId: displayId, viaHover: false)
        case "collapse":
            collapse(setCooldown: true)
        case "outside-click":
            if Date() < outsideClickProtectedUntil { return }
            if transientRevealSessionId != nil {
                dismissTransientReveal(acknowledge: false)
                hoverCooldownUntil = Date().addingTimeInterval(hoverCooldownDuration)
            } else if isExpanded {
                collapse(setCooldown: true)
            }
        case "hover":
            let menuBar = payload["menuBar"] as? Bool ?? false
            let panel = payload["panel"] as? Bool ?? false
            handleHover(menuBar: menuBar, panel: panel, displayId: displayId)
        case "drag":
            dragActive = payload["active"] as? Bool ?? false
            if dragActive {
                hoverCollapseTimer?.invalidate()
                hoverExpandTimer?.invalidate()
            }
        case "layout":
            if let displayId {
                let ratio = payload["centerXRatio"] as? Double
                let width = payload["contentWidth"] as? Double
                let expanded = payload["expanded"] as? Bool ?? false
                settings.updateLayoutPreference(
                    displayId: displayId,
                    centerXRatio: ratio,
                    contentWidth: width,
                    expanded: expanded
                )
            }
        case "content-height":
            if let height = payload["height"] as? Double, height > 0 {
                if abs(measuredContentHeight - height) >= 1 {
                    measuredContentHeight = height
                    publishState()
                }
            }
        case "focus-session":
            if let sessionId = payload["sessionId"] as? String {
                transientRevealTimer?.invalidate()
                transientRevealTimer = nil
                transientRevealSessionId = nil
                store.inspectSession(sessionId)
                measuredContentHeight = 0
                if !isExpanded {
                    isExpanded = true
                    expandedDisplayId = displayId ?? expandedDisplayId
                    outsideClickProtectedUntil = Date().addingTimeInterval(outsideClickProtectionDuration)
                }
                publishState()
            }
        case "back-to-list":
            store.finishInspectingSession()
            measuredContentHeight = 0
            publishState()
        case "select-filter":
            if let raw = payload["filter"] as? String, let filter = AgentFilter(rawValue: raw) {
                store.setFilter(filter)
                measuredContentHeight = 0
                publishState()
            }
        case "dismiss-session", "completion-action":
            if let sessionId = payload["sessionId"] as? String {
                if transientRevealSessionId == sessionId {
                    dismissTransientReveal(acknowledge: true)
                } else {
                    store.acknowledgeAndHide(sessionId)
                    measuredContentHeight = 0
                    publishState()
                }
            }
        case "mark-all-read":
            store.acknowledgeAllTerminal()
            measuredContentHeight = 0
            publishState()
        case "toggle-sound":
            settings.soundEnabled.toggle()
        case "refresh-now":
            store.refreshNow()
        case "open-settings":
            collapse(setCooldown: false)
            DispatchQueue.main.async { [weak self] in
                self?.onOpenSettings?()
            }
        case "open-host-app":
            if let sessionId = payload["sessionId"] as? String,
               let session = store.sessions.first(where: { $0.id == sessionId }) {
                store.activateHostApp(for: session)
                collapse(setCooldown: true)
            }
        case "open-workspace":
            if let sessionId = payload["sessionId"] as? String,
               let session = store.sessions.first(where: { $0.id == sessionId }) {
                store.revealWorkspaceInFinder(for: session)
            }
        case "open-detail-window":
            if let sessionId = payload["sessionId"] as? String,
               let session = store.sessions.first(where: { $0.id == sessionId }) {
                collapse(setCooldown: false)
                onOpenDetailWindow?(session)
            }
        case "screen-metrics":
            if let newScreens = payload["screens"] as? [AgentIslandScreenMetrics] {
                self.screens = newScreens
            } else {
                self.screens = AgentIslandScreenMetricsProvider.allMetrics()
            }
            publishState()
        default:
            break
        }
    }

    private func handleHover(menuBar: Bool, panel: Bool, displayId: Int?) {
        guard !dragActive else { return }
        if menuBar || panel {
            hoverCollapseTimer?.invalidate()
            // Suppress hover expand while a transient card is showing or inside cooldown after manual collapse
            guard transientRevealSessionId == nil, Date() >= hoverCooldownUntil else { return }
            if !isExpanded && menuBar && settings.hoverToExpand {
                hoverExpandTimer?.invalidate()
                hoverExpandTimer = Timer.scheduledTimer(withTimeInterval: hoverExpandDelay, repeats: false) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, !self.isExpanded, !self.dragActive, Date() >= self.hoverCooldownUntil else { return }
                        self.expand(displayId: displayId, viaHover: true)
                    }
                }
            }
        } else {
            hoverExpandTimer?.invalidate()
            hoverCooldownUntil = .distantPast
            if isExpanded && expandedViaHover && store.inspectedSessionId == nil {
                hoverCollapseTimer?.invalidate()
                hoverCollapseTimer = Timer.scheduledTimer(withTimeInterval: mouseLeaveCollapseDelay, repeats: false) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, self.isExpanded, self.expandedViaHover, !self.dragActive else { return }
                        self.collapse(setCooldown: false)
                    }
                }
            }
        }
    }

    public func publishState() {
        let allVisible = store.visibleSessions
        let activeList = store.filteredVisibleSessions
        let unreadSet = store.unreadSessionIds

        let transientSession = transientRevealSessionId.flatMap { id in
            store.sessions.first { $0.id == id }
        }
        let isTransientActive = !isExpanded && transientSession != nil

        let renderedList: [MonitoredSession]
        if let transientSession, isTransientActive {
            renderedList = [transientSession]
        } else {
            renderedList = activeList
        }

        let islandSessions = renderedList.map { session in
            session.toAgentIslandSession(isUnread: unreadSet.contains(session.id))
        }

        let runningCount = allVisible.filter { $0.phase == .running }.count
        let unreadCompletedCount = allVisible.filter {
            ($0.phase == .completed && unreadSet.contains($0.id)) || $0.phase == .error
        }.count

        let prioritySession = islandSessions.first ?? allVisible.first.map {
            $0.toAgentIslandSession(isUnread: unreadSet.contains($0.id))
        }

        let pillSnapshot = AgentIslandPillSnapshot(
            priorityId: prioritySession?.sessionId,
            priorityStatus: prioritySession?.phase ?? "idle",
            priorityMicroTitle: prioritySession?.displayTitle ?? "",
            priorityCompactTitle: prioritySession?.displayTitle ?? "",
            sessionCount: allVisible.count,
            runningSessionCount: runningCount,
            pendingInteractionCount: 0,
            unreadCompletedCount: unreadCompletedCount,
            deferredRevealCount: 0,
            attentionCount: unreadCompletedCount
        )

        var filterCounts: [AgentFilter: Int] = [:]
        for f in AgentFilter.allCases {
            filterCounts[f] = store.count(for: f)
        }

        let effectiveExpanded = isExpanded || isTransientActive
        let displaySurface: String
        if isTransientActive {
            displaySurface = "transientCard"
        } else if !isExpanded {
            displaySurface = "collapsed"
        } else if store.inspectedSession != nil {
            displaySurface = "detail"
        } else {
            displaySurface = "sessionList"
        }

        let primaryState = AgentIslandDisplayState(
            compactReminder: effectiveExpanded ? nil : compactReminder,
            visible: settings.islandVisible,
            mode: effectiveExpanded ? "expanded" : "compact",
            notchStatus: effectiveExpanded ? "expanded" : (allVisible.isEmpty ? "closed" : "peek"),
            displayPolicy: isTransientActive ? "transient" : (isExpanded ? "manualExpanded" : "peek"),
            displaySurface: displaySurface,
            layoutMode: effectiveExpanded ? "normal" : "compact",
            shadowVisible: effectiveExpanded,
            currentSessionId: prioritySession?.sessionId,
            expandedDisplayId: expandedDisplayId,
            pillSnapshot: pillSnapshot,
            sessions: islandSessions,
            totalCount: allVisible.count,
            measuredContentHeight: measuredContentHeight,
            strings: .fallback,
            soundEnabled: settings.soundEnabled,
            mascotSkin: settings.mascotSkin,
            updatedAt: store.lastUpdatedAt.timeIntervalSince1970 * 1000.0,
            contextWarningTokens: settings.contextWarningTokens,
            contextDangerTokens: settings.contextDangerTokens
        )

        let activeScreens = screens.isEmpty ? AgentIslandScreenMetricsProvider.allMetrics() : screens
        var statesByDisplayId: [Int: AgentIslandDisplayState]? = nil
        if isExpanded, !isTransientActive, activeScreens.count > 1, let targetId = expandedDisplayId {
            let compactState = AgentIslandDisplayState(
                compactReminder: compactReminder,
                visible: settings.islandVisible,
                mode: "compact",
                notchStatus: allVisible.isEmpty ? "closed" : "peek",
                displayPolicy: "peek",
                displaySurface: "collapsed",
                layoutMode: "compact",
                shadowVisible: false,
                currentSessionId: prioritySession?.sessionId,
                expandedDisplayId: nil,
                pillSnapshot: pillSnapshot,
                sessions: islandSessions,
                totalCount: allVisible.count,
                measuredContentHeight: 0,
                strings: .fallback,
                soundEnabled: settings.soundEnabled,
                mascotSkin: settings.mascotSkin,
                updatedAt: primaryState.updatedAt,
                contextWarningTokens: settings.contextWarningTokens,
                contextDangerTokens: settings.contextDangerTokens
            )
            var map: [Int: AgentIslandDisplayState] = [:]
            for s in activeScreens {
                map[s.displayId] = (s.displayId == targetId) ? primaryState : compactState
            }
            statesByDisplayId = map
        }

        let frames = AgentIslandFramePlanner.computeCarrierFrames(
            state: primaryState,
            screens: activeScreens,
            settings: settings,
            statesByDisplayId: statesByDisplayId
        )

        controllerManager.apply(
            state: primaryState,
            frames: frames,
            statesByDisplayId: statesByDisplayId,
            selectedFilter: store.selectedFilter,
            filterCounts: filterCounts,
            inspectedSession: store.inspectedSession
        )
    }
}
