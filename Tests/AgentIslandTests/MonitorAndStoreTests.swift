import XCTest
import SQLite3
@testable import AgentIsland

final class MonitorAndStoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentIslandTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testTextSanitizerStripsMarkdownAndAgyHeaders() {
        let md = "**已完成**增量校验，见 [godot-data-corpus](file:///tmp/godot) 与 `state_5.sqlite`"
        XCTAssertEqual(TextSanitizer.stripMarkdown(md), "已完成增量校验，见 godot-data-corpus 与 state_5.sqlite")

        let agyRaw = """
        Created At: 2026-11-26T18:00:58+08:00
        Completed At: 2026-11-26T18:01:03+08:00
        Command exited with code 0
        Command output:
        5/5 tests passed
        """
        let cleaned = TextSanitizer.cleanAgyToolOutput(agyRaw)
        XCTAssertFalse(cleaned.contains("Created At:"))
        XCTAssertTrue(cleaned.contains("命令成功"))

        XCTAssertTrue(TextSanitizer.isNoiseTitle("Current time when this message was sent"))
        XCTAssertTrue(TextSanitizer.isNoiseTitle("new-chat-4"))
        XCTAssertTrue(TextSanitizer.isNoiseTitle("2ffb5f8c-1e86-4a19-a146-be1234567890"))
        XCTAssertFalse(TextSanitizer.isNoiseTitle("修复灵动岛状态同步"))
    }

    func testAgyMonitorParsesPlannerContentAndToolCallsCleanly() throws {
        let agyDir = tempDir.appendingPathComponent("agy", isDirectory: true)
        let convId = "conv-123"
        let subId = "sub-456"
        let logDir = agyDir.appendingPathComponent("brain/\(convId)/.system_generated/logs", isDirectory: true)
        let annDir = agyDir.appendingPathComponent("annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: annDir, withIntermediateDirectories: true)

        try #"title:"自定义标题""#.write(
            to: annDir.appendingPathComponent("\(convId).pbtxt"),
            atomically: true,
            encoding: .utf8
        )

        let transcript = """
        {"step_index":1,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-11-26T09:00:00Z","content":"Build status hub"}
        {"step_index":2,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-26T09:00:05Z","model":"gemini-4-neon-high","input_tokens":1200,"cache_read_tokens":248500,"output_tokens":300,"tool_calls":[{"name":"run_command"}]}
        {"step_index":3,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-11-26T09:00:10Z","content":"Created At: 2026-11-26T17:00:00+08:00\\nCompleted At: 2026-11-26T17:00:05+08:00\\nCommand exited with code 0"}
        {"step_index":4,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-26T09:00:12Z","model":"gemini-4-neon-high","content":"已完成**核心逻辑**，见 [README](file:///tmp/README.md)"}
        """
        try transcript.write(
            to: logDir.appendingPathComponent("transcript.jsonl"),
            atomically: true,
            encoding: .utf8
        )

        let dbPath = agyDir.appendingPathComponent("conversation_summaries.db").path
        try createSQLiteDB(at: dbPath, statements: [
            """
            CREATE TABLE conversation_summaries (
                conversation_id TEXT PRIMARY KEY,
                title TEXT,
                preview TEXT,
                step_count INTEGER,
                last_modified_time TEXT,
                workspace_uris TEXT,
                status TEXT,
                not_fully_idle INTEGER,
                killed INTEGER,
                last_user_input_time TEXT,
                parent_conversation_id TEXT
            );
            """,
            """
            INSERT INTO conversation_summaries VALUES (
                '\(convId)', '', 'Preview text', 14, '2026-11-26 09:00:12+00:00',
                '["file:///Users/demo/Projects/AgentIsland"]', 'CASCADE_RUN_STATUS_IDLE', 1, 0,
                '2026-11-26 09:00:00+00:00', ''
            );
            """,
            """
            INSERT INTO conversation_summaries VALUES (
                '\(subId)', '', '', 5, '2026-11-26 09:00:11+00:00',
                '["file:///Users/demo/Projects/AgentIsland"]', 'CASCADE_RUN_STATUS_RUNNING', 1, 0,
                '2026-11-26 09:00:02+00:00', '\(convId)'
            );
            """,
        ])

        let monitor = AgyMonitor(baseDirectory: agyDir)
        let now = DateParser.parse("2026-11-26T09:00:20Z")!
        let sessions = try XCTUnwrap(monitor.fetchSessions(limit: 10, now: now))

        XCTAssertEqual(sessions.count, 1)
        let s = try XCTUnwrap(sessions.first)
        XCTAssertEqual(s.id, "agy:\(convId)")
        XCTAssertEqual(s.title, "自定义标题")
        XCTAssertEqual(s.phase, .running) // due to running subagent
        XCTAssertEqual(s.progress.subagentCount, 1)
        XCTAssertEqual(s.progress.contextUsage?.usedTokens, 250_000)
        XCTAssertEqual(s.progress.contextUsage?.maxTokens, 1_000_000)
        XCTAssertEqual(s.progress.contextUsage?.percent, 25)
        XCTAssertEqual(s.progress.contextUsage?.isEstimatedMax, true)
        XCTAssertEqual(s.recentEvents.count, 4)
        XCTAssertFalse(s.recentEvents.contains { $0.detail.contains("Created At:") })
        XCTAssertTrue(s.recentEvents.last?.detail.contains("已完成核心逻辑，见 README") == true)
    }

    func testCodexMonitorParsesRunningCompletedAndDropsStaleErrors() throws {
        let codexDir = tempDir.appendingPathComponent("codex", isDirectory: true)
        let sessionDir = codexDir.appendingPathComponent("sessions/2026/11/26", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)

        let runningRollout = sessionDir.appendingPathComponent("rollout-running.jsonl")
        let runningLines = """
        {"timestamp":"2026-11-26T09:00:00Z","type":"turn_context","payload":{"cwd":"/tmp/demo-app","model":"gpt-6.2-sol"}}
        {"timestamp":"2026-11-26T09:00:01Z","type":"event_msg","payload":{"type":"task_started"}}
        {"timestamp":"2026-11-26T09:00:05Z","type":"event_msg","payload":{"type":"item_completed","item":{"type":"CommandExecution","id":"c1","command":"swift test"}}}
        """
        try runningLines.write(to: runningRollout, atomically: true, encoding: .utf8)

        let completedRollout = sessionDir.appendingPathComponent("rollout-done.jsonl")
        let doneLines = """
        {"timestamp":"2026-11-26T08:50:00Z","type":"event_msg","payload":{"type":"task_started"}}
        {"timestamp":"2026-11-26T08:55:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":569165},"last_token_usage":{"input_tokens":36000,"output_tokens":1217,"total_tokens":37217},"model_context_window":875900}}}
        {"timestamp":"2026-11-26T08:55:01Z","type":"event_msg","payload":{"type":"task_complete","last_agent_message":"**全部构建已完成**"}}
        """
        try doneLines.write(to: completedRollout, atomically: true, encoding: .utf8)

        let staleAbortRollout = sessionDir.appendingPathComponent("rollout-stale-err.jsonl")
        let staleErrLines = """
        {"timestamp":"2026-11-20T01:00:00Z","type":"event_msg","payload":{"type":"turn_aborted","reason":"interrupted"}}
        """
        try staleErrLines.write(to: staleAbortRollout, atomically: true, encoding: .utf8)

        let dbPath = codexDir.appendingPathComponent("state_5.sqlite").path
        try createSQLiteDB(at: dbPath, statements: [
            """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY,
                rollout_path TEXT,
                created_at INTEGER,
                updated_at INTEGER,
                updated_at_ms INTEGER,
                source TEXT,
                originator TEXT,
                cwd TEXT,
                title TEXT,
                preview TEXT,
                tokens_used INTEGER,
                archived INTEGER,
                git_branch TEXT,
                model TEXT,
                name TEXT
            );
            """,
            """
            INSERT INTO threads VALUES (
                'th-1', '\(runningRollout.path)', 1795683600, 1795683605, 1795683605000,
                'cli', 'codex_cli_rs', '/tmp/demo-app', '**Fix build** | detail', '', 1000, 0, 'main', 'gpt-6.2-sol', ''
            );
            """,
            """
            INSERT INTO threads VALUES (
                'th-2', '\(completedRollout.path)', 1795683000, 1795683301, 1795683301000,
                'vscode', 'Codex Desktop', '/tmp/demo-app', '完成调研', '', 42000, 0, 'main', 'gpt-6.2-sol', '自定义名称'
            );
            """,
            """
            INSERT INTO threads VALUES (
                'th-3', '\(staleAbortRollout.path)', 1795136400, 1795136400, 1795136400000,
                'cli', 'codex_cli_rs', '/tmp/demo-app', 'Old interrupted task', '', 0, 0, 'main', 'gpt-6.2-sol', ''
            );
            """,
        ])

        let now = DateParser.parse("2026-11-26T09:05:00Z")!
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: runningRollout.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-600)], ofItemAtPath: completedRollout.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-6 * 86400)], ofItemAtPath: staleAbortRollout.path)

        let monitor = CodexMonitor(baseDirectory: codexDir)
        let sessions = try XCTUnwrap(monitor.fetchSessions(limit: 10, now: now))
        XCTAssertEqual(sessions.count, 3)

        let running = try XCTUnwrap(sessions.first { $0.rawSessionId == "th-1" })
        XCTAssertEqual(running.phase, .running)
        XCTAssertEqual(running.title, "Fix build detail")
        XCTAssertEqual(running.sourceLabel, "Codex CLI")

        let done = try XCTUnwrap(sessions.first { $0.rawSessionId == "th-2" })
        XCTAssertEqual(done.phase, .completed)
        XCTAssertEqual(done.statusSummary, "全部构建已完成")
        XCTAssertEqual(done.sourceLabel, "Codex Desktop")
        XCTAssertEqual(done.progress.contextUsage?.usedTokens, 37217)
        XCTAssertEqual(done.progress.contextUsage?.maxTokens, 875_900)
        XCTAssertEqual(done.progress.contextUsage?.isEstimatedMax, false)

        // > 4h error must downgrade to .idle
        let stale = try XCTUnwrap(sessions.first { $0.rawSessionId == "th-3" })
        XCTAssertEqual(stale.phase, .idle)
    }

    func testHostAppNavigatorDeepLinkAndResumeCommands() {
        let deepLink = HostAppNavigator.codexDeepLinkURL(sessionId: "01a2172e-ef10-7263-8d23-70c89422a72f")
        XCTAssertEqual(deepLink?.absoluteString, "codex://threads/01a2172e-ef10-7263-8d23-70c89422a72f")
        XCTAssertNil(HostAppNavigator.codexDeepLinkURL(sessionId: "   "))

        XCTAssertEqual(
            HostAppNavigator.shellQuoted("/Users/demo/工作/my'app"),
            "'/Users/demo/工作/my'\\''app'"
        )

        let claudeSession = MonitoredSession(
            id: "claude:abc-123",
            rawSessionId: "abc-123",
            agent: .claude,
            title: "Claude Session",
            projectName: "demo",
            workspacePath: "/Users/demo/工作/my repo",
            gitBranch: nil,
            modelName: nil,
            sourceLabel: "Claude Code",
            phase: .completed,
            statusSummary: "done",
            compactSummary: "done",
            progress: AgentProgress(),
            recentEvents: [],
            startedAt: Date(),
            lastActivityAt: Date(),
            sourceFilePath: nil
        )
        let claudeCmd = HostAppNavigator.resumeCommand(for: claudeSession)
        XCTAssertEqual(claudeCmd?.contains("cd '/Users/demo/工作/my repo' && claude --resume 'abc-123'"), true)

        let codexSession = MonitoredSession(
            id: "codex:th-99",
            rawSessionId: "th-99",
            agent: .codex,
            title: "Codex Session",
            projectName: "demo",
            workspacePath: "/Users/demo/repo",
            gitBranch: nil,
            modelName: nil,
            sourceLabel: "Codex CLI",
            phase: .running,
            statusSummary: "running",
            compactSummary: "running",
            progress: AgentProgress(),
            recentEvents: [],
            startedAt: Date(),
            lastActivityAt: Date(),
            sourceFilePath: nil
        )
        let codexCmd = HostAppNavigator.resumeCommand(for: codexSession)
        XCTAssertEqual(codexCmd?.contains("cd '/Users/demo/repo' && codex resume 'th-99'"), true)

        let agySession = MonitoredSession(
            id: "agy:conv-1",
            rawSessionId: "conv-1",
            agent: .agy,
            title: "Agy Session",
            projectName: "demo",
            workspacePath: "/Users/demo/repo",
            gitBranch: nil,
            modelName: nil,
            sourceLabel: "Antigravity",
            phase: .running,
            statusSummary: "running",
            compactSummary: "running",
            progress: AgentProgress(),
            recentEvents: [],
            startedAt: Date(),
            lastActivityAt: Date(),
            sourceFilePath: nil
        )
        XCTAssertNil(HostAppNavigator.resumeCommand(for: agySession))
    }

    func testClaudeCodeMonitorEnforcesFourHourErrorTTLAndFiltersCindyBots() throws {
        let claudeDir = tempDir.appendingPathComponent("claude", isDirectory: true)
        let normalProj = claudeDir.appendingPathComponent("projects/-Users-demo-my-repo", isDirectory: true)
        let botProj = claudeDir.appendingPathComponent("projects/-Users-demo-Library-Application-Support-Cindy-bots", isDirectory: true)
        try FileManager.default.createDirectory(at: normalProj, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: botProj, withIntermediateDirectories: true)

        let normalFile = normalProj.appendingPathComponent("sess-1.jsonl")
        let normalLines = """
        {"type":"user","sessionId":"sess-1","cwd":"/Users/demo/my-repo","gitBranch":"feat/island","timestamp":"2026-11-26T09:00:00Z","message":{"role":"user","content":"Implement unit tests"}}
        {"type":"ai-title","aiTitle":"Unit test implementation","sessionId":"sess-1"}
        {"type":"assistant","timestamp":"2026-11-26T09:00:05Z","message":{"model":"claude-opus-4","stop_reason":"tool_use","usage":{"input_tokens":12000,"cache_creation_input_tokens":8000,"cache_read_input_tokens":30000,"output_tokens":500},"content":[{"type":"tool_use","name":"Bash","input":{"command":"swift test"}}]}}
        """
        try normalLines.write(to: normalFile, atomically: true, encoding: .utf8)

        let errFile = normalProj.appendingPathComponent("sess-err.jsonl")
        let errLines = """
        {"type":"user","sessionId":"sess-err","cwd":"/Users/demo/my-repo","timestamp":"2026-11-26T08:00:00Z","message":{"role":"user","content":"Run build"}}
        {"type":"system","subtype":"api_error","timestamp":"2026-11-26T08:00:05Z","error":{"formatted":"502 Upstream error"}}
        """
        try errLines.write(to: errFile, atomically: true, encoding: .utf8)

        // Backdate sess-err by 10 hours -> must become .idle instead of .error
        let oldDate = Date().addingTimeInterval(-10 * 3600)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: errFile.path)

        let botFile = botProj.appendingPathComponent("bot-1.jsonl")
        try #"{"type":"user","sessionId":"bot-1","message":{"role":"user","content":"Internal bot"}}"#.write(
            to: botFile,
            atomically: true,
            encoding: .utf8
        )

        let monitor = ClaudeCodeMonitor(baseDirectory: claudeDir)
        let filtered = monitor.fetchSessions(limit: 10, hideCindyInternalBots: true, now: Date())
        XCTAssertEqual(filtered.count, 2)

        let s1 = try XCTUnwrap(filtered.first { $0.rawSessionId == "sess-1" })
        XCTAssertEqual(s1.phase, .running)
        XCTAssertEqual(s1.title, "Unit test implementation")
        XCTAssertEqual(s1.progress.contextUsage?.usedTokens, 50_500)
        XCTAssertEqual(s1.progress.contextUsage?.maxTokens, 200_000)
        XCTAssertEqual(s1.progress.contextUsage?.isEstimatedMax, true)

        let sErr = try XCTUnwrap(filtered.first { $0.rawSessionId == "sess-err" })
        XCTAssertEqual(sErr.phase, .idle)

        let unfiltered = monitor.fetchSessions(limit: 10, hideCindyInternalBots: false, now: Date())
        XCTAssertEqual(unfiltered.count, 3)
    }

    func testContextUsageFormattingAndCompactionReflectsLatestTurn() throws {
        XCTAssertEqual(ContextUsage.formattedTokens(950), "950")
        XCTAssertEqual(ContextUsage.formattedTokens(37_217), "37.2k")
        XCTAssertEqual(ContextUsage.formattedTokens(285_000), "285k")
        XCTAssertEqual(ContextUsage.formattedTokens(1_000_000), "1M")
        XCTAssertEqual(ContextUsage.formattedTokens(1_250_000), "1.25M")

        let exact = ContextUsage(usedTokens: 285_000, maxTokens: 1_000_000, isEstimatedMax: false)
        XCTAssertEqual(exact.detailText, "285k / 1M (28%)")
        let est = ContextUsage(usedTokens: 50_000, maxTokens: 200_000, isEstimatedMax: true)
        XCTAssertEqual(est.detailText, "50k / ~200k (25%)")

        XCTAssertEqual(
            ContextWindowEstimator.estimate(agent: .claude, modelName: "group/auto-claude-opus-5-5", usedTokens: 312_472),
            1_000_000
        )
        XCTAssertEqual(
            ContextWindowEstimator.estimate(agent: .claude, modelName: "claude-opus-4", usedTokens: 50_000),
            200_000
        )

        // Verify AgyMonitor reflects compacted context decrease instead of max()
        let agyDir = tempDir.appendingPathComponent("agy-compact", isDirectory: true)
        let convId = "conv-compact"
        let logDir = agyDir.appendingPathComponent("brain/\(convId)/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        let transcript = """
        {"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-26T09:00:00Z","model":"gemini-4-neon-high","input_tokens":400000,"cache_read_tokens":0,"output_tokens":1000}
        {"step_index":2,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-26T09:05:00Z","model":"gemini-4-neon-high","input_tokens":20000,"cache_read_tokens":59000,"output_tokens":1000}
        """
        try transcript.write(to: logDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        let dbPath = agyDir.appendingPathComponent("conversation_summaries.db").path
        try createSQLiteDB(at: dbPath, statements: [
            """
            CREATE TABLE conversation_summaries (
                conversation_id TEXT PRIMARY KEY,
                title TEXT,
                preview TEXT,
                step_count INTEGER,
                last_modified_time TEXT,
                workspace_uris TEXT,
                status TEXT,
                not_fully_idle INTEGER,
                killed INTEGER,
                last_user_input_time TEXT,
                parent_conversation_id TEXT
            );
            """,
            """
            INSERT INTO conversation_summaries VALUES (
                '\(convId)', 'Compact test', '', 2, '2026-11-26 09:05:00+00:00',
                '["file:///Users/demo/Projects/AgentIsland"]', 'CASCADE_RUN_STATUS_IDLE', 0, 0,
                '2026-11-26 09:00:00+00:00', ''
            );
            """,
        ])
        let monitor = AgyMonitor(baseDirectory: agyDir)
        let now = DateParser.parse("2026-11-26T09:05:10Z")!
        let sessions = try XCTUnwrap(monitor.fetchSessions(limit: 10, now: now))
        let compacted = try XCTUnwrap(sessions.first)
        XCTAssertEqual(compacted.progress.contextUsage?.usedTokens, 80_000)
        XCTAssertEqual(compacted.progress.contextUsage?.percent, 8)
    }

    @MainActor
    func testAgentHubStoreLifecycleAutoHidesViewedAndPreservesOnNilScan() {
        let suiteName = "AgentIslandStoreTest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let settings = AppSettings(defaults: defaults)
        let store = AgentHubStore(settings: settings)

        var transitions: [AgentTransitionEvent] = []
        store.onSessionTransition = { transitions.append($0) }

        let now = Date()
        let agyRunning = MonitoredSession(
            id: "agy:1",
            rawSessionId: "1",
            agent: .agy,
            title: "Task 1",
            phase: .running,
            statusSummary: "Running",
            compactSummary: "Running",
            startedAt: now,
            lastActivityAt: now
        )
        let oldCompleted = MonitoredSession(
            id: "codex:old",
            rawSessionId: "old",
            agent: .codex,
            title: "Old Completed",
            phase: .completed,
            statusSummary: "Done",
            compactSummary: "Done",
            startedAt: now.addingTimeInterval(-7200),
            lastActivityAt: now.addingTimeInterval(-3600) // 1 hour ago (> 30m seed cutoff)
        )

        // 1. Initial seed: old completed (>30m) is NOT shown in island; running IS shown; no alert fired
        store.mergeMonitorResults(agyResult: [agyRunning], codexResult: [oldCompleted], claudeResult: [], now: now)
        XCTAssertTrue(transitions.isEmpty)
        XCTAssertEqual(store.visibleSessions.map(\.id), ["agy:1"])
        XCTAssertEqual(store.recentHistorySessions.count, 2)

        // 2. Transient nil scan (WAL checkpoint) for agy preserves agy:1
        store.mergeMonitorResults(agyResult: nil, codexResult: [oldCompleted], claudeResult: [], now: now.addingTimeInterval(2))
        XCTAssertEqual(store.visibleSessions.map(\.id), ["agy:1"])

        // 3. Transition agy:1 running -> completed: marks unread, fires transition, stays visible
        var agyDone = agyRunning
        agyDone.phase = .completed
        agyDone.statusSummary = "Finished"
        agyDone.lastActivityAt = now.addingTimeInterval(5)
        store.mergeMonitorResults(agyResult: [agyDone], codexResult: [oldCompleted], claudeResult: [], now: now.addingTimeInterval(5))
        XCTAssertEqual(transitions.count, 1)
        XCTAssertEqual(store.visibleSessions.map(\.id), ["agy:1"])

        // 4. User inspects detail view: stays visible while reading, then auto-disappears on exit!
        store.inspectSession("agy:1")
        XCTAssertEqual(store.visibleSessions.map(\.id), ["agy:1"])
        store.finishInspectingSession()
        XCTAssertTrue(store.visibleSessions.isEmpty)

        // 5. Re-scanning same timestamp keeps it hidden; newer activity brings it back
        store.mergeMonitorResults(agyResult: [agyDone], codexResult: [oldCompleted], claudeResult: [], now: now.addingTimeInterval(10))
        XCTAssertTrue(store.visibleSessions.isEmpty)

        agyDone.lastActivityAt = now.addingTimeInterval(20)
        agyDone.phase = .running
        store.mergeMonitorResults(agyResult: [agyDone], codexResult: [oldCompleted], claudeResult: [], now: now.addingTimeInterval(20))
        XCTAssertEqual(store.visibleSessions.map(\.id), ["agy:1"])
    }

    func testIslandGeometryFixedCarrierBetweenCompactAndExpanded() {
        let notchedScreen = AgentIslandScreenMetrics(
            displayId: 1,
            frame: AgentIslandRect(x: 0, y: 0, width: 1728, height: 1117),
            hasNotch: true,
            hasSystemIsland: false,
            notchWidth: 210,
            topBarHeight: 37,
            menuBarHeight: 37,
            safeAreaTop: 37,
            isMain: true,
            signature: "1728x1117"
        )
        let compactState = AgentIslandDisplayState.empty
        let expandedState = AgentIslandDisplayState(
            compactReminder: nil,
            visible: true,
            mode: "expanded",
            notchStatus: "expanded",
            displayPolicy: "manualExpanded",
            displaySurface: "sessionList",
            layoutMode: "normal",
            shadowVisible: true,
            currentSessionId: nil,
            expandedDisplayId: 1,
            pillSnapshot: .empty,
            sessions: [],
            totalCount: 0,
            measuredContentHeight: 240,
            strings: .fallback,
            soundEnabled: true,
            mascotSkin: "cindy",
            updatedAt: 0
        )

        let compactFrame = AgentIslandFramePlanner.computeCarrierFrame(
            state: compactState,
            screen: notchedScreen,
            preference: DisplayLayoutPreference()
        )
        let expandedFrame = AgentIslandFramePlanner.computeCarrierFrame(
            state: expandedState,
            screen: notchedScreen,
            preference: DisplayLayoutPreference()
        )

        // Carrier window size & origin MUST remain identical to avoid macOS window resize jitter
        XCTAssertEqual(compactFrame.x, expandedFrame.x)
        XCTAssertEqual(compactFrame.y, expandedFrame.y)
        XCTAssertEqual(compactFrame.width, expandedFrame.width)
        XCTAssertEqual(compactFrame.height, expandedFrame.height)
    }

    func testNotchedIdleExpandedLayoutPreservesToolbarWidth() {
        let notchedScreen = AgentIslandScreenMetrics(
            displayId: 1,
            frame: AgentIslandRect(x: 0, y: 0, width: 1728, height: 1117),
            hasNotch: true,
            hasSystemIsland: false,
            notchWidth: 210,
            topBarHeight: 37,
            menuBarHeight: 37,
            safeAreaTop: 37,
            isMain: true,
            signature: "1728x1117"
        )
        let expandedIdleState = AgentIslandDisplayState(
            compactReminder: nil,
            visible: true,
            mode: "expanded",
            notchStatus: "expanded",
            displayPolicy: "manualExpanded",
            displaySurface: "sessionList",
            layoutMode: "normal",
            shadowVisible: true,
            currentSessionId: nil,
            expandedDisplayId: 1,
            pillSnapshot: .empty,
            sessions: [],
            totalCount: 0,
            measuredContentHeight: 164,
            strings: .fallback,
            soundEnabled: true,
            mascotSkin: "cindy",
            updatedAt: 0
        )
        let layout = AgentIslandLayout.compute(
            state: expandedIdleState,
            availableFrameWidth: 800,
            locallyHovered: false,
            notchBaselineHeight: 37,
            screenMetrics: notchedScreen,
            hardwareNotchLayoutEnabled: true,
            preferredContentWidth: nil
        )
        let sideWidth = (layout.width - layout.notchWidth - 36) / 2
        XCTAssertGreaterThanOrEqual(sideWidth, 110)
    }

    func testSQLiteFileFingerprintDetectsUnchangedAndWALMutation() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agentisland-fp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dbPath = tmpDir.appendingPathComponent("state.sqlite").path
        try createSQLiteDB(at: dbPath, statements: [
            "PRAGMA journal_mode=WAL;",
            "CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT);",
            "INSERT INTO items (id, name) VALUES (1, 'initial');",
        ])

        let fp1 = SQLiteFileFingerprint(databasePath: dbPath)
        let fp2 = SQLiteFileFingerprint(databasePath: dbPath)
        XCTAssertEqual(fp1, fp2)

        let walPath = dbPath + "-wal"
        let walData = Data(repeating: 0xAB, count: 64)
        try walData.write(to: URL(fileURLWithPath: walPath), options: .atomic)

        let fp3 = SQLiteFileFingerprint(databasePath: dbPath)
        XCTAssertNotEqual(fp1, fp3)
    }

    func testContextUsageTokenThresholdsLevelAndCompactTokenText() {
        // 180k out of 1M window is only 18%, but with 120k/200k token thresholds it must be .warning
        let ctx180kIn1M = ContextUsage(usedTokens: 180_000, maxTokens: 1_000_000, isEstimatedMax: true)
        XCTAssertEqual(ctx180kIn1M.compactTokenText, "180k")
        XCTAssertEqual(ctx180kIn1M.level(warningTokens: 120_000, dangerTokens: 200_000), .warning)

        let ctxNormal = ContextUsage(usedTokens: 119_999, maxTokens: 200_000)
        XCTAssertEqual(ctxNormal.level(warningTokens: 120_000, dangerTokens: 200_000), .normal)

        let ctxWarningBoundary = ContextUsage(usedTokens: 120_000, maxTokens: 200_000)
        XCTAssertEqual(ctxWarningBoundary.level(warningTokens: 120_000, dangerTokens: 200_000), .warning)

        let ctxDangerBoundary = ContextUsage(usedTokens: 200_000, maxTokens: 1_000_000)
        XCTAssertEqual(ctxDangerBoundary.level(warningTokens: 120_000, dangerTokens: 200_000), .danger)

        // Clamping when caller passes dangerTokens < warningTokens
        XCTAssertEqual(ctx180kIn1M.level(warningTokens: 150_000, dangerTokens: 100_000), .danger)
        let ctx140k = ContextUsage(usedTokens: 140_000, maxTokens: 1_000_000)
        XCTAssertEqual(ctx140k.level(warningTokens: 150_000, dangerTokens: 100_000), .normal)
    }

    func testAppSettingsContextThresholdPersistenceAndClamping() {
        let suiteName = "AgentIslandThresholdTest-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.contextWarningTokens, 120_000)
        XCTAssertEqual(settings.contextDangerTokens, 200_000)

        // Lower warning below minimum & set danger < warning -> clamped to min and danger >= warning
        settings.updateContextThresholds(warningTokens: 2_000, dangerTokens: 5_000)
        XCTAssertEqual(settings.contextWarningTokens, AppSettings.minContextThresholdTokens)
        XCTAssertEqual(settings.contextDangerTokens, AppSettings.minContextThresholdTokens)

        // Ensure persistence across re-init and danger >= warning invariant
        settings.updateContextThresholds(warningTokens: 300_000, dangerTokens: 250_000)
        XCTAssertEqual(settings.contextWarningTokens, 300_000)
        XCTAssertEqual(settings.contextDangerTokens, 300_000)

        settings.updateContextThresholds(warningTokens: 160_000, dangerTokens: 450_000)
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.contextWarningTokens, 160_000)
        XCTAssertEqual(reloaded.contextDangerTokens, 450_000)

        // Exceeding max clamps to maxContextThresholdTokens
        reloaded.updateContextThresholds(warningTokens: 3_000_000, dangerTokens: 5_000_000)
        XCTAssertEqual(reloaded.contextWarningTokens, AppSettings.maxContextThresholdTokens)
        XCTAssertEqual(reloaded.contextDangerTokens, AppSettings.maxContextThresholdTokens)
    }

    private func createSQLiteDB(at path: String, statements: [String]) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        for sql in statements {
            var errMsg: UnsafeMutablePointer<CChar>?
            let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
            if rc != SQLITE_OK {
                let msg = errMsg.map { String(cString: $0) } ?? "unknown"
                sqlite3_free(errMsg)
                XCTFail("SQLite error: \(msg)")
            }
        }
    }
}
