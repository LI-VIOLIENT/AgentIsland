import Foundation

public final class CodexMonitor {
    public let baseDirectory: URL
    private let rolloutCache = ParsedFileCache<RolloutTailParsed>()
    private let rolloutHeadCache = ParsedFileCache<ThreadSeed>()
    private var lastDBFingerprint: SQLiteFileFingerprint?
    private var lastDBSeeds: [String: ThreadSeed]?
    private var lastRolloutScanAt: Date?
    private var lastRolloutURLs: [URL] = []

    public init(baseDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")) {
        self.baseDirectory = baseDirectory
    }

    public var databaseURL: URL {
        baseDirectory.appendingPathComponent("state_5.sqlite")
    }

    public var sessionsDirectoryURL: URL {
        baseDirectory.appendingPathComponent("sessions", isDirectory: true)
    }

    public var dataSourceExists: Bool {
        FileManager.default.fileExists(atPath: databaseURL.path)
            || FileManager.default.fileExists(atPath: sessionsDirectoryURL.path)
    }

    private struct ThreadSeed {
        let id: String
        let rolloutPath: String
        let createdAt: Date
        let updatedAt: Date
        let source: String
        let originator: String?
        let cwd: String
        let title: String
        let preview: String
        let tokensUsed: Int
        let gitBranch: String?
        let model: String?
    }

    /// Returns nil when SQLite is locked AND no fallback files exist so the store can preserve previous state.
    public func fetchSessions(limit: Int = 20, now: Date = Date()) -> [MonitoredSession]? {
        var seedsById: [String: ThreadSeed] = [:]
        var dbReadFailed = false
        let previousFingerprint = lastDBFingerprint
        let currentFingerprint = SQLiteFileFingerprint(databasePath: databaseURL.path)

        if FileManager.default.fileExists(atPath: databaseURL.path) {
            if let previousFingerprint, previousFingerprint == currentFingerprint, let cachedSeeds = lastDBSeeds {
                seedsById = cachedSeeds
            } else if let db = SQLiteReadOnlyDatabase(path: databaseURL.path) {
                let sql = """
                SELECT id, rollout_path, created_at, updated_at, updated_at_ms,
                       source, originator, cwd, title, preview, tokens_used, archived,
                       git_branch, model, name
                FROM threads
                WHERE archived = 0
                ORDER BY updated_at DESC
                LIMIT 30
                """
                if let rows = db.tryQuery(sql) {
                    for row in rows {
                        guard let id = row.string("id"), !id.isEmpty,
                              let rolloutPath = row.string("rollout_path"), !rolloutPath.isEmpty else {
                            continue
                        }
                        let source = row.string("source") ?? "codex"
                        // Skip internal subagent/collab threads
                        if source.lowercased().contains("subagent") {
                            continue
                        }
                        let createdSec = row.double("created_at") ?? now.timeIntervalSince1970
                        let updatedMs = row.double("updated_at_ms")
                        let updatedSec = updatedMs.map { $0 / 1000.0 } ?? (row.double("updated_at") ?? createdSec)
                        let preferredName = (row.string("name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let rawTitle = preferredName.isEmpty ? (row.string("title") ?? "") : preferredName

                        seedsById[id] = ThreadSeed(
                            id: id,
                            rolloutPath: rolloutPath,
                            createdAt: Date(timeIntervalSince1970: createdSec),
                            updatedAt: Date(timeIntervalSince1970: updatedSec),
                            source: source,
                            originator: row.string("originator"),
                            cwd: row.string("cwd") ?? "",
                            title: rawTitle,
                            preview: row.string("preview") ?? "",
                            tokensUsed: row.int("tokens_used") ?? 0,
                            gitBranch: row.string("git_branch"),
                            model: row.string("model")
                        )
                    }
                    lastDBFingerprint = currentFingerprint
                    lastDBSeeds = seedsById
                } else {
                    dbReadFailed = true
                }
            } else {
                dbReadFailed = true
            }
        } else {
            lastDBFingerprint = nil
            lastDBSeeds = nil
        }

        let needsRolloutDirScan = (previousFingerprint != currentFingerprint)
            || (lastRolloutScanAt == nil)
            || (now.timeIntervalSince(lastRolloutScanAt ?? .distantPast) >= 15)
        if needsRolloutDirScan {
            lastRolloutURLs = recentRolloutFiles(within: 6 * 3600, now: now)
            lastRolloutScanAt = now
        }

        let knownPaths = Set(seedsById.values.map { canonicalPath($0.rolloutPath) })
        for fileURL in lastRolloutURLs {
            let path = canonicalPath(fileURL.path)
            if knownPaths.contains(path) {
                continue
            }
            if let discovered = cachedSeedFromRolloutHead(url: fileURL, now: now) {
                if seedsById[discovered.id] == nil {
                    seedsById[discovered.id] = discovered
                }
            }
        }

        if dbReadFailed && seedsById.isEmpty {
            return nil
        }

        let sortedSeeds = seedsById.values
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(limit)

        return sortedSeeds.map { seed in
            buildSession(from: seed, now: now)
        }
    }

    private func buildSession(from seed: ThreadSeed, now: Date) -> MonitoredSession {
        let parsed = parseRolloutTail(path: seed.rolloutPath, fallbackDate: seed.updatedAt)
        let lastActivity = max(seed.updatedAt, parsed.latestTimestamp ?? seed.updatedAt)
        let fileModifiedAt = parsed.fileModifiedAt ?? lastActivity

        let phase: SessionPhase
        switch parsed.lifecycle {
        case .started:
            phase = now.timeIntervalSince(fileModifiedAt) <= 300 ? .running : .idle
        case .aborted:
            phase = now.timeIntervalSince(lastActivity) <= 4 * 3600 ? .error : .idle
        case .completed:
            phase = now.timeIntervalSince(lastActivity) <= 24 * 3600 ? .completed : .idle
        case .none:
            if now.timeIntervalSince(fileModifiedAt) <= 90 {
                phase = .running
            } else if now.timeIntervalSince(lastActivity) <= 24 * 3600 {
                phase = .completed
            } else {
                phase = .idle
            }
        }

        let cwd = parsed.cwd ?? (seed.cwd.isEmpty ? nil : seed.cwd)
        let rawFolder = cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
        let projectName = rawFolder.flatMap { name in
            (name.isEmpty || TextSanitizer.isNoiseTitle(name)) ? nil : name
        }

        let titleCandidate = !seed.title.isEmpty && !TextSanitizer.isNoiseTitle(seed.title)
            ? seed.title
            : (parsed.firstUserText ?? seed.preview)
        let cleanedTitle = sanitizeCodexTitle(titleCandidate, fallback: projectName ?? "Codex 会话")

        let statusSummary: String
        switch phase {
        case .running:
            statusSummary = parsed.activeStepLabel ?? parsed.latestSummary ?? "正在执行任务…"
        case .error:
            statusSummary = parsed.latestSummary ?? "任务被中断或出错"
        case .completed, .idle:
            let previewFallback = seed.preview.isEmpty ? "任务已完成" : TextSanitizer.stripMarkdown(seed.preview)
            statusSummary = parsed.latestSummary ?? previewFallback
        }

        let compactSummary: String
        switch phase {
        case .running:
            compactSummary = parsed.activeStepLabel ?? "运行中"
        case .error:
            compactSummary = "中断"
        case .completed:
            compactSummary = projectName ?? "已完成"
        case .idle:
            compactSummary = projectName ?? "空闲"
        }

        let tokens = max(seed.tokensUsed, parsed.totalTokens)
        let resolvedModel = parsed.modelName ?? seed.model
        let codexContextUsage: ContextUsage?
        if parsed.lastContextTokens > 0 {
            if let win = parsed.modelContextWindow, win > 0 {
                codexContextUsage = ContextUsage(
                    usedTokens: parsed.lastContextTokens,
                    maxTokens: win,
                    isEstimatedMax: false
                )
            } else {
                let estMax = ContextWindowEstimator.estimate(
                    agent: .codex,
                    modelName: resolvedModel,
                    usedTokens: parsed.lastContextTokens
                )
                codexContextUsage = ContextUsage(
                    usedTokens: parsed.lastContextTokens,
                    maxTokens: estMax,
                    isEstimatedMax: true
                )
            }
        } else {
            codexContextUsage = nil
        }

        let progress = AgentProgress(
            completedSteps: parsed.completedItems,
            activeStepLabel: phase == .running ? (parsed.activeStepLabel ?? "执行中") : nil,
            subagentCount: 0,
            tokenCount: tokens,
            contextUsage: codexContextUsage
        )

        let originatorTrimmed = (seed.originator ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSourceLabel: String
        if originatorTrimmed.localizedCaseInsensitiveContains("codex desktop") {
            resolvedSourceLabel = "Codex Desktop"
        } else if !originatorTrimmed.isEmpty && seed.source == "vscode" {
            resolvedSourceLabel = originatorTrimmed
        } else if seed.source == "vscode" {
            resolvedSourceLabel = "Codex Desktop"
        } else {
            resolvedSourceLabel = "Codex CLI"
        }

        return MonitoredSession(
            id: "codex:\(seed.id)",
            rawSessionId: seed.id,
            agent: .codex,
            title: cleanedTitle,
            projectName: projectName,
            workspacePath: cwd,
            gitBranch: seed.gitBranch,
            modelName: parsed.modelName ?? seed.model,
            sourceLabel: resolvedSourceLabel,
            phase: phase,
            statusSummary: TextSanitizer.truncate(TextSanitizer.stripMarkdown(statusSummary), maxLength: 100),
            compactSummary: TextSanitizer.truncate(compactSummary, maxLength: 42),
            progress: progress,
            recentEvents: parsed.events,
            startedAt: seed.createdAt,
            lastActivityAt: lastActivity,
            sourceFilePath: FileManager.default.fileExists(atPath: seed.rolloutPath) ? seed.rolloutPath : databaseURL.path
        )
    }

    private enum RolloutLifecycle {
        case none
        case started
        case completed
        case aborted
    }

    private struct RolloutTailParsed {
        var lifecycle: RolloutLifecycle = .none
        var events: [AgentEvent] = []
        var totalTokens: Int = 0
        var lastContextTokens: Int = 0
        var modelContextWindow: Int?
        var completedItems: Int = 0
        var activeStepLabel: String?
        var latestSummary: String?
        var latestTimestamp: Date?
        var fileModifiedAt: Date?
        var modelName: String?
        var cwd: String?
        var firstUserText: String?
    }

    private func parseRolloutTail(path: String, fallbackDate: Date) -> RolloutTailParsed {
        if let sig = FileSignature.of(path: path),
           let cached = rolloutCache.getIfUnchanged(path: path, signature: sig) {
            return cached
        }
        guard let tail = FileTailReader.readTailLines(path: path, maxBytes: 131_072) else {
            return RolloutTailParsed()
        }
        var result = RolloutTailParsed()
        result.fileModifiedAt = tail.modifiedAt
        var events: [AgentEvent] = []

        for (idx, line) in tail.lines.enumerated() {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            let type = obj["type"] as? String ?? ""
            let ts = DateParser.parse(obj["timestamp"] as? String) ?? fallbackDate
            result.latestTimestamp = max(result.latestTimestamp ?? ts, ts)
            let payload = obj["payload"] as? [String: Any] ?? [:]

            if type == "turn_context" {
                if let cwd = payload["cwd"] as? String, !cwd.isEmpty {
                    result.cwd = cwd
                }
                if let model = payload["model"] as? String, !model.isEmpty {
                    result.modelName = model
                }
            } else if type == "event_msg" {
                let pType = payload["type"] as? String ?? ""
                switch pType {
                case "task_started":
                    result.lifecycle = .started
                    result.activeStepLabel = "思考与规划中"
                    events.append(AgentEvent(
                        id: "codex-start-\(idx)",
                        timestamp: ts,
                        kind: .status,
                        title: "任务开始",
                        detail: "Codex 开始新一轮执行"
                    ))
                case "task_complete":
                    result.lifecycle = .completed
                    result.activeStepLabel = nil
                    let lastMsg = (payload["last_agent_message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let clean = lastMsg.isEmpty ? "任务已完成" : TextSanitizer.truncate(TextSanitizer.stripMarkdown(lastMsg), maxLength: 140)
                    result.latestSummary = clean
                    events.append(AgentEvent(
                        id: "codex-done-\(idx)",
                        timestamp: ts,
                        kind: .assistant,
                        title: "任务完成",
                        detail: clean
                    ))
                case "turn_aborted":
                    result.lifecycle = .aborted
                    result.activeStepLabel = nil
                    let reason = payload["reason"] as? String ?? "用户中断或异常终止"
                    let clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(reason), maxLength: 140)
                    result.latestSummary = clean
                    events.append(AgentEvent(
                        id: "codex-abort-\(idx)",
                        timestamp: ts,
                        kind: .error,
                        title: "任务中断",
                        detail: clean
                    ))
                case "token_count":
                    if let info = payload["info"] as? [String: Any] {
                        if let usage = info["total_token_usage"] as? [String: Any],
                           let total = usage["total_tokens"] as? Int {
                            result.totalTokens = max(result.totalTokens, total)
                        }
                        if let win = info["model_context_window"] as? Int, win > 0 {
                            result.modelContextWindow = win
                        }
                        if let last = info["last_token_usage"] as? [String: Any] {
                            let lastTotal = (last["total_tokens"] as? Int)
                                ?? ((last["input_tokens"] as? Int ?? 0) + (last["output_tokens"] as? Int ?? 0))
                            if lastTotal > 0 {
                                result.lastContextTokens = lastTotal
                            }
                        }
                    }
                case "item_completed":
                    result.completedItems += 1
                    if let item = payload["item"] as? [String: Any],
                       let event = parseCompletedItem(item, timestamp: ts, fallbackIdx: idx) {
                        events.append(event)
                        if event.kind == .tool {
                            result.activeStepLabel = event.detail
                            result.latestSummary = event.detail
                        } else if event.kind == .assistant {
                            result.latestSummary = event.detail
                        } else if event.kind == .user, result.firstUserText == nil {
                            result.firstUserText = event.detail
                        }
                    }
                default:
                    break
                }
            } else if type == "response_item" {
                let pType = payload["type"] as? String ?? ""
                if pType == "function_call" {
                    let name = payload["name"] as? String ?? "tool"
                    let args = payload["arguments"] as? String ?? ""
                    let detail = summarizeCodexFunctionCall(name: name, argumentsJson: args)
                    result.activeStepLabel = detail
                    events.append(AgentEvent(
                        id: "codex-fc-\(idx)",
                        timestamp: ts,
                        kind: .tool,
                        title: "调用 \(TextSanitizer.friendlyToolName(name))",
                        detail: detail
                    ))
                } else if pType == "message", (payload["role"] as? String) == "user" {
                    if let text = extractCodexMessageText(payload["content"]),
                       !TextSanitizer.isNoiseTitle(text) {
                        let clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(text), maxLength: 140)
                        if !clean.isEmpty {
                            if result.firstUserText == nil { result.firstUserText = clean }
                            events.append(AgentEvent(
                                id: "codex-usr-\(idx)",
                                timestamp: ts,
                                kind: .user,
                                title: "用户输入",
                                detail: clean
                            ))
                        }
                    }
                }
            }
        }

        result.events = Array(events.suffix(15))
        if let sig = FileSignature.of(path: path) {
            rolloutCache.set(result, path: path, signature: sig)
        }
        return result
    }

    private func parseCompletedItem(_ item: [String: Any], timestamp: Date, fallbackIdx: Int) -> AgentEvent? {
        let itemType = item["type"] as? String ?? ""
        let itemId = item["id"] as? String ?? "item-\(fallbackIdx)"

        switch itemType {
        case "CommandExecution":
            let cmd = (item["command"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = cmd.isEmpty ? "执行终端命令" : "$ \(TextSanitizer.truncate(cmd, maxLength: 100))"
            return AgentEvent(id: itemId, timestamp: timestamp, kind: .tool, title: "终端命令", detail: detail)
        case "FileChange":
            return AgentEvent(id: itemId, timestamp: timestamp, kind: .tool, title: "修改文件", detail: "应用代码变更")
        case "McpToolCall":
            let tool = item["tool"] as? String ?? (item["server"] as? String ?? "MCP")
            return AgentEvent(id: itemId, timestamp: timestamp, kind: .tool, title: "MCP 调用", detail: tool)
        case "WebSearch":
            let query = item["query"] as? String ?? "网页搜索"
            return AgentEvent(id: itemId, timestamp: timestamp, kind: .tool, title: "联网搜索", detail: TextSanitizer.truncate(query, maxLength: 100))
        case "Reasoning":
            if let summaryArr = item["summary_text"] as? [String], let first = summaryArr.first {
                let clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(first), maxLength: 120)
                if !clean.isEmpty {
                    return AgentEvent(id: itemId, timestamp: timestamp, kind: .thinking, title: "推理", detail: clean)
                }
            }
            return nil
        case "AgentMessage":
            if let content = item["content"] as? [[String: Any]] {
                let texts = content.compactMap { $0["text"] as? String }.joined(separator: " ")
                let clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(texts), maxLength: 150)
                if !clean.isEmpty {
                    return AgentEvent(id: itemId, timestamp: timestamp, kind: .assistant, title: "Codex 回复", detail: clean)
                }
            }
            return nil
        case "UserMessage":
            if let content = item["content"] as? [[String: Any]] {
                let texts = content.compactMap { $0["text"] as? String }.joined(separator: " ")
                let clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(texts), maxLength: 140)
                if !clean.isEmpty {
                    return AgentEvent(id: itemId, timestamp: timestamp, kind: .user, title: "用户输入", detail: clean)
                }
            }
            return nil
        default:
            return nil
        }
    }

    private func summarizeCodexFunctionCall(name: String, argumentsJson: String) -> String {
        if let data = argumentsJson.data(using: .utf8),
           let args = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let cmd = args["cmd"] as? String ?? args["command"] as? String {
                return "$ \(TextSanitizer.truncate(cmd, maxLength: 90))"
            }
            if let path = args["path"] as? String ?? args["file_path"] as? String {
                return "\(TextSanitizer.friendlyToolName(name)): \(URL(fileURLWithPath: path).lastPathComponent)"
            }
        }
        return "调用 \(TextSanitizer.friendlyToolName(name))"
    }

    private func extractCodexMessageText(_ content: Any?) -> String? {
        guard let arr = content as? [[String: Any]] else { return nil }
        let parts = arr.compactMap { $0["text"] as? String }
        let joined = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }

    private func recentRolloutFiles(within window: TimeInterval, now: Date) -> [URL] {
        guard FileManager.default.fileExists(atPath: sessionsDirectoryURL.path) else { return [] }
        let calendar = Calendar.current
        var candidateURLs: [URL] = []

        for dayOffset in 0...1 {
            guard let date = calendar.date(byAdding: .day, value: -dayOffset, to: now) else { continue }
            let comps = calendar.dateComponents([.year, .month, .day], from: date)
            guard let y = comps.year, let m = comps.month, let d = comps.day else { continue }
            let dayDir = sessionsDirectoryURL
                .appendingPathComponent(String(format: "%04d", y), isDirectory: true)
                .appendingPathComponent(String(format: "%02d", m), isDirectory: true)
                .appendingPathComponent(String(format: "%02d", d), isDirectory: true)
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: dayDir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in files where url.pathExtension == "jsonl" {
                if let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                   now.timeIntervalSince(mtime) <= window {
                    candidateURLs.append(url)
                }
            }
        }
        return candidateURLs
    }

    private func cachedSeedFromRolloutHead(url: URL, now: Date) -> ThreadSeed? {
        if let sig = FileSignature.of(path: url.path),
           let cached = rolloutHeadCache.getIfUnchanged(path: url.path, signature: sig) {
            return cached
        }
        guard let parsed = seedFromRolloutHead(url: url, now: now) else {
            return nil
        }
        if let sig = FileSignature.of(path: url.path) {
            rolloutHeadCache.set(parsed, path: url.path, signature: sig)
        }
        return parsed
    }

    private func seedFromRolloutHead(url: URL, now: Date) -> ThreadSeed? {
        guard let snap = FileTailReader.readHeadAndTail(path: url.path, headBytes: 16_384, tailBytes: 16_384) else {
            return nil
        }
        var id: String = url.deletingPathExtension().lastPathComponent
        var cwd: String = ""
        var source: String = "cli"
        var originator: String?
        var createdAt = snap.modifiedAt ?? now
        var model: String?

        for line in snap.headLines {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let type = obj["type"] as? String ?? ""
            let payload = obj["payload"] as? [String: Any] ?? [:]
            if type == "session_meta" {
                if let sid = payload["id"] as? String, !sid.isEmpty { id = sid }
                if let c = payload["cwd"] as? String { cwd = c }
                if let s = payload["source"] as? String { source = s }
                if let o = payload["originator"] as? String { originator = o }
                if let ts = DateParser.parse(payload["timestamp"] as? String ?? obj["timestamp"] as? String) {
                    createdAt = ts
                }
            } else if type == "turn_context", let m = payload["model"] as? String {
                model = m
            }
        }

        return ThreadSeed(
            id: id,
            rolloutPath: url.path,
            createdAt: createdAt,
            updatedAt: snap.modifiedAt ?? now,
            source: source,
            originator: originator,
            cwd: cwd,
            title: "",
            preview: "",
            tokensUsed: 0,
            gitBranch: nil,
            model: model
        )
    }

    public func sanitizeCodexTitle(_ raw: String, fallback: String) -> String {
        let single = TextSanitizer.truncate(TextSanitizer.stripMarkdown(raw), maxLength: 68)
        if single.isEmpty || TextSanitizer.isNoiseTitle(single) {
            return fallback
        }
        return single
    }

    private func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }
}
