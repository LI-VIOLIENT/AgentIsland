import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { AgentHubStore, AgentTransitionEvent } from '../src/main/monitors/agentHubStore';
import { SettingsStore } from '../src/main/settingsStore';
import { MonitoredSession } from '../src/shared/types';

describe('AgentHubStore Lifecycle', () => {
  let configDir: string;

  beforeEach(() => {
    configDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ai-win-store-'));
  });

  afterEach(() => {
    fs.rmSync(configDir, { recursive: true, force: true });
  });

  it('auto-hides viewed completions, preserves state on transient null scan, and revives on new activity', () => {
    const settings = new SettingsStore(configDir);
    const store = new AgentHubStore(settings);
    const transitions: AgentTransitionEvent[] = [];
    store.on('transition', (ev: AgentTransitionEvent) => transitions.push(ev));

    const now = new Date('2026-11-27T12:00:00Z');
    const agyRunning: MonitoredSession = {
      id: 'agy:1',
      rawSessionId: '1',
      agent: 'agy',
      title: 'Task 1',
      projectName: 'demo',
      workspacePath: 'C:\\demo',
      gitBranch: null,
      modelName: 'gemini-4-neon-high',
      sourceLabel: 'Antigravity',
      phase: 'running',
      statusSummary: 'Running',
      compactSummary: 'Running',
      progress: {
        completedSteps: 1,
        activeStepLabel: 'Running',
        subagentCount: 0,
        tokenCount: 1000,
        contextUsage: null,
      },
      recentEvents: [],
      startedAt: now.toISOString(),
      lastActivityAt: now.toISOString(),
      sourceFilePath: null,
    };

    const oldCompleted: MonitoredSession = {
      ...agyRunning,
      id: 'codex:old',
      rawSessionId: 'old',
      agent: 'codex',
      title: 'Old Completed',
      phase: 'completed',
      statusSummary: 'Done',
      compactSummary: 'Done',
      startedAt: new Date(now.getTime() - 7200_000).toISOString(),
      lastActivityAt: new Date(now.getTime() - 3600_000).toISOString(),
    };

    // 1. Seed: old (>30m) completed is hidden from island; running is shown; no transition alerts
    store.mergeMonitorResults([agyRunning], [oldCompleted], [], undefined, now);
    expect(transitions).toHaveLength(0);
    expect(store.visibleSessions.map((s) => s.id)).toEqual(['agy:1']);
    expect(store.recentHistorySessions).toHaveLength(2);

    // 2. Transient null scan (WAL busy) preserves agy:1
    store.mergeMonitorResults(null, [oldCompleted], [], undefined, new Date(now.getTime() + 2000));
    expect(store.visibleSessions.map((s) => s.id)).toEqual(['agy:1']);

    // 3. running -> completed marks unread & fires transition
    const agyDone: MonitoredSession = {
      ...agyRunning,
      phase: 'completed',
      statusSummary: 'Finished',
      lastActivityAt: new Date(now.getTime() + 5000).toISOString(),
    };
    store.mergeMonitorResults([agyDone], [oldCompleted], [], undefined, new Date(now.getTime() + 5000));
    expect(transitions).toHaveLength(1);
    expect(transitions[0].to).toBe('completed');
    expect(store.visibleSessions.map((s) => s.id)).toEqual(['agy:1']);

    // 4. Inspect keeps visible while reading, then hides on exit
    store.inspectSession('agy:1');
    expect(store.visibleSessions.map((s) => s.id)).toEqual(['agy:1']);
    store.finishInspectingSession();
    expect(store.visibleSessions).toHaveLength(0);

    // 5. Same timestamp keeps hidden; newer running activity revives
    store.mergeMonitorResults([agyDone], [oldCompleted], [], undefined, new Date(now.getTime() + 10_000));
    expect(store.visibleSessions).toHaveLength(0);

    const revived: MonitoredSession = {
      ...agyDone,
      phase: 'running',
      lastActivityAt: new Date(now.getTime() + 20_000).toISOString(),
    };
    store.mergeMonitorResults([revived], [oldCompleted], [], undefined, new Date(now.getTime() + 20_000));
    expect(store.visibleSessions.map((s) => s.id)).toEqual(['agy:1']);
  });
});
