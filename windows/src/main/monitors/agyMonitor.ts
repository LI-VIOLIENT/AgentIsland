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
  readTailLines,
} from './fileTailReader';
import {
  fingerprintsEqual,
  getSqliteFileFingerprint,
  rowInt,
  rowString,
  SqliteFileFingerprint,
  SqliteRow,
  tryQuerySqliteReadOnly,
} from './sqliteReadOnly';

interface TranscriptInfo {
  events: AgentEvent[];
  modelName: string | null;
  tokenCount: number;
  latestContextTokens: number;
  activeStepLabel: string | null;
  latestEventSummary: string | null;
  latestIsError: boolean;
}

export function defaultAgyBaseDir(): string {
  const override = process.env.AGY_DATA_DIR;
  if (override && override.trim()) return override.trim();
  const home = process.env.AGENT_ISLAND_TEST_HOME || os.homedir();
  return path.join(home, '.gemini', 'antigravity');
}

export function decodeFileUriToPath(rawUri: string, platform: NodeJS.Platform = process.platform): string {
  const trimmed = rawUri.trim();
  if (!trimmed.toLowerCase().startsWith('file://')) {
    return trimmed;
  }
  try {
    const parsed = new URL(trimmed);
    let p = decodeURIComponent(parsed.pathname);
    // Windows file:///C:/Users/... -> /C:/Users/... -> C:\Users\...
    if (platform === 'win32' && /^\/[a-zA-Z]:/.test(p)) {
      p = p.slice(1).replace(/\//g, '\\');
    } else if (/^\/[a-zA-Z]:/.test(p)) {
      p = p.slice(1);
    }
    return p;
  } catch {
    const stripped = trimmed.replace(/^file:\/\//i, '');
    try {
      return decodeURIComponent(stripped);
    } catch {
      return stripped;
    }
  }
}

export class AgyMonitor {
  public readonly baseDirectory: string;
  private transcriptCache = new ParsedFileCache<TranscriptInfo>();
  private annotationCache = new ParsedFileCache<string>();
  private lastDBFingerprint: SqliteFileFingerprint | null = null;
  private lastDBRows: SqliteRow[] | null = null;

  constructor(baseDirectory = defaultAgyBaseDir()) {
    this.baseDirectory = baseDirectory;
  }

  get databasePath(): string {
    return path.join(this.baseDirectory, 'conversation_summaries.db');
  }

  get databaseExists(): boolean {
    return fs.existsSync(this.databasePath);
  }

  fetchSessions(limit = 20, now: Date = new Date()): MonitoredSession[] | null {
    if (!this.databaseExists) {
      this.lastDBFingerprint = null;
      this.lastDBRows = null;
      return [];
    }

    const currentFp = getSqliteFileFingerprint(this.databasePath);
    let rows: SqliteRow[];
    if (fingerprintsEqual(this.lastDBFingerprint, currentFp) && this.lastDBRows !== null) {
      rows = this.lastDBRows;
    } else {
      const sql = `
        SELECT conversation_id, title, preview, step_count, last_modified_time,
               workspace_uris, status, not_fully_idle, killed,
               last_user_input_time, parent_conversation_id
        FROM conversation_summaries
        ORDER BY last_modified_time DESC
        LIMIT 80
      `;
      const queried = tryQuerySqliteReadOnly(this.databasePath, sql);
      if (queried === null) {
        return null;
      }
      this.lastDBFingerprint = currentFp;
      this.lastDBRows = queried;
      rows = queried;
    }

    if (rows.length === 0) return [];

    const runningSubagentsByParent = new Map<string, number>();
    const topLevelRows: SqliteRow[] = [];

    for (const row of rows) {
      const parentId = (rowString(row, 'parent_conversation_id') ?? '').trim();
      if (!parentId) {
        topLevelRows.push(row);
      } else {
        const status = rowString(row, 'status') ?? '';
        if (status === 'CASCADE_RUN_STATUS_RUNNING') {
          runningSubagentsByParent.set(parentId, (runningSubagentsByParent.get(parentId) ?? 0) + 1);
        }
      }
    }

    const sessions: MonitoredSession[] = [];
    for (const row of topLevelRows.slice(0, limit)) {
      const conversationId = rowString(row, 'conversation_id');
      if (!conversationId) continue;

      const rawTitle = (rowString(row, 'title') ?? '').trim();
      const rawPreview = (rowString(row, 'preview') ?? '').trim();
      const stepCount = rowInt(row, 'step_count') ?? 0;
      const lastModified = parseDate(rowString(row, 'last_modified_time')) ?? now;
      const lastUserInput = parseDate(rowString(row, 'last_user_input_time')) ?? lastModified;
      const workspaceURIsRaw = rowString(row, 'workspace_uris') ?? '';
      const status = rowString(row, 'status') ?? '';
      const killed = (rowInt(row, 'killed') ?? 0) !== 0;

      const workspacePath = this.decodeFirstWorkspacePath(workspaceURIsRaw);
      const rawProject = workspacePath ? baseNameCrossPlatform(workspacePath) : '';
      const projectName = rawProject ? rawProject : null;

      const annotationTitle = this.readAnnotationTitle(conversationId);
      const rawResolvedTitle = firstNonEmpty(
        annotationTitle,
        rawTitle,
        rawPreview,
        projectName,
        'Antigravity 会话'
      );
      const title = TextSanitizer.truncate(TextSanitizer.stripMarkdown(rawResolvedTitle), 68);

      const transcriptPath = path.join(
        this.baseDirectory,
        'brain',
        conversationId,
        '.system_generated',
        'logs',
        'transcript.jsonl'
      );
      const transcriptInfo = this.parseTranscriptTail(transcriptPath, lastModified);

      const subagentCount = runningSubagentsByParent.get(conversationId) ?? 0;
      const isRunning = status === 'CASCADE_RUN_STATUS_RUNNING' || subagentCount > 0;
      const ageSec = (now.getTime() - lastModified.getTime()) / 1000;

      let phase: SessionPhase;
      if (isRunning) {
        phase = 'running';
      } else if (killed || transcriptInfo.latestIsError) {
        phase = ageSec <= 4 * 3600 ? 'error' : 'idle';
      } else if (ageSec <= 24 * 3600) {
        phase = 'completed';
      } else {
        phase = 'idle';
      }

      let statusSummary: string;
      if (isRunning) {
        if (transcriptInfo.activeStepLabel) {
          statusSummary = transcriptInfo.activeStepLabel;
        } else if (subagentCount > 0) {
          statusSummary = `运行中 · ${subagentCount} 个子任务`;
        } else {
          statusSummary = `运行中 · ${stepCount} 步`;
        }
      } else if (phase === 'error') {
        statusSummary = transcriptInfo.latestEventSummary ?? '任务异常或被终止';
      } else {
        const fallbackDone = rawPreview ? TextSanitizer.stripMarkdown(rawPreview) : `已完成 ${stepCount} 步`;
        statusSummary = transcriptInfo.latestEventSummary ?? fallbackDone;
      }

      let compactSummary: string;
      if (isRunning) {
        compactSummary = transcriptInfo.activeStepLabel ?? `第 ${stepCount} 步`;
      } else if (phase === 'error') {
        compactSummary = '出错';
      } else {
        compactSummary = projectName ?? '已完成';
      }

      const agyContextUsage: ContextUsage | null =
        transcriptInfo.latestContextTokens > 0
          ? {
              usedTokens: transcriptInfo.latestContextTokens,
              maxTokens: ContextWindowEstimator.estimate(
                'agy',
                transcriptInfo.modelName,
                transcriptInfo.latestContextTokens
              ),
              isEstimatedMax: true,
            }
          : null;

      sessions.push({
        id: `agy:${conversationId}`,
        rawSessionId: conversationId,
        agent: 'agy',
        title,
        projectName,
        workspacePath,
        gitBranch: null,
        modelName: transcriptInfo.modelName,
        sourceLabel: 'Antigravity',
        phase,
        statusSummary: TextSanitizer.truncate(statusSummary, 100),
        compactSummary: TextSanitizer.truncate(compactSummary, 42),
        progress: {
          completedSteps: stepCount,
          activeStepLabel: isRunning ? (transcriptInfo.activeStepLabel ?? '处理中') : null,
          subagentCount,
          tokenCount:
            transcriptInfo.latestContextTokens > 0
              ? transcriptInfo.latestContextTokens
              : transcriptInfo.tokenCount,
          contextUsage: agyContextUsage,
        },
        recentEvents: transcriptInfo.events,
        startedAt: lastUserInput.toISOString(),
        lastActivityAt: lastModified.toISOString(),
        sourceFilePath: fs.existsSync(transcriptPath) ? transcriptPath : this.databasePath,
      });
    }

    return sessions;
  }

  private decodeFirstWorkspacePath(rawJson: string): string | null {
    if (!rawJson) return null;
    try {
      const uris = JSON.parse(rawJson);
      if (!Array.isArray(uris) || typeof uris[0] !== 'string' || !uris[0]) {
        return null;
      }
      return decodeFileUriToPath(uris[0]);
    } catch {
      return null;
    }
  }

  private readAnnotationTitle(conversationId: string): string | null {
    const filePath = path.join(this.baseDirectory, 'annotations', `${conversationId}.pbtxt`);
    const sig = getFileSignature(filePath);
    if (sig) {
      const cached = this.annotationCache.getIfUnchanged(filePath, sig);
      if (cached !== undefined) {
        return cached || null;
      }
    }
    try {
      const text = fs.readFileSync(filePath, 'utf8');
      const m = text.match(/title:"([^"]+)"/);
      const resolved = m ? m[1].trim() : '';
      if (sig) {
        this.annotationCache.set(resolved, filePath, sig);
      }
      return resolved || null;
    } catch {
      return null;
    }
  }

  private parseTranscriptTail(filePath: string, fallbackDate: Date): TranscriptInfo {
    const sig = getFileSignature(filePath);
    if (sig) {
      const cached = this.transcriptCache.getIfUnchanged(filePath, sig);
      if (cached !== undefined) {
        return cached;
      }
    }

    const empty: TranscriptInfo = {
      events: [],
      modelName: null,
      tokenCount: 0,
      latestContextTokens: 0,
      activeStepLabel: null,
      latestEventSummary: null,
      latestIsError: false,
    };

    const tail = readTailLines(filePath, 65_536);
    if (!tail) return empty;

    const info: TranscriptInfo = { ...empty, events: [] };
    const parsedEvents: AgentEvent[] = [];

    tail.lines.forEach((line, idx) => {
      let obj: Record<string, unknown>;
      try {
        obj = JSON.parse(line);
      } catch {
        return;
      }
      if (!obj || typeof obj !== 'object') return;

      const stepIndex = typeof obj.step_index === 'number' ? obj.step_index : idx;
      const source = typeof obj.source === 'string' ? obj.source : '';
      const type = typeof obj.type === 'string' ? obj.type : '';
      const status = typeof obj.status === 'string' ? obj.status : '';
      const createdAt = parseDate(obj.created_at) ?? fallbackDate;

      if (typeof obj.model === 'string' && obj.model) {
        info.modelName = obj.model;
      }
      const inputTokens = typeof obj.input_tokens === 'number' ? obj.input_tokens : 0;
      const outputTokens = typeof obj.output_tokens === 'number' ? obj.output_tokens : 0;
      const cacheTokens = typeof obj.cache_read_tokens === 'number' ? obj.cache_read_tokens : 0;
      const turnTotal = inputTokens + outputTokens + cacheTokens;
      if (turnTotal > 0) {
        info.latestContextTokens = turnTotal;
        info.tokenCount = Math.max(info.tokenCount, turnTotal);
      }

      if (source === 'USER_EXPLICIT' || type === 'USER_INPUT') {
        const content = (typeof obj.content === 'string' ? obj.content : '').trim();
        if (content) {
          const clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(content), 140);
          parsedEvents.push({
            id: `agy-${stepIndex}-user`,
            timestamp: createdAt.toISOString(),
            kind: 'user',
            title: '用户指令',
            detail: clean,
          });
          info.latestIsError = false;
        }
      } else if (type === 'PLANNER_RESPONSE') {
        const rawResponse = (
          typeof obj.content === 'string'
            ? obj.content
            : typeof obj.response === 'string'
              ? obj.response
              : ''
        ).trim();
        const thinking = (typeof obj.thinking === 'string' ? obj.thinking : '').trim();
        const toolCalls = Array.isArray(obj.tool_calls) ? obj.tool_calls : [];

        if (rawResponse) {
          const clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(rawResponse), 160);
          parsedEvents.push({
            id: `agy-${stepIndex}-resp`,
            timestamp: createdAt.toISOString(),
            kind: 'assistant',
            title: '模型回复',
            detail: clean,
          });
          info.latestEventSummary = clean;
          info.activeStepLabel = null;
        } else if (toolCalls.length > 0) {
          const names = toolCalls
            .map((tc) => (tc && typeof tc.name === 'string' ? TextSanitizer.friendlyToolName(tc.name) : null))
            .filter((n): n is string => Boolean(n));
          const label = names.length > 0 ? names.join('、') : '调用工具';
          parsedEvents.push({
            id: `agy-${stepIndex}-tc`,
            timestamp: createdAt.toISOString(),
            kind: 'tool',
            title: '发起工具调用',
            detail: label,
          });
          info.activeStepLabel = label;
          info.latestEventSummary = label;
        } else if (thinking) {
          const clean = TextSanitizer.truncate(TextSanitizer.stripMarkdown(thinking), 140);
          parsedEvents.push({
            id: `agy-${stepIndex}-think`,
            timestamp: createdAt.toISOString(),
            kind: 'thinking',
            title: '推理思考',
            detail: clean,
          });
          info.activeStepLabel = `思考中: ${TextSanitizer.truncate(clean, 42)}`;
        }
        info.latestIsError = status === 'ERROR';
      } else if (type === 'ERROR_MESSAGE' || status === 'ERROR') {
        const rawContent = typeof obj.content === 'string' ? obj.content : '步骤执行失败';
        const clean = TextSanitizer.cleanAgyToolOutput(rawContent);
        parsedEvents.push({
          id: `agy-${stepIndex}-err`,
          timestamp: createdAt.toISOString(),
          kind: 'error',
          title: '执行错误',
          detail: clean,
        });
        info.latestEventSummary = clean;
        info.latestIsError = true;
      } else if (source === 'MODEL' && type === 'GENERIC') {
        const content = (typeof obj.content === 'string' ? obj.content : '').trim();
        const toolCall = obj.tool_call as Record<string, unknown> | undefined;
        const toolName = toolCall && typeof toolCall.name === 'string' ? toolCall.name : null;
        let summary: string;
        if (toolName) {
          summary = TextSanitizer.friendlyToolName(toolName);
        } else if (content) {
          summary = TextSanitizer.cleanAgyToolOutput(content);
        } else {
          summary = status === 'RUNNING' ? '执行工具步骤' : '工具步骤完成';
        }
        parsedEvents.push({
          id: `agy-${stepIndex}-tool`,
          timestamp: createdAt.toISOString(),
          kind: 'tool',
          title: toolName
            ? TextSanitizer.friendlyToolName(toolName)
            : status === 'RUNNING'
              ? '工具执行中'
              : '工具结果',
          detail: summary,
        });
        if (status === 'RUNNING') {
          info.activeStepLabel = summary;
        } else if (!info.latestEventSummary) {
          info.latestEventSummary = summary;
        }
        info.latestIsError = false;
      }
    });

    info.events = parsedEvents.slice(-15);
    if (sig) {
      this.transcriptCache.set(info, filePath, sig);
    }
    return info;
  }
}

function firstNonEmpty(...values: Array<string | null | undefined>): string {
  for (const v of values) {
    if (v && v.trim()) return v.trim();
  }
  return '';
}
