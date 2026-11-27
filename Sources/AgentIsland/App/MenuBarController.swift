import AppKit
import Combine
import SwiftUI

@MainActor
public final class MenuBarController: NSObject, NSPopoverDelegate {
    private let store: AgentHubStore
    private let coordinator: IslandCoordinator
    private let settings: AppSettings
    private let onOpenSettings: () -> Void
    private let onOpenDetailWindow: (MonitoredSession) -> Void

    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var eventMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    public init(
        store: AgentHubStore,
        coordinator: IslandCoordinator,
        settings: AppSettings,
        onOpenSettings: @escaping () -> Void,
        onOpenDetailWindow: @escaping (MonitoredSession) -> Void
    ) {
        self.store = store
        self.coordinator = coordinator
        self.settings = settings
        self.onOpenSettings = onOpenSettings
        self.onOpenDetailWindow = onOpenDetailWindow
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        configureButton()
        configurePopover()
        bindUpdates()
    }

    deinit {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
        }
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        if let symbol = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Agent Island") {
            symbol.isTemplate = true
            button.image = symbol
            button.imagePosition = .imageLeading
        } else {
            button.title = "Island"
        }
        button.toolTip = "Agent Island — 本地只读 AI Agent 状态中心"
        button.target = self
        button.action = #selector(handleStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.appearance = NSAppearance(named: .darkAqua)
        let rootView = MenuBarPopoverView(
            store: store,
            coordinator: coordinator,
            settings: settings,
            onSelectSession: { [weak self] session in
                self?.closePopover()
                if self?.settings.islandVisible == true {
                    self?.coordinator.expand(toSessionId: session.id)
                } else {
                    self?.store.inspectSession(session.id)
                    self?.onOpenDetailWindow(session)
                }
            },
            onOpenSettings: { [weak self] in
                NSApp.activate(ignoringOtherApps: true)
                self?.closePopover()
                self?.onOpenSettings()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        popover.contentViewController = hosting
        popover.contentSize = NSSize(width: 376, height: 470)
    }

    private func bindUpdates() {
        Publishers.CombineLatest(store.$sessions, store.$unreadSessionIds)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.updateStatusButtonTitle()
            }
            .store(in: &cancellables)
    }

    private func updateStatusButtonTitle() {
        guard let button = statusItem.button else { return }
        let visible = store.visibleSessions
        let running = visible.filter { $0.phase == .running }.count
        let attention = visible.filter { $0.phase == .completed || $0.phase == .error }.count

        if running > 0 && attention > 0 {
            button.title = " \(running)·\(attention)"
        } else if running > 0 {
            button.title = " \(running)"
        } else if attention > 0 {
            button.title = " \(attention)"
        } else {
            button.title = ""
        }
    }

    @objc private func handleStatusBarClick(_ sender: Any?) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showQuickContextMenu()
            return
        }
        togglePopover()
    }

    private func togglePopover() {
        if popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }
    }

    private func closePopover() {
        popover.performClose(nil)
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    public func popoverDidClose(_ notification: Notification) {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    private func showQuickContextMenu() {
        let menu = NSMenu()
        let expandItem = NSMenuItem(
            title: coordinator.isExpanded ? "收起灵动岛" : "展开灵动岛",
            action: #selector(ctxToggleExpand),
            keyEquivalent: ""
        )
        expandItem.target = self
        menu.addItem(expandItem)

        let visibleItem = NSMenuItem(
            title: settings.islandVisible ? "隐藏顶部灵动岛" : "显示顶部灵动岛",
            action: #selector(ctxToggleVisible),
            keyEquivalent: ""
        )
        visibleItem.target = self
        menu.addItem(visibleItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "偏好设置…", action: #selector(ctxOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "退出 Agent Island", action: #selector(ctxQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func ctxToggleExpand() {
        if !settings.islandVisible { settings.islandVisible = true }
        coordinator.toggleExpanded()
    }

    @objc private func ctxToggleVisible() {
        settings.islandVisible.toggle()
        if !settings.islandVisible { coordinator.collapse() }
    }

    @objc private func ctxOpenSettings() {
        NSApp.activate(ignoringOtherApps: true)
        onOpenSettings()
    }
    @objc private func ctxQuit() { NSApp.terminate(nil) }
}

// MARK: - SwiftUI Menu Bar Popover

private enum PopoverTab: String, CaseIterable, Identifiable {
    case active = "活跃 / 待看"
    case history = "近期历史"
    var id: String { rawValue }
}

private struct MenuBarPopoverView: View {
    @ObservedObject var store: AgentHubStore
    @ObservedObject var coordinator: IslandCoordinator
    @ObservedObject var settings: AppSettings
    let onSelectSession: (MonitoredSession) -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    @State private var tab: PopoverTab = .active
    @State private var filter: AgentFilter = .all

    private var baseList: [MonitoredSession] {
        tab == .active ? store.visibleSessions : store.recentHistorySessions
    }

    private var displayedSessions: [MonitoredSession] {
        baseList.filter { filter.matches($0.agent) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.white.opacity(0.08))
            tabAndFilterBar
            sessionList
            Divider().overlay(Color.white.opacity(0.08))
            footerControls
        }
        .frame(width: 376, height: 470)
        .background(Color(white: 0.08))
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.07))
                    .frame(width: 30, height: 30)
                AgentIslandMascotView(
                    skin: settings.mascotSkin,
                    state: store.runningCount() > 0 ? .working : .idle,
                    size: 20
                )
                .agentIslandMascotAnimationsActive(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Agent Island")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                    HStack(spacing: 3) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 8.5))
                        Text("只读")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundColor(agentIslandUnreadGreen)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(agentIslandUnreadGreen.opacity(0.14))
                    .clipShape(Capsule())
                }
                Text("运行中 \(store.runningCount()) · 待查看 \(store.unacknowledgedTerminalCount)")
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.55))
            }

            Spacer()

            Button { store.refreshNow() } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.75))
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.07))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("立即刷新")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.75))
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.07))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("偏好设置")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var tabAndFilterBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(PopoverTab.allCases) { item in
                    let selected = tab == item
                    Button {
                        tab = item
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .foregroundColor(selected ? .white : .white.opacity(0.55))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(selected ? Color.white.opacity(0.13) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            HStack(spacing: 5) {
                ForEach(AgentFilter.allCases) { f in
                    let isSel = filter == f
                    let count = baseList.filter { f.matches($0.agent) }.count
                    Button {
                        filter = f
                    } label: {
                        HStack(spacing: 4) {
                            Text(f.title)
                            if count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundColor(.white.opacity(isSel ? 0.9 : 0.45))
                            }
                        }
                        .font(.system(size: 10.5, weight: isSel ? .semibold : .regular))
                        .foregroundColor(isSel ? .white : .white.opacity(0.62))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(isSel ? Color.white.opacity(0.16) : Color.white.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if tab == .active && store.unacknowledgedTerminalCount > 0 {
                    Button {
                        store.acknowledgeAllTerminal()
                    } label: {
                        Text("清空已完")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.white.opacity(0.65))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.07))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var sessionList: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                if displayedSessions.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: tab == .active ? "checkmark.circle" : "tray")
                            .font(.system(size: 24))
                            .foregroundColor(.white.opacity(0.28))
                        Text(tab == .active ? "暂无运行中或待查看的任务" : "暂无近期历史记录")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.45))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 52)
                } else {
                    ForEach(displayedSessions.prefix(25)) { session in
                        PopoverSessionRow(
                            session: session,
                            contextWarningTokens: settings.contextWarningTokens,
                            contextDangerTokens: settings.contextDangerTokens,
                            canDismiss: tab == .active && (session.phase == .completed || session.phase == .error),
                            onTap: { onSelectSession(session) },
                            onDismiss: { store.acknowledgeAndHide(session.id) }
                        )
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private var footerControls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                quickToggle(
                    title: settings.islandVisible ? "灵动岛已开启" : "灵动岛已隐藏",
                    icon: "capsule.tophalf.filled",
                    active: settings.islandVisible
                ) {
                    settings.islandVisible.toggle()
                    if !settings.islandVisible { coordinator.collapse() }
                }

                quickToggle(
                    title: "悬停展开",
                    icon: "cursorarrow.motionlines",
                    active: settings.hoverToExpand
                ) {
                    settings.hoverToExpand.toggle()
                }

                quickToggle(
                    title: "提示音",
                    icon: settings.soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                    active: settings.soundEnabled
                ) {
                    settings.soundEnabled.toggle()
                }
            }

            HStack {
                Button {
                    if !settings.islandVisible { settings.islandVisible = true }
                    coordinator.toggleExpanded()
                } label: {
                    Text(coordinator.isExpanded ? "收起顶部胶囊" : "展开顶部胶囊")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundColor(agentIslandBlue)

                Spacer()

                Button("退出") {
                    onQuit()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.5))
            }
            .padding(.horizontal, 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func quickToggle(title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundColor(active ? .white : .white.opacity(0.5))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(active ? Color.white.opacity(0.14) : Color.white.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct PopoverSessionRow: View {
    let session: MonitoredSession
    let contextWarningTokens: Int
    let contextDangerTokens: Int
    let canDismiss: Bool
    let onTap: () -> Void
    let onDismiss: () -> Void
    @State private var hovered = false

    private var accentColor: Color {
        switch session.phase {
        case .running: return agentIslandOrange
        case .completed: return agentIslandUnreadGreen
        case .error: return agentIslandErrorRed
        case .idle: return Color.white.opacity(0.45)
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(accentColor.opacity(0.14))
                let vendor = agentIslandSessionVendor(for: session.agent.islandAgentKindString)
                if let img = AgentIslandVendorMarkImageStore.shared.image(for: vendor) {
                    Image(nsImage: img)
                        .resizable()
                        .renderingMode(.template)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 14, height: 14)
                        .foregroundColor(accentColor)
                }
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 5) {
                    Text(session.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.92))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if hovered && canDismiss {
                        Button(action: onDismiss) {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundColor(.white.opacity(0.75))
                                .frame(width: 16, height: 16)
                                .background(Color.white.opacity(0.15))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Circle()
                            .fill(accentColor)
                            .frame(width: 6, height: 6)
                        Text(relativeTime(session.lastActivityAt))
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundColor(.white.opacity(0.42))
                    }
                }
                HStack(spacing: 6) {
                    Text(session.statusSummary)
                        .font(.system(size: 10.5))
                        .foregroundColor(.white.opacity(0.58))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let ctx = session.progress.contextUsage {
                        let color = contextUsageAccentColor(
                            usedTokens: ctx.usedTokens,
                            warningTokens: contextWarningTokens,
                            dangerTokens: contextDangerTokens
                        )
                        Text("CTX \(ctx.compactTokenText)")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(color.opacity(0.92))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(color.opacity(0.14))
                            .clipShape(Capsule())
                            .help("上下文占用 \(ctx.detailText) · 橙 \(ContextUsage.formattedTokens(contextWarningTokens)) / 红 \(ContextUsage.formattedTokens(contextDangerTokens))")
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(hovered ? 0.08 : 0.04))
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: onTap)
    }

    private func relativeTime(_ date: Date) -> String {
        let sec = max(1, Int(Date().timeIntervalSince(date)))
        if sec < 60 { return "\(sec)s" }
        let min = sec / 60
        if min < 60 { return "\(min)m" }
        let hr = min / 60
        if hr < 24 { return "\(hr)h" }
        return "\(hr / 24)d"
    }
}
