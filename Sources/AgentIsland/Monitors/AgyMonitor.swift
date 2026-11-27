import Foundation

public final class AgyMonitor {
    public let baseDirectory: URL
    private let transcriptCache = ParsedFileCache<TranscriptInfo>()
    private let annotationCache = ParsedFileCache<String>()
    private var lastDBFingerprint: SQLiteFileFingerprint?
    private var lastDBRows: [SQLiteRow]?

    public init(baseDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity")) {
        self.baseDirectory = baseDirectory
    }

    public var databaseURL: URL {
        baseDirectory.appendingPathComponent("conversation_summaries.db")
    }

    public var databaseExists: Bool {
        FileManager.default.fileExists(atPath: databaseURL.path)
    }

    /// Returns nil when SQLite is temporarily locked/unreadable (e.g. during WAL checkpoint)
    /// so the store can retain the previous snapshot instead of dropping sessions.
    public func fetchSessions(limit: Int = 20, now: Date = Date()) -> [MonitoredSession]? {
        guard databaseExists else {
            lastDBFingerprint = nil
            lastDBRows = nil
            return []
        }

        let currentFingerprint = SQLiteFileFingerprint(databasePath: databaseURL.path)
        let rows: [SQLiteRow]
        if let lastDBFingerprint, lastDBFingerprint == currentFingerprint, let cachedRows = lastDBRows {
            rows = cachedRows
        } else {
            guard let db = SQLiteReadOnlyDatabase(path: databaseURL.path) else {
                return nil
            }

            let sql = """
            SELECT conversation_id, title, preview, step_count, last_modified_time,
                   workspace_uris, status, not_fully_idle, killed,
                   last_user_input_time, parent_conversation_id
            FROM conversation_summaries
            ORDER BY last_modified_time DESC
            LIMIT 80
            """
            guard let queried = db.tryQuery(sql) else {
                return nil
            }
            lastDBFingerprint = currentFingerprint
            lastDBRows = queried
            rows = queried
        }
        guard !rows.isEmpty else { return [] }

        var runningSubagentsByParent: [String: Int] = [:]
        var topLevelRows: [SQLiteRow] = []

        for row in rows {
            let parentId = (row.string("parent_conversation_id") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if parentId.isEmpty {
                topLevelRows.append(row)
            } else {
                let status = row.string("status") ?? ""
                if status == "CASCADE_RUN_STATUS_RUNNING" {
                    runningSubagentsByParent[parentId, default: 0] += 1
                }
            }
        }

        var sessions: [MonitoredSession] = []
        for row in topLevelRows.prefix(limit) {
            guard let conversationId = row.string("conversation_id"), !conversationId.isEmpty else {
                continue
            }
            let rawTitle = (row.string("title") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawPreview = (row.string("preview") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let stepCount = row.int("step_count") ?? 0
            let lastModified = DateParser.parse(row.string("last_modified_time")) ?? now
            let lastUserInput = DateParser.parse(row.string("last_user_input_time")) ?? lastModified
            let workspaceURIsRaw = row.string("workspace_uris") ?? ""
            let status = row.string("status") ?? ""
            let killed = (row.int("killed") ?? 0) != 0

            let workspacePath = decodeFirstWorkspacePath(workspaceURIsRaw)
            let projectName = workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 }

            let annotationTitle = readAnnotationTitle(conversationId: conversationId)
            let rawResolvedTitle = firstNonEmpty(annotationTitle, rawTitle, rawPreview, projectName, "Antigravity 会话")
            let title = TextSanitizer.truncate(TextSanitizer.stripMarkdown(rawResolvedTitle), maxLength: 68)

            let transcriptPath = baseDirectory
                .appendingPathComponent("brain", isDirectory: true)
                .appendingPathComponent(conversationId, isDirectory: true)
                .appendingPathComponent(".system_generated/logs/transcript.jsonl")
                .path
            let transcriptInfo = parseTranscriptTail(path: transcriptPath, fallbackDate: lastModified)

            let subagentCount = runningSubagentsByParent[conversationId] ?? 0
            let isRunning = status == "CASCADE_RUN_STATUS_RUNNING" || subagentCount > 0
            let phase: SessionPhase
            if isRunning {
                phase = .running
            } else if killed || transcriptInfo.latestIsError {
                phase = now.timeIntervalSince(lastModified) <= 4 * 3600 ? .error : .idle
            } else if now.timeIntervalSince(lastModified) <= 24 * 3600 {
                phase = .completed
            } else {
                phase = .idle
            }

            let statusSummary: String
            if isRunning {
                if let active = transcriptInfo.activeStepLabel, !active.isEmpty {
                    statusSummary = active
                } else if subagentCount > 0 {
                    statusSummary = "运行中 · \(subagentCount) 个子任务"
                } else {
                    statusSummary = "运行中 · \(stepCount) 步"
                }
            } else if phase == .error {
                statusSummary = transcriptInfo.latestEventSummary ?? "任务异常或被终止"
            } else {
                let fallbackDone = rawPreview.isEmpty ? "已完成 \(stepCount) 步" : TextSanitizer.stripMarkdown(rawPreview)
                statusSummary = transcriptInfo.latestEventSummary ?? fallbackDone
            }

            let compactSummary: String
            if isRunning {
                compactSummary = transcriptInfo.activeStepLabel ?? "第 \(stepCount) 步"
            } else if phase == .error {
                compactSummary = "出错"
            } else {
                compactSummary = projectName ?? "已完成"
            }

            let agyContextUsage: ContextUsage? = transcriptInfo.latestContextTokens > 0
                ? ContextUsage(
                    usedTokens: transcriptInfo.latestContextTokens,
                    maxTokens: ContextWindowEstimator.estimate(
                        agent: .agy,
                        modelName: transcriptInfo.modelName,
                        usedTokens: transcriptInfo.latestContextTokens
                    ),
                    isEstimatedMax: true
                )
                : nil

            let progress = AgentProgress(
                completedSteps: stepCount,
                activeStepLabel: isRunning ? (transcriptInfo.activeStepLabel ?? "处理中") : nil,
                subagentCount: subagentCount,
                tokenCount: transcriptInfo.latestContextTokens > 0 ? transcriptInfo.latestContextTokens : transcriptInfo.tokenCount,
                contextUsage: agyContextUsage
            )

            sessions.append(
                MonitoredSession(
                    id: "agy:\(conversationId)",
                    rawSessionId: conversationId,
                    agent: .agy,
                    title: title,
                    projectName: projectName,
                    workspacePath: workspacePath,
                    gitBranch: nil,
                    modelName: transcriptInfo.modelName,
                    sourceLabel: "Antigravity",
                    phase: phase,
                    statusSummary: TextSanitizer.truncate(statusSummary, maxLength: 100),
                    compactSummary: TextSanitizer.truncate(compactSummary, maxLength: 42),
                    progress: progress,
                    recentEvents: transcriptInfo.events,
                    startedAt: lastUserInput,
                    lastActivityAt: lastModified,
                    sourceFilePath: FileManager.default.fileExists(atPath: transcriptPath) ? transcriptPath : databaseURL.path
                )
            )
        }

        return sessions
    }

    private func decodeFirstWorkspacePath(_ rawJson: String) -> String? {
        guard let data = rawJson.data(using: .utf8),
              let uris = try? JSONSerialization.jsonObject(with: data) as? [String],
              let first = uris.first, !first.isEmpty else {
            return nil
        }
        if let url = URL(string: first), url.isFileURL {
            return url.path
        }
        if first.hasPrefix("file://") {
            let trimmed = String(first.dropFirst("file://".count))
            return trimmed.removingPercentEncoding ?? trimmed
        }
        return first
    }

    private func readAnnotationTitle(conversationId: String) -> String? {
        let url = baseDirectory
            .appendingPathComponent("annotations", isDirectory: true)
            .appendingPathComponent("\(conversationId).pbtxt")
        let sig = FileSignature.of(path: url.path)
        if let sig, let cached = annotationCache.getIfUnchanged(path: url.path, signature: sig) {
            return cached.isEmpty ? nil : cached
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let resolved: String
        if let range = text.range(of: #"title:"([^"]+)""#, options: .regularExpression) {
            let match = String(text[range])
            resolved = match
                .replacingOccurrences(of: "title:\"", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            resolved = ""
        }
        if let sig {
            annotationCache.set(resolved, path: url.path, signature: sig)
        }
        return resolved.isEmpty ? nil : resolved
    }

    private struct TranscriptInfo {
        var events: [AgentEvent] = []
        var modelName: String?
        var tokenCount: Int = 0
        var latestContextTokens: Int = 0
        var activeStepLabel: String?
        var latestEventSummary: String?
        var latestIsError: Bool = false
    }

    private func parseTranscriptTail(path: String, fallbackDate: Date) -> TranscriptInfo {
        if let sig = FileSignature.of(path: path),
           let cached = transcriptCache.getIfUnchanged(path: path, signature: sig) {
            return cached
        }
        guard let tail = FileTailReader.readTailLines(path: path, maxBytes: 65_536) else {
            return TranscriptInfo()
        }
        var info = TranscriptInfo()
        var parsedEvents: [AgentEvent] = []

        for (idx, line) in tail.lines.enumerated() {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            let stepIndex = obj["step_index"] as? Int ?? idx
            let source = obj["source"] as? String ?? ""
            let type = obj["type"] as? String ?? ""
            let status = obj["status"] as? String ?? ""
            let createdAt = DateParser.parse(obj["created_at"] as? String) ?? fallbackDate

            if let model = obj["model"] as? String, !model.isEmpty {
                info.modelName = model
            }
            let inputTokens = obj["input_tokens"] as? Int ?? 0
            let outputTokens = obj["output_tokens"] as? Int ?? 0
            let cacheTokens = obj["cache_read_tokens"] as? Int ?? 0
            let turnTotal = inputTokens + outputTokens + cacheTokens
            if turnTotal > 0 {
                info.latestContextTokens = turnTotal
                info.tokenCount = max(info.tokenCount, turnTotal)
            }

            if source == "USER_EXPLICIT" || type == "USER_INPUT" {
                let content = (obj["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !content.isEmpty {
                    let clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(content), maxLength: 140)
                    parsedEvents.append(AgentEvent(
                        id: "agy-\(stepIndex)-user",
                        timestamp: createdAt,
                        kind: .user,
                        title: "用户指令",
                        detail: clean
                    ))
                    info.latestIsError = false
                }
            } else if type == "PLANNER_RESPONSE" {
                // Antigravity stores final/streamed model text in `content` (or legacy `response`)
                let rawResponse = (obj["content"] as? String ?? obj["response"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let thinking = (obj["thinking"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let toolCalls = obj["tool_calls"] as? [[String: Any]] ?? []

                if !rawResponse.isEmpty {
                    let clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(rawResponse), maxLength: 160)
                    parsedEvents.append(AgentEvent(
                        id: "agy-\(stepIndex)-resp",
                        timestamp: createdAt,
                        kind: .assistant,
                        title: "模型回复",
                        detail: clean
                    ))
                    info.latestEventSummary = clean
                    info.activeStepLabel = nil
                } else if !toolCalls.isEmpty {
                    let names = toolCalls.compactMap { $0["name"] as? String }.map { TextSanitizer.friendlyToolName($0) }
                    let label = names.isEmpty ? "调用工具" : names.joined(separator: "、")
                    parsedEvents.append(AgentEvent(
                        id: "agy-\(stepIndex)-tc",
                        timestamp: createdAt,
                        kind: .tool,
                        title: "发起工具调用",
                        detail: label
                    ))
                    info.activeStepLabel = label
                    info.latestEventSummary = label
                } else if !thinking.isEmpty {
                    let clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(thinking), maxLength: 140)
                    parsedEvents.append(AgentEvent(
                        id: "agy-\(stepIndex)-think",
                        timestamp: createdAt,
                        kind: .thinking,
                        title: "推理思考",
                        detail: clean
                    ))
                    info.activeStepLabel = "思考中: \(TextSanitizer.truncate(clean, maxLength: 42))"
                }
                info.latestIsError = (status == "ERROR")
            } else if type == "ERROR_MESSAGE" || status == "ERROR" {
                let rawContent = (obj["content"] as? String ?? "步骤执行失败")
                let clean = TextSanitizer.cleanAgyToolOutput(rawContent)
                parsedEvents.append(AgentEvent(
                    id: "agy-\(stepIndex)-err",
                    timestamp: createdAt,
                    kind: .error,
                    title: "执行错误",
                    detail: clean
                ))
                info.latestEventSummary = clean
                info.latestIsError = true
            } else if source == "MODEL" && type == "GENERIC" {
                let content = (obj["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let toolCall = obj["tool_call"] as? [String: Any]
                let toolName = toolCall?["name"] as? String
                let summary: String
                if let toolName, !toolName.isEmpty {
                    summary = TextSanitizer.friendlyToolName(toolName)
                } else if !content.isEmpty {
                    summary = TextSanitizer.cleanAgyToolOutput(content)
                } else {
                    summary = status == "RUNNING" ? "执行工具步骤" : "工具步骤完成"
                }
                parsedEvents.append(AgentEvent(
                    id: "agy-\(stepIndex)-tool",
                    timestamp: createdAt,
                    kind: .tool,
                    title: toolName.map { TextSanitizer.friendlyToolName($0) } ?? (status == "RUNNING" ? "工具执行中" : "工具结果"),
                    detail: summary
                ))
                if status == "RUNNING" {
                    info.activeStepLabel = summary
                } else if info.latestEventSummary == nil {
                    info.latestEventSummary = summary
                }
                info.latestIsError = false
            }
        }

        info.events = Array(parsedEvents.suffix(15))
        if let sig = FileSignature.of(path: path) {
            transcriptCache.set(info, path: path, signature: sig)
        }
        return info
    }

    private func firstNonEmpty(_ values: String?...) -> String {
        for value in values {
            if let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                return v
            }
        }
        return ""
    }
}
