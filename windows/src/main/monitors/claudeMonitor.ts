import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { ContextWindowEstimator } from '../../shared/contextUsage';
import { TextSanitizer } from '../../shared/textSanitizer';
import { AgentEvent, ContextUsage, MonitoredSession, SessionPhase } from '../../shared/types';
import {
  baseNameCrossPlatform,
  getFileSignature,
  parseDate,
  ParsedFileCache,
  readHeadAndTail,
} from './fileTailReader';

export function defaultClaudeBaseDir(): string {
  const override = process.env.CLAUDE_CONFIG_DIR;
  if (override && override.trim()) return override.trim();
  const home = process.env.AGENT_ISLAND_TEST_HOME || os.homedir();
  return path.join(home, '.claude');
}

type TailSignal = 'none' | 'activeRequestOrToolUse' | 'endTurn' | 'error';

export class ClaudeCodeMonitor {
  public readonly baseDirectory: string;
  private sessionCache = new ParsedFileCache<MonitoredSession>();
  private lastProcessCheckAt = 0;
  private cachedLiveClaudeProcess = false;
  private processCheckInFlight = false;

  constructor(baseDirectory = defaultClaudeBaseDir()) {
    this.baseDirectory = baseDirectory;
  }

  get projectsDirectoryPath(): string {
    return path.join(this.baseDirectory, 'projects');
  }

  get dataSourceExists(): boolean {
    return fs.existsSync(this.projectsDirectoryPath);
  }

  async refreshLiveProcessStatusAsync(now: Date = new Date()): Promise<void> {
    if (this.processCheckInFlight || now.getTime() - this.lastProcessCheckAt < 10_000) {
      return;
    }
    this.processCheckInFlight = true;
    this.lastProcessCheckAt = now.getTime();
    try {
      const live = await detectLiveClaudeProcess();
      this.cachedLiveClaudeProcess = live;
    } finally {
      this.processCheckInFlight = false;
    }
  }

  fetchSessions(
    limit = 20,
    hideCindyInternalBots = true,
    now: Date = new Date()
  ): MonitoredSession[] {
    let projectDirs: fs.Dirent[];
    try {
      projectDirs = fs.readdirSync(this.projectsDirectoryPath, { withFileTypes: true });
    } catch {
      return [];
    }

    const candidates: Array<{ filePath: string; mtimeMs: number; projectFolder: string }> = [];
    const maxAgeMs = 7 * 24 * 3600 * 1000;

    for (const dir of projectDirs) {
      if (!dir.isDirectory()) continue;
      const folderName = dir.name;
      if (
        hideCindyInternalBots &&
        (folderName.includes('Library-Application-Support-Cindy') ||
          folderName.includes('AppData-Roaming-Cindy'))
      ) {
        continue;
      }
      const dirPath = path.join(this.projectsDirectoryPath, folderName);
      let files: fs.Dirent[];
      try {
        files = fs.readdirSync(dirPath, { withFileTypes: true });
      } catch {
        continue;
      }
      for (const file of files) {
        if (!file.isFile() || !file.name.endsWith('.jsonl')) continue;
        const fullPath = path.join(dirPath, file.name);
        try {
          const st = fs.statSync(fullPath);
          if (st.isFile() && now.getTime() - st.mtimeMs <= maxAgeMs) {
            candidates.push({
              filePath: fullPath,
              mtimeMs: st.mtimeMs,
              projectFolder: folderName,
            });
          }
        } catch {
          // ignore
        }
      }
    }

    candidates.sort((a, b) => b.mtimeMs - a.mtimeMs);
    const topCandidates = candidates.slice(0, limit);
    if (topCandidates.length === 0) return [];

    // Kick off non-blocking refresh for next tick without blocking current read
    void this.refreshLiveProcessStatusAsync(now);

    const sessions: MonitoredSession[] = [];
    for (const item of topCandidates) {
      const sig = getFileSignature(item.filePath);
      if (sig) {
        const cached = this.sessionCache.getIfUnchanged(item.filePath, sig);
        if (cached !== undefined) {
          sessions.push(cached);
          continue;
        }
      }
      const parsed = this.parseSessionFile(
        item.filePath,
        new Date(item.mtimeMs),
        item.projectFolder,
        this.cachedLiveClaudeProcess,
        now
      );
      if (parsed) {
        if (sig) {
          this.sessionCache.set(parsed, item.filePath, sig);
        }
        sessions.push(parsed);
      }
    }

    return sessions;
  }

  private parseSessionFile(
    filePath: string,
    mtime: Date,
    projectFolder: string,
    hasLiveClaudeProcess: boolean,
    now: Date
  ): MonitoredSession | null {
    const snap = readHeadAndTail(filePath, 16_384, 131_072);
    if (!snap) return null;

    let sessionId = path.basename(filePath, '.jsonl');
    let cwd: string | null = null;
    let gitBranch: string | null = null;
    let modelName: string | null = null;
    let aiTitle: string | null = null;
    let agentName: string | null = null;
    let firstUserPrompt: string | null = null;
    let lastPrompt: string | null = null;
    let totalCostUSD: number | undefined;
    let linesAdded: number | undefined;
    let linesRemoved: number | undefined;
    let totalDurationMs: number | undefined;
    let startTime: Date | null = null;
    let latestActivityAt: Date = mtime;
    let completedToolCount = 0;
    let latestContextTokens = 0;

    let lastSignal: TailSignal = 'none';
    let activeToolLabel: string | null = null;
    let latestSummary: string | null = null;
    const events: AgentEvent[] = [];

    const inspectMeta = (obj: Record<string, unknown>): void => {
      if (typeof obj.sessionId === 'string' && obj.sessionId) sessionId = obj.sessionId;
      if (typeof obj.cwd === 'string' && obj.cwd) cwd = obj.cwd;
      if (typeof obj.gitBranch === 'string' && obj.gitBranch) gitBranch = obj.gitBranch;
      if (typeof obj.aiTitle === 'string' && obj.aiTitle) aiTitle = obj.aiTitle;
      if (typeof obj.agentName === 'string' && obj.agentName) agentName = obj.agentName;
      if (typeof obj.lastPrompt === 'string' && obj.lastPrompt && !TextSanitizer.isNoiseTitle(obj.lastPrompt)) {
        lastPrompt = obj.lastPrompt;
      }
      const att = obj.attachment as Record<string, unknown> | undefined;
      if (att && typeof att === 'object') {
        const s = att.snapshot as Record<string, unknown> | undefined;
        if (s && typeof s.workingDirectory === 'string' && s.workingDirectory) {
          cwd = s.workingDirectory;
        }
        const identity = att.identity as Record<string, unknown> | undefined;
        if (identity && typeof identity === 'object') {
          const m =
            typeof identity.marketingName === 'string'
              ? identity.marketingName
              : typeof identity.modelId === 'string'
                ? identity.modelId
                : null;
          if (m) modelName = m;
        }
      }
    };

    for (const line of snap.headLines) {
      let obj: Record<string, unknown>;
      try {
        obj = JSON.parse(line);
      } catch {
        continue;
      }
      if (!obj || typeof obj !== 'object') continue;
      inspectMeta(obj);
      if (!startTime) {
        const ts = parseDate(obj.timestamp);
        if (ts) startTime = ts;
      }
      if (!firstUserPrompt && obj.type === 'user' && obj.message && typeof obj.message === 'object') {
        const txt = extractUserText((obj.message as Record<string, unknown>).content);
        if (txt && !TextSanitizer.isNoiseTitle(txt)) {
          firstUserPrompt = txt;
        }
      }
    }

    for (let idx = 0; idx < snap.tailLines.length; idx += 1) {
      const line = snap.tailLines[idx];
      let obj: Record<string, unknown>;
      try {
        obj = JSON.parse(line);
      } catch {
        continue;
      }
      if (!obj || typeof obj !== 'object') continue;
      inspectMeta(obj);

      const ts = parseDate(obj.timestamp) ?? mtime;
      if (obj.timestamp !== undefined && ts.getTime() > latestActivityAt.getTime()) {
        latestActivityAt = ts;
      }
      const type = typeof obj.type === 'string' ? obj.type : '';

      switch (type) {
        case 'api-request': {
          lastSignal = 'activeRequestOrToolUse';
          const params = obj.params as Record<string, unknown> | undefined;
          if (params && typeof params.model === 'string' && params.model) {
            modelName = params.model;
          }
          activeToolLabel = '等待模型响应…';
          break;
        }
        case 'user': {
          const msg = (obj.message && typeof obj.message === 'object' ? obj.message : {}) as Record<
            string,
            unknown
          >;
          const userText = extractUserText(msg.content);
          if (userText) {
            if (userText.includes('[Request interrupted by user]')) {
              lastSignal = 'error';
              latestSummary = '用户已中断请求';
              events.push({
                id: `cc-int-${idx}`,
                timestamp: ts.toISOString(),
                kind: 'error',
                title: '已中断',
                detail: '用户中断了当前任务',
              });
            } else if (!TextSanitizer.isNoiseTitle(userText)) {
              lastSignal = 'activeRequestOrToolUse';
              const clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(userText), 140);
              if (!firstUserPrompt) firstUserPrompt = clean;
              activeToolLabel = '处理用户指令…';
              latestSummary = clean;
              events.push({
                id: `cc-usr-${idx}`,
                timestamp: ts.toISOString(),
                kind: 'user',
                title: '用户消息',
                detail: clean,
              });
            }
          } else {
            const toolResult = extractToolResultSummary(msg.content);
            if (toolResult) {
              lastSignal = 'activeRequestOrToolUse';
              completedToolCount += 1;
              activeToolLabel = '分析工具输出…';
              events.push({
                id: `cc-tr-${idx}`,
                timestamp: ts.toISOString(),
                kind: 'tool',
                title: '工具返回',
                detail: toolResult,
              });
            }
          }
          break;
        }
        case 'assistant': {
          const msg = (obj.message && typeof obj.message === 'object' ? obj.message : {}) as Record<
            string,
            unknown
          >;
          if (typeof msg.model === 'string' && msg.model !== '<synthetic>' && msg.model) {
            modelName = msg.model;
          }
          const usage = msg.usage as Record<string, unknown> | undefined;
          if (usage && typeof usage === 'object') {
            const input = typeof usage.input_tokens === 'number' ? usage.input_tokens : 0;
            const cacheCreate =
              typeof usage.cache_creation_input_tokens === 'number'
                ? usage.cache_creation_input_tokens
                : 0;
            const cacheRead =
              typeof usage.cache_read_input_tokens === 'number' ? usage.cache_read_input_tokens : 0;
            const output = typeof usage.output_tokens === 'number' ? usage.output_tokens : 0;
            const turnTotal = input + cacheCreate + cacheRead + output;
            if (turnTotal > 0) {
              latestContextTokens = turnTotal;
            }
          }

          const stopReason = typeof msg.stop_reason === 'string' ? msg.stop_reason : null;
          const blocks = Array.isArray(msg.content) ? msg.content : [];
          let hasToolUse = false;

          blocks.forEach((rawBlock, bIdx) => {
            if (!rawBlock || typeof rawBlock !== 'object') return;
            const block = rawBlock as Record<string, unknown>;
            const bType = typeof block.type === 'string' ? block.type : '';
            if (bType === 'tool_use') {
              hasToolUse = true;
              const toolName = typeof block.name === 'string' ? block.name : 'Tool';
              const toolSummary = summarizeClaudeToolUse(
                toolName,
                block.input as Record<string, unknown> | undefined
              );
              activeToolLabel = toolSummary;
              latestSummary = toolSummary;
              events.push({
                id: `cc-tu-${idx}-${bIdx}`,
                timestamp: ts.toISOString(),
                kind: 'tool',
                title: TextSanitizer.friendlyToolName(toolName),
                detail: toolSummary,
              });
            } else if (bType === 'text') {
              const text = (typeof block.text === 'string' ? block.text : '').trim();
              if (text) {
                const clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(text), 160);
                latestSummary = clean;
                events.push({
                  id: `cc-txt-${idx}-${bIdx}`,
                  timestamp: ts.toISOString(),
                  kind: 'assistant',
                  title: 'Claude 回复',
                  detail: clean,
                });
              }
            } else if (bType === 'thinking') {
              const thinking = (typeof block.thinking === 'string' ? block.thinking : '').trim();
              if (thinking) {
                const clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(thinking), 120);
                events.push({
                  id: `cc-th-${idx}-${bIdx}`,
                  timestamp: ts.toISOString(),
                  kind: 'thinking',
                  title: '思考',
                  detail: clean,
                });
              }
            }
          });

          if (stopReason === 'refusal') {
            lastSignal = 'error';
          } else if (stopReason === 'tool_use' || hasToolUse) {
            lastSignal = 'activeRequestOrToolUse';
          } else if (stopReason === 'end_turn' || stopReason === 'stop_sequence') {
            lastSignal = 'endTurn';
            activeToolLabel = null;
          }
          break;
        }
        case 'system': {
          const subtype = typeof obj.subtype === 'string' ? obj.subtype : '';
          if (subtype === 'api_error' || subtype === 'model_refusal_no_fallback') {
            lastSignal = 'error';
            const errObj = obj.error as Record<string, unknown> | undefined;
            const msg =
              (errObj && typeof errObj.formatted === 'string' ? errObj.formatted : null) ??
              (errObj && typeof errObj.message === 'string' ? errObj.message : null) ??
              'API 调用失败';
            const clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(msg), 140);
            latestSummary = clean;
            events.push({
              id: `cc-err-${idx}`,
              timestamp: ts.toISOString(),
              kind: 'error',
              title: 'API 错误',
              detail: clean,
            });
          } else if (subtype === 'turn_duration') {
            lastSignal = 'endTurn';
            activeToolLabel = null;
            if (typeof obj.durationMs === 'number') {
              totalDurationMs = obj.durationMs;
            }
          } else if (subtype === 'away_summary') {
            if (typeof obj.content === 'string' && obj.content) {
              latestSummary = TextSanitizer.truncate(TextSanitizer.stripMarkdown(obj.content), 140);
            }
          }
          break;
        }
        case 'cost-state':
          if (typeof obj.totalCostUSD === 'number') totalCostUSD = obj.totalCostUSD;
          if (typeof obj.totalLinesAdded === 'number') linesAdded = obj.totalLinesAdded;
          if (typeof obj.totalLinesRemoved === 'number') linesRemoved = obj.totalLinesRemoved;
          if (typeof obj.totalDuration === 'number') totalDurationMs = obj.totalDuration;
          if (lastSignal === 'none') lastSignal = 'endTurn';
          break;
      }
    }

    const ageSec = (now.getTime() - mtime.getTime()) / 1000;
    let phase: SessionPhase;
    switch (lastSignal) {
      case 'activeRequestOrToolUse': {
        const runningWindow = hasLiveClaudeProcess ? 300 : 90;
        phase = ageSec <= runningWindow ? 'running' : 'idle';
        break;
      }
      case 'error':
        phase = ageSec <= 4 * 3600 ? 'error' : 'idle';
        break;
      case 'endTurn':
        phase = ageSec <= 24 * 3600 ? 'completed' : 'idle';
        break;
      case 'none':
        phase = ageSec <= 60 ? 'running' : ageSec <= 24 * 3600 ? 'completed' : 'idle';
        break;
    }

    const rawProject = cwd ? baseNameCrossPlatform(cwd) : null;
    const projectName =
      rawProject && !TextSanitizer.isRawUUIDOrRandomFolder(rawProject)
        ? rawProject
        : decodedProjectFallback(projectFolder);

    const rawTitle = firstNonEmpty(
      aiTitle,
      agentName,
      lastPrompt,
      firstUserPrompt,
      projectName,
      'Claude 会话'
    );
    const title = TextSanitizer.truncate(TextSanitizer.stripMarkdown(rawTitle), 68);

    let statusSummary: string;
    if (phase === 'running') {
      statusSummary = activeToolLabel ?? latestSummary ?? '正在执行…';
    } else if (phase === 'error') {
      statusSummary = latestSummary ?? '任务出错或中断';
    } else {
      statusSummary =
        latestSummary ??
        (lastPrompt ? TextSanitizer.truncate(TextSanitizer.stripMarkdown(lastPrompt), 100) : '会话已完成');
    }

    let compactSummary: string;
    if (phase === 'running') {
      compactSummary = activeToolLabel ?? '运行中';
    } else if (phase === 'error') {
      compactSummary = '出错';
    } else if (phase === 'completed') {
      compactSummary = projectName ?? '已完成';
    } else {
      compactSummary = projectName ?? '空闲';
    }

    const claudeContextUsage: ContextUsage | null =
      latestContextTokens > 0
        ? {
            usedTokens: latestContextTokens,
            maxTokens: ContextWindowEstimator.estimate('claude', modelName, latestContextTokens),
            isEstimatedMax: true,
          }
        : null;

    const started = startTime ?? new Date(mtime.getTime() - (totalDurationMs ?? 0));

    return {
      id: `claude:${sessionId}`,
      rawSessionId: sessionId,
      agent: 'claude',
      title,
      projectName,
      workspacePath: cwd,
      gitBranch,
      modelName,
      sourceLabel: 'Claude Code',
      phase,
      statusSummary: TextSanitizer.truncate(TextSanitizer.stripMarkdown(statusSummary), 100),
      compactSummary: TextSanitizer.truncate(compactSummary, 42),
      progress: {
        completedSteps: Math.max(
          completedToolCount,
          events.filter((e) => e.kind === 'tool').length
        ),
        activeStepLabel: phase === 'running' ? (activeToolLabel ?? '执行中') : null,
        subagentCount: 0,
        tokenCount: latestContextTokens,
        contextUsage: claudeContextUsage,
        costUSD: totalCostUSD,
        linesAdded,
        linesRemoved,
      },
      recentEvents: events.slice(-15),
      startedAt: started.toISOString(),
      lastActivityAt: latestActivityAt.toISOString(),
      sourceFilePath: filePath,
    };
  }
}

function detectLiveClaudeProcess(): Promise<boolean> {
  return new Promise((resolve) => {
    if (process.platform === 'win32') {
      execFile(
        'tasklist',
        ['/FI', 'IMAGENAME eq claude.exe', '/NH', '/FO', 'CSV'],
        { windowsHide: true, timeout: 2000 },
        (err, stdout) => {
          if (err || !stdout) return resolve(false);
          resolve(stdout.toLowerCase().includes('claude.exe'));
        }
      );
      return;
    }
    execFile('pgrep', ['-x', 'claude'], { timeout: 1500 }, (err, stdout) => {
      if (err) return resolve(false);
      resolve(stdout.trim().length > 0);
    });
  });
}

function extractUserText(content: unknown): string | null {
  if (typeof content === 'string') {
    const trimmed = content.trim();
    return trimmed || null;
  }
  if (Array.isArray(content)) {
    const texts = content
      .map((item) =>
        item && typeof item === 'object' && (item as Record<string, unknown>).type === 'text'
          ? (item as Record<string, unknown>).text
          : null
      )
      .filter((t): t is string => typeof t === 'string');
    const joined = texts.join(' ').trim();
    return joined || null;
  }
  return null;
}

function extractToolResultSummary(content: unknown): string | null {
  if (!Array.isArray(content)) return null;
  const first = content.find(
    (item) => item && typeof item === 'object' && (item as Record<string, unknown>).type === 'tool_result'
  ) as Record<string, unknown> | undefined;
  if (!first) return null;
  if (typeof first.content === 'string' && first.content) {
    return TextSanitizer.truncate(TextSanitizer.stripMarkdown(first.content), 110);
  }
  return '工具返回结果';
}

function summarizeClaudeToolUse(name: string, input?: Record<string, unknown>): string {
  const friendly = TextSanitizer.friendlyToolName(name);
  if (!input || typeof input !== 'object') return `调用 ${friendly}`;
  if (typeof input.command === 'string' && input.command) {
    return `$ ${TextSanitizer.truncate(input.command, 90)}`;
  }
  const fp =
    typeof input.file_path === 'string'
      ? input.file_path
      : typeof input.path === 'string'
        ? input.path
        : null;
  if (fp) {
    return `${friendly}: ${baseNameCrossPlatform(fp)}`;
  }
  if (typeof input.pattern === 'string' && input.pattern) {
    return `${friendly}: ${TextSanitizer.truncate(input.pattern, 60)}`;
  }
  if (typeof input.description === 'string' && input.description) {
    return TextSanitizer.truncate(input.description, 90);
  }
  return `调用 ${friendly}`;
}

function decodedProjectFallback(folder: string): string | null {
  const cleaned = folder.replace(/^-+|-+$/g, '');
  if (!cleaned) return null;
  const parts = cleaned.split('-').filter(Boolean);
  const last = parts[parts.length - 1];
  if (!last || TextSanitizer.isRawUUIDOrRandomFolder(last)) {
    return null;
  }
  return last;
}

function firstNonEmpty(...values: Array<string | null | undefined>): string {
  for (const v of values) {
    if (v && v.trim() && !TextSanitizer.isNoiseTitle(v)) {
      return v.trim();
    }
  }
  return '';
}
