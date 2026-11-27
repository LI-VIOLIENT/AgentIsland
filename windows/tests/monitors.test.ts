import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { AgyMonitor, decodeFileUriToPath } from '../src/main/monitors/agyMonitor';
import { ClaudeCodeMonitor } from '../src/main/monitors/claudeMonitor';
import { CodexMonitor } from '../src/main/monitors/codexMonitor';

function makeSqliteDb(dbPath: string, statements: string[]): void {
  const db = new DatabaseSync(dbPath);
  try {
    for (const sql of statements) {
      db.exec(sql);
    }
  } finally {
    db.close();
  }
}

describe('Windows Monitors (Read-Only + Windows Paths)', () => {
  let tempDir: string;

  beforeEach(() => {
    tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ai-win-mon-'));
  });

  afterEach(() => {
    fs.rmSync(tempDir, { recursive: true, force: true });
  });

  it('decodes Windows file URIs cleanly', () => {
    expect(decodeFileUriToPath('file:///C:/Users/dev/my%20repo', 'win32')).toBe(
      'C:\\Users\\dev\\my repo'
    );
    expect(decodeFileUriToPath('file:///Users/dev/repo', 'darwin')).toBe('/Users/dev/repo');
  });

  it('parses AgyMonitor with WAL database, subagents, Windows URI, and compaction', () => {
    const agyDir = path.join(tempDir, 'agy');
    const convId = 'conv-win-1';
    const subId = 'sub-win-2';
    const logDir = path.join(agyDir, 'brain', convId, '.system_generated', 'logs');
    const annDir = path.join(agyDir, 'annotations');
    fs.mkdirSync(logDir, { recursive: true });
    fs.mkdirSync(annDir, { recursive: true });

    fs.writeFileSync(path.join(annDir, `${convId}.pbtxt`), 'title:"Windows 端口适配"\n', 'utf8');

    const lines = [
      '{"step_index":1,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-11-26T09:00:00Z","content":"Port to Windows"}',
      '{"step_index":2,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-26T09:00:05Z","model":"gemini-4-neon-high","input_tokens":300000,"cache_read_tokens":100000,"output_tokens":500,"tool_calls":[{"name":"run_command"}]}',
      '{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-26T09:01:00Z","model":"gemini-4-neon-high","input_tokens":20000,"cache_read_tokens":59000,"output_tokens":1000,"content":"已完成**核心逻辑**，见 [README](file:///C:/README.md)"}',
    ].join('\r\n');
    fs.writeFileSync(path.join(logDir, 'transcript.jsonl'), lines, 'utf8');

    const dbPath = path.join(agyDir, 'conversation_summaries.db');
    makeSqliteDb(dbPath, [
      'PRAGMA journal_mode=WAL;',
      `CREATE TABLE conversation_summaries (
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
      );`,
      `INSERT INTO conversation_summaries VALUES (
        '${convId}', '', 'Preview', 10, '2026-11-26 09:01:00+00:00',
        '["file:///C:/Users/demo/Projects/AgentIsland"]', 'CASCADE_RUN_STATUS_IDLE', 1, 0,
        '2026-11-26 09:00:00+00:00', ''
      );`,
      `INSERT INTO conversation_summaries VALUES (
        '${subId}', '', '', 2, '2026-11-26 09:00:55+00:00',
        '["file:///C:/Users/demo/Projects/AgentIsland"]', 'CASCADE_RUN_STATUS_RUNNING', 1, 0,
        '2026-11-26 09:00:05+00:00', '${convId}'
      );`,
    ]);

    const monitor = new AgyMonitor(agyDir);
    const now = new Date('2026-11-26T09:01:10Z');
    const sessions = monitor.fetchSessions(10, now);
    expect(sessions).not.toBeNull();
    expect(sessions).toHaveLength(1);
    const s = sessions![0];
    expect(s.id).toBe(`agy:${convId}`);
    expect(s.title).toBe('Windows 端口适配');
    expect(s.phase).toBe('running');
    expect(s.projectName).toBe('AgentIsland');
    expect(s.progress.subagentCount).toBe(1);
    // Compacted from 400.5k down to 80k
    expect(s.progress.contextUsage?.usedTokens).toBe(80_000);
    expect(s.progress.contextUsage?.maxTokens).toBe(1_000_000);
  });

  it('parses CodexMonitor running, completed, and stale error expiry', () => {
    const codexDir = path.join(tempDir, 'codex');
    const sessDir = path.join(codexDir, 'sessions', '2026', '11', '26');
    fs.mkdirSync(sessDir, { recursive: true });

    const now = new Date('2026-11-26T09:05:00Z');
    const runRollout = path.join(sessDir, 'rollout-running.jsonl');
    fs.writeFileSync(
      runRollout,
      [
        '{"timestamp":"2026-11-26T09:00:00Z","type":"turn_context","payload":{"cwd":"C:\\\\Users\\\\dev\\\\demo-app","model":"gpt-6.2-sol"}}',
        '{"timestamp":"2026-11-26T09:00:01Z","type":"event_msg","payload":{"type":"task_started"}}',
        '{"timestamp":"2026-11-26T09:04:50Z","type":"event_msg","payload":{"type":"item_completed","item":{"type":"CommandExecution","id":"c1","command":"npm test"}}}',
      ].join('\r\n'),
      'utf8'
    );
    fs.utimesSync(runRollout, now, now);

    const doneRollout = path.join(sessDir, 'rollout-done.jsonl');
    fs.writeFileSync(
      doneRollout,
      [
        '{"timestamp":"2026-11-26T08:50:00Z","type":"event_msg","payload":{"type":"task_started"}}',
        '{"timestamp":"2026-11-26T08:55:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":50000},"last_token_usage":{"input_tokens":36000,"output_tokens":1217,"total_tokens":37217},"model_context_window":875900}}}',
        '{"timestamp":"2026-11-26T08:55:01Z","type":"event_msg","payload":{"type":"task_complete","last_agent_message":"**全部完成**"}}',
      ].join('\n'),
      'utf8'
    );
    const doneDate = new Date(now.getTime() - 600_000);
    fs.utimesSync(doneRollout, doneDate, doneDate);

    const staleRollout = path.join(sessDir, 'rollout-stale.jsonl');
    fs.writeFileSync(
      staleRollout,
      '{"timestamp":"2026-11-20T01:00:00Z","type":"event_msg","payload":{"type":"turn_aborted","reason":"interrupted"}}\n',
      'utf8'
    );
    const staleDate = new Date(now.getTime() - 6 * 86_400_000);
    fs.utimesSync(staleRollout, staleDate, staleDate);

    const dbPath = path.join(codexDir, 'state_5.sqlite');
    makeSqliteDb(dbPath, [
      'PRAGMA journal_mode=WAL;',
      `CREATE TABLE threads (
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
      );`,
      `INSERT INTO threads VALUES ('th-1', '${runRollout.replace(/'/g, "''")}', 1795683600, 1795683890, 1795683890000, 'cli', 'codex_cli_rs', 'C:\\Users\\dev\\demo-app', '**Fix build**', '', 1000, 0, 'main', 'gpt-6.2-sol', '');`,
      `INSERT INTO threads VALUES ('th-2', '${doneRollout.replace(/'/g, "''")}', 1795683000, 1795683301, 1795683301000, 'vscode', 'Codex Desktop', 'C:\\Users\\dev\\demo-app', '完成调研', '', 42000, 0, 'main', 'gpt-6.2-sol', '自定义名称');`,
      `INSERT INTO threads VALUES ('th-3', '${staleRollout.replace(/'/g, "''")}', 1795136400, 1795136400, 1795136400000, 'cli', 'codex_cli_rs', 'C:\\Users\\dev\\demo-app', 'Old task', '', 0, 0, 'main', 'gpt-6.2-sol', '');`,
    ]);

    const monitor = new CodexMonitor(codexDir);
    const sessions = monitor.fetchSessions(10, now);
    expect(sessions).not.toBeNull();
    expect(sessions).toHaveLength(3);

    const running = sessions!.find((s) => s.rawSessionId === 'th-1')!;
    expect(running.phase).toBe('running');
    expect(running.title).toBe('Fix build');
    expect(running.projectName).toBe('demo-app');

    const done = sessions!.find((s) => s.rawSessionId === 'th-2')!;
    expect(done.phase).toBe('completed');
    expect(done.sourceLabel).toBe('Codex Desktop');
    expect(done.progress.contextUsage?.usedTokens).toBe(37217);
    expect(done.progress.contextUsage?.maxTokens).toBe(875900);
    expect(done.progress.contextUsage?.isEstimatedMax).toBe(false);

    const stale = sessions!.find((s) => s.rawSessionId === 'th-3')!;
    expect(stale.phase).toBe('idle');
  });

  it('parses ClaudeCodeMonitor and enforces 4h error TTL + bot workspace filter', () => {
    const claudeDir = path.join(tempDir, 'claude');
    const normalProj = path.join(claudeDir, 'projects', 'C--Users-demo-my-repo');
    const botProj = path.join(claudeDir, 'projects', 'C--Users-demo-AppData-Roaming-Cindy-bots');
    fs.mkdirSync(normalProj, { recursive: true });
    fs.mkdirSync(botProj, { recursive: true });

    const now = new Date('2026-11-26T09:05:00Z');
    const normalFile = path.join(normalProj, 'sess-1.jsonl');
    fs.writeFileSync(
      normalFile,
      [
        '{"type":"user","sessionId":"sess-1","cwd":"C:\\\\Users\\\\demo\\\\my-repo","gitBranch":"feat/win","timestamp":"2026-11-26T09:00:00Z","message":{"role":"user","content":"Implement Windows tests"}}',
        '{"type":"ai-title","aiTitle":"Windows unit tests","sessionId":"sess-1"}',
        '{"type":"assistant","timestamp":"2026-11-26T09:04:50Z","message":{"model":"claude-opus-4","stop_reason":"tool_use","usage":{"input_tokens":12000,"cache_creation_input_tokens":8000,"cache_read_input_tokens":30000,"output_tokens":500},"content":[{"type":"tool_use","name":"Bash","input":{"command":"npm test"}}]}}',
      ].join('\n'),
      'utf8'
    );
    fs.utimesSync(normalFile, now, now);

    const errFile = path.join(normalProj, 'sess-err.jsonl');
    fs.writeFileSync(
      errFile,
      [
        '{"type":"user","sessionId":"sess-err","cwd":"C:\\\\Users\\\\demo\\\\my-repo","timestamp":"2026-11-25T20:00:00Z","message":{"role":"user","content":"Run build"}}',
        '{"type":"system","subtype":"api_error","timestamp":"2026-11-25T20:00:05Z","error":{"formatted":"502 Upstream error"}}',
      ].join('\n'),
      'utf8'
    );
    const oldErr = new Date(now.getTime() - 10 * 3600_000);
    fs.utimesSync(errFile, oldErr, oldErr);

    const botFile = path.join(botProj, 'bot-1.jsonl');
    fs.writeFileSync(
      botFile,
      '{"type":"user","sessionId":"bot-1","message":{"role":"user","content":"Internal bot"}}\n',
      'utf8'
    );
    fs.utimesSync(botFile, now, now);

    const monitor = new ClaudeCodeMonitor(claudeDir);
    const filtered = monitor.fetchSessions(10, true, now);
    expect(filtered).toHaveLength(2);
    const s1 = filtered.find((s) => s.rawSessionId === 'sess-1')!;
    expect(s1.phase).toBe('running');
    expect(s1.title).toBe('Windows unit tests');
    expect(s1.progress.contextUsage?.usedTokens).toBe(50_500);

    const sErr = filtered.find((s) => s.rawSessionId === 'sess-err')!;
    expect(sErr.phase).toBe('idle');

    const unfiltered = monitor.fetchSessions(10, false, now);
    expect(unfiltered).toHaveLength(3);
  });
});
