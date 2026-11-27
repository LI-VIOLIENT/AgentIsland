import AppKit
import SwiftUI

private let agentIslandOpenAnimation = Animation.spring(response: 0.42, dampingFraction: 0.82)
private let agentIslandCompactSnapAnimation = Animation.spring(response: 0.18, dampingFraction: 0.76)
private let agentIslandTextWaveDuration: Double = 2.45
private let agentIslandTextWaveBandWidth: CGFloat = 72
private let expandedRowLeadingSize: CGFloat = 32

private struct ExpandedContentHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ExpandedContentHeightReader: View {
    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(key: ExpandedContentHeightPreferenceKey.self, value: proxy.size.height)
        }
    }
}

public struct AgentIslandRootView: View {
    @ObservedObject var model: AgentIslandModel
    let eventSink: ([String: Any]) -> Void
    @Namespace private var runningMascotNamespace

    public var body: some View {
        GeometryReader { proxy in
            let layout = AgentIslandLayout.compute(
                state: model.state,
                availableFrameWidth: proxy.size.width,
                locallyHovered: model.locallyHovered,
                notchBaselineHeight: model.notchBaselineHeight,
                screenMetrics: model.screenMetrics,
                hardwareNotchLayoutEnabled: model.hardwareNotchLayoutEnabled,
                preferredContentWidth: model.preferredContentWidth
            )
            ZStack(alignment: .top) {
                islandBody(layout: layout)
                    .frame(width: layout.width, height: layout.height)
                    .position(x: proxy.size.width / 2, y: layout.height / 2)
                    .transaction { transaction in
                        if model.layoutDragActive && !model.layoutSnapAnimating {
                            transaction.animation = nil
                            transaction.disablesAnimations = true
                        }
                    }
                    .animation(
                        model.layoutSnapAnimating
                            ? agentIslandCompactSnapAnimation
                            : (model.layoutDragActive ? nil : agentIslandOpenAnimation),
                        value: layout
                    )

                TrackingLayer(
                    layout: layout,
                    state: model.state,
                    dragActive: model.layoutDragActive,
                    dragMode: model.layoutDragMode
                ) { menuBar, panel in
                    model.locallyHovered = menuBar || panel
                    eventSink(["type": "hover", "menuBar": menuBar, "panel": panel])
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .opacity(model.state.visible ? 1 : 0)
            .agentIslandMascotAnimationsActive(model.mascotAnimationsActive)
            .agentIslandMascotAnimationEpoch(model.mascotAnimationEpoch)
        }
    }

    private func islandBody(layout: AgentIslandLayout) -> some View {
        ZStack(alignment: .top) {
            NotchShape(
                topExtension: layout.topExtension,
                bottomRadius: layout.bottomRadius,
                minHeight: layout.menuBarZoneHeight
            )
            .fill(Color.black)
            .shadow(
                color: Color.black.opacity(layout.shadowOpacity),
                radius: layout.shadowRadius,
                x: 0,
                y: layout.shadowY
            )

            ZStack(alignment: .top) {
                content(layout: layout)
            }
            .frame(width: layout.width, height: layout.height, alignment: .top)
            .compositingGroup()
            .clipShape(NotchShape(
                topExtension: layout.topExtension,
                bottomRadius: layout.bottomRadius,
                minHeight: layout.menuBarZoneHeight
            ))
        }
    }

    @ViewBuilder
    private func content(layout: AgentIslandLayout) -> some View {
        if layout.expanded {
            if model.state.displaySurface == "transientCard", let current = model.currentSession {
                TransientRevealCardView(
                    session: current,
                    updatedAt: model.state.updatedAt,
                    contextWarningTokens: model.state.contextWarningTokens,
                    contextDangerTokens: model.state.contextDangerTokens,
                    layout: layout,
                    strings: model.state.displayStrings,
                    soundEnabled: model.state.soundEnabled,
                    mascotSkin: model.state.displayMascotSkin,
                    runningMascotNamespace: runningMascotNamespace,
                    eventSink: eventSink
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if let inspected = model.inspectedSession {
                ExpandedSessionDetailContainer(
                    inspected: inspected,
                    contextWarningTokens: model.state.contextWarningTokens,
                    contextDangerTokens: model.state.contextDangerTokens,
                    layout: layout,
                    strings: model.state.displayStrings,
                    soundEnabled: model.state.soundEnabled,
                    mascotSkin: model.state.displayMascotSkin,
                    runningMascotNamespace: runningMascotNamespace,
                    eventSink: eventSink
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if let current = model.currentSession {
                ExpandedSessionsView(
                    current: current,
                    sessions: model.state.sessions,
                    selectedFilter: model.selectedFilter,
                    filterCounts: model.filterCounts,
                    updatedAt: model.state.updatedAt,
                    contextWarningTokens: model.state.contextWarningTokens,
                    contextDangerTokens: model.state.contextDangerTokens,
                    layout: layout,
                    strings: model.state.displayStrings,
                    soundEnabled: model.state.soundEnabled,
                    mascotSkin: model.state.displayMascotSkin,
                    runningMascotNamespace: runningMascotNamespace,
                    eventSink: eventSink
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                IdleIslandView(
                    layout: layout,
                    selectedFilter: model.selectedFilter,
                    filterCounts: model.filterCounts,
                    strings: model.state.displayStrings,
                    soundEnabled: model.state.soundEnabled,
                    mascotSkin: model.state.displayMascotSkin,
                    eventSink: eventSink
                )
                .frame(height: layout.height)
            }
        } else if let current = model.currentSession {
            CompactSessionView(
                session: current,
                pillSnapshot: model.state.pillSnapshot,
                reminder: model.state.compactReminder,
                layout: layout,
                mascotSkin: model.state.displayMascotSkin,
                runningMascotNamespace: runningMascotNamespace
            )
            .frame(height: layout.height)
        } else {
            IdleIslandView(
                layout: layout,
                selectedFilter: model.selectedFilter,
                filterCounts: model.filterCounts,
                strings: model.state.displayStrings,
                soundEnabled: model.state.soundEnabled,
                mascotSkin: model.state.displayMascotSkin,
                eventSink: eventSink
            )
            .frame(height: layout.height)
        }
    }
}

// MARK: - Transient Completion / Error Toast Card

struct TransientRevealCardView: View {
    let session: AgentIslandSession
    let updatedAt: Double
    let contextWarningTokens: Int
    let contextDangerTokens: Int
    let layout: AgentIslandLayout
    let strings: AgentIslandStrings
    let soundEnabled: Bool
    let mascotSkin: String
    let runningMascotNamespace: Namespace.ID
    let eventSink: ([String: Any]) -> Void
    @State private var lastReportedContentHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 6) {
            ExpandedIslandTopBar(
                title: session.phase == "error" ? "任务出错提醒" : "任务已完成",
                mascotState: mascotAnimationState(for: session.phase),
                layout: layout,
                strings: strings,
                soundEnabled: soundEnabled,
                mascotSkin: mascotSkin,
                runningMascotNamespace: runningMascotNamespace,
                eventSink: eventSink
            )
            .padding(.horizontal, AgentIslandGeometryConstants.expandedIslandCardHorizontalPadding)
            .padding(.top, AgentIslandGeometryConstants.expandedIslandTopPadding)

            DismissibleSessionSwipeRow(
                strings: strings,
                onFocus: {
                    eventSink(["type": "focus-session", "sessionId": session.sessionId])
                },
                onDismiss: {
                    eventSink(["type": "dismiss-session", "sessionId": session.sessionId])
                }
            ) {
                ExpandedSessionRowCard(
                    session: session,
                    updatedAt: updatedAt,
                    contextWarningTokens: contextWarningTokens,
                    contextDangerTokens: contextDangerTokens,
                    strings: strings,
                    onFocus: {
                        eventSink(["type": "focus-session", "sessionId": session.sessionId])
                    },
                    onDismiss: {
                        eventSink(["type": "dismiss-session", "sessionId": session.sessionId])
                    }
                )
            }
            .padding(.horizontal, AgentIslandGeometryConstants.expandedIslandCardHorizontalPadding)
            .padding(.bottom, AgentIslandGeometryConstants.expandedIslandBottomPadding)
        }
        .transition(.opacity)
        .background(ExpandedContentHeightReader())
        .onPreferenceChange(ExpandedContentHeightPreferenceKey.self) { height in
            let rounded = ceil(height)
            if rounded > 0, abs(lastReportedContentHeight - rounded) >= 1 {
                lastReportedContentHeight = rounded
                eventSink(["type": "content-height", "height": Double(rounded)])
            }
        }
    }
}

// MARK: - Compact Views

struct CompactSessionView: View {
    let session: AgentIslandSession
    let pillSnapshot: AgentIslandPillSnapshot
    let reminder: AgentIslandCompactReminder?
    let layout: AgentIslandLayout
    let mascotSkin: String
    let runningMascotNamespace: Namespace.ID

    var body: some View {
        if layout.hardwareNotchHidden {
            Color.clear
        } else if let reminder {
            CompactReminderView(
                reminder: reminder,
                pillSnapshot: pillSnapshot,
                layout: layout,
                mascotSkin: mascotSkin,
                runningMascotNamespace: runningMascotNamespace
            )
        } else if layout.hasHardwareNotch && !layout.expanded {
            hardwareNotchBody
        } else {
            regularBody
        }
    }

    private var regularBody: some View {
        HStack(spacing: layout.expanded ? 9 : 7) {
            compactTitleLine(showsSubtitle: showsRegularDetail)
                .layoutPriority(2)
            if showsRegularBadge {
                Spacer(minLength: 0)
                PillBadge(pillSnapshot: pillSnapshot)
                    .layoutPriority(0)
            }
        }
        .padding(.horizontal, compactHorizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var compactHorizontalPadding: CGFloat {
        layout.expanded ? AgentIslandGeometryConstants.expandedIslandHorizontalPadding : (layout.width <= 96 ? 7 : 11)
    }

    private var showsRegularDetail: Bool {
        !layout.expanded
            && !layout.hasHardwareNotch
            && layout.width >= AgentIslandGeometryConstants.compactIslandDetailCollapseContentThreshold
            && !session.subtitle.isEmpty
    }

    private var showsRegularBadge: Bool {
        !layout.expanded
            && !layout.hasHardwareNotch
            && layout.width >= AgentIslandGeometryConstants.compactIslandBadgeCollapseContentThreshold
    }

    private var hardwareNotchBody: some View {
        let sideWidth = max(32, (layout.width - layout.notchWidth) / 2)
        return HStack(spacing: 0) {
            hardwareNotchLeadingContent(sideWidth: sideWidth)
            Spacer(minLength: layout.notchWidth)
            hardwareNotchTrailingContent(sideWidth: sideWidth)
        }
    }

    private func hardwareNotchLeadingContent(sideWidth: CGFloat) -> some View {
        let textOpacity = hardwareNotchTextOpacity(sideWidth: sideWidth)
        return HStack(spacing: 6) {
            StatusDot(session: session, compact: true, mascotSkin: mascotSkin, runningMascotNamespace: runningMascotNamespace)
                .frame(width: 18, height: 18)

            compactTextView(
                compactTitle,
                fontSize: 10,
                weight: .semibold,
                color: sessionIdentityColor(for: session),
                baseOpacity: session.phase == "running" ? 0.66 : 1
            )
            .lineLimit(1)
            .truncationMode(.tail)
            .fixedSize(horizontal: true, vertical: false)
            .opacity(textOpacity)
        }
        .padding(.leading, hardwareNotchSideInset(sideWidth: sideWidth, compactWidth: 18))
        .frame(width: sideWidth, alignment: .leading)
        .clipped()
    }

    private func hardwareNotchTrailingContent(sideWidth: CGFloat) -> some View {
        let textOpacity = hardwareNotchTextOpacity(sideWidth: sideWidth)
        return HStack(spacing: 5) {
            if !session.subtitle.isEmpty {
                compactTextView(
                    session.subtitle,
                    fontSize: 9,
                    weight: .regular,
                    color: .white,
                    baseOpacity: 0.56
                )
                .lineLimit(1)
                .truncationMode(.tail)
                .opacity(textOpacity)
            }

            PillBadge(pillSnapshot: pillSnapshot, compact: true)
                .layoutPriority(1)
        }
        .padding(.trailing, hardwareNotchSideInset(sideWidth: sideWidth, compactWidth: 22))
        .frame(width: sideWidth, alignment: .trailing)
        .clipped()
    }

    private func hardwareNotchSideInset(sideWidth: CGFloat, compactWidth: CGFloat) -> CGFloat {
        max(7, (min(sideWidth, 40) - compactWidth) / 2)
    }

    private func hardwareNotchTextOpacity(sideWidth: CGFloat) -> Double {
        let progress = (sideWidth - AgentIslandGeometryConstants.hardwareNotchTextRevealStartSideWidth)
            / AgentIslandGeometryConstants.hardwareNotchTextRevealDistance
        return Double(min(1, max(0, progress)))
    }

    @ViewBuilder
    private func compactTitleLine(showsSubtitle: Bool = true) -> some View {
        let spacing: CGFloat = layout.expanded ? 9 : 7
        if showsSubtitle && !session.subtitle.isEmpty {
            GeometryReader { proxy in
                let titleMaxWidth = compactTitleMaxWidth(containerWidth: proxy.size.width, spacing: spacing)
                let titleWidth = compactTitleWidth(maxWidth: titleMaxWidth)
                HStack(spacing: spacing) {
                    StatusDot(session: session, compact: true, mascotSkin: mascotSkin, runningMascotNamespace: runningMascotNamespace)
                        .frame(width: AgentIslandGeometryConstants.compactIslandStatusIconWidth, height: AgentIslandGeometryConstants.compactIslandStatusIconWidth)
                    compactTextView(
                        compactTitle,
                        fontSize: 11,
                        weight: .semibold,
                        color: sessionIdentityColor(for: session),
                        baseOpacity: session.phase == "running" ? 0.66 : 1
                    )
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: titleWidth, alignment: .leading)
                    compactTextView(
                        session.subtitle,
                        fontSize: 10,
                        weight: .regular,
                        color: .white,
                        baseOpacity: 0.58
                    )
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
            }
            .frame(height: AgentIslandGeometryConstants.compactIslandStatusIconWidth)
        } else {
            HStack(spacing: spacing) {
                StatusDot(session: session, compact: true, mascotSkin: mascotSkin, runningMascotNamespace: runningMascotNamespace)
                compactTextView(
                    compactTitle,
                    fontSize: 11,
                    weight: .semibold,
                    color: sessionIdentityColor(for: session),
                    baseOpacity: session.phase == "running" ? 0.66 : 1
                )
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(minWidth: compactTitleMinimumWidth, maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func compactTitleMaxWidth(containerWidth: CGFloat, spacing: CGFloat) -> CGFloat {
        let availableTextWidth = max(0, containerWidth - AgentIslandGeometryConstants.compactIslandStatusIconWidth - spacing * 2)
        let minTitleWidth = min(compactTitleMinimumWidth, availableTextWidth)
        let minDetailWidth = min(AgentIslandGeometryConstants.compactIslandDetailMinimumWidth, max(0, availableTextWidth - minTitleWidth))
        let ratioMaxWidth = max(minTitleWidth, availableTextWidth * AgentIslandGeometryConstants.compactIslandTitleMaxWidthFraction)
        let absoluteMaxWidth = max(minTitleWidth, availableTextWidth - minDetailWidth)
        return min(ratioMaxWidth, absoluteMaxWidth)
    }

    private func compactTitleWidth(maxWidth: CGFloat) -> CGFloat {
        let idealWidth = measuredCompactTitleWidth()
        return min(maxWidth, idealWidth)
    }

    private func measuredCompactTitleWidth() -> CGFloat {
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let width = (compactTitle as NSString).size(withAttributes: [.font: font]).width
        return max(1, ceil(width + 1))
    }

    private var compactTitleMinimumWidth: CGFloat {
        compactTitleContainsCjk ? AgentIslandGeometryConstants.compactIslandCjkTitleMinimumWidth : AgentIslandGeometryConstants.compactIslandLatinTitleMinimumWidth
    }

    private var compactTitleContainsCjk: Bool {
        compactTitle.unicodeScalars.contains { scalar in
            (0x3400...0x9FFF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
                || (0x3040...0x30FF).contains(scalar.value)
                || (0xAC00...0xD7AF).contains(scalar.value)
        }
    }

    @ViewBuilder
    private func compactTextView(
        _ text: String,
        fontSize: CGFloat,
        weight: Font.Weight,
        color: Color,
        baseOpacity: Double
    ) -> some View {
        let font = Font.system(size: fontSize, weight: weight)
        if session.phase == "running" {
            AgentIslandWaveText(
                text: text,
                font: font,
                color: color,
                baseOpacity: baseOpacity,
                lineLimit: 1
            )
        } else {
            Text(text)
                .font(font)
                .foregroundColor(color.opacity(baseOpacity))
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var compactTitle: String {
        pillSnapshot.priorityCompactTitle.isEmpty ? session.displayTitle : pillSnapshot.priorityCompactTitle
    }
}

struct CompactReminderView: View {
    let reminder: AgentIslandCompactReminder
    let pillSnapshot: AgentIslandPillSnapshot
    let layout: AgentIslandLayout
    let mascotSkin: String
    let runningMascotNamespace: Namespace.ID

    var body: some View {
        if layout.hasHardwareNotch {
            let sideWidth = max(0, (layout.width - layout.notchWidth) / 2)
            HStack(spacing: 0) {
                notice
                    .padding(.leading, max(7, (min(sideWidth, 40) - 18) / 2))
                    .frame(width: sideWidth, alignment: .leading)
                    .clipped()
                Spacer(minLength: layout.notchWidth)
                PillBadge(pillSnapshot: pillSnapshot, compact: true)
                    .padding(.trailing, max(7, (min(sideWidth, 40) - 22) / 2))
                    .frame(width: sideWidth, alignment: .trailing)
                    .clipped()
            }
        } else {
            HStack(spacing: 7) {
                notice
                    .layoutPriority(1)
                Spacer(minLength: 0)
                PillBadge(pillSnapshot: pillSnapshot, compact: true)
                    .fixedSize()
            }
            .padding(.horizontal, 11)
        }
    }

    @ViewBuilder
    private var notice: some View {
        if let state = mascotAnimationState(for: reminder.phase) {
            RunningMascotIcon(
                skin: mascotSkin,
                state: state,
                size: AgentIslandGeometryConstants.compactIslandStatusIconWidth,
                namespace: runningMascotNamespace
            )
        } else {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(agentIslandErrorRed)
                .frame(width: AgentIslandGeometryConstants.compactIslandStatusIconWidth, height: AgentIslandGeometryConstants.compactIslandStatusIconWidth)
        }
    }
}

// MARK: - Idle View

struct IdleIslandView: View {
    let layout: AgentIslandLayout
    let selectedFilter: AgentFilter
    let filterCounts: [AgentFilter: Int]
    let strings: AgentIslandStrings
    let soundEnabled: Bool
    let mascotSkin: String
    let eventSink: ([String: Any]) -> Void
    @State private var lastReportedContentHeight: CGFloat = 0

    var body: some View {
        ZStack(alignment: .top) {
            idleContent

            if layout.expanded {
                VStack(spacing: 8) {
                    Color.clear
                        .frame(height: layout.menuBarZoneHeight + 4)

                    if filterCounts[.all, default: 0] > 0 {
                        AgentFilterBar(
                            selectedFilter: selectedFilter,
                            filterCounts: filterCounts,
                            hasTerminalItems: false,
                            onSelect: { filter in
                                eventSink(["type": "select-filter", "filter": filter.rawValue])
                            },
                            onClearTerminal: {}
                        )
                        .padding(.horizontal, AgentIslandGeometryConstants.expandedIslandCardHorizontalPadding)
                    }

                    idleStatusCard
                        .padding(.horizontal, AgentIslandGeometryConstants.expandedIslandCardHorizontalPadding)
                        .padding(.bottom, AgentIslandGeometryConstants.expandedIslandBottomPadding)
                }
                .background(ExpandedContentHeightReader())
                .onPreferenceChange(ExpandedContentHeightPreferenceKey.self) { height in
                    let rounded = ceil(height)
                    if rounded > 0, abs(lastReportedContentHeight - rounded) >= 1 {
                        lastReportedContentHeight = rounded
                        eventSink(["type": "content-height", "height": Double(rounded)])
                    }
                }

                HStack {
                    Spacer(minLength: 0)
                    ExpandedIslandToolbarControls(strings: strings, soundEnabled: soundEnabled, eventSink: eventSink)
                }
                .padding(.horizontal, AgentIslandGeometryConstants.expandedIslandCardHorizontalPadding)
                .frame(height: layout.menuBarZoneHeight, alignment: .center)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private var idleStatusCard: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return HStack(alignment: .center, spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.075))
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(agentIslandUnreadGreen.opacity(0.85))
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(selectedFilter == .all ? "所有任务已处理 · 只读监听中" : "\(selectedFilter.title) 暂无活跃或未读任务")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.84))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text("当 agy、Codex 或 Claude 有新任务运行或完成时将自动出现")
                    .font(.system(size: 10, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.45))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Button {
                    if selectedFilter != .all {
                        eventSink(["type": "select-filter", "filter": AgentFilter.all.rawValue])
                    } else {
                        eventSink(["type": "refresh-now"])
                    }
                } label: {
                    Text(selectedFilter != .all ? "看全部" : "刷新")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.75))
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    eventSink(["type": "open-settings"])
                } label: {
                    Text("设置")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.75))
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, minHeight: AgentIslandGeometryConstants.expandedIslandMultiRowHeight, alignment: .leading)
        .padding(.horizontal, 14)
        .background(
            shape
                .fill(Color.white.opacity(0.045))
                .overlay(shape.stroke(Color.white.opacity(0.06), lineWidth: 1))
        )
    }

    @ViewBuilder
    private var idleContent: some View {
        if layout.hardwareNotchHidden {
            Color.clear
        } else if layout.hasHardwareNotch {
            let sideWidth = max(0, (layout.width - layout.notchWidth) / 2)
            let textOpacity = Double(min(1, max(0, (sideWidth - AgentIslandGeometryConstants.hardwareNotchTextRevealStartSideWidth) / AgentIslandGeometryConstants.hardwareNotchTextRevealDistance)))
            HStack(spacing: 0) {
                idleMark(textOpacity: textOpacity)
                    .frame(width: sideWidth, alignment: .leading)
                    .clipped()
                Spacer(minLength: layout.notchWidth)
                Color.clear
                    .frame(width: sideWidth)
            }
            .frame(height: layout.expanded ? layout.menuBarZoneHeight : nil)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: layout.expanded ? .top : .center)
        } else {
            idleMark()
                .frame(height: layout.expanded ? layout.menuBarZoneHeight : nil)
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity,
                    alignment: layout.expanded ? .top : .center
                )
        }
    }

    private func idleMark(textOpacity: Double = 1) -> some View {
        HStack(spacing: 5) {
            AgentIslandMascotView(skin: mascotSkin, state: .idle, size: 16)
                .frame(width: 16, height: 16)
            Text(strings.displayAppName)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(Color.white.opacity(0.28))
                .opacity(textOpacity)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}

// MARK: - Top Bar & Toolbar

struct ExpandedIslandTopBar: View {
    var title: String? = nil
    let mascotState: AgentIslandMascotAnimationState?
    let layout: AgentIslandLayout
    let strings: AgentIslandStrings
    let soundEnabled: Bool
    let mascotSkin: String
    let runningMascotNamespace: Namespace.ID
    let eventSink: ([String: Any]) -> Void

    var body: some View {
        if layout.expanded && layout.hasHardwareNotch {
            hardwareNotchBody
        } else {
            regularBody
        }
    }

    private var regularBody: some View {
        HStack(spacing: 8) {
            leadingContent
            Spacer(minLength: 8)
            ExpandedIslandToolbarControls(strings: strings, soundEnabled: soundEnabled, eventSink: eventSink)
        }
        .frame(maxWidth: .infinity, minHeight: AgentIslandGeometryConstants.expandedIslandTopBarHeight, alignment: .center)
    }

    private var hardwareNotchBody: some View {
        GeometryReader { proxy in
            let notchWidth = min(layout.notchWidth, max(0, proxy.size.width))
            let sideWidth = max(0, (proxy.size.width - notchWidth) / 2)
            HStack(spacing: 0) {
                leadingContent
                    .frame(width: sideWidth, alignment: .leading)
                    .clipped()

                Color.clear
                    .frame(width: notchWidth)

                ExpandedIslandToolbarControls(strings: strings, soundEnabled: soundEnabled, eventSink: eventSink)
                    .frame(width: sideWidth, alignment: .trailing)
                    .clipped()
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
        }
        .frame(
            maxWidth: .infinity,
            minHeight: AgentIslandGeometryConstants.expandedIslandTopBarHeight,
            maxHeight: AgentIslandGeometryConstants.expandedIslandTopBarHeight,
            alignment: .center
        )
    }

    @ViewBuilder
    private var leadingContent: some View {
        HStack(spacing: 7) {
            if let mascotState {
                RunningMascotIcon(skin: mascotSkin, state: mascotState, size: 18, namespace: runningMascotNamespace)
            }
            Text(title ?? strings.displayAppName)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundColor(Color.white.opacity(0.45))
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

struct ExpandedIslandToolbarControls: View {
    let strings: AgentIslandStrings
    let soundEnabled: Bool
    let eventSink: ([String: Any]) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ExpandedIslandToolbarButton(
                systemName: soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                help: soundEnabled ? strings.muteSound : strings.enableSound,
                iconOpacity: soundEnabled ? 0.64 : 0.45
            ) {
                eventSink(["type": "toggle-sound"])
            }

            ExpandedIslandToolbarButton(
                systemName: "arrow.clockwise",
                help: strings.refreshNow
            ) {
                eventSink(["type": "refresh-now"])
            }

            ExpandedIslandToolbarButton(
                systemName: "gearshape.fill",
                help: strings.settings
            ) {
                eventSink(["type": "open-settings"])
            }

            ExpandedIslandToolbarButton(
                systemName: "chevron.up",
                help: strings.collapseIsland
            ) {
                eventSink(["type": "collapse"])
            }
        }
    }
}

struct ExpandedIslandToolbarButton: View {
    let systemName: String
    let help: String
    var iconOpacity: Double = 0.60
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(Color.white.opacity(isHovered ? min(0.86, iconOpacity + 0.20) : iconOpacity))
            .frame(width: 22, height: 22)
            .background(
                Circle()
                    .fill(Color.white.opacity(isHovered ? 0.13 : 0.05))
                    .overlay(
                        Circle()
                            .stroke(Color.white.opacity(isHovered ? 0.14 : 0.05), lineWidth: 1)
                    )
            )
            .overlay(
                NonActivatingClickView(
                    toolTip: help,
                    onHoverChanged: { hovering in
                        withAnimation(.easeOut(duration: 0.12)) {
                            isHovered = hovering
                        }
                    },
                    onClick: action
                )
            )
            .clipShape(Circle())
            .contentShape(Circle())
            .help(help)
    }
}

private struct NonActivatingClickView: NSViewRepresentable {
    let toolTip: String
    let onHoverChanged: (Bool) -> Void
    let onClick: () -> Void

    func makeNSView(context: Context) -> NonActivatingClickNSView {
        let view = NonActivatingClickNSView()
        view.toolTip = toolTip
        view.onHoverChanged = onHoverChanged
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: NonActivatingClickNSView, context: Context) {
        if nsView.toolTip != toolTip {
            nsView.toolTip = toolTip
        }
        nsView.onHoverChanged = onHoverChanged
        nsView.onClick = onClick
    }
}

private final class NonActivatingClickNSView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    private var trackingArea: NSTrackingArea?
    private var isPressedInside = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isPressedInside = false
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        isPressedInside = bounds.contains(local)
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let shouldFire = isPressedInside && bounds.contains(local)
        isPressedInside = false
        if shouldFire {
            onClick?()
        }
    }
}

// MARK: - Filter Bar

struct AgentFilterBar: View {
    let selectedFilter: AgentFilter
    let filterCounts: [AgentFilter: Int]
    let hasTerminalItems: Bool
    let onSelect: (AgentFilter) -> Void
    let onClearTerminal: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AgentFilter.allCases) { filter in
                let isSelected = selectedFilter == filter
                let count = filterCounts[filter] ?? 0
                if filter == .all || count > 0 || isSelected {
                    Button {
                        onSelect(filter)
                    } label: {
                        HStack(spacing: 4) {
                            if filter != .all {
                                vendorMiniIcon(filter)
                            }
                            Text(filter.title)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            if count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(isSelected ? Color.white.opacity(0.9) : Color.white.opacity(0.45))
                            }
                        }
                        .foregroundColor(isSelected ? .white : Color.white.opacity(0.62))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(isSelected ? Color.white.opacity(0.16) : Color.white.opacity(0.05))
                                .overlay(
                                    Capsule()
                                        .stroke(Color.white.opacity(isSelected ? 0.24 : 0.06), lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 4)

            if hasTerminalItems {
                Button(action: onClearTerminal) {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("清空已完")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundColor(Color.white.opacity(0.65))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("隐藏所有已完成和出错提示（新活动到来时自动恢复）")
            }
        }
    }

    @ViewBuilder
    private func vendorMiniIcon(_ filter: AgentFilter) -> some View {
        let vendor: AgentIslandSessionVendor = {
            switch filter {
            case .agy: return .agy
            case .codex: return .codex
            case .claude, .all: return .cc
            }
        }()
        if let image = AgentIslandVendorMarkImageStore.shared.image(for: vendor) {
            Image(nsImage: image)
                .resizable()
                .renderingMode(.template)
                .aspectRatio(contentMode: .fit)
                .frame(width: 10, height: 10)
        }
    }
}

// MARK: - PillBadge & WaveText

struct PillBadge: View {
    let pillSnapshot: AgentIslandPillSnapshot
    var compact: Bool = false

    struct Metrics {
        let segments: [String]
        let minWidth: CGFloat
        let fontSize: CGFloat
    }

    struct Run {
        let text: String
        let color: Color
    }

    static func runs(pillSnapshot: AgentIslandPillSnapshot) -> [Run] {
        let attention = pillSnapshot.attentionCount
        let running = pillSnapshot.runningSessionCount
        let attentionColor = pillSnapshot.pendingInteractionCount > 0 ? agentIslandBlue : agentIslandUnreadGreen
        if attention > 0 && running > 0 {
            return [
                Run(text: "\(attention)", color: attentionColor),
                Run(text: "·", color: Color.white.opacity(0.42)),
                Run(text: "\(running)", color: agentIslandOrange),
            ]
        }
        if attention > 0 {
            return [Run(text: "\(attention)", color: attentionColor)]
        }
        if running > 0 {
            return [Run(text: "\(running)", color: agentIslandOrange)]
        }
        return [Run(text: "\(max(1, pillSnapshot.sessionCount))", color: Color.white.opacity(0.92))]
    }

    static func metrics(pillSnapshot: AgentIslandPillSnapshot, compact: Bool) -> Metrics {
        let fontSize: CGFloat = compact ? 10 : 11
        let segments = runs(pillSnapshot: pillSnapshot).map(\.text)
        let isPair = segments.count > 1
        return Metrics(
            segments: segments,
            minWidth: isPair ? (compact ? 30 : 34) : (compact ? 22 : 24),
            fontSize: fontSize
        )
    }

    static func intrinsicWidth(pillSnapshot: AgentIslandPillSnapshot, compact: Bool) -> CGFloat {
        let metrics = metrics(pillSnapshot: pillSnapshot, compact: compact)
        let segmentsWidth = metrics.segments.reduce(CGFloat(0)) { total, segment in
            total + CGFloat(segment.count) * nominalCharWidth + segmentRoundingSlack
        }
        let spacing = runSpacing * CGFloat(max(0, metrics.segments.count - 1))
        return max(metrics.minWidth, segmentsWidth + spacing + contentInset * 2)
    }

    private static let runSpacing: CGFloat = 1
    private static let contentInset: CGFloat = 2
    private static let nominalCharWidth: CGFloat = 7
    private static let segmentRoundingSlack: CGFloat = 1

    var body: some View {
        HStack(spacing: Self.runSpacing) {
            ForEach(Array(Self.runs(pillSnapshot: pillSnapshot).enumerated()), id: \.offset) { _, run in
                Text(run.text)
                    .foregroundColor(run.color)
            }
        }
        .font(badgeFont)
        .lineLimit(1)
        .padding(.horizontal, Self.contentInset)
        .frame(minWidth: metrics.minWidth, minHeight: compact ? 18 : 20)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var metrics: Metrics {
        Self.metrics(pillSnapshot: pillSnapshot, compact: compact)
    }

    private var badgeFont: Font {
        .system(size: metrics.fontSize, weight: .semibold, design: .monospaced)
    }
}

struct AgentIslandWaveText: View {
    let text: String
    let font: Font
    let color: Color
    var baseOpacity: Double = 0.58
    var lineLimit: Int? = 1
    var truncationMode: Text.TruncationMode = .tail
    var lineSpacing: CGFloat = 0
    var bandWidth: CGFloat = agentIslandTextWaveBandWidth

    @State private var phase: CGFloat = -agentIslandTextWaveBandWidth

    var body: some View {
        baseText
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Color.clear
                        .overlay(alignment: .leading) {
                            waveBand
                                .frame(width: bandWidth)
                                .offset(x: phase)
                        }
                        .mask(
                            baseText
                                .foregroundColor(.white)
                                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                        )
                        .onAppear {
                            restartWave(width: proxy.size.width)
                        }
                        .onChange(of: proxy.size.width) { _, width in
                            restartWave(width: width)
                        }
                }
                .allowsHitTesting(false)
            }
            .onDisappear {
                phase = -bandWidth
            }
    }

    private var baseText: some View {
        Text(text)
            .font(font)
            .foregroundColor(color.opacity(baseOpacity))
            .lineLimit(lineLimit)
            .truncationMode(truncationMode)
            .lineSpacing(lineSpacing)
    }

    private var waveBand: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: color.opacity(0.22), location: 0.34),
                .init(color: .white.opacity(0.88), location: 0.50),
                .init(color: color.opacity(0.30), location: 0.66),
                .init(color: .clear, location: 1),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private func restartWave(width: CGFloat) {
        guard width > 1 else { return }
        phase = -bandWidth
        withAnimation(.easeInOut(duration: agentIslandTextWaveDuration).repeatForever(autoreverses: false)) {
            phase = width + bandWidth
        }
    }
}

// MARK: - Expanded Sessions List

struct ExpandedSessionsView: View {
    let current: AgentIslandSession
    let sessions: [AgentIslandSession]
    let selectedFilter: AgentFilter
    let filterCounts: [AgentFilter: Int]
    let updatedAt: Double
    let contextWarningTokens: Int
    let contextDangerTokens: Int
    let layout: AgentIslandLayout
    let strings: AgentIslandStrings
    let soundEnabled: Bool
    let mascotSkin: String
    let runningMascotNamespace: Namespace.ID
    let eventSink: ([String: Any]) -> Void
    @State private var lastReportedContentHeight: CGFloat = 0

    private var allSessions: [AgentIslandSession] {
        sessions.isEmpty ? [current] : sessions
    }

    private var hasTerminalItems: Bool {
        allSessions.contains { $0.phase == "completed" || $0.phase == "error" }
    }

    private var showFilterBar: Bool {
        let activeAgentsCount = [AgentFilter.agy, .codex, .claude].filter { filterCounts[$0, default: 0] > 0 }.count
        return activeAgentsCount >= 2 || selectedFilter != .all || hasTerminalItems
    }

    private var sessionListNeedsScroll: Bool {
        allSessions.count >= AgentIslandGeometryConstants.expandedIslandMaxVisibleRows
    }

    private var sessionListViewportHeight: CGFloat {
        CGFloat(AgentIslandGeometryConstants.expandedIslandMaxVisibleRows) * AgentIslandGeometryConstants.expandedIslandMultiRowSlotHeight
    }

    private var currentMascotState: AgentIslandMascotAnimationState? {
        mascotAnimationState(for: current.phase)
    }

    var body: some View {
        VStack(spacing: AgentIslandGeometryConstants.expandedIslandBodySpacing) {
            ExpandedIslandTopBar(
                title: "活跃与待查看 · \(allSessions.count) 项",
                mascotState: currentMascotState,
                layout: layout,
                strings: strings,
                soundEnabled: soundEnabled,
                mascotSkin: mascotSkin,
                runningMascotNamespace: runningMascotNamespace,
                eventSink: eventSink
            )
            .padding(.horizontal, AgentIslandGeometryConstants.expandedIslandCardHorizontalPadding)
            .padding(.top, AgentIslandGeometryConstants.expandedIslandTopPadding)

            if showFilterBar {
                AgentFilterBar(
                    selectedFilter: selectedFilter,
                    filterCounts: filterCounts,
                    hasTerminalItems: hasTerminalItems,
                    onSelect: { filter in
                        eventSink(["type": "select-filter", "filter": filter.rawValue])
                    },
                    onClearTerminal: {
                        eventSink(["type": "mark-all-read"])
                    }
                )
                .padding(.horizontal, AgentIslandGeometryConstants.expandedIslandCardHorizontalPadding)
            }

            multiSessionBody
        }
        .transition(.opacity)
        .background(ExpandedContentHeightReader())
        .onPreferenceChange(ExpandedContentHeightPreferenceKey.self) { height in
            reportContentHeight(height)
        }
    }

    private func reportContentHeight(_ height: CGFloat) {
        let rounded = ceil(height)
        guard rounded > 0, abs(lastReportedContentHeight - rounded) >= 1 else {
            return
        }
        lastReportedContentHeight = rounded
        eventSink(["type": "content-height", "height": Double(rounded)])
    }

    private var multiSessionBody: some View {
        let rows = sessionRows
        return VStack(alignment: .leading, spacing: 0) {
            if sessionListNeedsScroll {
                ScrollView(.vertical, showsIndicators: false) {
                    rows
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(height: sessionListViewportHeight, alignment: .top)
                .frame(maxWidth: .infinity, alignment: .top)
            } else {
                rows
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, AgentIslandGeometryConstants.expandedIslandCardHorizontalPadding)
        .padding(.bottom, AgentIslandGeometryConstants.expandedIslandBottomPadding)
    }

    private var sessionRows: some View {
        VStack(alignment: .leading, spacing: AgentIslandGeometryConstants.expandedIslandMultiRowGap) {
            ForEach(allSessions) { session in
                ExpandedSessionRow(
                    session: session,
                    updatedAt: updatedAt,
                    contextWarningTokens: contextWarningTokens,
                    contextDangerTokens: contextDangerTokens,
                    strings: strings,
                    onFocus: {
                        eventSink(["type": "focus-session", "sessionId": session.sessionId])
                    },
                    onDismiss: {
                        eventSink(["type": "dismiss-session", "sessionId": session.sessionId])
                    }
                )
                .equatable()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ExpandedSessionRow: View, Equatable {
    let session: AgentIslandSession
    let updatedAt: Double
    let contextWarningTokens: Int
    let contextDangerTokens: Int
    let strings: AgentIslandStrings
    let onFocus: () -> Void
    let onDismiss: () -> Void

    static func == (lhs: ExpandedSessionRow, rhs: ExpandedSessionRow) -> Bool {
        lhs.session == rhs.session
            && lhs.updatedAt == rhs.updatedAt
            && lhs.contextWarningTokens == rhs.contextWarningTokens
            && lhs.contextDangerTokens == rhs.contextDangerTokens
            && lhs.strings == rhs.strings
    }

    private var canDismiss: Bool {
        session.phase == "completed" || session.phase == "error"
    }

    var body: some View {
        if canDismiss {
            DismissibleSessionSwipeRow(
                strings: strings,
                onFocus: onFocus,
                onDismiss: onDismiss
            ) {
                ExpandedSessionRowCard(
                    session: session,
                    updatedAt: updatedAt,
                    contextWarningTokens: contextWarningTokens,
                    contextDangerTokens: contextDangerTokens,
                    strings: strings,
                    onFocus: onFocus,
                    onDismiss: onDismiss
                )
            }
            .id("\(session.sessionId):\(session.phase):\(session.completionToken ?? "t")")
        } else {
            ExpandedSessionRowCard(
                session: session,
                updatedAt: updatedAt,
                contextWarningTokens: contextWarningTokens,
                contextDangerTokens: contextDangerTokens,
                strings: strings,
                onFocus: onFocus,
                onDismiss: nil
            )
        }
    }
}

struct ExpandedSessionRowCard: View {
    let session: AgentIslandSession
    let updatedAt: Double
    let contextWarningTokens: Int
    let contextDangerTokens: Int
    let strings: AgentIslandStrings
    let onFocus: () -> Void
    let onDismiss: (() -> Void)?
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(alignment: .center, spacing: 10) {
            AgentIslandSessionVendorIcon(
                session: session,
                running: isRunningSession(session),
                highlighted: session.phase == "completed" && session.attention,
                size: expandedRowLeadingSize
            )
            .frame(width: expandedRowLeadingSize, height: expandedRowLeadingSize)

            VStack(alignment: .leading, spacing: 4) {
                ExpandedSessionHeaderLine(
                    session: session,
                    updatedAt: updatedAt,
                    contextWarningTokens: contextWarningTokens,
                    contextDangerTokens: contextDangerTokens,
                    strings: strings,
                    titleFontSize: 12.5,
                    showDismissButton: isHovered && onDismiss != nil,
                    onDismiss: onDismiss
                )
                ExpandedRowSummaryLine(session: session, strings: strings)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: AgentIslandGeometryConstants.expandedIslandMultiRowHeight, alignment: .leading)
        .background(
            shape
                .fill(Color.white.opacity(expandedCardFillOpacity(session: session, hovered: isHovered)))
                .overlay(
                    shape.stroke(
                        statusAccentColor(for: session).opacity(expandedCardStrokeOpacity(session: session, hovered: isHovered)),
                        lineWidth: 1
                    )
                )
        )
        .contentShape(Rectangle())
        .help(expandedMetaText(for: session, updatedAt: updatedAt))
        .onHover { isHovered = $0 }
        .onTapGesture {
            onFocus()
        }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

// MARK: - In-Island Session Detail View

struct ExpandedSessionDetailContainer: View {
    let inspected: MonitoredSession
    let contextWarningTokens: Int
    let contextDangerTokens: Int
    let layout: AgentIslandLayout
    let strings: AgentIslandStrings
    let soundEnabled: Bool
    let mascotSkin: String
    let runningMascotNamespace: Namespace.ID
    let eventSink: ([String: Any]) -> Void
    @State private var lastReportedContentHeight: CGFloat = 0

    private var mascotState: AgentIslandMascotAnimationState? {
        mascotAnimationState(for: inspected.phase.islandPhaseString)
    }

    var body: some View {
        VStack(spacing: 8) {
            ExpandedIslandTopBar(
                title: "\(inspected.agent.displayName) · 详情（只读）",
                mascotState: mascotState,
                layout: layout,
                strings: strings,
                soundEnabled: soundEnabled,
                mascotSkin: mascotSkin,
                runningMascotNamespace: runningMascotNamespace,
                eventSink: eventSink
            )
            .padding(.horizontal, AgentIslandGeometryConstants.expandedIslandCardHorizontalPadding)
            .padding(.top, AgentIslandGeometryConstants.expandedIslandTopPadding)

            detailCard
                .padding(.horizontal, AgentIslandGeometryConstants.expandedIslandCardHorizontalPadding)
                .padding(.bottom, AgentIslandGeometryConstants.expandedIslandBottomPadding)
        }
        .transition(.opacity)
        .background(ExpandedContentHeightReader())
        .onPreferenceChange(ExpandedContentHeightPreferenceKey.self) { height in
            let rounded = ceil(height)
            if rounded > 0, abs(lastReportedContentHeight - rounded) >= 1 {
                lastReportedContentHeight = rounded
                eventSink(["type": "content-height", "height": Double(rounded)])
            }
        }
    }

    private var detailCard: some View {
        let accent = detailAccentColor
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    eventSink(["type": "back-to-list"])
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .bold))
                        Text("返回列表")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.10))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                Text(phaseLabel)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(accent.opacity(0.16))
                    .clipShape(Capsule())
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(inspected.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.95))
                    .lineLimit(2)

                HStack(spacing: 6) {
                    if let project = inspected.projectName, !project.isEmpty {
                        metaChip(icon: "folder", text: project)
                    }
                    if let model = inspected.modelName, !model.isEmpty {
                        metaChip(icon: "cpu", text: model)
                    }
                    if inspected.progress.completedSteps > 0 {
                        metaChip(icon: "list.number", text: "\(inspected.progress.completedSteps) 步")
                    }
                    if inspected.progress.tokenCount > 0 {
                        metaChip(icon: "sparkles", text: formatTokens(inspected.progress.tokenCount))
                    }
                    metaChip(icon: "clock", text: elapsedText(from: inspected.startedAt, to: inspected.lastActivityAt))
                }

                if let ctx = inspected.progress.contextUsage {
                    contextUsageBarBlock(ctx)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                if inspected.phase == .running {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(agentIslandOrange)
                        .scaleEffect(x: 1, y: 0.7, anchor: .center)
                }
                Text(inspected.statusSummary)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.75))
                    .lineLimit(2)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                Text("最近事件")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.45))

                if inspected.recentEvents.isEmpty {
                    Text("暂无可展示的局部事件记录")
                        .font(.system(size: 11))
                        .foregroundColor(Color.white.opacity(0.35))
                        .padding(.vertical, 8)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(inspected.recentEvents.reversed()) { event in
                                HStack(alignment: .top, spacing: 7) {
                                    Image(systemName: iconForEvent(event.kind))
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(colorForEvent(event.kind))
                                        .frame(width: 14, height: 14)
                                        .padding(.top, 2)

                                    VStack(alignment: .leading, spacing: 1.5) {
                                        HStack {
                                            Text(event.title)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundColor(.white.opacity(0.84))
                                            Spacer()
                                            Text(timeText(event.timestamp))
                                                .font(.system(size: 9.5, design: .monospaced))
                                                .foregroundColor(.white.opacity(0.36))
                                        }
                                        Text(event.detail)
                                            .font(.system(size: 11))
                                            .foregroundColor(.white.opacity(0.62))
                                            .lineLimit(2)
                                    }
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                    .frame(maxHeight: 168)
                }
            }

            HStack(spacing: 6) {
                detailActionButton(title: "跳到对话", icon: "arrow.up.forward.app") {
                    eventSink(["type": "open-host-app", "sessionId": inspected.id])
                }
                if inspected.workspacePath != nil {
                    detailActionButton(title: "打开目录", icon: "folder") {
                        eventSink(["type": "open-workspace", "sessionId": inspected.id])
                    }
                }
                detailActionButton(title: "独立窗口", icon: "arrow.up.left.and.arrow.down.right") {
                    eventSink(["type": "open-detail-window", "sessionId": inspected.id])
                }
                if inspected.phase == .completed || inspected.phase == .error {
                    Spacer(minLength: 4)
                    detailActionButton(title: "隐藏此条", icon: "eye.slash") {
                        eventSink(["type": "dismiss-session", "sessionId": inspected.id])
                    }
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .background(
            shape
                .fill(Color.white.opacity(0.04))
                .overlay(shape.stroke(accent.opacity(0.22), lineWidth: 1))
        )
    }

    private func metaChip(icon: String, text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9))
            Text(text)
                .font(.system(size: 9.5, design: .monospaced))
                .lineLimit(1)
        }
        .foregroundColor(.white.opacity(0.55))
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(Color.white.opacity(0.06))
        .clipShape(Capsule())
    }

    private func contextUsageBarBlock(_ ctx: ContextUsage) -> some View {
        let color = contextUsageAccentColor(
            usedTokens: ctx.usedTokens,
            warningTokens: contextWarningTokens,
            dangerTokens: contextDangerTokens
        )
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("上下文占用 · 橙 \(ContextUsage.formattedTokens(contextWarningTokens)) / 红 \(ContextUsage.formattedTokens(contextDangerTokens))")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                Text(ctx.detailText)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(color.opacity(0.95))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.09))
                    Capsule()
                        .fill(color)
                        .frame(width: max(3, geo.size.width * CGFloat(ctx.ratio)))
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func detailActionButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundColor(.white.opacity(0.84))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.09))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var detailAccentColor: Color {
        switch inspected.phase {
        case .running: return agentIslandOrange
        case .completed: return agentIslandUnreadGreen
        case .error: return agentIslandErrorRed
        case .idle: return Color.white.opacity(0.65)
        }
    }

    private var phaseLabel: String {
        switch inspected.phase {
        case .running: return "运行中"
        case .completed: return "已完成"
        case .error: return "出错 / 中断"
        case .idle: return "空闲"
        }
    }

    private func iconForEvent(_ kind: AgentEventKind) -> String {
        switch kind {
        case .user: return "person.fill"
        case .assistant: return "text.bubble.fill"
        case .tool: return "terminal.fill"
        case .thinking: return "brain"
        case .status: return "bolt.fill"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    private func colorForEvent(_ kind: AgentEventKind) -> Color {
        switch kind {
        case .user: return agentIslandBlue
        case .assistant: return .white.opacity(0.82)
        case .tool: return agentIslandOrange
        case .thinking: return agentIslandAgyPurple
        case .status: return agentIslandUnreadGreen
        case .error: return agentIslandErrorRed
        }
    }

    private func timeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }

    private func elapsedText(from start: Date, to end: Date) -> String {
        let sec = max(1, Int(end.timeIntervalSince(start)))
        if sec < 60 { return "\(sec)s" }
        let min = sec / 60
        if min < 60 { return "\(min)m" }
        return "\(min / 60)h\(min % 60)m"
    }

    private func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM tok", Double(count) / 1_000_000)
        }
        if count >= 1_000 {
            return String(format: "%.1fk tok", Double(count) / 1_000)
        }
        return "\(count) tok"
    }
}

// MARK: - Swipe Row (Supports Both Completed & Error Dismissal)

struct DismissibleSessionSwipeRow<Content: View>: View {
    let strings: AgentIslandStrings
    let onFocus: () -> Void
    let onDismiss: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var offset: CGFloat = 0
    @State private var armed = false
    @State private var committed = false
    @State private var collapsed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let reveal: CGFloat = 80
    private var settleAnimation: Animation? { reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86) }

    var body: some View {
        content()
            .offset(x: offset)
            .background(GeometryReader { geometry in
                let right = offset >= 0
                Button { commit(width: geometry.size.width) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: right ? "checkmark.circle" : "eye.slash")
                            .font(.system(size: 16, weight: .medium))
                        Text(right ? "标为已读" : "不再显示")
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundColor(.white.opacity(0.95))
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(width: reveal, height: geometry.size.height)
                    .frame(width: geometry.size.width, alignment: right ? .leading : .trailing)
                    .background((right ? agentIslandBlue : agentIslandArchiveBlue).opacity(armed ? 1 : 0.8))
                    .mask(alignment: right ? .leading : .trailing) {
                        Rectangle().frame(width: abs(offset))
                    }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: right ? .leading : .trailing)
                .opacity(offset == 0 ? 0 : 1)
                .accessibilityHidden(offset == 0)
            })
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(GeometryReader { geometry in
                CompletionSwipeInput(
                    offset: offset,
                    onChange: { proposed in
                        guard !committed else { return }
                        offset = min(geometry.size.width, max(-geometry.size.width, proposed))
                        let nextArmed = abs(offset) >= max(130, geometry.size.width * 0.65)
                        if nextArmed && !armed {
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                        }
                        armed = nextArmed
                    },
                    onEnd: { cancelled in
                        guard !committed else { return }
                        if armed && !cancelled {
                            commit(width: geometry.size.width)
                            return
                        }
                        withAnimation(settleAnimation) {
                            offset = !cancelled && abs(offset) >= 24 ? (offset > 0 ? reveal : -reveal) : 0
                            armed = false
                        }
                    },
                    onClick: { x in
                        guard !committed else { return }
                        if (offset > 0 && x < offset) || (offset < 0 && x > geometry.size.width + offset) {
                            commit(width: geometry.size.width)
                        } else if offset != 0 {
                            withAnimation(settleAnimation) { offset = 0 }
                        } else {
                            onFocus()
                        }
                    }
                )
            })
            .frame(height: collapsed ? 0 : nil)
            .clipped()
            .allowsHitTesting(!committed)
    }

    private func commit(width: CGFloat) {
        guard !committed else { return }
        committed = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
            offset = offset >= 0 ? width : -width
            armed = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0 : 0.15)) {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.10)) {
                collapsed = true
            }
            onDismiss()
        }
    }
}

struct CompletionSwipeInput: NSViewRepresentable {
    let offset: CGFloat
    let onChange: (CGFloat) -> Void
    let onEnd: (Bool) -> Void
    let onClick: (CGFloat) -> Void

    func makeNSView(context: Context) -> CompletionSwipeInputView { CompletionSwipeInputView() }
    func updateNSView(_ view: CompletionSwipeInputView, context: Context) {
        view.input = self
    }
}

final class CompletionSwipeInputView: NSView {
    var input: CompletionSwipeInput?
    private var origin: NSPoint?
    private var startOffset: CGFloat = 0
    private var translation = NSPoint.zero
    private var axis = 0
    private var wheelActive = false
    private var suppressWheelMomentum = false
    private var wheelEnd: DispatchWorkItem?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        origin = event.locationInWindow
        startOffset = input?.offset ?? 0
        axis = 0
    }
    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        update(x: event.locationInWindow.x - origin.x, y: event.locationInWindow.y - origin.y)
    }
    override func mouseUp(with event: NSEvent) {
        guard origin != nil else { return }
        origin = nil
        if axis == 1 { input?.onEnd(false) }
        else if axis == 0 { input?.onClick(convert(event.locationInWindow, from: nil).x) }
        axis = 0
    }
    private func update(x: CGFloat, y: CGFloat) {
        if axis == 0 && max(abs(x), abs(y)) >= 6 { axis = abs(x) > abs(y) ? 1 : 2 }
        if axis == 1 { input?.onChange(startOffset + x) }
    }
    override func scrollWheel(with event: NSEvent) {
        if !event.momentumPhase.isEmpty {
            if !suppressWheelMomentum { super.scrollWheel(with: event) }
            return
        }
        if !wheelActive || event.phase.contains(.began) {
            wheelActive = true
            suppressWheelMomentum = false
            startOffset = input?.offset ?? 0
            translation = .zero
            axis = 0
        }
        translation.x += event.scrollingDeltaX
        translation.y += event.scrollingDeltaY
        update(x: translation.x, y: translation.y)
        if axis != 1 { super.scrollWheel(with: event) }
        wheelEnd?.cancel()
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            finishWheel(cancelled: event.phase.contains(.cancelled))
        } else if event.phase.isEmpty {
            let work = DispatchWorkItem { [weak self] in self?.finishWheel(cancelled: false) }
            wheelEnd = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        }
    }
    private func finishWheel(cancelled: Bool) {
        suppressWheelMomentum = axis == 1
        if axis == 1 { input?.onEnd(cancelled) }
        wheelActive = false
        axis = 0
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { input?.onEnd(true) }
        else { super.keyDown(with: event) }
    }
    override func viewDidMoveToWindow() {
        if window == nil { wheelEnd?.cancel() }
    }
}

func contextUsageAccentColor(
    usedTokens: Int,
    warningTokens: Int,
    dangerTokens: Int
) -> Color {
    switch ContextUsage(usedTokens: usedTokens, maxTokens: max(1, dangerTokens))
        .level(warningTokens: warningTokens, dangerTokens: dangerTokens) {
    case .danger: return agentIslandErrorRed
    case .warning: return agentIslandOrange
    case .normal: return Color(red: 0.40, green: 0.78, blue: 0.96)
    }
}

// MARK: - Row Subcomponents & Helpers

struct ExpandedSessionHeaderLine: View {
    let session: AgentIslandSession
    let updatedAt: Double
    let contextWarningTokens: Int
    let contextDangerTokens: Int
    let strings: AgentIslandStrings
    let titleFontSize: CGFloat
    var showDismissButton: Bool = false
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Text(expandedPrimaryTitle(for: session))
                .font(.system(size: titleFontSize, weight: .medium))
                .foregroundColor(Color.white.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)

            Text(sourceLabel(for: session.agentKind))
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundColor(.white.opacity(0.45))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.white.opacity(0.07))
                .clipShape(Capsule())

            if let ctx = session.contextUsage {
                let ctxColor = contextUsageAccentColor(
                    usedTokens: ctx.usedTokens,
                    warningTokens: contextWarningTokens,
                    dangerTokens: contextDangerTokens
                )
                let fillRatio = min(1.0, max(0.0, Double(ctx.usedTokens) / Double(max(1, contextDangerTokens))))
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 26, height: 4.5)
                    Capsule()
                        .fill(ctxColor)
                        .frame(width: max(3, 26 * CGFloat(fillRatio)), height: 4.5)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(ctxColor.opacity(0.12))
                .clipShape(Capsule())
                .help("上下文占用 \(ctx.detailText) · 变色阈值 橙 \(ContextUsage.formattedTokens(contextWarningTokens)) / 红 \(ContextUsage.formattedTokens(contextDangerTokens))")
            }

            Spacer(minLength: 6)

            if showDismissButton, let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white.opacity(0.75))
                        .frame(width: 18, height: 18)
                        .background(Color.white.opacity(0.14))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("忽略并隐藏此项")
            } else {
                SessionStatusLabel(session: session, updatedAt: updatedAt, strings: strings)
            }
        }
    }
}

struct ExpandedRowSummaryLine: View {
    let session: AgentIslandSession
    let strings: AgentIslandStrings
    var fontSize: CGFloat = 11.5

    var body: some View {
        let summary = expandedRowSummary(for: session, strings: strings)
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if summary.isUser {
                Image(systemName: "person.fill")
                    .font(.system(size: 9, weight: .regular))
                    .foregroundColor(agentIslandBlue)
            }
            Text(compactText(summary.text))
                .font(.system(size: fontSize, weight: .regular))
                .foregroundColor(Color.white.opacity(summary.isUser ? 0.78 : 0.62))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .help(summary.text)
    }
}

struct SessionStatusLabel: View {
    let session: AgentIslandSession
    let updatedAt: Double
    let strings: AgentIslandStrings

    var body: some View {
        let accent = statusAccentColor(for: session)
        HStack(spacing: 4) {
            if session.attention && session.phase == "completed" {
                Circle()
                    .fill(agentIslandUnreadGreen)
                    .frame(width: 6, height: 6)
            }
            Text(expandedStatusBadgeText(for: session, strings: strings))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(accent.opacity(session.attention ? 0.96 : 0.82))
            Text(elapsedLabel(startedAt: session.lastActivityAt, updatedAt: updatedAt))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundColor(.white.opacity(0.35))
                .transaction { $0.animation = nil }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .layoutPriority(2)
    }
}

struct StatusDot: View {
    let session: AgentIslandSession
    let compact: Bool
    var showsRunningAnimation = true
    var mascotSkin = defaultAgentIslandMascotSkin
    var runningMascotNamespace: Namespace.ID?
    var size: CGFloat? = nil

    private var side: CGFloat { size ?? (compact ? 18 : 20) }
    private var glyphScale: CGFloat { side / 20 }

    var body: some View {
        let accent = statusAccentColor(for: session)
        ZStack {
            if !compact && showsRunningAnimation && isRunningSession(session) {
                AgentIslandSessionVendorIcon(
                    session: session,
                    running: true,
                    highlighted: false,
                    size: side
                )
            } else if let mascotState = mascotAnimationState(for: session.phase), showsRunningAnimation {
                if let runningMascotNamespace {
                    RunningMascotIcon(
                        skin: mascotSkin,
                        state: mascotState,
                        size: side,
                        namespace: runningMascotNamespace
                    )
                } else {
                    AgentIslandMascotView(skin: mascotSkin, state: mascotState, size: side)
                        .frame(width: side, height: side)
                }
            } else {
                Circle().fill(accent.opacity(session.phase == "completed" ? 0.08 : 0.13))
                icon
                    .foregroundColor(accent.opacity(session.phase == "completed" ? 0.78 : 0.96))
            }
        }
        .frame(width: side, height: side)
    }

    @ViewBuilder
    private var icon: some View {
        switch session.phase {
        case "completed":
            Image(systemName: "checkmark")
                .font(.system(size: 11 * glyphScale, weight: .semibold))
        case "error":
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 10 * glyphScale, weight: .semibold))
        default:
            EmptyView()
        }
    }
}

struct AgentIslandSessionVendorIcon: View {
    let session: AgentIslandSession
    let running: Bool
    let highlighted: Bool
    var size: CGFloat = 20
    @State private var isBreathing = false
    @Environment(\.agentIslandMascotAnimationsActive) private var animationsActive

    private var vendor: AgentIslandSessionVendor {
        agentIslandSessionVendor(for: session)
    }

    private var markSize: CGFloat {
        (vendor == .cc ? 15 : 14) * size / 20
    }

    private var iconColor: Color {
        if session.phase == "error" { return agentIslandErrorRed }
        if running { return agentIslandOrange }
        if highlighted { return agentIslandUnreadGreen }
        return Color.white.opacity(0.62)
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(iconColor.opacity(running ? 0.14 : 0.08))
            if let image = AgentIslandVendorMarkImageStore.shared.image(for: vendor) {
                Image(nsImage: image)
                    .resizable()
                    .renderingMode(.template)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: markSize, height: markSize)
                    .foregroundColor(iconColor)
            } else {
                Text(sourceLabel(for: session.agentKind).prefix(2))
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundColor(iconColor)
            }
        }
        .opacity(running && animationsActive ? (isBreathing ? 1.0 : 0.38) : 1.0)
        .animation(
            running && animationsActive ? .easeInOut(duration: 0.75).repeatForever(autoreverses: true) : .default,
            value: isBreathing
        )
        .onAppear {
            isBreathing = running && animationsActive
        }
        .onChange(of: animationsActive) { _, active in
            isBreathing = running && active
        }
        .onChange(of: running) { _, isRunning in
            isBreathing = isRunning && animationsActive
        }
        .frame(width: size, height: size)
    }
}

// MARK: - TrackingLayer (Cursor & Hover Geometry)

enum AgentIslandResizeEdge {
    case left
    case right
}

func agentIslandFrameResizeCursor(edge: AgentIslandResizeEdge) -> NSCursor {
    if #available(macOS 15.0, *) {
        return NSCursor.frameResize(
            position: edge == .left ? .left : .right,
            directions: .all
        )
    }
    return .resizeLeftRight
}

struct TrackingLayer: NSViewRepresentable {
    let layout: AgentIslandLayout
    let state: AgentIslandDisplayState
    let dragActive: Bool
    let dragMode: String?
    let onHover: (Bool, Bool) -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.layout = layout
        view.state = state
        view.dragActive = dragActive
        view.dragMode = dragMode
        view.onHover = onHover
        return view
    }

    func updateNSView(_ nsView: TrackingView, context: Context) {
        nsView.layout = layout
        nsView.state = state
        nsView.dragActive = dragActive
        nsView.dragMode = dragMode
        nsView.onHover = onHover
        nsView.window?.invalidateCursorRects(for: nsView)
    }
}

final class TrackingView: NSView {
    var layout = AgentIslandLayout.compute(
        state: .empty,
        availableFrameWidth: 680,
        locallyHovered: false,
        notchBaselineHeight: 24,
        screenMetrics: .fallback
    )
    var state = AgentIslandDisplayState.empty
    var dragActive = false
    var dragMode: String?
    var onHover: ((Bool, Bool) -> Void)?
    private var resizeCursorShown = false
    private var lastMenuBar = false
    private var lastPanel = false

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard state.visible, isResizable else { return nil }
        if dragActive { return self }
        if isResizeHit(point, edge: .left) || isResizeHit(point, edge: .right) {
            return self
        }
        return nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard state.visible, isResizable else { return }
        if dragActive, let cursor = cursorForDragMode() {
            addCursorRect(bounds, cursor: cursor)
            return
        }
        for rect in resizeHitRects(edge: .left) {
            addCursorRect(rect, cursor: agentIslandFrameResizeCursor(edge: .left))
        }
        for rect in resizeHitRects(edge: .right) {
            addCursorRect(rect, cursor: agentIslandFrameResizeCursor(edge: .right))
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if dragActive, let cursor = cursorForDragMode() {
            cursor.set()
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if isResizeHit(point, edge: .left) {
            agentIslandFrameResizeCursor(edge: .left).set()
            resizeCursorShown = true
            return
        }
        if isResizeHit(point, edge: .right) {
            agentIslandFrameResizeCursor(edge: .right).set()
            resizeCursorShown = true
            return
        }
        if resizeCursorShown {
            resizeCursorShown = false
            NSCursor.arrow.set()
        }
        guard visualRect().contains(point) else { return }
        super.cursorUpdate(with: event)
    }

    private func cursorForDragMode() -> NSCursor? {
        switch dragMode {
        case "resize-left": return agentIslandFrameResizeCursor(edge: .left)
        case "resize-right": return agentIslandFrameResizeCursor(edge: .right)
        default: return nil
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

    override func mouseMoved(with event: NSEvent) { updateHover(with: event) }
    override func mouseEntered(with event: NSEvent) { updateHover(with: event) }
    override func mouseExited(with event: NSEvent) { emitHover(menuBar: false, panel: false) }

    private func updateHover(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if isResizable && (isResizeHit(point, edge: .left) || isResizeHit(point, edge: .right)) {
            emitHover(menuBar: false, panel: layout.expanded)
            return
        }
        let rect = visualRect()
        let insideVisualIsland = point.x >= rect.minX
            && point.x <= rect.maxX
            && point.y >= 0
            && point.y <= layout.height
        if !insideVisualIsland {
            emitHover(menuBar: false, panel: false)
            return
        }
        if layout.expanded {
            emitHover(menuBar: point.y <= layout.menuBarZoneHeight, panel: point.y > layout.menuBarZoneHeight)
            return
        }
        emitHover(menuBar: true, panel: false)
    }

    private func emitHover(menuBar: Bool, panel: Bool) {
        if menuBar == lastMenuBar && panel == lastPanel { return }
        lastMenuBar = menuBar
        lastPanel = panel
        onHover?(menuBar, panel)
    }

    private func visualRect() -> CGRect {
        let originX = (bounds.width - layout.width) / 2
        return CGRect(
            x: originX - layout.topExtension,
            y: 0,
            width: layout.width + layout.topExtension * 2,
            height: layout.height
        )
    }

    private func isResizeHit(_ point: NSPoint, edge: AgentIslandResizeEdge) -> Bool {
        resizeHitRects(edge: edge).contains { $0.contains(point) }
    }

    private func resizeHitRects(edge: AgentIslandResizeEdge) -> [CGRect] {
        let rect = visualRect()
        if !layout.expanded {
            return [resizeHitRect(edge: edge, rect: rect, innerWidth: AgentIslandGeometryConstants.compactIslandResizeHitWidth, y: 0, height: rect.height)]
        }
        let topHeight = min(rect.height, max(0, layout.menuBarZoneHeight))
        let panelHeight = max(0, rect.height - topHeight)
        var rects: [CGRect] = []
        if topHeight > 0 {
            rects.append(resizeHitRect(edge: edge, rect: rect, innerWidth: AgentIslandGeometryConstants.expandedIslandTopResizeInnerHitWidth, y: 0, height: topHeight))
        }
        if panelHeight > 0 {
            rects.append(resizeHitRect(edge: edge, rect: rect, innerWidth: AgentIslandGeometryConstants.expandedIslandPanelResizeInnerHitWidth, y: topHeight, height: panelHeight))
        }
        return rects
    }

    private func resizeHitRect(edge: AgentIslandResizeEdge, rect: CGRect, innerWidth: CGFloat, y: CGFloat, height: CGFloat) -> CGRect {
        switch edge {
        case .left:
            return CGRect(x: rect.minX - AgentIslandGeometryConstants.expandedIslandResizeOuterHitWidth, y: y, width: innerWidth + AgentIslandGeometryConstants.expandedIslandResizeOuterHitWidth, height: height)
        case .right:
            return CGRect(x: rect.maxX - innerWidth, y: y, width: innerWidth + AgentIslandGeometryConstants.expandedIslandResizeOuterHitWidth, height: height)
        }
    }

    private var isResizable: Bool {
        state.visible && layout.width > 0
    }
}

// MARK: - Formatting & Color Helpers

func expandedCardFillOpacity(session: AgentIslandSession, hovered: Bool) -> Double {
    let base = (session.phase == "error" || (session.phase == "completed" && session.attention)) ? 0.065 : 0.038
    return hovered ? base + 0.035 : base
}

func expandedCardStrokeOpacity(session: AgentIslandSession, hovered: Bool) -> Double {
    let base = session.phase == "running" ? 0.16 : ((session.attention || session.phase == "error") ? 0.22 : 0.05)
    return hovered ? max(base, 0.18) : base
}

func expandedPrimaryTitle(for session: AgentIslandSession) -> String {
    let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
    if !title.isEmpty { return title }
    let project = session.projectName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !project.isEmpty { return project }
    return "#\(String(session.sessionId.prefix(8)))"
}

func sessionIdentityColor(for session: AgentIslandSession) -> Color {
    switch session.phase {
    case "running": return agentIslandOrange
    case "error": return agentIslandErrorRed
    default: return session.attention ? agentIslandUnreadGreen : Color.white.opacity(0.92)
    }
}

func statusAccentColor(for session: AgentIslandSession) -> Color {
    switch session.phase {
    case "running": return agentIslandOrange
    case "error": return agentIslandErrorRed
    default: return session.attention ? agentIslandUnreadGreen : Color.white.opacity(0.68)
    }
}

struct ExpandedRowSummary {
    let text: String
    let isUser: Bool
}

func expandedRowSummary(for session: AgentIslandSession, strings: AgentIslandStrings) -> ExpandedRowSummary {
    if !session.detail.isEmpty {
        return ExpandedRowSummary(text: session.detail, isUser: false)
    }
    if let preview = session.messagePreview {
        return ExpandedRowSummary(text: preview.text, isUser: preview.kind == "user")
    }
    return ExpandedRowSummary(text: expandedStatusBadgeText(for: session, strings: strings), isUser: false)
}

func expandedMetaText(for session: AgentIslandSession, updatedAt: Double) -> String {
    var parts: [String] = []
    if let project = session.projectName, !project.isEmpty {
        parts.append(project)
    }
    parts.append(sourceLabel(for: session.agentKind))
    parts.append(elapsedLabel(startedAt: session.startedAt, updatedAt: updatedAt))
    return parts.joined(separator: " · ")
}

func expandedStatusBadgeText(for session: AgentIslandSession, strings: AgentIslandStrings) -> String {
    switch session.phase {
    case "completed": return session.attention ? "新完成" : strings.done
    case "error": return strings.error
    default: return strings.running
    }
}

func sourceLabel(for agentKind: String) -> String {
    let lower = agentKind.lowercased()
    if lower.contains("agy") || lower.contains("antigravity") { return "agy" }
    if lower.contains("codex") { return "Codex" }
    if lower.contains("claude") { return "Claude" }
    return agentKind.isEmpty ? "Agent" : agentKind
}

func elapsedLabel(startedAt: Double, updatedAt: Double) -> String {
    let elapsedMs = max(0, updatedAt - startedAt)
    let seconds = Int(elapsedMs / 1000)
    if seconds < 60 { return "\(max(1, seconds))s" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes)m" }
    return "\(minutes / 60)h"
}

func compactText(_ text: String) -> String {
    text
        .components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: " ")
}

func mascotAnimationState(for session: AgentIslandSession) -> AgentIslandMascotAnimationState? {
    mascotAnimationState(for: session.phase)
}

func mascotAnimationState(for phase: String) -> AgentIslandMascotAnimationState? {
    switch phase {
    case "completed": return .completed
    case "error": return nil
    case "idle": return .idle
    default: return .working
    }
}

func isRunningSession(_ session: AgentIslandSession) -> Bool {
    session.phase == "running"
}
