import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { codexDeepLinkURL, windowsResumeCommand } from '../src/main/monitors/hostAppNavigator';
import { SettingsStore } from '../src/main/settingsStore';
import {
  contextUsageAccentColorHex,
  contextUsageDetailText,
  ContextWindowEstimator,
  formattedTokens,
  getContextUsageLevel,
} from '../src/shared/contextUsage';
import { TextSanitizer } from '../src/shared/textSanitizer';
import { MonitoredSession } from '../src/shared/types';

describe('ContextUsage, Settings Persistence, TextSanitizer & Windows Navigator', () => {
  let configDir: string;

  beforeEach(() => {
    configDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ai-win-cfg-'));
  });

  afterEach(() => {
    fs.rmSync(configDir, { recursive: true, force: true });
  });

  it('formats tokens and computes threshold levels accurately', () => {
    expect(formattedTokens(950)).toBe('950');
    expect(formattedTokens(37_217)).toBe('37.2k');
    expect(formattedTokens(285_000)).toBe('285k');
    expect(formattedTokens(1_000_000)).toBe('1M');
    expect(formattedTokens(1_250_000)).toBe('1.25M');

    expect(
      contextUsageDetailText({ usedTokens: 285_000, maxTokens: 1_000_000, isEstimatedMax: false })
    ).toBe('285k / 1M (28%)');

    // Absolute token thresholds ignore 1M window percentage
    expect(getContextUsageLevel(180_000, 120_000, 200_000)).toBe('warning');
    expect(contextUsageAccentColorHex(180_000, 120_000, 200_000)).toBe('#ff6600');
    expect(getContextUsageLevel(200_000, 120_000, 200_000)).toBe('danger');
    expect(getContextUsageLevel(119_999, 120_000, 200_000)).toBe('normal');

    expect(ContextWindowEstimator.estimate('claude', 'claude-opus-5-5', 312_472)).toBe(1_000_000);
  });

  it('persists and clamps SettingsStore context thresholds atomically', () => {
    const store = new SettingsStore(configDir);
    expect(store.data.contextWarningTokens).toBe(120_000);
    expect(store.data.contextDangerTokens).toBe(200_000);

    store.updateContextThresholds(300_000, 250_000);
    expect(store.data.contextWarningTokens).toBe(300_000);
    expect(store.data.contextDangerTokens).toBe(300_000);

    store.updateContextThresholds(160_000, 450_000);
    const reloaded = new SettingsStore(configDir);
    expect(reloaded.data.contextWarningTokens).toBe(160_000);
    expect(reloaded.data.contextDangerTokens).toBe(450_000);
  });

  it('builds Windows resume commands and cleans Agy outputs', () => {
    expect(codexDeepLinkURL('abc-123')).toBe('codex://threads/abc-123');
    expect(codexDeepLinkURL('   ')).toBeNull();

    const claudeSession: MonitoredSession = {
      id: 'claude:abc-123',
      rawSessionId: 'abc-123',
      agent: 'claude',
      title: 'Test',
      projectName: 'repo',
      workspacePath: "C:\\Users\\demo\\my'repo",
      gitBranch: null,
      modelName: null,
      sourceLabel: 'Claude Code',
      phase: 'completed',
      statusSummary: 'done',
      compactSummary: 'done',
      progress: {
        completedSteps: 0,
        activeStepLabel: null,
        subagentCount: 0,
        tokenCount: 0,
        contextUsage: null,
      },
      recentEvents: [],
      startedAt: new Date().toISOString(),
      lastActivityAt: new Date().toISOString(),
      sourceFilePath: null,
    };

    const cmd = windowsResumeCommand(claudeSession);
    expect(cmd).toContain("Set-Location -LiteralPath 'C:\\Users\\demo\\my''repo'");
    expect(cmd).toContain("claude --resume 'abc-123'");

    const agyRaw = [
      'Created At: 2026-11-26T18:00:58+08:00',
      'Completed At: 2026-11-26T18:01:03+08:00',
      'Command exited with code 0',
      'Command output:',
      '12/12 tests passed',
    ].join('\n');
    expect(TextSanitizer.cleanAgyToolOutput(agyRaw)).toContain('命令成功');
  });
});
