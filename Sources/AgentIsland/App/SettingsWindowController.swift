import AppKit
import SwiftUI

@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let settings: AppSettings
    private let store: AgentHubStore
    private let onToggleIslandExpand: () -> Void
    private let onQuit: () -> Void
    private let onWindowClosed: () -> Void
    private var lastShownAt: Date = .distantPast

    public init(
        settings: AppSettings,
        store: AgentHubStore,
        onToggleIslandExpand: @escaping () -> Void = {},
        onQuit: @escaping () -> Void = { MainActor.assumeIsolated { NSApp.terminate(nil) } },
        onWindowClosed: @escaping () -> Void
    ) {
        self.settings = settings
        self.store = store
        self.onToggleIslandExpand = onToggleIslandExpand
        self.onQuit = onQuit
        self.onWindowClosed = onWindowClosed
        super.init()
    }

    public func show() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }

        let win: NSWindow
        if let existing = window {
            win = existing
        } else {
            let view = SettingsView(
                settings: settings,
                store: store,
                onToggleIslandExpand: onToggleIslandExpand,
                onQuit: onQuit
            )
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 640, height: 660),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            created.title = "Agent Island 偏好设置"
            created.contentView = NSHostingView(rootView: view)
            created.isReleasedWhenClosed = false
            created.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
            created.minSize = NSSize(width: 580, height: 540)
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
                let origin = NSPoint(
                    x: vf.midX - win.frame.width / 2,
                    y: vf.midY - win.frame.height / 2
                )
                win.setFrameOrigin(origin)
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
        win.makeFirstResponder(nil)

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

private struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: AgentHubStore
    let onToggleIslandExpand: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                appearanceTab
                    .tabItem { Label("灵动岛与角色", systemImage: "sparkles") }

                monitorsTab
                    .tabItem { Label("只读数据源", systemImage: "eye") }

                alertsTab
                    .tabItem { Label("通知与音效", systemImage: "bell") }
            }
            .padding(16)

            Divider()

            HStack(spacing: 10) {
                Text("点击左上角 × 关闭设置，灵动岛将在顶部继续运行")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("展开灵动岛", action: onToggleIslandExpand)
                    .buttonStyle(.bordered)
                Button("退出 Agent Island", action: onQuit)
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 580, idealWidth: 620, minHeight: 540, idealHeight: 620)
    }

    private var appearanceTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GroupBox("灵动岛与系统行为") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("显示顶部悬浮灵动岛", isOn: $settings.islandVisible)
                        Toggle("鼠标悬停胶囊时自动展开（离开后自动收起）", isOn: $settings.hoverToExpand)
                        Toggle("轻提醒模式（任务完成/出错时不自动弹出卡片，仅更新胶囊徽标）", isOn: $settings.subtleReminders)

                        Toggle(
                            "登录 macOS 时自动启动",
                            isOn: Binding(
                                get: { settings.launchAtLogin },
                                set: { settings.setLaunchAtLogin($0) }
                            )
                        )
                        if let err = settings.launchAtLoginError {
                            Text(err)
                                .font(.caption)
                                .foregroundColor(.orange)
                        }

                        Picker("显示屏幕", selection: $settings.displayTarget) {
                            ForEach(IslandDisplayTarget.allCases) { target in
                                Text(target.title).tag(target)
                            }
                        }
                        .pickerStyle(.menu)

                        Picker("灵动岛展示模式", selection: $settings.displayMode) {
                            ForEach([IslandDisplayMode.activeAndRecent, .active, .primary, .all]) { mode in
                                Text(mode == .activeAndRecent ? "仅运行中与未处理结果（推荐）" : mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)

                        HStack {
                            Text("可拖拽灵动岛顶部移动位置，或拖拽左右边缘调整宽度。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("重置位置与宽度") {
                                settings.resetLayoutPreferences()
                            }
                        }
                    }
                    .padding(8)
                }

                contextThresholdsGroupBox

                GroupBox("角色皮肤（迁移自 Cindy）") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 10)], spacing: 10) {
                        ForEach(AgentIslandMascotCatalog.skins, id: \.self) { skin in
                            let selected = settings.mascotSkin == skin
                            Button {
                                settings.mascotSkin = skin
                            } label: {
                                VStack(spacing: 6) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(Color.black.opacity(0.92))
                                            .frame(width: 56, height: 56)
                                        AgentIslandMascotView(
                                            skin: skin,
                                            state: selected ? .working : .idle,
                                            size: 38
                                        )
                                        .agentIslandMascotAnimationsActive(selected)
                                    }
                                    Text(AgentIslandMascotCatalog.displayName(for: skin))
                                        .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? .primary : .secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.03))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                }
            }
        }
    }

    private var contextThresholdsGroupBox: some View {
        GroupBox("上下文 Token 变色阈值") {
            VStack(alignment: .leading, spacing: 10) {
                Text("按对话当前占用的 Token 数量变色（不再按窗口百分比），适合 1M 大上下文模型提前提醒压缩。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    Text("快捷预设")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    contextPresetButton(title: "轻量 80k/150k", warning: 80_000, danger: 150_000)
                    contextPresetButton(title: "推荐 120k/200k", warning: 120_000, danger: 200_000)
                    contextPresetButton(title: "宽松 200k/400k", warning: 200_000, danger: 400_000)
                    contextPresetButton(title: "长上下文 400k/700k", warning: 400_000, danger: 700_000)
                }

                ContextTokenThresholdRow(
                    label: "橙色提醒阈值",
                    dotColor: agentIslandOrange,
                    tokens: settings.contextWarningTokens,
                    onUpdate: { newWarning in
                        settings.updateContextThresholds(
                            warningTokens: newWarning,
                            dangerTokens: max(newWarning, settings.contextDangerTokens)
                        )
                    }
                )

                ContextTokenThresholdRow(
                    label: "红色警告阈值",
                    dotColor: agentIslandErrorRed,
                    tokens: settings.contextDangerTokens,
                    onUpdate: { newDanger in
                        settings.updateContextThresholds(
                            warningTokens: min(settings.contextWarningTokens, newDanger),
                            dangerTokens: newDanger
                        )
                    }
                )

                HStack(spacing: 8) {
                    Text("颜色效果")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    thresholdPreviewBadge(
                        text: "< \(ContextUsage.formattedTokens(settings.contextWarningTokens)) 正常",
                        color: Color(red: 0.40, green: 0.78, blue: 0.96)
                    )
                    thresholdPreviewBadge(
                        text: "≥ \(ContextUsage.formattedTokens(settings.contextWarningTokens)) 提醒",
                        color: agentIslandOrange
                    )
                    thresholdPreviewBadge(
                        text: "≥ \(ContextUsage.formattedTokens(settings.contextDangerTokens)) 警告",
                        color: agentIslandErrorRed
                    )
                }
            }
            .padding(8)
        }
    }

    private func contextPresetButton(title: String, warning: Int, danger: Int) -> some View {
        let active = settings.contextWarningTokens == warning && settings.contextDangerTokens == danger
        return Button(title) {
            settings.updateContextThresholds(warningTokens: warning, dangerTokens: danger)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(active ? .accentColor : .secondary)
    }

    private func thresholdPreviewBadge(text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14))
            .clipShape(Capsule())
    }

    private var monitorsTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 20))
                    .foregroundColor(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("严格只读监听承诺")
                        .font(.headline)
                    Text("本应用绝不写入 hooks.json / settings.json，不插入任何工具审批 hook，不接管命令确认流程，不破坏您原有的 auto-approve / always allow 配置。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            GroupBox("已接入的本地 AI Coding Agent") {
                VStack(alignment: .leading, spacing: 12) {
                    monitorRow(
                        title: "Antigravity (agy)",
                        path: "~/.gemini/antigravity/conversation_summaries.db + brain/*/transcript.jsonl",
                        available: store.health.agyAvailable,
                        count: store.recentHistorySessions.filter { $0.agent == .agy }.count,
                        isOn: $settings.monitorAgy
                    )
                    Divider()
                    monitorRow(
                        title: "Codex CLI / Codex App",
                        path: "~/.codex/state_5.sqlite + sessions/*/rollout-*.jsonl",
                        available: store.health.codexAvailable,
                        count: store.recentHistorySessions.filter { $0.agent == .codex }.count,
                        isOn: $settings.monitorCodex
                    )
                    Divider()
                    monitorRow(
                        title: "Claude Code",
                        path: "~/.claude/projects/*/*.jsonl",
                        available: store.health.claudeAvailable,
                        count: store.recentHistorySessions.filter { $0.agent == .claude }.count,
                        isOn: $settings.monitorClaude
                    )
                    Divider()
                    Toggle("过滤 Cindy 内部机器人工作区会话", isOn: $settings.hideCindyInternalBots)
                        .font(.system(size: 12.5))
                }
                .padding(8)
            }

            HStack {
                Button("立即扫描刷新") {
                    store.refreshNow()
                }
                Spacer()
                Text("活跃/未读 \(store.visibleSessions.count) 项 · 近期索引 \(store.recentHistorySessions.count) 项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private func monitorRow(title: String, path: String, available: Bool, count: Int, isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(available ? "已就绪 (\(count))" : "未检测到数据")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(available ? .green : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((available ? Color.green : Color.gray).opacity(0.14))
                        .clipShape(Capsule())
                }
                Text(path)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
        }
    }

    private var alertsTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("系统通知") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("当任务完成或出错时发送 macOS 通知中心提醒", isOn: $settings.notificationsEnabled)
                    Text("点击通知可直接展开顶部灵动岛并定位到对应会话详情。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("提示音效（来自 Cindy 素材库）") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("启用提示音", isOn: $settings.soundEnabled)

                    soundPickerRow(label: "任务完成", selection: $settings.soundComplete)
                    soundPickerRow(label: "任务出错", selection: $settings.soundError)
                    soundPickerRow(label: "新任务启动", selection: $settings.soundStart)
                }
                .padding(8)
            }

            Spacer()
        }
    }

    private func soundPickerRow(label: String, selection: Binding<String>) -> some View {
        HStack {
            Text(label)
                .frame(width: 90, alignment: .leading)
            Picker("", selection: selection) {
                ForEach(agentIslandSoundChoices, id: \.id) { choice in
                    Text(choice.label).tag(choice.id)
                }
            }
            .labelsHidden()
            Button("试听") {
                AgentIslandSoundPlayer.shared.play(soundId: selection.wrappedValue)
            }
            .disabled(selection.wrappedValue == "none")
        }
    }
}

private struct ContextTokenThresholdRow: View {
    let label: String
    let dotColor: Color
    let tokens: Int
    let onUpdate: (Int) -> Void

    @State private var draftK: String = ""
    @State private var lastTextEmittedTokens: Int? = nil
    @FocusState private var isFocused: Bool

    private var clampedSliderK: Double {
        let k = Double(tokens) / 1000.0
        return min(1000.0, max(10.0, k))
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)
                Text(label)
                    .font(.system(size: 12.5, weight: .medium))
            }
            .frame(width: 106, alignment: .leading)

            Slider(
                value: Binding(
                    get: { clampedSliderK },
                    set: { newK in
                        let rounded = Int((newK / 10.0).rounded()) * 10_000
                        isFocused = false
                        lastTextEmittedTokens = nil
                        draftK = "\(rounded / 1000)"
                        onUpdate(rounded)
                    }
                ),
                in: 10...1000,
                step: 10
            )

            HStack(spacing: 4) {
                TextField("k", text: $draftK)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 58)
                    .focused($isFocused)
                    .onSubmit {
                        commitDraft()
                    }
                Text("k")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Stepper(
                "",
                value: Binding(
                    get: { tokens / 1000 },
                    set: { newK in
                        isFocused = false
                        lastTextEmittedTokens = nil
                        draftK = "\(newK)"
                        onUpdate(newK * 1000)
                    }
                ),
                in: (AppSettings.minContextThresholdTokens / 1000)...(AppSettings.maxContextThresholdTokens / 1000),
                step: 10
            )
            .labelsHidden()
        }
        .onAppear {
            draftK = "\(tokens / 1000)"
        }
        .onChange(of: tokens) { _, newTokens in
            if lastTextEmittedTokens == newTokens {
                lastTextEmittedTokens = nil
            } else {
                draftK = "\(newTokens / 1000)"
            }
        }
        .onChange(of: draftK) { _, newValue in
            guard isFocused else { return }
            let digits = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let k = Int(digits), k >= 10, k <= 2000 {
                let emitted = k * 1000
                lastTextEmittedTokens = emitted
                onUpdate(emitted)
            }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                commitDraft()
            }
        }
    }

    private func commitDraft() {
        let digits = draftK.trimmingCharacters(in: .whitespacesAndNewlines)
        if let k = Int(digits) {
            onUpdate(k * 1000)
        }
        draftK = "\(tokens / 1000)"
    }
}
