import Foundation

public enum AgentKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case agy
    case codex
    case claude

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .agy: return "agy"
        case .codex: return "Codex"
        case .claude: return "Claude"
        }
    }

    public var fullName: String {
        switch self {
        case .agy: return "Antigravity (agy)"
        case .codex: return "Codex CLI / Desktop"
        case .claude: return "Claude Code"
        }
    }

    public var islandAgentKindString: String {
        switch self {
        case .agy: return "agy"
        case .codex: return "codex"
        case .claude: return "claude-code"
        }
    }
}

public enum AgentFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case agy
    case codex
    case claude

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "全部"
        case .agy: return "agy"
        case .codex: return "Codex"
        case .claude: return "Claude"
        }
    }

    public func matches(_ kind: AgentKind) -> Bool {
        switch self {
        case .all: return true
        case .agy: return kind == .agy
        case .codex: return kind == .codex
        case .claude: return kind == .claude
        }
    }
}

public enum SessionPhase: String, Codable, Equatable, Sendable {
    case running
    case completed
    case error
    case idle

    public var islandPhaseString: String {
        switch self {
        case .running: return "running"
        case .completed, .idle: return "completed"
        case .error: return "error"
        }
    }

    public var sortRank: Int {
        switch self {
        case .running: return 0
        case .error: return 1
        case .completed: return 2
        case .idle: return 3
        }
    }
}

public enum AgentEventKind: String, Codable, Equatable, Sendable {
    case user
    case assistant
    case tool
    case thinking
    case status
    case error

    public var islandLineKind: String {
        switch self {
        case .user: return "user"
        case .assistant, .thinking: return "assistant"
        case .tool: return "tool"
        case .status, .error: return "status"
        }
    }
}

public struct AgentEvent: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let timestamp: Date
    public let kind: AgentEventKind
    public let title: String
    public let detail: String

    public init(id: String, timestamp: Date, kind: AgentEventKind, title: String, detail: String) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.title = title
        self.detail = detail
    }
}

public enum ContextUsageLevel: String, Codable, Equatable, Sendable {
    case normal
    case warning
    case danger
}

public struct ContextUsage: Codable, Equatable, Sendable {
    public var usedTokens: Int
    public var maxTokens: Int
    public var isEstimatedMax: Bool

    public init(usedTokens: Int, maxTokens: Int, isEstimatedMax: Bool = false) {
        self.usedTokens = max(0, usedTokens)
        self.maxTokens = max(1, maxTokens)
        self.isEstimatedMax = isEstimatedMax
    }

    public var ratio: Double {
        guard maxTokens > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedTokens) / Double(maxTokens)))
    }

    public var percent: Int {
        Int((ratio * 100.0).rounded())
    }

    public var compactText: String {
        "\(percent)%"
    }

    public var compactTokenText: String {
        Self.formattedTokens(usedTokens)
    }

    public func level(warningTokens: Int, dangerTokens: Int) -> ContextUsageLevel {
        let safeWarning = max(1_000, warningTokens)
        let safeDanger = max(safeWarning, dangerTokens)
        if usedTokens >= safeDanger { return .danger }
        if usedTokens >= safeWarning { return .warning }
        return .normal
    }

    public var detailText: String {
        let prefix = isEstimatedMax ? "~" : ""
        return "\(Self.formattedTokens(usedTokens)) / \(prefix)\(Self.formattedTokens(maxTokens)) (\(percent)%)"
    }

    public static func formattedTokens(_ count: Int) -> String {
        let value = max(0, count)
        if value >= 1_000_000 {
            let m = Double(value) / 1_000_000.0
            let formatted = String(format: "%.2f", m)
                .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
            return "\(formatted)M"
        }
        if value >= 1_000 {
            let k = Double(value) / 1_000.0
            if k >= 100 || value % 1_000 == 0 {
                return "\(Int(k.rounded()))k"
            }
            return String(format: "%.1fk", k)
        }
        return "\(value)"
    }
}

public enum ContextWindowEstimator {
    public static func estimate(agent: AgentKind, modelName: String?, usedTokens: Int) -> Int {
        let lower = (modelName ?? "").lowercased()
        switch agent {
        case .agy:
            if lower.contains("claude") {
                if usedTokens > 200_000 || lower.contains("1m") || lower.contains("5-") || lower.contains("5.") {
                    return 1_000_000
                }
                return 200_000
            }
            if usedTokens > 1_000_000 {
                return 2_000_000
            }
            return 1_000_000

        case .codex:
            if usedTokens > 272_000 || lower.contains("1m") || lower.contains("4.1") {
                return 1_000_000
            }
            if lower.contains("gpt-5") || lower.contains("gpt-6") || lower.contains("codex") {
                return 272_000
            }
            return 200_000

        case .claude:
            if usedTokens > 200_000 || lower.contains("1m") || lower.contains("opus-5") || lower.contains("sonnet-5") {
                return 1_000_000
            }
            return 200_000
        }
    }
}

public struct AgentProgress: Codable, Equatable, Sendable {
    public var completedSteps: Int
    public var activeStepLabel: String?
    public var subagentCount: Int
    public var tokenCount: Int
    public var contextUsage: ContextUsage?
    public var costUSD: Double?
    public var linesAdded: Int?
    public var linesRemoved: Int?

    public init(
        completedSteps: Int = 0,
        activeStepLabel: String? = nil,
        subagentCount: Int = 0,
        tokenCount: Int = 0,
        contextUsage: ContextUsage? = nil,
        costUSD: Double? = nil,
        linesAdded: Int? = nil,
        linesRemoved: Int? = nil
    ) {
        self.completedSteps = completedSteps
        self.activeStepLabel = activeStepLabel
        self.subagentCount = subagentCount
        self.tokenCount = tokenCount
        self.contextUsage = contextUsage
        self.costUSD = costUSD
        self.linesAdded = linesAdded
        self.linesRemoved = linesRemoved
    }
}

public struct MonitoredSession: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let rawSessionId: String
    public let agent: AgentKind
    public var title: String
    public var projectName: String?
    public var workspacePath: String?
    public var gitBranch: String?
    public var modelName: String?
    public var sourceLabel: String?
    public var phase: SessionPhase
    public var statusSummary: String
    public var compactSummary: String
    public var progress: AgentProgress
    public var recentEvents: [AgentEvent]
    public var startedAt: Date
    public var lastActivityAt: Date
    public var sourceFilePath: String?

    public init(
        id: String,
        rawSessionId: String,
        agent: AgentKind,
        title: String,
        projectName: String? = nil,
        workspacePath: String? = nil,
        gitBranch: String? = nil,
        modelName: String? = nil,
        sourceLabel: String? = nil,
        phase: SessionPhase,
        statusSummary: String,
        compactSummary: String,
        progress: AgentProgress = AgentProgress(),
        recentEvents: [AgentEvent] = [],
        startedAt: Date,
        lastActivityAt: Date,
        sourceFilePath: String? = nil
    ) {
        self.id = id
        self.rawSessionId = rawSessionId
        self.agent = agent
        self.title = title
        self.projectName = projectName
        self.workspacePath = workspacePath
        self.gitBranch = gitBranch
        self.modelName = modelName
        self.sourceLabel = sourceLabel
        self.phase = phase
        self.statusSummary = statusSummary
        self.compactSummary = compactSummary
        self.progress = progress
        self.recentEvents = recentEvents
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.sourceFilePath = sourceFilePath
    }
}
