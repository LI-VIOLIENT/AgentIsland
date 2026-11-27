import AppKit
import SwiftUI

@MainActor
public final class DetailWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let store: AgentHubStore
    private let settings: AppSettings
    private let onLocateInIsland: (String) -> Void
    private let onWindowClosed: () -> Void
    private var lastShownAt: Date = .distantPast

    public init(
        store: AgentHubStore,
        settings: AppSettings = .shared,
        onLocateInIsland: @escaping (String) -> Void,
        onWindowClosed: @escaping () -> Void
    ) {
        self.store = store
        self.settings = settings
        self.onLocateInIsland = onLocateInIsland
        self.onWindowClosed = onWindowClosed
        super.init()
    }

    public func show(session: MonitoredSession) {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }

        let rootView = SessionDetailWindowView(
            initialSession: session,
            store: store,
            settings: settings,
            onActivateHost: { [weak self] s in self?.store.activateHostApp(for: s) },
            onRevealWorkspace: { [weak self] s in self?.store.revealWorkspaceInFinder(for: s) },
            onLocateInIsland: { [weak self] id in self?.onLocateInIsland(id) }
        )

        let win: NSWindow
        if let existing = window {
            existing.contentView = NSHostingView(rootView: rootView)
            existing.title = "\(session.agent.displayName) · \(session.title)"
            win = existing
        } else {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            created.title = "\(session.agent.displayName) · \(session.title)"
            created.contentView = NSHostingView(rootView: rootView)
            created.isReleasedWhenClosed = false
            created.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
            created.appearance = NSAppearance(named: .darkAqua)
            created.backgroundColor = NSColor(white: 0.08, alpha: 1.0)
            created.delegate = self
            window = created
            win = created
        }

        if win.isMiniaturized {
            win.deminiaturize(nil)
        }
        let activeScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if !win.isVisible || win.screen != activeScreen || !win.isOnActiveSpace {
            if let screen = activeScreen {
                let vf = screen.visibleFrame
                win.setFrameOrigin(NSPoint(x: vf.midX - win.frame.width / 2, y: vf.midY - win.frame.height / 2))
            } else {
                win.center()
            }
        }

        lastShownAt = Date()
        win.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        if #available(macOS 14.0, *) {
            NSApp.activate()
        }
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        win.makeKeyAndOrderFront(nil)
        win.orderFrontRegardless()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak win] in
            guard let win, win.isVisible else { return }
            NSApp.activate(ignoringOtherApps: true)
            if #available(macOS 14.0, *) {
                NSApp.activate()
            }
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            win.makeKeyAndOrderFront(nil)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak win] in
            guard let win, win.isVisible, win.level == .floating else { return }
            win.level = .normal
        }
    }

    public var isVisible: Bool {
        window?.isVisible ?? false
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        if Date().timeIntervalSince(lastShownAt) > 0.12 {
            window?.level = .normal
        }
    }

    public func windowDidResignKey(_ notification: Notification) {
        if Date().timeIntervalSince(lastShownAt) > 0.35 {
            window?.level = .normal
        }
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.level = .normal
        sender.orderOut(nil)
        onWindowClosed()
        return false
    }

    public func windowWillClose(_ notification: Notification) {
        window?.level = .normal
        onWindowClosed()
    }
}

private struct SessionDetailWindowView: View {
    let initialSession: MonitoredSession
    @ObservedObject var store: AgentHubStore
    @ObservedObject var settings: AppSettings
    let onActivateHost: (MonitoredSession) -> Void
    let onRevealWorkspace: (MonitoredSession) -> Void
    let onLocateInIsland: (String) -> Void

    private var session: MonitoredSession {
        store.sessions.first(where: { $0.id == initialSession.id }) ?? initialSession
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                vendorBadge
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        Text(session.agent.fullName)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.6))
                        if let sourceLabel = session.sourceLabel {
                            Text("· \(sourceLabel)")
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.45))
                        }
                        if let model = session.modelName, !model.isEmpty {
                            Text("· \(model)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.white.opacity(0.55))
                        }
                    }
                }
                Spacer()
                phasePill
            }

            // Metadata grid
            VStack(alignment: .leading, spacing: 6) {
                if let workspace = session.workspacePath {
                    infoRow(label: "工作目录", value: workspace)
                }
                if let branch = session.gitBranch, !branch.isEmpty {
                    infoRow(label: "Git 分支", value: branch)
                }
                HStack(spacing: 16) {
                    infoChip(label: "步骤", value: "\(session.progress.completedSteps)")
                    if session.progress.tokenCount > 0 {
                        infoChip(label: "Tokens", value: "\(session.progress.tokenCount)")
                    }
                    if let cost = session.progress.costUSD, cost > 0 {
                        infoChip(label: "估算费用", value: String(format: "$%.4f", cost))
                    }
                    if let added = session.progress.linesAdded, let removed = session.progress.linesRemoved, (added + removed) > 0 {
                        infoChip(label: "代码变更", value: "+\(added) / -\(removed)")
                    }
                }
                if let ctx = session.progress.contextUsage {
                    let color = contextUsageAccentColor(
                        usedTokens: ctx.usedTokens,
                        warningTokens: settings.contextWarningTokens,
                        dangerTokens: settings.contextDangerTokens
                    )
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("上下文窗口")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.white.opacity(0.5))
                            Text("· 橙 \(ContextUsage.formattedTokens(settings.contextWarningTokens)) / 红 \(ContextUsage.formattedTokens(settings.contextDangerTokens))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.white.opacity(0.38))
                            Spacer()
                            Text(ctx.detailText)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundColor(color.opacity(0.95))
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.09))
                                Capsule()
                                    .fill(color)
                                    .frame(width: max(4, geo.size.width * CGFloat(ctx.ratio)))
                            }
                        }
                        .frame(height: 6)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            // Status summary
            HStack(spacing: 8) {
                if session.phase == .running {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(session.statusSummary)
                    .font(.system(size: 12.5))
                    .foregroundColor(.white.opacity(0.86))
                Spacer()
            }
            .padding(10)
            .background(Color.white.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text("最近事件时间线（只读快照）")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.55))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if session.recentEvents.isEmpty {
                        Text("暂无事件详情")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.4))
                            .padding(.vertical, 12)
                    } else {
                        ForEach(session.recentEvents.reversed()) { event in
                            HStack(alignment: .top, spacing: 10) {
                                Text(timeFormatter.string(from: event.timestamp))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.4))
                                    .frame(width: 62, alignment: .leading)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(event.title)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundColor(.white.opacity(0.88))
                                    Text(event.detail)
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.white.opacity(0.68))
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.035))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }

            Divider().overlay(Color.white.opacity(0.1))

            HStack(spacing: 10) {
                Button("跳到对话") {
                    onActivateHost(session)
                }
                .buttonStyle(.borderedProminent)

                if session.workspacePath != nil {
                    Button("打开目录") {
                        onRevealWorkspace(session)
                    }
                }

                Button("在灵动岛中展开") {
                    onLocateInIsland(session.id)
                }

                Spacer()

                Text("只读监听模式 · 不干预工具审批")
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.4))
            }
        }
        .padding(18)
        .frame(minWidth: 560, minHeight: 460)
        .preferredColorScheme(.dark)
    }

    private var vendorBadge: some View {
        let vendor = agentIslandSessionVendor(for: session.agent.islandAgentKindString)
        return ZStack {
            Circle().fill(Color.white.opacity(0.08))
            if let img = AgentIslandVendorMarkImageStore.shared.image(for: vendor) {
                Image(nsImage: img)
                    .resizable()
                    .renderingMode(.template)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 20, height: 20)
                    .foregroundColor(.white.opacity(0.9))
            }
        }
        .frame(width: 38, height: 38)
    }

    private var phasePill: some View {
        let (label, color): (String, Color) = {
            switch session.phase {
            case .running: return ("运行中", agentIslandOrange)
            case .completed: return ("已完成", agentIslandUnreadGreen)
            case .error: return ("出错 / 中断", agentIslandErrorRed)
            case .idle: return ("空闲", .gray)
            }
        }()
        return Text(label)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.16))
            .clipShape(Capsule())
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.45))
                .frame(width: 58, alignment: .leading)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private func infoChip(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundColor(.white.opacity(0.45))
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundColor(.white.opacity(0.88))
        }
    }

    private var timeFormatter: DateFormatter {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }
}
