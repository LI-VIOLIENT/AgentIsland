import Combine
import Foundation
import ServiceManagement

public enum IslandDisplayMode: String, Codable, CaseIterable, Identifiable {
    case activeAndRecent
    case active
    case primary
    case all

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .activeAndRecent: return "活跃与今日（推荐）"
        case .active: return "仅运行中与未读"
        case .primary: return "仅优先单任务"
        case .all: return "显示全部 7 天会话"
        }
    }
}

public enum IslandDisplayTarget: String, Codable, CaseIterable, Identifiable {
    case allDisplays
    case primaryOnly
    case notchedOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .allDisplays: return "全部显示器"
        case .primaryOnly: return "仅主显示器"
        case .notchedOnly: return "优先刘海屏"
        }
    }
}

public struct DisplayLayoutPreference: Codable, Equatable {
    public var centerXRatio: Double?
    public var compactContentWidth: Double?
    public var expandedContentWidth: Double?

    public init(
        centerXRatio: Double? = nil,
        compactContentWidth: Double? = nil,
        expandedContentWidth: Double? = nil
    ) {
        self.centerXRatio = centerXRatio
        self.compactContentWidth = compactContentWidth
        self.expandedContentWidth = expandedContentWidth
    }
}

public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()

    private let defaults: UserDefaults

    private enum Keys {
        static let mascotSkin = "agentIsland.mascotSkin"
        static let soundEnabled = "agentIsland.soundEnabled"
        static let notificationsEnabled = "agentIsland.notificationsEnabled"
        static let hoverToExpand = "agentIsland.hoverToExpand"
        static let islandVisible = "agentIsland.islandVisible"
        static let monitorAgy = "agentIsland.monitorAgy"
        static let monitorCodex = "agentIsland.monitorCodex"
        static let monitorClaude = "agentIsland.monitorClaude"
        static let hideCindyInternalBots = "agentIsland.hideCindyInternalBots"
        static let displayModeV2 = "agentIsland.displayModeV2"
        static let displayTarget = "agentIsland.displayTarget"
        static let subtleReminders = "agentIsland.subtleReminders"
        static let showHistoryInExpanded = "agentIsland.showHistoryInExpanded"
        static let soundComplete = "agentIsland.soundComplete"
        static let soundError = "agentIsland.soundError"
        static let soundStart = "agentIsland.soundStart"
        static let layoutByDisplayId = "agentIsland.layoutByDisplayId"
        static let acknowledgedActivityById = "agentIsland.acknowledgedActivityById"
        static let contextWarningTokens = "agentIsland.contextWarningTokens"
        static let contextDangerTokens = "agentIsland.contextDangerTokens"
    }

    @Published public var mascotSkin: String {
        didSet { defaults.set(mascotSkin, forKey: Keys.mascotSkin) }
    }

    @Published public var soundEnabled: Bool {
        didSet { defaults.set(soundEnabled, forKey: Keys.soundEnabled) }
    }

    @Published public var notificationsEnabled: Bool {
        didSet { defaults.set(notificationsEnabled, forKey: Keys.notificationsEnabled) }
    }

    @Published public var hoverToExpand: Bool {
        didSet { defaults.set(hoverToExpand, forKey: Keys.hoverToExpand) }
    }

    @Published public var islandVisible: Bool {
        didSet { defaults.set(islandVisible, forKey: Keys.islandVisible) }
    }

    @Published public var monitorAgy: Bool {
        didSet { defaults.set(monitorAgy, forKey: Keys.monitorAgy) }
    }

    @Published public var monitorCodex: Bool {
        didSet { defaults.set(monitorCodex, forKey: Keys.monitorCodex) }
    }

    @Published public var monitorClaude: Bool {
        didSet { defaults.set(monitorClaude, forKey: Keys.monitorClaude) }
    }

    @Published public var hideCindyInternalBots: Bool {
        didSet { defaults.set(hideCindyInternalBots, forKey: Keys.hideCindyInternalBots) }
    }

    @Published public var displayMode: IslandDisplayMode {
        didSet { defaults.set(displayMode.rawValue, forKey: Keys.displayModeV2) }
    }

    @Published public var displayTarget: IslandDisplayTarget {
        didSet { defaults.set(displayTarget.rawValue, forKey: Keys.displayTarget) }
    }

    @Published public var subtleReminders: Bool {
        didSet { defaults.set(subtleReminders, forKey: Keys.subtleReminders) }
    }

    @Published public var showHistoryInExpanded: Bool {
        didSet { defaults.set(showHistoryInExpanded, forKey: Keys.showHistoryInExpanded) }
    }

    @Published public var soundComplete: String {
        didSet { defaults.set(soundComplete, forKey: Keys.soundComplete) }
    }

    @Published public var soundError: String {
        didSet { defaults.set(soundError, forKey: Keys.soundError) }
    }

    @Published public var soundStart: String {
        didSet { defaults.set(soundStart, forKey: Keys.soundStart) }
    }

    @Published public var layoutByDisplayId: [String: DisplayLayoutPreference] {
        didSet {
            if let data = try? JSONEncoder().encode(layoutByDisplayId) {
                defaults.set(data, forKey: Keys.layoutByDisplayId)
            }
        }
    }

    /// Maps session.id -> lastActivityAt unix timestamp that the user has already viewed or dismissed.
    @Published public var acknowledgedActivityById: [String: Double] {
        didSet {
            if let data = try? JSONEncoder().encode(acknowledgedActivityById) {
                defaults.set(data, forKey: Keys.acknowledgedActivityById)
            }
        }
    }

    public static let minContextThresholdTokens = 10_000
    public static let maxContextThresholdTokens = 2_000_000

    @Published public var contextWarningTokens: Int {
        didSet { defaults.set(contextWarningTokens, forKey: Keys.contextWarningTokens) }
    }

    @Published public var contextDangerTokens: Int {
        didSet { defaults.set(contextDangerTokens, forKey: Keys.contextDangerTokens) }
    }

    @Published public var launchAtLoginError: String?

    public var isRunningInAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    public var launchAtLogin: Bool {
        guard isRunningInAppBundle else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        guard isRunningInAppBundle else {
            launchAtLoginError = "需从 AgentIsland.app 运行才可开启开机启动"
            return
        }
        launchAtLoginError = nil
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
            objectWillChange.send()
        } catch {
            launchAtLoginError = error.localizedDescription
            objectWillChange.send()
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.mascotSkin = defaults.string(forKey: Keys.mascotSkin) ?? "cindy"
        self.soundEnabled = defaults.object(forKey: Keys.soundEnabled) as? Bool ?? true
        self.notificationsEnabled = defaults.object(forKey: Keys.notificationsEnabled) as? Bool ?? true
        self.hoverToExpand = defaults.object(forKey: Keys.hoverToExpand) as? Bool ?? true
        self.islandVisible = defaults.object(forKey: Keys.islandVisible) as? Bool ?? true
        self.monitorAgy = defaults.object(forKey: Keys.monitorAgy) as? Bool ?? true
        self.monitorCodex = defaults.object(forKey: Keys.monitorCodex) as? Bool ?? true
        self.monitorClaude = defaults.object(forKey: Keys.monitorClaude) as? Bool ?? true
        self.hideCindyInternalBots = defaults.object(forKey: Keys.hideCindyInternalBots) as? Bool ?? true

        if let raw = defaults.string(forKey: Keys.displayModeV2),
           let mode = IslandDisplayMode(rawValue: raw) {
            self.displayMode = mode
        } else {
            self.displayMode = .activeAndRecent
        }

        if let rawTarget = defaults.string(forKey: Keys.displayTarget),
           let target = IslandDisplayTarget(rawValue: rawTarget) {
            self.displayTarget = target
        } else {
            self.displayTarget = .allDisplays
        }

        self.subtleReminders = defaults.object(forKey: Keys.subtleReminders) as? Bool ?? false
        self.showHistoryInExpanded = defaults.object(forKey: Keys.showHistoryInExpanded) as? Bool ?? false
        self.soundComplete = defaults.string(forKey: Keys.soundComplete) ?? "gem-collect"
        self.soundError = defaults.string(forKey: Keys.soundError) ?? "error-buzz"
        self.soundStart = defaults.string(forKey: Keys.soundStart) ?? "none"

        if let data = defaults.data(forKey: Keys.layoutByDisplayId),
           let decoded = try? JSONDecoder().decode([String: DisplayLayoutPreference].self, from: data) {
            self.layoutByDisplayId = decoded
        } else {
            self.layoutByDisplayId = [:]
        }

        if let data = defaults.data(forKey: Keys.acknowledgedActivityById),
           let decoded = try? JSONDecoder().decode([String: Double].self, from: data) {
            self.acknowledgedActivityById = decoded
        } else {
            self.acknowledgedActivityById = [:]
        }

        let storedWarning = defaults.object(forKey: Keys.contextWarningTokens) as? Int ?? 120_000
        let clampedWarning = min(Self.maxContextThresholdTokens, max(Self.minContextThresholdTokens, storedWarning))
        let storedDanger = defaults.object(forKey: Keys.contextDangerTokens) as? Int ?? 200_000
        let clampedDanger = min(Self.maxContextThresholdTokens, max(clampedWarning, storedDanger))
        self.contextWarningTokens = clampedWarning
        self.contextDangerTokens = clampedDanger
    }

    public func updateContextThresholds(warningTokens: Int, dangerTokens: Int) {
        let clampedWarning = min(Self.maxContextThresholdTokens, max(Self.minContextThresholdTokens, warningTokens))
        let clampedDanger = min(Self.maxContextThresholdTokens, max(clampedWarning, dangerTokens))
        if contextWarningTokens != clampedWarning {
            contextWarningTokens = clampedWarning
        }
        if contextDangerTokens != clampedDanger {
            contextDangerTokens = clampedDanger
        }
    }

    public func recordAcknowledged(sessionId: String, activityTimestamp: Double) {
        var next = acknowledgedActivityById
        let existing = next[sessionId] ?? 0
        next[sessionId] = max(existing, activityTimestamp)
        if next.count > 300 {
            let keep = next.sorted { $0.value > $1.value }.prefix(300)
            next = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        acknowledgedActivityById = next
    }

    public func layoutPreference(for displayId: Int) -> DisplayLayoutPreference {
        layoutByDisplayId[String(displayId)] ?? DisplayLayoutPreference()
    }

    public func updateLayoutPreference(
        displayId: Int,
        centerXRatio: Double?,
        contentWidth: Double?,
        expanded: Bool
    ) {
        let key = String(displayId)
        var pref = layoutByDisplayId[key] ?? DisplayLayoutPreference()
        if let centerXRatio {
            pref.centerXRatio = min(1, max(0, centerXRatio))
        }
        if let contentWidth, contentWidth > 0 {
            if expanded {
                pref.expandedContentWidth = contentWidth
            } else {
                pref.compactContentWidth = contentWidth
            }
        }
        layoutByDisplayId[key] = pref
    }

    public func resetLayoutPreferences() {
        layoutByDisplayId = [:]
    }
}
