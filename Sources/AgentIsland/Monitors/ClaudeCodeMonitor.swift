import Darwin
import Foundation

public final class ClaudeCodeMonitor {
    public let baseDirectory: URL
    private let sessionCache = ParsedFileCache<MonitoredSession>()
    private var lastProcessCheckAt: Date = .distantPast
    private var cachedLiveClaudeProcess: Bool = false

    public init(baseDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")) {
        self.baseDirectory = baseDirectory
    }

    public var projectsDirectoryURL: URL {
        baseDirectory.appendingPathComponent("projects", isDirectory: true)
    }

    public var dataSourceExists: Bool {
        FileManager.default.fileExists(atPath: projectsDirectoryURL.path)
    }

    public func fetchSessions(
        limit: Int = 20,
        hideCindyInternalBots: Bool = true,
        now: Date = Date()
    ) -> [MonitoredSession] {
        guard let projectDirs = try? FileManager.default.contentsOfDirectory(
            at: projectsDirectoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var candidates: [(url: URL, mtime: Date, projectFolder: String)] = []
        let maxAge: TimeInterval = 7 * 24 * 3600

        for dir in projectDirs {
            let folderName = dir.lastPathComponent
            if hideCindyInternalBots && folderName.contains("Library-Application-Support-Cindy") {
                continue
            }
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for file in files where file.pathExtension == "jsonl" {
                let vals = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                guard vals?.isRegularFile == true, let mtime = vals?.contentModificationDate else { continue }
                if now.timeIntervalSince(mtime) <= maxAge {
                    candidates.append((url: file, mtime: mtime, projectFolder: folderName))
                }
            }
        }

        candidates.sort { $0.mtime > $1.mtime }
        let topCandidates = candidates.prefix(limit)
        if topCandidates.isEmpty { return [] }

        let hasLiveClaudeProcess = checkLiveClaudeProcessCached(now: now)
        return topCandidates.compactMap { item in
            let sig = FileSignature.of(path: item.url.path)
            if let sig, let cached = sessionCache.getIfUnchanged(path: item.url.path, signature: sig) {
                return cached
            }
            guard let parsed = parseSessionFile(
                url: item.url,
                mtime: item.mtime,
                projectFolder: item.projectFolder,
                hasLiveClaudeProcess: hasLiveClaudeProcess,
                now: now
            ) else {
                return nil
            }
            if let sig {
                sessionCache.set(parsed, path: item.url.path, signature: sig)
            }
            return parsed
        }
    }

    private func parseSessionFile(
        url: URL,
        mtime: Date,
        projectFolder: String,
        hasLiveClaudeProcess: Bool,
        now: Date
    ) -> MonitoredSession? {
        guard let snap = FileTailReader.readHeadAndTail(path: url.path, headBytes: 16_384, tailBytes: 131_072) else {
            return nil
        }

        var sessionId = url.deletingPathExtension().lastPathComponent
        var cwd: String?
        var gitBranch: String?
        var modelName: String?
        var aiTitle: String?
        var agentName: String?
        var firstUserPrompt: String?
        var lastPrompt: String?
        var totalCostUSD: Double?
        var linesAdded: Int?
        var linesRemoved: Int?
        var totalDurationMs: Double?
        var startTime: Date?
        var latestActivityAt: Date = mtime
        var completedToolCount = 0
        var latestContextTokens = 0

        enum TailSignal {
            case none
            case activeRequestOrToolUse
            case endTurn
            case error
        }

        var lastSignal: TailSignal = .none
        var activeToolLabel: String?
        var latestSummary: String?
        var events: [AgentEvent] = []

        func inspectMeta(_ obj: [String: Any]) {
            if let sid = obj["sessionId"] as? String, !sid.isEmpty {
                sessionId = sid
            }
            if let c = obj["cwd"] as? String, !c.isEmpty {
                cwd = c
            }
            if let b = obj["gitBranch"] as? String, !b.isEmpty {
                gitBranch = b
            }
            if let t = obj["aiTitle"] as? String, !t.isEmpty {
                aiTitle = t
            }
            if let a = obj["agentName"] as? String, !a.isEmpty {
                agentName = a
            }
            if let lp = obj["lastPrompt"] as? String, !lp.isEmpty, !TextSanitizer.isNoiseTitle(lp) {
                lastPrompt = lp
            }
            if let att = obj["attachment"] as? [String: Any] {
                if let snap = att["snapshot"] as? [String: Any], let wd = snap["workingDirectory"] as? String, !wd.isEmpty {
                    cwd = wd
                }
                if let identity = att["identity"] as? [String: Any], let mName = identity["marketingName"] as? String ?? identity["modelId"] as? String {
                    modelName = mName
                }
            }
        }

        for line in snap.headLines {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            inspectMeta(obj)
            if startTime == nil, let ts = DateParser.parse(obj["timestamp"] as? String) {
                startTime = ts
            }
            if firstUserPrompt == nil, (obj["type"] as? String) == "user",
               let msg = obj["message"] as? [String: Any],
               let txt = extractUserText(msg["content"]),
               !TextSanitizer.isNoiseTitle(txt) {
                firstUserPrompt = txt
            }
        }

        for (idx, line) in snap.tailLines.enumerated() {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            inspectMeta(obj)
            let ts = DateParser.parse(obj["timestamp"] as? String) ?? mtime
            if obj["timestamp"] != nil {
                latestActivityAt = max(latestActivityAt, ts)
            }
            let type = obj["type"] as? String ?? ""

            switch type {
            case "api-request":
                lastSignal = .activeRequestOrToolUse
                if let params = obj["params"] as? [String: Any], let m = params["model"] as? String, !m.isEmpty {
                    modelName = m
                }
                activeToolLabel = "等待模型响应…"

            case "user":
                let msg = obj["message"] as? [String: Any] ?? [:]
                if let userText = extractUserText(msg["content"]) {
                    if userText.contains("[Request interrupted by user]") {
                        lastSignal = .error
                        latestSummary = "用户已中断请求"
                        events.append(AgentEvent(
                            id: "cc-int-\(idx)",
                            timestamp: ts,
                            kind: .error,
                            title: "已中断",
                            detail: "用户中断了当前任务"
                        ))
                    } else if !TextSanitizer.isNoiseTitle(userText) {
                        lastSignal = .activeRequestOrToolUse
                        let clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(userText), maxLength: 140)
                        if firstUserPrompt == nil { firstUserPrompt = clean }
                        activeToolLabel = "处理用户指令…"
                        latestSummary = clean
                        events.append(AgentEvent(
                            id: "cc-usr-\(idx)",
                            timestamp: ts,
                            kind: .user,
                            title: "用户消息",
                            detail: clean
                        ))
                    }
                } else if let toolResultSummary = extractToolResultSummary(msg["content"]) {
                    lastSignal = .activeRequestOrToolUse
                    completedToolCount += 1
                    activeToolLabel = "分析工具输出…"
                    events.append(AgentEvent(
                        id: "cc-tr-\(idx)",
                        timestamp: ts,
                        kind: .tool,
                        title: "工具返回",
                        detail: toolResultSummary
                    ))
                }

            case "assistant":
                let msg = obj["message"] as? [String: Any] ?? [:]
                if let m = msg["model"] as? String, m != "<synthetic>", !m.isEmpty {
                    modelName = m
                }
                if let usage = msg["usage"] as? [String: Any] {
                    let input = usage["input_tokens"] as? Int ?? 0
                    let cacheCreate = usage["cache_creation_input_tokens"] as? Int ?? 0
                    let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
                    let output = usage["output_tokens"] as? Int ?? 0
                    let turnTotal = input + cacheCreate + cacheRead + output
                    if turnTotal > 0 {
                        latestContextTokens = turnTotal
                    }
                }
                let stopReason = msg["stop_reason"] as? String
                let blocks = msg["content"] as? [[String: Any]] ?? []
                var hasToolUse = false

                for (bIdx, block) in blocks.enumerated() {
                    let bType = block["type"] as? String ?? ""
                    if bType == "tool_use" {
                        hasToolUse = true
                        let toolName = block["name"] as? String ?? "Tool"
                        let toolSummary = summarizeClaudeToolUse(name: toolName, input: block["input"] as? [String: Any])
                        activeToolLabel = toolSummary
                        latestSummary = toolSummary
                        events.append(AgentEvent(
                            id: "cc-tu-\(idx)-\(bIdx)",
                            timestamp: ts,
                            kind: .tool,
                            title: TextSanitizer.friendlyToolName(toolName),
                            detail: toolSummary
                        ))
                    } else if bType == "text" {
                        let text = (block["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty {
                            let clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(text), maxLength: 160)
                            latestSummary = clean
                            events.append(AgentEvent(
                                id: "cc-txt-\(idx)-\(bIdx)",
                                timestamp: ts,
                                kind: .assistant,
                                title: "Claude 回复",
                                detail: clean
                            ))
                        }
                    } else if bType == "thinking" {
                        let thinking = (block["thinking"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !thinking.isEmpty {
                            let clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(thinking), maxLength: 120)
                            events.append(AgentEvent(
                                id: "cc-th-\(idx)-\(bIdx)",
                                timestamp: ts,
                                kind: .thinking,
                                title: "思考",
                                detail: clean
                            ))
                        }
                    }
                }

                if stopReason == "refusal" {
                    lastSignal = .error
                } else if stopReason == "tool_use" || hasToolUse {
                    lastSignal = .activeRequestOrToolUse
                } else if stopReason == "end_turn" || stopReason == "stop_sequence" {
                    lastSignal = .endTurn
                    activeToolLabel = nil
                }

            case "system":
                let subtype = obj["subtype"] as? String ?? ""
                if subtype == "api_error" || subtype == "model_refusal_no_fallback" {
                    lastSignal = .error
                    let errObj = obj["error"] as? [String: Any]
                    let msg = errObj?["formatted"] as? String ?? errObj?["message"] as? String ?? "API 调用失败"
                    let clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(msg), maxLength: 140)
                    latestSummary = clean
                    events.append(AgentEvent(
                        id: "cc-err-\(idx)",
                        timestamp: ts,
                        kind: .error,
                        title: "API 错误",
                        detail: clean
                    ))
                } else if subtype == "turn_duration" {
                    lastSignal = .endTurn
                    activeToolLabel = nil
                    if let dMs = obj["durationMs"] as? Double {
                        totalDurationMs = dMs
                    }
                } else if subtype == "away_summary" {
                    if let content = obj["content"] as? String, !content.isEmpty {
                        latestSummary = TextSanitizer.truncate(TextSanitizer.stripMarkdown(content), maxLength: 140)
                    }
                }

            case "cost-state":
                totalCostUSD = obj["totalCostUSD"] as? Double
                linesAdded = obj["totalLinesAdded"] as? Int
                linesRemoved = obj["totalLinesRemoved"] as? Int
                totalDurationMs = obj["totalDuration"] as? Double
                if lastSignal == .none {
                    lastSignal = .endTurn
                }

            default:
                break
            }
        }

        let age = now.timeIntervalSince(mtime)
        let phase: SessionPhase
        switch lastSignal {
        case .activeRequestOrToolUse:
            let runningWindow: TimeInterval = hasLiveClaudeProcess ? 300 : 90
            phase = age <= runningWindow ? .running : .idle
        case .error:
            phase = age <= 4 * 3600 ? .error : .idle
        case .endTurn:
            phase = age <= 24 * 3600 ? .completed : .idle
        case .none:
            phase = age <= 60 ? .running : (age <= 24 * 3600 ? .completed : .idle)
        }

        let rawProject = cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
        let projectName = rawProject.flatMap { ($0.isEmpty || TextSanitizer.isRawUUIDOrRandomFolder($0)) ? nil : $0 }
            ?? decodedProjectFallback(projectFolder)

        let rawTitle = firstNonEmpty(aiTitle, agentName, lastPrompt, firstUserPrompt, projectName, "Claude 会话")
        let title = TextSanitizer.truncate(TextSanitizer.stripMarkdown(rawTitle), maxLength: 68)

        let statusSummary: String
        switch phase {
        case .running:
            statusSummary = activeToolLabel ?? latestSummary ?? "正在执行…"
        case .error:
            statusSummary = latestSummary ?? "任务出错或中断"
        case .completed, .idle:
            statusSummary = latestSummary ?? (lastPrompt.map { TextSanitizer.truncate(TextSanitizer.stripMarkdown($0), maxLength: 100) } ?? "会话已完成")
        }

        let compactSummary: String
        switch phase {
        case .running:
            compactSummary = activeToolLabel ?? "运行中"
        case .error:
            compactSummary = "出错"
        case .completed:
            compactSummary = projectName ?? "已完成"
        case .idle:
            compactSummary = projectName ?? "空闲"
        }

        let claudeContextUsage: ContextUsage? = latestContextTokens > 0
            ? ContextUsage(
                usedTokens: latestContextTokens,
                maxTokens: ContextWindowEstimator.estimate(
                    agent: .claude,
                    modelName: modelName,
                    usedTokens: latestContextTokens
                ),
                isEstimatedMax: true
            )
            : nil

        let started = startTime ?? mtime.addingTimeInterval(-(totalDurationMs ?? 0) / 1000.0)
        let progress = AgentProgress(
            completedSteps: max(completedToolCount, events.filter { $0.kind == .tool }.count),
            activeStepLabel: phase == .running ? (activeToolLabel ?? "执行中") : nil,
            subagentCount: 0,
            tokenCount: latestContextTokens,
            contextUsage: claudeContextUsage,
            costUSD: totalCostUSD,
            linesAdded: linesAdded,
            linesRemoved: linesRemoved
        )

        return MonitoredSession(
            id: "claude:\(sessionId)",
            rawSessionId: sessionId,
            agent: .claude,
            title: title,
            projectName: projectName,
            workspacePath: cwd,
            gitBranch: gitBranch,
            modelName: modelName,
            sourceLabel: "Claude Code",
            phase: phase,
            statusSummary: TextSanitizer.truncate(TextSanitizer.stripMarkdown(statusSummary), maxLength: 100),
            compactSummary: TextSanitizer.truncate(compactSummary, maxLength: 42),
            progress: progress,
            recentEvents: Array(events.suffix(15)),
            startedAt: started,
            lastActivityAt: latestActivityAt,
            sourceFilePath: url.path
        )
    }

    private func extractUserText(_ content: Any?) -> String? {
        if let str = content as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let arr = content as? [[String: Any]] {
            let texts = arr.compactMap { item -> String? in
                guard (item["type"] as? String) == "text" else { return nil }
                return item["text"] as? String
            }
            let joined = texts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private func extractToolResultSummary(_ content: Any?) -> String? {
        guard let arr = content as? [[String: Any]],
              let first = arr.first(where: { ($0["type"] as? String) == "tool_result" }) else {
            return nil
        }
        if let text = first["content"] as? String, !text.isEmpty {
            return TextSanitizer.truncate(TextSanitizer.stripMarkdown(text), maxLength: 110)
        }
        return "工具返回结果"
    }

    private func summarizeClaudeToolUse(name: String, input: [String: Any]?) -> String {
        let friendly = TextSanitizer.friendlyToolName(name)
        guard let input else { return "调用 \(friendly)" }
        if let cmd = input["command"] as? String, !cmd.isEmpty {
            return "$ \(TextSanitizer.truncate(cmd, maxLength: 90))"
        }
        if let path = input["file_path"] as? String ?? input["path"] as? String, !path.isEmpty {
            return "\(friendly): \(URL(fileURLWithPath: path).lastPathComponent)"
        }
        if let pattern = input["pattern"] as? String, !pattern.isEmpty {
            return "\(friendly): \(TextSanitizer.truncate(pattern, maxLength: 60))"
        }
        if let desc = input["description"] as? String, !desc.isEmpty {
            return TextSanitizer.truncate(desc, maxLength: 90)
        }
        return "调用 \(friendly)"
    }

    /// Zero-fork process presence check using libproc, throttled to at most once every 10 seconds.
    private func checkLiveClaudeProcessCached(now: Date) -> Bool {
        if now.timeIntervalSince(lastProcessCheckAt) < 10.0 {
            return cachedLiveClaudeProcess
        }
        lastProcessCheckAt = now
        let countBytes = Darwin.proc_listallpids(nil, 0)
        guard countBytes > 0 else {
            cachedLiveClaudeProcess = false
            return false
        }
        let pidCount = Int(countBytes) / MemoryLayout<pid_t>.size + 16
        var pids = [pid_t](repeating: 0, count: pidCount)
        let actualBytes = pids.withUnsafeMutableBytes { buf in
            Darwin.proc_listallpids(buf.baseAddress, Int32(buf.count))
        }
        let actualCount = max(0, Int(actualBytes) / MemoryLayout<pid_t>.size)
        var nameBuf = [CChar](repeating: 0, count: 256)
        var found = false
        for i in 0..<min(actualCount, pids.count) {
            let pid = pids[i]
            guard pid > 0 else { continue }
            let len = Darwin.proc_name(pid, &nameBuf, UInt32(nameBuf.count))
            if len > 0 {
                let procName = String(cString: nameBuf)
                if procName == "claude" {
                    found = true
                    break
                }
            }
        }
        cachedLiveClaudeProcess = found
        return found
    }

    private func decodedProjectFallback(_ folder: String) -> String? {
        let cleaned = folder.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        guard !cleaned.isEmpty else { return nil }
        let parts = cleaned.split(separator: "-").map(String.init)
        guard let last = parts.last(where: { !$0.isEmpty }),
              !TextSanitizer.isRawUUIDOrRandomFolder(last) else {
            return nil
        }
        return last
    }

    private func firstNonEmpty(_ values: String?...) -> String {
        for value in values {
            if let v = value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !v.isEmpty,
               !TextSanitizer.isNoiseTitle(v) {
                return v
            }
        }
        return ""
    }
}
