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
  readTailLines,
} from './fileTailReader';
import {
  fingerprintsEqual,
  getSqliteFileFingerprint,
  rowInt,
  rowNumber,
  rowString,
  SqliteFileFingerprint,
  tryQuerySqliteReadOnly,
} from './sqliteReadOnly';

interface ThreadSeed {
  id: string;
  rolloutPath: string;
  createdAt: Date;
  updatedAt: Date;
  source: string;
  originator: string | null;
  cwd: string;
  title: string;
  preview: string;
  tokensUsed: number;
  gitBranch: string | null;
  model: string | null;
}

type RolloutLifecycle = 'none' | 'started' | 'completed' | 'aborted';

interface RolloutTailParsed {
  lifecycle: RolloutLifecycle;
  events: AgentEvent[];
  totalTokens: number;
  lastContextTokens: number;
  modelContextWindow: number | null;
  completedItems: number;
  activeStepLabel: string | null;
  latestSummary: string | null;
  latestTimestamp: Date | null;
  fileModifiedAt: Date | null;
  modelName: string | null;
  cwd: string | null;
  firstUserText: string | null;
}

export function defaultCodexBaseDir(): string {
  const override = process.env.CODEX_HOME;
  if (override && override.trim()) return override.trim();
  const home = process.env.AGENT_ISLAND_TEST_HOME || os.homedir();
  return path.join(home, '.codex');
}

export class CodexMonitor {
  public readonly baseDirectory: string;
  private rolloutCache = new ParsedFileCache<RolloutTailParsed>();
  private rolloutHeadCache = new ParsedFileCache<ThreadSeed>();
  private lastDBFingerprint: SqliteFileFingerprint | null = null;
  private lastDBSeeds: Map<string, ThreadSeed> | null = null;
  private lastRolloutScanAt: number | null = null;
  private lastRolloutPaths: string[] = [];

  constructor(baseDirectory = defaultCodexBaseDir()) {
    this.baseDirectory = baseDirectory;
  }

  get databasePath(): string {
    return path.join(this.baseDirectory, 'state_5.sqlite');
  }

  get sessionsDirectoryPath(): string {
    return path.join(this.baseDirectory, 'sessions');
  }

  get dataSourceExists(): boolean {
    return fs.existsSync(this.databasePath) || fs.existsSync(this.sessionsDirectoryPath);
  }

  fetchSessions(limit = 20, now: Date = new Date()): MonitoredSession[] | null {
    let seedsById = new Map<string, ThreadSeed>();
    let dbReadFailed = false;
    const prevFp = this.lastDBFingerprint;
    const curFp = getSqliteFileFingerprint(this.databasePath);

    if (fs.existsSync(this.databasePath)) {
      if (fingerprintsEqual(prevFp, curFp) && this.lastDBSeeds !== null) {
        seedsById = new Map(this.lastDBSeeds);
      } else {
        const sql = `
          SELECT id, rollout_path, created_at, updated_at, updated_at_ms,
                 source, originator, cwd, title, preview, tokens_used, archived,
                 git_branch, model, name
          FROM threads
          WHERE archived = 0
          ORDER BY updated_at DESC
          LIMIT 30
        `;
        const rows = tryQuerySqliteReadOnly(this.databasePath, sql);
        if (rows !== null) {
          for (const row of rows) {
            const id = rowString(row, 'id');
            const rolloutPath = rowString(row, 'rollout_path');
            if (!id || !rolloutPath) continue;

            const source = rowString(row, 'source') ?? 'codex';
            if (source.toLowerCase().includes('subagent')) continue;

            const createdSec = rowNumber(row, 'created_at') ?? now.getTime() / 1000;
            const updatedMs = rowNumber(row, 'updated_at_ms');
            const updatedSec =
              updatedMs !== null ? updatedMs / 1000 : (rowNumber(row, 'updated_at') ?? createdSec);
            const preferredName = (rowString(row, 'name') ?? '').trim();
            const rawTitle = preferredName || (rowString(row, 'title') ?? '');

            seedsById.set(id, {
              id,
              rolloutPath,
              createdAt: new Date(createdSec * 1000),
              updatedAt: new Date(updatedSec * 1000),
              source,
              originator: rowString(row, 'originator'),
              cwd: rowString(row, 'cwd') ?? '',
              title: rawTitle,
              preview: rowString(row, 'preview') ?? '',
              tokensUsed: rowInt(row, 'tokens_used') ?? 0,
              gitBranch: rowString(row, 'git_branch'),
              model: rowString(row, 'model'),
            });
          }
          this.lastDBFingerprint = curFp;
          this.lastDBSeeds = new Map(seedsById);
        } else {
          dbReadFailed = true;
        }
      }
    } else {
      this.lastDBFingerprint = null;
      this.lastDBSeeds = null;
    }

    const needsRolloutDirScan =
      !fingerprintsEqual(prevFp, curFp) ||
      this.lastRolloutScanAt === null ||
      now.getTime() - this.lastRolloutScanAt >= 15_000;

    if (needsRolloutDirScan) {
      this.lastRolloutPaths = this.recentRolloutFiles(6 * 3600, now);
      this.lastRolloutScanAt = now.getTime();
    }

    const knownPaths = new Set(Array.from(seedsById.values()).map((s) => canonicalPath(s.rolloutPath)));
    for (const filePath of this.lastRolloutPaths) {
      const canon = canonicalPath(filePath);
      if (knownPaths.has(canon)) continue;
      const discovered = this.cachedSeedFromRolloutHead(filePath, now);
      if (discovered && !seedsById.has(discovered.id)) {
        seedsById.set(discovered.id, discovered);
      }
    }

    if (dbReadFailed && seedsById.size === 0) {
      return null;
    }

    const sortedSeeds = Array.from(seedsById.values())
      .sort((a, b) => b.updatedAt.getTime() - a.updatedAt.getTime())
      .slice(0, limit);

    return sortedSeeds.map((seed) => this.buildSession(seed, now));
  }

  private buildSession(seed: ThreadSeed, now: Date): MonitoredSession {
    const parsed = this.parseRolloutTail(seed.rolloutPath, seed.updatedAt);
    const lastActivity =
      parsed.latestTimestamp && parsed.latestTimestamp.getTime() > seed.updatedAt.getTime()
        ? parsed.latestTimestamp
        : seed.updatedAt;
    const fileModifiedAt = parsed.fileModifiedAt ?? lastActivity;

    const modAgeSec = (now.getTime() - fileModifiedAt.getTime()) / 1000;
    const actAgeSec = (now.getTime() - lastActivity.getTime()) / 1000;

    let phase: SessionPhase;
    switch (parsed.lifecycle) {
      case 'started':
        phase = modAgeSec <= 300 ? 'running' : 'idle';
        break;
      case 'aborted':
        phase = actAgeSec <= 4 * 3600 ? 'error' : 'idle';
        break;
      case 'completed':
        phase = actAgeSec <= 24 * 3600 ? 'completed' : 'idle';
        break;
      case 'none':
        if (modAgeSec <= 90) {
          phase = 'running';
        } else if (actAgeSec <= 24 * 3600) {
          phase = 'completed';
        } else {
          phase = 'idle';
        }
        break;
    }

    const cwd = parsed.cwd ?? (seed.cwd ? seed.cwd : null);
    const rawFolder = cwd ? baseNameCrossPlatform(cwd) : null;
    const projectName = rawFolder && !TextSanitizer.isNoiseTitle(rawFolder) ? rawFolder : null;

    const titleCandidate =
      seed.title && !TextSanitizer.isNoiseTitle(seed.title)
        ? seed.title
        : parsed.firstUserText ?? seed.preview;
    const cleanedTitle = this.sanitizeCodexTitle(titleCandidate, projectName ?? 'Codex 会话');

    let statusSummary: string;
    if (phase === 'running') {
      statusSummary = parsed.activeStepLabel ?? parsed.latestSummary ?? '正在执行任务…';
    } else if (phase === 'error') {
      statusSummary = parsed.latestSummary ?? '任务被中断或出错';
    } else {
      const previewFallback = seed.preview ? TextSanitizer.stripMarkdown(seed.preview) : '任务已完成';
      statusSummary = parsed.latestSummary ?? previewFallback;
    }

    let compactSummary: string;
    if (phase === 'running') {
      compactSummary = parsed.activeStepLabel ?? '运行中';
    } else if (phase === 'error') {
      compactSummary = '中断';
    } else if (phase === 'completed') {
      compactSummary = projectName ?? '已完成';
    } else {
      compactSummary = projectName ?? '空闲';
    }

    const tokens = Math.max(seed.tokensUsed, parsed.totalTokens);
    const resolvedModel = parsed.modelName ?? seed.model;
    let codexContextUsage: ContextUsage | null = null;
    if (parsed.lastContextTokens > 0) {
      if (parsed.modelContextWindow && parsed.modelContextWindow > 0) {
        codexContextUsage = {
          usedTokens: parsed.lastContextTokens,
          maxTokens: parsed.modelContextWindow,
          isEstimatedMax: false,
        };
      } else {
        codexContextUsage = {
          usedTokens: parsed.lastContextTokens,
          maxTokens: ContextWindowEstimator.estimate('codex', resolvedModel, parsed.lastContextTokens),
          isEstimatedMax: true,
        };
      }
    }

    const originatorTrimmed = (seed.originator ?? '').trim();
    let resolvedSourceLabel: string;
    if (originatorTrimmed.toLowerCase().includes('codex desktop')) {
      resolvedSourceLabel = 'Codex Desktop';
    } else if (originatorTrimmed && seed.source === 'vscode') {
      resolvedSourceLabel = originatorTrimmed;
    } else if (seed.source === 'vscode') {
      resolvedSourceLabel = 'Codex Desktop';
    } else {
      resolvedSourceLabel = 'Codex CLI';
    }

    return {
      id: `codex:${seed.id}`,
      rawSessionId: seed.id,
      agent: 'codex',
      title: cleanedTitle,
      projectName,
      workspacePath: cwd,
      gitBranch: seed.gitBranch,
      modelName: resolvedModel,
      sourceLabel: resolvedSourceLabel,
      phase,
      statusSummary: TextSanitizer.truncate(TextSanitizer.stripMarkdown(statusSummary), 100),
      compactSummary: TextSanitizer.truncate(compactSummary, 42),
      progress: {
        completedSteps: parsed.completedItems,
        activeStepLabel: phase === 'running' ? (parsed.activeStepLabel ?? '执行中') : null,
        subagentCount: 0,
        tokenCount: tokens,
        contextUsage: codexContextUsage,
      },
      recentEvents: parsed.events,
      startedAt: seed.createdAt.toISOString(),
      lastActivityAt: lastActivity.toISOString(),
      sourceFilePath: fs.existsSync(seed.rolloutPath) ? seed.rolloutPath : this.databasePath,
    };
  }

  private parseRolloutTail(filePath: string, fallbackDate: Date): RolloutTailParsed {
    const sig = getFileSignature(filePath);
    if (sig) {
      const cached = this.rolloutCache.getIfUnchanged(filePath, sig);
      if (cached !== undefined) {
        return cached;
      }
    }

    const empty: RolloutTailParsed = {
      lifecycle: 'none',
      events: [],
      totalTokens: 0,
      lastContextTokens: 0,
      modelContextWindow: null,
      completedItems: 0,
      activeStepLabel: null,
      latestSummary: null,
      latestTimestamp: null,
      fileModifiedAt: null,
      modelName: null,
      cwd: null,
      firstUserText: null,
    };

    const tail = readTailLines(filePath, 131_072);
    if (!tail) return empty;

    const result: RolloutTailParsed = {
      ...empty,
      events: [],
      fileModifiedAt: tail.modifiedAt,
    };
    const events: AgentEvent[] = [];

    tail.lines.forEach((line, idx) => {
      let obj: Record<string, unknown>;
      try {
        obj = JSON.parse(line);
      } catch {
        return;
      }
      if (!obj || typeof obj !== 'object') return;

      const type = typeof obj.type === 'string' ? obj.type : '';
      const ts = parseDate(obj.timestamp) ?? fallbackDate;
      if (!result.latestTimestamp || ts.getTime() > result.latestTimestamp.getTime()) {
        result.latestTimestamp = ts;
      }
      const payload = (obj.payload && typeof obj.payload === 'object' ? obj.payload : {}) as Record<
        string,
        unknown
      >;

      if (type === 'turn_context') {
        if (typeof payload.cwd === 'string' && payload.cwd) result.cwd = payload.cwd;
        if (typeof payload.model === 'string' && payload.model) result.modelName = payload.model;
      } else if (type === 'event_msg') {
        const pType = typeof payload.type === 'string' ? payload.type : '';
        switch (pType) {
          case 'task_started':
            result.lifecycle = 'started';
            result.activeStepLabel = '思考与规划中';
            events.push({
              id: `codex-start-${idx}`,
              timestamp: ts.toISOString(),
              kind: 'status',
              title: '任务开始',
              detail: 'Codex 开始新一轮执行',
            });
            break;
          case 'task_complete': {
            result.lifecycle = 'completed';
            result.activeStepLabel = null;
            const lastMsg = (typeof payload.last_agent_message === 'string'
              ? payload.last_agent_message
              : ''
            ).trim();
            const clean = lastMsg
              ? TextSanitizer.truncate(TextSanitizer.stripMarkdown(lastMsg), 140)
              : '任务已完成';
            result.latestSummary = clean;
            events.push({
              id: `codex-done-${idx}`,
              timestamp: ts.toISOString(),
              kind: 'assistant',
              title: '任务完成',
              detail: clean,
            });
            break;
          }
          case 'turn_aborted': {
            result.lifecycle = 'aborted';
            result.activeStepLabel = null;
            const reason =
              typeof payload.reason === 'string' && payload.reason
                ? payload.reason
                : '用户中断或异常终止';
            const clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(reason), 140);
            result.latestSummary = clean;
            events.push({
              id: `codex-abort-${idx}`,
              timestamp: ts.toISOString(),
              kind: 'error',
              title: '任务中断',
              detail: clean,
            });
            break;
          }
          case 'token_count': {
            const info = payload.info as Record<string, unknown> | undefined;
            if (info && typeof info === 'object') {
              const totalUsage = info.total_token_usage as Record<string, unknown> | undefined;
              if (totalUsage && typeof totalUsage.total_tokens === 'number') {
                result.totalTokens = Math.max(result.totalTokens, totalUsage.total_tokens);
              }
              if (typeof info.model_context_window === 'number' && info.model_context_window > 0) {
                result.modelContextWindow = info.model_context_window;
              }
              const lastUsage = info.last_token_usage as Record<string, unknown> | undefined;
              if (lastUsage && typeof lastUsage === 'object') {
                const lastTotal =
                  typeof lastUsage.total_tokens === 'number'
                    ? lastUsage.total_tokens
                    : (typeof lastUsage.input_tokens === 'number' ? lastUsage.input_tokens : 0) +
                      (typeof lastUsage.output_tokens === 'number' ? lastUsage.output_tokens : 0);
                if (lastTotal > 0) {
                  result.lastContextTokens = lastTotal;
                }
              }
            }
            break;
          }
          case 'item_completed': {
            result.completedItems += 1;
            const item = payload.item as Record<string, unknown> | undefined;
            if (item && typeof item === 'object') {
              const ev = this.parseCompletedItem(item, ts, idx);
              if (ev) {
                events.push(ev);
                if (ev.kind === 'tool') {
                  result.activeStepLabel = ev.detail;
                  result.latestSummary = ev.detail;
                } else if (ev.kind === 'assistant') {
                  result.latestSummary = ev.detail;
                } else if (ev.kind === 'user' && !result.firstUserText) {
                  result.firstUserText = ev.detail;
                }
              }
            }
            break;
          }
        }
      } else if (type === 'response_item') {
        const pType = typeof payload.type === 'string' ? payload.type : '';
        if (pType === 'function_call') {
          const name = typeof payload.name === 'string' ? payload.name : 'tool';
          const args = typeof payload.arguments === 'string' ? payload.arguments : '';
          const detail = summarizeCodexFunctionCall(name, args);
          result.activeStepLabel = detail;
          events.push({
            id: `codex-fc-${idx}`,
            timestamp: ts.toISOString(),
            kind: 'tool',
            title: `调用 ${TextSanitizer.friendlyToolName(name)}`,
            detail,
          });
        } else if (pType === 'message' && payload.role === 'user') {
          const text = extractCodexMessageText(payload.content);
          if (text && !TextSanitizer.isNoiseTitle(text)) {
            const clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(text), 140);
            if (clean) {
              if (!result.firstUserText) result.firstUserText = clean;
              events.push({
                id: `codex-usr-${idx}`,
                timestamp: ts.toISOString(),
                kind: 'user',
                title: '用户输入',
                detail: clean,
              });
            }
          }
        }
      }
    });

    result.events = events.slice(-15);
    if (sig) {
      this.rolloutCache.set(result, filePath, sig);
    }
    return result;
  }

  private parseCompletedItem(
    item: Record<string, unknown>,
    ts: Date,
    fallbackIdx: number
  ): AgentEvent | null {
    const itemType = typeof item.type === 'string' ? item.type : '';
    const itemId = typeof item.id === 'string' ? item.id : `item-${fallbackIdx}`;

    switch (itemType) {
      case 'CommandExecution': {
        const cmd = (typeof item.command === 'string' ? item.command : '').trim();
        const detail = cmd ? `$ ${TextSanitizer.truncate(cmd, 100)}` : '执行终端命令';
        return { id: itemId, timestamp: ts.toISOString(), kind: 'tool', title: '终端命令', detail };
      }
      case 'FileChange':
        return {
          id: itemId,
          timestamp: ts.toISOString(),
          kind: 'tool',
          title: '修改文件',
          detail: '应用代码变更',
        };
      case 'McpToolCall': {
        const tool =
          typeof item.tool === 'string'
            ? item.tool
            : typeof item.server === 'string'
              ? item.server
              : 'MCP';
        return { id: itemId, timestamp: ts.toISOString(), kind: 'tool', title: 'MCP 调用', detail: tool };
      }
      case 'WebSearch': {
        const query = typeof item.query === 'string' ? item.query : '网页搜索';
        return {
          id: itemId,
          timestamp: ts.toISOString(),
          kind: 'tool',
          title: '联网搜索',
          detail: TextSanitizer.truncate(query, 100),
        };
      }
      case 'Reasoning': {
        const arr = item.summary_text;
        if (Array.isArray(arr) && typeof arr[0] === 'string') {
          const clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(arr[0]), 120);
          if (clean) {
            return { id: itemId, timestamp: ts.toISOString(), kind: 'thinking', title: '推理', detail: clean };
          }
        }
        return null;
      }
      case 'AgentMessage': {
        const content = item.content;
        if (Array.isArray(content)) {
          const texts = content
            .map((c) => (c && typeof c.text === 'string' ? c.text : ''))
            .filter(Boolean)
            .join(' ');
          const clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(texts), 150);
          if (clean) {
            return {
              id: itemId,
              timestamp: ts.toISOString(),
              kind: 'assistant',
              title: 'Codex 回复',
              detail: clean,
            };
          }
        }
        return null;
      }
      case 'UserMessage': {
        const content = item.content;
        if (Array.isArray(content)) {
          const texts = content
            .map((c) => (c && typeof c.text === 'string' ? c.text : ''))
            .filter(Boolean)
            .join(' ');
          const clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(texts), 140);
          if (clean) {
            return { id: itemId, timestamp: ts.toISOString(), kind: 'user', title: '用户输入', detail: clean };
          }
        }
        return null;
      }
      default:
        return null;
    }
  }

  private recentRolloutFiles(windowSec: number, now: Date): string[] {
    if (!fs.existsSync(this.sessionsDirectoryPath)) return [];
    const results: string[] = [];

    for (let dayOffset = 0; dayOffset <= 1; dayOffset += 1) {
      const d = new Date(now.getTime() - dayOffset * 86_400_000);
      const yyyy = String(d.getFullYear()).padStart(4, '0');
      const mm = String(d.getMonth() + 1).padStart(2, '0');
      const dd = String(d.getDate()).padStart(2, '0');
      const dayDir = path.join(this.sessionsDirectoryPath, yyyy, mm, dd);
      let entries: fs.Dirent[];
      try {
        entries = fs.readdirSync(dayDir, { withFileTypes: true });
      } catch {
        continue;
      }
      for (const entry of entries) {
        if (!entry.isFile() || !entry.name.endsWith('.jsonl')) continue;
        const fullPath = path.join(dayDir, entry.name);
        try {
          const st = fs.statSync(fullPath);
          if ((now.getTime() - st.mtimeMs) / 1000 <= windowSec) {
            results.push(fullPath);
          }
        } catch {
          // ignore
        }
      }
    }
    return results;
  }

  private cachedSeedFromRolloutHead(filePath: string, now: Date): ThreadSeed | null {
    const sig = getFileSignature(filePath);
    if (sig) {
      const cached = this.rolloutHeadCache.getIfUnchanged(filePath, sig);
      if (cached !== undefined) return cached;
    }
    const parsed = this.seedFromRolloutHead(filePath, now);
    if (parsed && sig) {
      this.rolloutHeadCache.set(parsed, filePath, sig);
    }
    return parsed;
  }

  private seedFromRolloutHead(filePath: string, now: Date): ThreadSeed | null {
    const snap = readHeadAndTail(filePath, 16_384, 16_384);
    if (!snap) return null;

    let id = path.basename(filePath, '.jsonl');
    let cwd = '';
    let source = 'cli';
    let originator: string | null = null;
    let createdAt = snap.modifiedAt ?? now;
    let model: string | null = null;

    for (const line of snap.headLines) {
      let obj: Record<string, unknown>;
      try {
        obj = JSON.parse(line);
      } catch {
        continue;
      }
      const type = typeof obj.type === 'string' ? obj.type : '';
      const payload = (obj.payload && typeof obj.payload === 'object' ? obj.payload : {}) as Record<
        string,
        unknown
      >;
      if (type === 'session_meta') {
        if (typeof payload.id === 'string' && payload.id) id = payload.id;
        if (typeof payload.cwd === 'string') cwd = payload.cwd;
        if (typeof payload.source === 'string') source = payload.source;
        if (typeof payload.originator === 'string') originator = payload.originator;
        const ts = parseDate(payload.timestamp ?? obj.timestamp);
        if (ts) createdAt = ts;
      } else if (type === 'turn_context' && typeof payload.model === 'string') {
        model = payload.model;
      }
    }

    return {
      id,
      rolloutPath: filePath,
      createdAt,
      updatedAt: snap.modifiedAt ?? now,
      source,
      originator,
      cwd,
      title: '',
      preview: '',
      tokensUsed: 0,
      gitBranch: null,
      model,
    };
  }

  sanitizeCodexTitle(raw: string, fallback: string): string {
    const single = TextSanitizer.truncate(TextSanitizer.stripMarkdown(raw), 68);
    if (!single || TextSanitizer.isNoiseTitle(single)) {
      return fallback;
    }
    return single;
  }
}

function summarizeCodexFunctionCall(name: string, argumentsJson: string): string {
  try {
    const args = JSON.parse(argumentsJson) as Record<string, unknown>;
    const cmd =
      typeof args.cmd === 'string'
        ? args.cmd
        : typeof args.command === 'string'
          ? args.command
          : null;
    if (cmd) return `$ ${TextSanitizer.truncate(cmd, 90)}`;
    const filePath =
      typeof args.path === 'string'
        ? args.path
        : typeof args.file_path === 'string'
          ? args.file_path
          : null;
    if (filePath) {
      return `${TextSanitizer.friendlyToolName(name)}: ${baseNameCrossPlatform(filePath)}`;
    }
  } catch {
    // ignore
  }
  return `调用 ${TextSanitizer.friendlyToolName(name)}`;
}

function extractCodexMessageText(content: unknown): string | null {
  if (!Array.isArray(content)) return null;
  const parts = content
    .map((c) => (c && typeof c.text === 'string' ? c.text : ''))
    .filter(Boolean);
  const joined = parts.join(' ').trim();
  return joined || null;
}

function canonicalPath(p: string): string {
  try {
    return fs.realpathSync.native(p);
  } catch {
    return path.resolve(p);
  }
}
