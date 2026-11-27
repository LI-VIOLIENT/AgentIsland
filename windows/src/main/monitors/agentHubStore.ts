import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';
import {
  AgentFilter,
  AgentKind,
  DataSourceHealth,
  MonitoredSession,
  SessionPhase,
} from '../../shared/types';
import { SettingsStore } from '../settingsStore';
import { AgyMonitor } from './agyMonitor';
import { ClaudeCodeMonitor } from './claudeMonitor';
import { CodexMonitor } from './codexMonitor';

export interface AgentTransitionEvent {
  session: MonitoredSession;
  from: SessionPhase;
  to: SessionPhase;
}

export class AgentHubStore extends EventEmitter {
  public sessions: MonitoredSession[] = [];
  public unreadSessionIds = new Set<string>();
  public selectedFilter: AgentFilter = 'all';
  public inspectedSessionId: string | null = null;
  public lastUpdatedAt: Date = new Date();
  public health: DataSourceHealth = {
    agyAvailable: false,
    codexAvailable: false,
    claudeAvailable: false,
  };

  private lastSessionsByAgent: Partial<Record<AgentKind, MonitoredSession[]>> = {};
  private previousPhaseById = new Map<string, SessionPhase>();
  private pendingAcknowledgeOnExitId: string | null = null;
  private hasSeededInitialState = false;
  private pollTimer: ReturnType<typeof setInterval> | null = null;
  private currentPollIntervalMs = 5000;
  private watchers: fs.FSWatcher[] = [];
  private debounceTimer: ReturnType<typeof setTimeout> | null = null;
  private isRefreshing = false;

  constructor(
    private readonly settings: SettingsStore,
    private readonly agyMonitor: AgyMonitor = new AgyMonitor(),
    private readonly codexMonitor: CodexMonitor = new CodexMonitor(),
    private readonly claudeMonitor: ClaudeCodeMonitor = new ClaudeCodeMonitor()
  ) {
    super();
  }

  start(): void {
    this.refreshNow();
    this.installFilesystemWatchers();
    this.schedulePollTimer(3000);
  }

  stop(): void {
    if (this.pollTimer) {
      clearInterval(this.pollTimer);
      this.pollTimer = null;
    }
    if (this.debounceTimer) {
      clearTimeout(this.debounceTimer);
      this.debounceTimer = null;
    }
    for (const w of this.watchers) {
      try {
        w.close();
      } catch {
        // ignore
      }
    }
    this.watchers = [];
  }

  private schedulePollTimer(intervalMs: number): void {
    if (this.pollTimer && Math.abs(this.currentPollIntervalMs - intervalMs) < 100) {
      return;
    }
    this.currentPollIntervalMs = intervalMs;
    if (this.pollTimer) {
      clearInterval(this.pollTimer);
    }
    this.pollTimer = setInterval(() => {
      this.refreshNow();
    }, intervalMs);
  }

  private isUnacknowledged(session: MonitoredSession): boolean {
    const ackAt = this.settings.data.acknowledgedActivityById[session.id];
    if (ackAt === undefined) return true;
    const actSec = Date.parse(session.lastActivityAt) / 1000;
    return actSec > ackAt + 1.0;
  }

  get visibleSessions(): MonitoredSession[] {
    const nowMs = this.lastUpdatedAt.getTime();
    const activeOnly = this.sessions.filter((session) => {
      if (session.id === this.inspectedSessionId) return true;
      const ageSec = (nowMs - Date.parse(session.lastActivityAt)) / 1000;
      switch (session.phase) {
        case 'running':
          return true;
        case 'completed':
          return (
            this.isUnacknowledged(session) &&
            this.unreadSessionIds.has(session.id) &&
            ageSec <= 24 * 3600
          );
        case 'error':
          return this.isUnacknowledged(session) && ageSec <= 4 * 3600;
        case 'idle':
          return false;
      }
    });

    if (this.settings.data.displayMode === 'primary') {
      return activeOnly.slice(0, 1);
    }
    return activeOnly;
  }

  get recentHistorySessions(): MonitoredSession[] {
    return this.sessions;
  }

  get filteredVisibleSessions(): MonitoredSession[] {
    return this.visibleSessions.filter(
      (s) => this.selectedFilter === 'all' || s.agent === this.selectedFilter
    );
  }

  countFor(filter: AgentFilter): number {
    if (filter === 'all') return this.visibleSessions.length;
    return this.visibleSessions.filter((s) => s.agent === filter).length;
  }

  runningCount(filter: AgentFilter = 'all'): number {
    return this.visibleSessions.filter(
      (s) => (filter === 'all' || s.agent === filter) && s.phase === 'running'
    ).length;
  }

  get unacknowledgedTerminalCount(): number {
    return this.visibleSessions.filter(
      (s) => s.phase === 'completed' || s.phase === 'error'
    ).length;
  }

  get inspectedSession(): MonitoredSession | null {
    if (!this.inspectedSessionId) return null;
    return this.sessions.find((s) => s.id === this.inspectedSessionId) ?? null;
  }

  setFilter(filter: AgentFilter): void {
    this.selectedFilter = filter;
    this.emit('change');
  }

  inspectSession(sessionId: string | null): void {
    if (this.pendingAcknowledgeOnExitId && this.pendingAcknowledgeOnExitId !== sessionId) {
      this.acknowledgeAndHide(this.pendingAcknowledgeOnExitId, false);
      this.pendingAcknowledgeOnExitId = null;
    }

    this.inspectedSessionId = sessionId;
    if (sessionId) {
      const session = this.sessions.find((s) => s.id === sessionId);
      if (session && (session.phase === 'completed' || session.phase === 'error')) {
        this.unreadSessionIds.delete(sessionId);
        this.pendingAcknowledgeOnExitId = sessionId;
      }
    }
    this.emit('change');
  }

  finishInspectingSession(): void {
    const currentId = this.inspectedSessionId;
    this.inspectedSessionId = null;
    const ackId = this.pendingAcknowledgeOnExitId ?? currentId;
    if (ackId) {
      const session = this.sessions.find((s) => s.id === ackId);
      if (session && (session.phase === 'completed' || session.phase === 'error')) {
        this.acknowledgeAndHide(ackId, false);
      }
    }
    this.pendingAcknowledgeOnExitId = null;
    this.emit('change');
  }

  acknowledgeAndHide(sessionId: string, emitChange = true): void {
    this.unreadSessionIds.delete(sessionId);
    if (this.pendingAcknowledgeOnExitId === sessionId) {
      this.pendingAcknowledgeOnExitId = null;
    }
    if (this.inspectedSessionId === sessionId) {
      this.inspectedSessionId = null;
    }
    const found = this.sessions.find((s) => s.id === sessionId);
    const tsSec = found ? Date.parse(found.lastActivityAt) / 1000 : Date.now() / 1000;
    this.settings.recordAcknowledged(sessionId, tsSec);
    if (emitChange) {
      this.emit('change');
    }
  }

  acknowledgeAllTerminal(): void {
    const targets = this.visibleSessions.filter(
      (s) => s.phase === 'completed' || s.phase === 'error'
    );
    for (const s of targets) {
      this.acknowledgeAndHide(s.id, false);
    }
    this.emit('change');
  }

  refreshNow(): void {
    if (this.isRefreshing) return;
    this.isRefreshing = true;
    try {
      const cfg = this.settings.data;
      const agyResult = cfg.monitorAgy ? this.agyMonitor.fetchSessions(20) : [];
      const codexResult = cfg.monitorCodex ? this.codexMonitor.fetchSessions(20) : [];
      const claudeResult = cfg.monitorClaude
        ? this.claudeMonitor.fetchSessions(20, cfg.hideCindyInternalBots)
        : [];

      const health: DataSourceHealth = {
        agyAvailable: this.agyMonitor.databaseExists,
        codexAvailable: this.codexMonitor.dataSourceExists,
        claudeAvailable: this.claudeMonitor.dataSourceExists,
      };

      this.mergeMonitorResults(agyResult, codexResult, claudeResult, health);
    } finally {
      this.isRefreshing = false;
    }
  }

  mergeMonitorResults(
    agyResult: MonitoredSession[] | null,
    codexResult: MonitoredSession[] | null,
    claudeResult: MonitoredSession[] | null,
    health?: DataSourceHealth,
    now: Date = new Date()
  ): void {
    if (agyResult !== null) {
      this.lastSessionsByAgent.agy = agyResult;
    }
    if (codexResult !== null) {
      this.lastSessionsByAgent.codex = codexResult;
    }
    if (claudeResult !== null) {
      this.lastSessionsByAgent.claude = claudeResult;
    }

    const cfg = this.settings.data;
    const merged: MonitoredSession[] = [];
    if (cfg.monitorAgy && this.lastSessionsByAgent.agy) merged.push(...this.lastSessionsByAgent.agy);
    if (cfg.monitorCodex && this.lastSessionsByAgent.codex) merged.push(...this.lastSessionsByAgent.codex);
    if (cfg.monitorClaude && this.lastSessionsByAgent.claude) merged.push(...this.lastSessionsByAgent.claude);

    this.applyScannedSessions(merged, health, now);
  }

  applyScannedSessions(
    scanned: MonitoredSession[],
    health?: DataSourceHealth,
    now: Date = new Date()
  ): void {
    let changed = false;
    if (
      health &&
      (health.agyAvailable !== this.health.agyAvailable ||
        health.codexAvailable !== this.health.codexAvailable ||
        health.claudeAvailable !== this.health.claudeAvailable)
    ) {
      this.health = health;
      changed = true;
    }

    const transitions: AgentTransitionEvent[] = [];
    for (const session of scanned) {
      const unacked = this.isUnacknowledged(session);
      const ageSec = (now.getTime() - Date.parse(session.lastActivityAt)) / 1000;
      if (!this.hasSeededInitialState) {
        if (session.phase === 'completed' && unacked && ageSec <= 30 * 60) {
          this.unreadSessionIds.add(session.id);
        }
      } else {
        const prev = this.previousPhaseById.get(session.id);
        if (prev === 'running' && (session.phase === 'completed' || session.phase === 'error')) {
          if (session.phase === 'completed') {
            this.unreadSessionIds.add(session.id);
          }
          transitions.push({ session, from: 'running', to: session.phase });
        } else if (
          (session.phase === 'completed' || session.phase === 'error') &&
          unacked &&
          prev !== session.phase
        ) {
          if (session.phase === 'completed') {
            this.unreadSessionIds.add(session.id);
          }
          transitions.push({ session, from: prev ?? 'idle', to: session.phase });
        } else if (prev === undefined && session.phase === 'running') {
          transitions.push({ session, from: 'idle', to: session.phase });
        } else if (session.phase === 'running' && this.pendingAcknowledgeOnExitId === session.id) {
          this.pendingAcknowledgeOnExitId = null;
        }
      }
      this.previousPhaseById.set(session.id, session.phase);
    }
    this.hasSeededInitialState = true;

    const sortRank = (p: SessionPhase): number => {
      switch (p) {
        case 'running':
          return 0;
        case 'error':
          return 1;
        case 'completed':
          return 2;
        case 'idle':
          return 3;
      }
    };

    const sorted = [...scanned].sort((lhs, rhs) => {
      const lRun = lhs.phase === 'running';
      const rRun = rhs.phase === 'running';
      if (lRun !== rRun) return lRun ? -1 : 1;

      const lAtt = this.unreadSessionIds.has(lhs.id) || lhs.phase === 'error';
      const rAtt = this.unreadSessionIds.has(rhs.id) || rhs.phase === 'error';
      if (lAtt !== rAtt) return lAtt ? -1 : 1;

      const lTime = Date.parse(lhs.lastActivityAt);
      const rTime = Date.parse(rhs.lastActivityAt);
      if (lTime !== rTime) return rTime - lTime;
      return sortRank(lhs.phase) - sortRank(rhs.phase);
    });

    if (JSON.stringify(sorted) !== JSON.stringify(this.sessions)) {
      this.sessions = sorted;
      this.lastUpdatedAt = now;
      changed = true;
    }

    const anyRunning = sorted.some((s) => s.phase === 'running');
    if (this.pollTimer) {
      this.schedulePollTimer(anyRunning ? 2000 : 5000);
    }

    if (changed) {
      this.emit('change');
    }

    for (const ev of transitions) {
      this.emit('transition', ev);
    }
  }

  private installFilesystemWatchers(): void {
    const targets = [
      this.agyMonitor.baseDirectory,
      this.codexMonitor.baseDirectory,
      this.codexMonitor.sessionsDirectoryPath,
      this.claudeMonitor.projectsDirectoryPath,
    ];

    for (const target of targets) {
      try {
        if (!fs.existsSync(target)) continue;
        const watcher = fs.watch(target, { persistent: false }, () => {
          this.scheduleDebouncedRefresh();
        });
        watcher.on('error', () => {
          // Swallow transient Windows EPERM / directory removal errors
        });
        this.watchers.push(watcher);
      } catch {
        // Ignore unavailable directories
      }
    }
  }

  private scheduleDebouncedRefresh(): void {
    if (this.debounceTimer) {
      clearTimeout(this.debounceTimer);
    }
    this.debounceTimer = setTimeout(() => {
      this.debounceTimer = null;
      this.refreshNow();
    }, 400);
  }
}
