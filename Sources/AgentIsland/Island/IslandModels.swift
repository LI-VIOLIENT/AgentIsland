import AppKit
import SwiftUI

let defaultAgentIslandMascotSkin = "cindy"

let agentIslandOrange = Color(red: 1.0, green: 0.4, blue: 0.0)
let agentIslandBlue = Color(red: 0.0, green: 0.851, blue: 0.773)
let agentIslandErrorRed = Color(red: 0.937, green: 0.267, blue: 0.267)
let agentIslandArchiveBlue = Color(red: 59.0 / 255, green: 130.0 / 255, blue: 246.0 / 255)
let agentIslandUnreadGreen = Color(red: 0.133, green: 0.773, blue: 0.369)
let agentIslandAgyPurple = Color(red: 0.46, green: 0.56, blue: 1.0)

let agentIslandCodexMarkSVG = """
<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
  <g transform="translate(12 12) scale(1.1) translate(-12 -12)">
    <path fill="none" stroke="black" stroke-width="2" stroke-linejoin="round" d="M9.064 3.344a4.6 4.6 0 0 1 2.285-.312q1.5.173 2.673 1.275.016.015.037.021a.1.1 0 0 0 .043 0 4.55 4.55 0 0 1 3.046.275l.047.022.116.057a4.58 4.58 0 0 1 2.188 2.399q.313.765.315 1.595a4.2 4.2 0 0 1-.134 1.223.12.12 0 0 0 .03.115q.89.91 1.183 2.17.433 2.138-.887 3.854l-.136.166a4.55 4.55 0 0 1-2.201 1.388.12.12 0 0 0-.081.076c-.191.551-.383 1.023-.74 1.494-.9 1.187-2.222 1.846-3.711 1.838q-1.78-.009-3.157-1.302a.11.11 0 0 0-.105-.024c-.388.125-.78.143-1.204.138a4.44 4.44 0 0 1-1.945-.466 4.54 4.54 0 0 1-1.61-1.335c-.152-.202-.303-.392-.414-.617a6 6 0 0 1-.37-.961 4.6 4.6 0 0 1-.014-2.298.1.1 0 0 0 .006-.056.1.1 0 0 0-.027-.048 4.5 4.5 0 0 1-1.034-1.651 3.9 3.9 0 0 1-.251-1.192 5.2 5.2 0 0 1 .141-1.6Q3.659 7.92 5.086 6.97q.318-.212.601-.33a6 6 0 0 1 .646-.227.1.1 0 0 0 .065-.066 4.5 4.5 0 0 1 .829-1.615 4.54 4.54 0 0 1 1.837-1.388z"/>
    <path fill="black" stroke="black" stroke-width="0.5" stroke-linejoin="round" d="M12.546 13.909a.637.637 0 0 0 0 1.272h3.636a.637.637 0 1 0 0-1.272zM8.462 9.23a.637.637 0 0 0-1.106.631l1.272 2.224-1.266 2.136a.636.636 0 1 0 1.095.649l1.454-2.455a.64.64 0 0 0 .005-.64z"/>
  </g>
</svg>
"""

let agentIslandClaudeMarkSVG = """
<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
  <path fill="black" fill-rule="evenodd" clip-rule="evenodd" d="M20.998 10.949H24v3.102h-3v3.028h-1.487V20H18v-2.921h-1.487V20H15v-2.921H9V20H7.488v-2.921H6V20H4.487v-2.921H3V14.05H0v-3.1h3V5h17.998zM6 10.949h1.488V8.102H6zm10.51 0H18V8.102h-1.49z"/>
</svg>
"""

let agentIslandAgyMarkSVG = """
<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
  <path fill="none" stroke="black" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" d="M12 3.2L4.5 19.5l7.5-3.8 7.5 3.8L12 3.2z"/>
  <circle cx="12" cy="11.4" r="1.7" fill="black"/>
</svg>
"""

public struct AgentIslandRect: Codable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct AgentIslandCarrierFrame: Codable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let displayId: Int
    public let displayBounds: AgentIslandRect
    public let contentWidth: Double?

    public init(
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        displayId: Int,
        displayBounds: AgentIslandRect,
        contentWidth: Double?
    ) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.displayId = displayId
        self.displayBounds = displayBounds
        self.contentWidth = contentWidth
    }
}

public struct AgentIslandScreenMetrics: Codable, Equatable {
    public let displayId: Int
    public let frame: AgentIslandRect
    public let hasNotch: Bool
    public let hasSystemIsland: Bool
    public let notchWidth: Double
    public let topBarHeight: Double
    public let menuBarHeight: Double
    public let safeAreaTop: Double
    public let isMain: Bool
    public let signature: String

    public static let fallback = AgentIslandScreenMetrics(
        displayId: 0,
        frame: AgentIslandRect(x: 0, y: 0, width: 1728, height: 1117),
        hasNotch: false,
        hasSystemIsland: false,
        notchWidth: 210,
        topBarHeight: 24,
        menuBarHeight: 24,
        safeAreaTop: 0,
        isMain: true,
        signature: "fallback"
    )

    public func disablingHardwareNotchLayout() -> AgentIslandScreenMetrics {
        let simulatedNotchWidth = min(
            Double(AgentIslandScreenMetricsConfig.simulatedNotchMaxWidth),
            max(
                Double(AgentIslandScreenMetricsConfig.simulatedNotchMinWidth),
                frame.width * Double(AgentIslandScreenMetricsConfig.simulatedNotchWidthRatio)
            )
        )
        return AgentIslandScreenMetrics(
            displayId: displayId,
            frame: frame,
            hasNotch: false,
            hasSystemIsland: hasSystemIsland,
            notchWidth: simulatedNotchWidth,
            topBarHeight: topBarHeight,
            menuBarHeight: menuBarHeight,
            safeAreaTop: safeAreaTop,
            isMain: isMain,
            signature: signature
        )
    }
}

public struct AgentIslandActivityLine: Codable, Equatable, Identifiable {
    public let id: String
    public let kind: String
    public let text: String
}

public struct AgentIslandSession: Codable, Equatable, Identifiable {
    public let sessionId: String
    public var completionToken: String?
    public let title: String
    public let projectName: String?
    public let detail: String
    public let compactDetail: String
    public let messagePreview: AgentIslandActivityLine?
    public let phase: String
    public let agentKind: String
    public let attention: Bool
    public let activityLines: [AgentIslandActivityLine]
    public let startedAt: Double
    public let lastActivityAt: Double
    public var contextUsage: ContextUsage? = nil

    public var id: String { sessionId }
    public var displayTitle: String { title.isEmpty ? (projectName ?? title) : title }
    public var subtitle: String { compactDetail }
}

public struct AgentIslandPillSnapshot: Codable, Equatable {
    public let priorityId: String?
    public let priorityStatus: String
    public let priorityMicroTitle: String
    public let priorityCompactTitle: String
    public let sessionCount: Int
    public let runningSessionCount: Int
    public let pendingInteractionCount: Int
    public let unreadCompletedCount: Int
    public let deferredRevealCount: Int
    public let attentionCount: Int

    public static let empty = AgentIslandPillSnapshot(
        priorityId: nil,
        priorityStatus: "idle",
        priorityMicroTitle: "",
        priorityCompactTitle: "",
        sessionCount: 0,
        runningSessionCount: 0,
        pendingInteractionCount: 0,
        unreadCompletedCount: 0,
        deferredRevealCount: 0,
        attentionCount: 0
    )
}

public struct AgentIslandStrings: Codable, Equatable {
    public let appName: String?
    public let idleHintTitle: String
    public let idleHintSubtitle: String
    public let muteSound: String
    public let enableSound: String
    public let settings: String
    public let refreshNow: String
    public let collapseIsland: String
    public let completed: String
    public let error: String
    public let done: String
    public let running: String
    public var markRead: String? = "标为已读"
    public var archive: String? = "收起"

    public var displayAppName: String { appName ?? "Agent Island" }

    public static let fallback = AgentIslandStrings(
        appName: "Agent Island",
        idleHintTitle: "只读监控中 · 暂无活跃会话",
        idleHintSubtitle: "正在监听 agy、Codex CLI 与 Claude Code 本地状态",
        muteSound: "静音提醒音",
        enableSound: "开启提醒音",
        settings: "偏好设置",
        refreshNow: "立即刷新",
        collapseIsland: "收起灵动岛",
        completed: "已完成",
        error: "出错",
        done: "完成",
        running: "运行中",
        markRead: "标为已读",
        archive: "暂时收起"
    )
}

public struct AgentIslandCompactReminder: Codable, Equatable {
    public let phase: String
    public let until: Double
}

public struct AgentIslandDisplayState: Codable, Equatable {
    public var compactReminder: AgentIslandCompactReminder?
    public let visible: Bool
    public let mode: String
    public let notchStatus: String
    public let displayPolicy: String
    public let displaySurface: String
    public let layoutMode: String
    public let shadowVisible: Bool
    public let currentSessionId: String?
    public let expandedDisplayId: Int?
    public let pillSnapshot: AgentIslandPillSnapshot
    public let sessions: [AgentIslandSession]
    public let totalCount: Int
    public let measuredContentHeight: Double
    public let strings: AgentIslandStrings?
    public let soundEnabled: Bool
    public let mascotSkin: String?
    public let updatedAt: Double
    public var contextWarningTokens: Int = 120_000
    public var contextDangerTokens: Int = 200_000

    public init(
        compactReminder: AgentIslandCompactReminder?,
        visible: Bool,
        mode: String,
        notchStatus: String,
        displayPolicy: String,
        displaySurface: String,
        layoutMode: String,
        shadowVisible: Bool,
        currentSessionId: String?,
        expandedDisplayId: Int?,
        pillSnapshot: AgentIslandPillSnapshot,
        sessions: [AgentIslandSession],
        totalCount: Int,
        measuredContentHeight: Double,
        strings: AgentIslandStrings?,
        soundEnabled: Bool,
        mascotSkin: String?,
        updatedAt: Double,
        contextWarningTokens: Int = 120_000,
        contextDangerTokens: Int = 200_000
    ) {
        self.compactReminder = compactReminder
        self.visible = visible
        self.mode = mode
        self.notchStatus = notchStatus
        self.displayPolicy = displayPolicy
        self.displaySurface = displaySurface
        self.layoutMode = layoutMode
        self.shadowVisible = shadowVisible
        self.currentSessionId = currentSessionId
        self.expandedDisplayId = expandedDisplayId
        self.pillSnapshot = pillSnapshot
        self.sessions = sessions
        self.totalCount = totalCount
        self.measuredContentHeight = measuredContentHeight
        self.strings = strings
        self.soundEnabled = soundEnabled
        self.mascotSkin = mascotSkin
        self.updatedAt = updatedAt
        self.contextWarningTokens = contextWarningTokens
        self.contextDangerTokens = contextDangerTokens
    }

    public static let empty = AgentIslandDisplayState(
        compactReminder: nil,
        visible: true,
        mode: "compact",
        notchStatus: "closed",
        displayPolicy: "closed",
        displaySurface: "collapsed",
        layoutMode: "compact",
        shadowVisible: false,
        currentSessionId: nil,
        expandedDisplayId: nil,
        pillSnapshot: .empty,
        sessions: [],
        totalCount: 0,
        measuredContentHeight: 0,
        strings: .fallback,
        soundEnabled: true,
        mascotSkin: defaultAgentIslandMascotSkin,
        updatedAt: 0,
        contextWarningTokens: 120_000,
        contextDangerTokens: 200_000
    )

    public var currentSession: AgentIslandSession? {
        if let priorityId = pillSnapshot.priorityId {
            return sessions.first { $0.sessionId == priorityId } ?? sessions.first
        }
        if let currentSessionId {
            return sessions.first { $0.sessionId == currentSessionId } ?? sessions.first
        }
        return sessions.first
    }

    public var displayStrings: AgentIslandStrings {
        strings ?? .fallback
    }

    public var displayMascotSkin: String {
        guard let skin = mascotSkin, AgentIslandMascotCatalog.skins.contains(skin) else {
            return defaultAgentIslandMascotSkin
        }
        return skin
    }
}

public final class AgentIslandModel: ObservableObject {
    @Published public var state = AgentIslandDisplayState.empty
    @Published public var carrierWidth: CGFloat = 680
    @Published public var preferredContentWidth: CGFloat?
    @Published public var notchBaselineHeight: CGFloat = 24
    @Published public var screenMetrics = AgentIslandScreenMetrics.fallback
    @Published public var hardwareNotchLayoutEnabled = false
    @Published public var mascotAnimationsActive = false
    @Published public var mascotAnimationEpoch = 0
    @Published public var locallyHovered = false
    @Published public var layoutDragActive = false
    @Published public var layoutSnapAnimating = false
    @Published public var layoutDragMode: String?

    // Hub extensions for filtering & in-island read-only session detail
    @Published public var selectedFilter: AgentFilter = .all
    @Published public var filterCounts: [AgentFilter: Int] = [:]
    @Published public var inspectedSession: MonitoredSession?

    public var currentSession: AgentIslandSession? { state.currentSession }
}

public enum AgentIslandSessionVendor {
    case agy
    case cc
    case codex
}

public func agentIslandSessionVendor(for agentKind: String) -> AgentIslandSessionVendor {
    let kind = agentKind.lowercased()
    if kind.contains("agy") || kind.contains("antigravity") { return .agy }
    if kind.contains("codex") { return .codex }
    return .cc
}

public func agentIslandSessionVendor(for session: AgentIslandSession) -> AgentIslandSessionVendor {
    agentIslandSessionVendor(for: session.agentKind)
}

public final class AgentIslandVendorMarkImageStore {
    public static let shared = AgentIslandVendorMarkImageStore()
    private var cache: [AgentIslandSessionVendor: NSImage] = [:]

    public func image(for vendor: AgentIslandSessionVendor) -> NSImage? {
        if let cached = cache[vendor] { return cached }
        let svg: String
        switch vendor {
        case .agy:
            svg = agentIslandAgyMarkSVG
        case .cc:
            svg = agentIslandClaudeMarkSVG
        case .codex:
            svg = agentIslandCodexMarkSVG
        }
        guard let data = svg.data(using: .utf8), let image = NSImage(data: data) else {
            return nil
        }
        image.isTemplate = true
        cache[vendor] = image
        return image
    }
}

public extension MonitoredSession {
    func toAgentIslandSession(isUnread: Bool) -> AgentIslandSession {
        let lines = recentEvents.suffix(6).map { event in
            AgentIslandActivityLine(
                id: event.id,
                kind: event.kind.islandLineKind,
                text: event.detail.isEmpty ? event.title : event.detail
            )
        }
        let previewLine = recentEvents.last.map {
            AgentIslandActivityLine(
                id: $0.id,
                kind: $0.kind.islandLineKind,
                text: $0.detail.isEmpty ? $0.title : $0.detail
            )
        }
        let completionToken = (phase == .completed && isUnread)
            ? "\(id):\(Int(lastActivityAt.timeIntervalSince1970))"
            : nil

        return AgentIslandSession(
            sessionId: id,
            completionToken: completionToken,
            title: title,
            projectName: projectName,
            detail: statusSummary,
            compactDetail: compactSummary,
            messagePreview: previewLine,
            phase: phase.islandPhaseString,
            agentKind: agent.islandAgentKindString,
            attention: isUnread || phase == .error,
            activityLines: lines,
            startedAt: startedAt.timeIntervalSince1970 * 1000.0,
            lastActivityAt: lastActivityAt.timeIntervalSince1970 * 1000.0,
            contextUsage: progress.contextUsage
        )
    }
}
