import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { AgentHubStore } from '../src/main/monitors/agentHubStore';
import { AgyMonitor } from '../src/main/monitors/agyMonitor';
import { ClaudeCodeMonitor } from '../src/main/monitors/claudeMonitor';
import { CodexMonitor } from '../src/main/monitors/codexMonitor';
import { ParsedFileCache } from '../src/main/monitors/fileTailReader';
import { SettingsStore } from '../src/main/settingsStore';

describe('Windows Stability & Fault-Injection Soak Test', () => {
  let tempDir: string;

  beforeEach(() => {
    tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ai-win-soak-'));
  });

  afterEach(() => {
    fs.rmSync(tempDir, { recursive: true, force: true });
  });

  it('survives 400+ rapid scan cycles with concurrent WAL writes, corrupt JSONL, missing files, and ack churn', () => {
    const configDir = path.join(tempDir, 'cfg');
    const agyDir = path.join(tempDir, 'agy');
    const codexDir = path.join(tempDir, 'codex');
    const claudeDir = path.join(tempDir, 'claude');
    const claudeProj = path.join(claudeDir, 'projects', 'C--work-soak');
    const agyLogDir = path.join(agyDir, 'brain', 'conv-soak', '.system_generated', 'logs');
    const codexSessDir = path.join(codexDir, 'sessions', '2026', '11', '27');

    fs.mkdirSync(claudeProj, { recursive: true });
    fs.mkdirSync(agyLogDir, { recursive: true });
    fs.mkdirSync(codexSessDir, { recursive: true });

    const agyDbPath = path.join(agyDir, 'conversation_summaries.db');
    const agyDb = new DatabaseSync(agyDbPath);
    agyDb.exec(`
      PRAGMA journal_mode=WAL;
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
      INSERT INTO conversation_summaries VALUES (
        'conv-soak', 'Soak Test', '', 1, '2026-11-27 12:00:00+00:00',
        '["file:///C:/work/soak"]', 'CASCADE_RUN_STATUS_RUNNING', 1, 0,
        '2026-11-27 11:59:00+00:00', ''
      );
    `);

    const settings = new SettingsStore(configDir);
    const agy = new AgyMonitor(agyDir);
    const codex = new CodexMonitor(codexDir);
    const claude = new ClaudeCodeMonitor(claudeDir);
    const store = new AgentHubStore(settings, agy, codex, claude);

    const claudeFile = path.join(claudeProj, 'sess-soak.jsonl');
    const agyLog = path.join(agyLogDir, 'transcript.jsonl');

    const startHeap = process.memoryUsage().heapUsed;

    try {
      for (let i = 0; i < 420; i += 1) {
        if (i % 7 === 0) {
          // Inject truncated/corrupt JSONL lines mixed with valid JSONL
          fs.appendFileSync(
            claudeFile,
            `{"type":"assistant","timestamp":"2026-11-27T12:00:00Z","message":{"model":"claude-opus-4","stop_reason":"tool_use","usage":{"input_tokens":${10000 + i},"output_tokens":100},"content":[{"type":"tool_use","name":"Bash","input":{"command":"echo ${i}"}}]}}\n{"broken_json_prefix`,
            'utf8'
          );
        }
        if (i % 15 === 0) {
          // Mutate SQLite WAL while reader is polling
          agyDb
            .prepare(`UPDATE conversation_summaries SET step_count = ? WHERE conversation_id = 'conv-soak'`)
            .run(i);
          fs.appendFileSync(
            agyLog,
            `{"step_index":${i},"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-27T12:00:00Z","input_tokens":${50000 + i},"output_tokens":200}\n`,
            'utf8'
          );
        }
        if (i % 50 === 25) {
          // Simulate file deletion/rotation mid-poll
          if (fs.existsSync(agyLog)) fs.unlinkSync(agyLog);
        }

        // Simulate rapid ack churn (>300 distinct IDs to test cap)
        settings.recordAcknowledged(`synthetic:${i}`, Date.now() / 1000);

        store.refreshNow();
      }
    } finally {
      agyDb.close();
      store.stop();
    }

    // Verify bounded caches and state integrity after fault storm
    expect(Object.keys(settings.data.acknowledgedActivityById).length).toBeLessThanOrEqual(300);
    expect(store.sessions.length).toBeGreaterThanOrEqual(1);

    // Verify ParsedFileCache strictly enforces maxEntries bound
    const cache = new ParsedFileCache<number>(16);
    for (let k = 0; k < 100; k += 1) {
      cache.set(k, `file-${k}`, { fileSize: k, mtimeMs: k });
    }
    expect(cache.size).toBe(16);

    const endHeap = process.memoryUsage().heapUsed;
    // Memory delta must stay modest (< 60 MB across 420 cycles)
    expect(endHeap - startHeap).toBeLessThan(60 * 1024 * 1024);
  });
});
