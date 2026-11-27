import { app, ipcMain, shell } from 'electron';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import {
  AgentFilter,
  AppSettingsData,
  IPC_CHANNELS,
  IslandCompactReminder,
  IslandDisplayState,
  IslandPillSnapshot,
  IslandSessionViewModel,
  MonitoredSession,
} from '../shared/types';
import { AgentHubStore, AgentTransitionEvent } from './monitors/agentHubStore';
import { AgyMonitor } from './monitors/agyMonitor';
import { ClaudeCodeMonitor } from './monitors/claudeMonitor';
import { CodexMonitor } from './monitors/codexMonitor';
import { HostAppNavigator, HostShellAdapter } from './monitors/hostAppNavigator';
import { NotificationService } from './notifications';
import { SettingsStore } from './settingsStore';
import { DetailWindowController } from './windows/detailWindow';
import { IslandWindowManager } from './windows/islandWindow';
import { SettingsWindowController } from './windows/settingsWindow';
import { TrayController } from './windows/trayMenu';

// CLI dump mode (no GUI)
if (process.argv.includes('--dump-sessions')) {
  const agy = new AgyMonitor().fetchSessions(10) ?? [];
  const codex = new CodexMonitor().fetchSessions(10) ?? [];
  const claude = new ClaudeCodeMonitor().fetchSessions(10, true);
  console.log(JSON.stringify([...agy, ...codex, ...claude], null, 2));
  process.exit(0);
}

const configDir =
  process.env.AGENT_ISLAND_CONFIG_DIR ||
  path.join(app.getPath('userData'), 'AgentIsland');

const settingsStore = new SettingsStore(configDir);
const hubStore = new AgentHubStore(settingsStore);

const shellAdapter: HostShellAdapter = {
  openExternal: (url) => shell.openExternal(url),
  openPath: (target) => shell.openPath(target),
  showItemInFolder: (target) => shell.showItemInFolder(target),
};

function resolveAppFile(...segments: string[]): string {
  return path.resolve(__dirname, '..', '..', ...segments);
}

const preloadPath = resolveAppFile('dist-main', 'preload', 'preload.js');
const islandHtml = resolveAppFile('dist-renderer', 'island', 'index.html');
const settingsHtml = resolveAppFile('dist-renderer', 'settings', 'index.html');
const detailHtml = resolveAppFile('dist-renderer', 'detail', 'index.html');
const trayIconPath = resolveAppFile('assets', 'tray-icon.png');
const appIconPath = resolveAppFile('assets', 'icon.ico');

let isExpanded = false;
let transientRevealSessionId: string | null = null;
let transientRevealTimer: ReturnType<typeof setTimeout> | null = null;
let compactReminder: IslandCompactReminder | null = null;
let reminderTimer: ReturnType<typeof setTimeout> | null = null;
let hoverExpandTimer: ReturnType<typeof setTimeout> | null = null;
let hoverCollapseTimer: ReturnType<typeof setTimeout> | null = null;
let expandedViaHover = false;
let hoverCooldownUntilMs = 0;

let settingsWindow: SettingsWindowController;
let detailWindow: DetailWindowController;
let islandManager: IslandWindowManager;
let trayController: TrayController;
let notificationService: NotificationService;

function toViewModel(session: MonitoredSession, isUnread: boolean): IslandSessionViewModel {
  const mappedPhase: IslandSessionViewModel['phase'] =
    session.phase === 'idle' ? 'completed' : session.phase;
  return {
    sessionId: session.id,
    rawSessionId: session.rawSessionId,
    agent: session.agent,
    title: session.title,
    projectName: session.projectName,
    detail: session.statusSummary,
    compactDetail: session.compactSummary,
    phase: mappedPhase,
    attention: isUnread || session.phase === 'error',
    startedAtMs: Date.parse(session.startedAt) || Date.now(),
    lastActivityAtMs: Date.parse(session.lastActivityAt) || Date.now(),
    contextUsage: session.progress.contextUsage,
    sourceLabel: session.sourceLabel ?? session.agent,
    workspacePath: session.workspacePath,
    gitBranch: session.gitBranch,
    modelName: session.modelName,
    progress: session.progress,
    recentEvents: session.recentEvents,
  };
}

function buildDisplayState(): IslandDisplayState {
  const allVisible = hubStore.visibleSessions;
  const activeList = hubStore.filteredVisibleSessions;
  const unread = hubStore.unreadSessionIds;

  const transientSession = transientRevealSessionId
    ? hubStore.sessions.find((s) => s.id === transientRevealSessionId) ?? null
    : null;
  const isTransientActive = !isExpanded && transientSession !== null;

  const rendered = isTransientActive && transientSession ? [transientSession] : activeList;
  const sessions = rendered.map((s) => toViewModel(s, unread.has(s.id)));
  const historySessions = hubStore.recentHistorySessions.map((s) =>
    toViewModel(s, unread.has(s.id))
  );

  const runningCount = allVisible.filter((s) => s.phase === 'running').length;
  const unreadCompletedCount = allVisible.filter(
    (s) => (s.phase === 'completed' && unread.has(s.id)) || s.phase === 'error'
  ).length;

  const firstSession =
    sessions[0] ?? (allVisible[0] ? toViewModel(allVisible[0], unread.has(allVisible[0].id)) : null);

  const pillSnapshot: IslandPillSnapshot = {
    priorityId: firstSession?.sessionId ?? null,
    priorityStatus: firstSession?.phase ?? 'idle',
    priorityTitle: firstSession?.title ?? '',
    prioritySubtitle: firstSession?.compactDetail ?? '',
    sessionCount: allVisible.length,
    runningSessionCount: runningCount,
    unreadCompletedCount,
    attentionCount: unreadCompletedCount,
  };

  const filterCounts: Record<AgentFilter, number> = {
    all: hubStore.countFor('all'),
    agy: hubStore.countFor('agy'),
    codex: hubStore.countFor('codex'),
    claude: hubStore.countFor('claude'),
  };

  const effectiveExpanded = isExpanded || isTransientActive;
  let displaySurface: IslandDisplayState['displaySurface'] = 'collapsed';
  if (isTransientActive) displaySurface = 'transientCard';
  else if (!isExpanded) displaySurface = 'collapsed';
  else if (hubStore.inspectedSession) displaySurface = 'detail';
  else displaySurface = 'sessionList';

  const inspectedVm = hubStore.inspectedSession
    ? toViewModel(hubStore.inspectedSession, unread.has(hubStore.inspectedSession.id))
    : null;

  return {
    visible: settingsStore.data.islandVisible,
    expanded: effectiveExpanded,
    displaySurface,
    compactReminder: effectiveExpanded ? null : compactReminder,
    pillSnapshot,
    sessions,
    allVisibleCount: allVisible.length,
    historySessions,
    selectedFilter: hubStore.selectedFilter,
    filterCounts,
    inspectedSession: inspectedVm,
    soundEnabled: settingsStore.data.soundEnabled,
    mascotSkin: settingsStore.data.mascotSkin,
    contextWarningTokens: settingsStore.data.contextWarningTokens,
    contextDangerTokens: settingsStore.data.contextDangerTokens,
    updatedAtMs: hubStore.lastUpdatedAt.getTime(),
    health: hubStore.health,
    settings: settingsStore.data,
  };
}

function broadcastState(): void {
  const state = buildDisplayState();
  islandManager?.applyState(state);
  settingsWindow?.broadcastState(state);
  detailWindow?.broadcastState(state);
  trayController?.update(state);
}

function expandIsland(sessionId?: string, displayId?: number, viaHover = false): void {
  if (hoverExpandTimer) clearTimeout(hoverExpandTimer);
  if (hoverCollapseTimer) clearTimeout(hoverCollapseTimer);
  dismissTransientReveal(false);
  expandedViaHover = viaHover;
  if (typeof displayId === 'number') {
    islandManager?.setExpandedDisplayId(displayId);
  }
  if (sessionId) {
    hubStore.inspectSession(sessionId);
  }
  isExpanded = true;
  broadcastState();
}

function collapseIsland(setCooldown = true): void {
  if (hoverExpandTimer) clearTimeout(hoverExpandTimer);
  if (hoverCollapseTimer) clearTimeout(hoverCollapseTimer);
  expandedViaHover = false;
  islandManager?.setExpandedDisplayId(null);
  isExpanded = false;
  if (setCooldown) {
    hoverCooldownUntilMs = Date.now() + 350;
  }
  hubStore.finishInspectingSession();
  broadcastState();
}

function dismissTransientReveal(acknowledge: boolean): void {
  if (transientRevealTimer) {
    clearTimeout(transientRevealTimer);
    transientRevealTimer = null;
  }
  if (transientRevealSessionId) {
    const id = transientRevealSessionId;
    transientRevealSessionId = null;
    if (acknowledge) {
      hubStore.acknowledgeAndHide(id);
    }
    broadcastState();
  }
}

function showTransientReveal(sessionId: string, durationMs: number): void {
  if (transientRevealTimer) clearTimeout(transientRevealTimer);
  transientRevealSessionId = sessionId;
  broadcastState();
  transientRevealTimer = setTimeout(() => {
    dismissTransientReveal(false);
  }, durationMs);
}

function showCompactReminder(phase: 'completed' | 'error', durationMs: number): void {
  if (reminderTimer) clearTimeout(reminderTimer);
  compactReminder = { phase, until: Date.now() + durationMs };
  broadcastState();
  reminderTimer = setTimeout(() => {
    compactReminder = null;
    broadcastState();
  }, durationMs);
}

function handleTransition(ev: AgentTransitionEvent): void {
  const { session, from, to } = ev;
  const cfg = settingsStore.data;

  if (to === 'completed') {
    if (cfg.soundEnabled && cfg.soundComplete !== 'none') {
      islandManager.playSound(cfg.soundComplete);
    }
    if (cfg.subtleReminders || isExpanded) {
      showCompactReminder('completed', 3500);
    } else {
      showTransientReveal(session.id, 6000);
    }
    if (cfg.notificationsEnabled) {
      notificationService.postSessionAlert(session, false);
    }
  } else if (to === 'error') {
    if (cfg.soundEnabled && cfg.soundError !== 'none') {
      islandManager.playSound(cfg.soundError);
    }
    if (cfg.subtleReminders || isExpanded) {
      showCompactReminder('error', 4500);
    } else {
      showTransientReveal(session.id, 10_000);
    }
    if (cfg.notificationsEnabled) {
      notificationService.postSessionAlert(session, true);
    }
  } else if (to === 'running' && from !== 'running') {
    if (transientRevealSessionId === session.id) {
      dismissTransientReveal(false);
    }
    if (cfg.soundEnabled && cfg.soundStart !== 'none') {
      islandManager.playSound(cfg.soundStart);
    }
  }
}

function handleIslandAction(payload: Record<string, unknown>): void {
  const type = typeof payload.type === 'string' ? payload.type : '';
  const displayId = typeof payload.displayId === 'number' ? payload.displayId : undefined;
  const sessionId = typeof payload.sessionId === 'string' ? payload.sessionId : undefined;

  switch (type) {
    case 'expand':
      expandIsland(undefined, displayId, false);
      break;
    case 'collapse':
      collapseIsland(true);
      break;
    case 'outside-click':
      if (transientRevealSessionId) {
        dismissTransientReveal(false);
        hoverCooldownUntilMs = Date.now() + 350;
      } else if (isExpanded) {
        collapseIsland(true);
      }
      break;
    case 'hover': {
      const inside = Boolean(payload.inside);
      if (inside) {
        if (hoverCollapseTimer) {
          clearTimeout(hoverCollapseTimer);
          hoverCollapseTimer = null;
        }
        if (
          !isExpanded &&
          !transientRevealSessionId &&
          Date.now() >= hoverCooldownUntilMs &&
          settingsStore.data.hoverToExpand
        ) {
          if (hoverExpandTimer) clearTimeout(hoverExpandTimer);
          hoverExpandTimer = setTimeout(() => {
            if (!isExpanded && Date.now() >= hoverCooldownUntilMs) {
              expandIsland(undefined, displayId, true);
            }
          }, 450);
        }
      } else {
        if (hoverExpandTimer) {
          clearTimeout(hoverExpandTimer);
          hoverExpandTimer = null;
        }
        hoverCooldownUntilMs = 0;
        if (isExpanded && expandedViaHover && !hubStore.inspectedSessionId) {
          if (hoverCollapseTimer) clearTimeout(hoverCollapseTimer);
          hoverCollapseTimer = setTimeout(() => {
            if (isExpanded && expandedViaHover) {
              collapseIsland(false);
            }
          }, 180);
        }
      }
      break;
    }
    case 'focus-session':
      if (sessionId) {
        if (transientRevealTimer) clearTimeout(transientRevealTimer);
        transientRevealSessionId = null;
        hubStore.inspectSession(sessionId);
        if (!isExpanded) {
          isExpanded = true;
          if (typeof displayId === 'number') islandManager.setExpandedDisplayId(displayId);
        }
        broadcastState();
      }
      break;
    case 'back-to-list':
      hubStore.finishInspectingSession();
      broadcastState();
      break;
    case 'select-filter':
      if (typeof payload.filter === 'string') {
        const f = payload.filter as AgentFilter;
        if (['all', 'agy', 'codex', 'claude'].includes(f)) {
          hubStore.setFilter(f);
          broadcastState();
        }
      }
      break;
    case 'dismiss-session':
      if (sessionId) {
        if (transientRevealSessionId === sessionId) {
          dismissTransientReveal(true);
        } else {
          hubStore.acknowledgeAndHide(sessionId);
          broadcastState();
        }
      }
      break;
    case 'mark-all-read':
      hubStore.acknowledgeAllTerminal();
      broadcastState();
      break;
    case 'toggle-sound':
      settingsStore.update({ soundEnabled: !settingsStore.data.soundEnabled });
      broadcastState();
      break;
    case 'refresh-now':
      hubStore.refreshNow();
      break;
    case 'open-settings':
      collapseIsland(false);
      settingsWindow.show();
      break;
    case 'open-host-app':
      if (sessionId) {
        const s = hubStore.sessions.find((x) => x.id === sessionId);
        if (s) {
          void HostAppNavigator.openSession(s, shellAdapter);
          if (s.phase === 'completed' || s.phase === 'error') {
            hubStore.acknowledgeAndHide(s.id);
          }
          collapseIsland(true);
        }
      }
      break;
    case 'open-workspace':
      if (sessionId) {
        const s = hubStore.sessions.find((x) => x.id === sessionId);
        if (s) {
          void HostAppNavigator.revealWorkspace(s, shellAdapter);
        }
      }
      break;
    case 'open-detail-window':
      if (sessionId) {
        collapseIsland(false);
        detailWindow.show(sessionId);
      }
      break;
  }
}

function setupE2EHarnessIfEnabled(): void {
  if (process.env.AGENT_ISLAND_E2E_HARNESS !== '1') return;
  const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
  rl.on('line', async (line) => {
    let req: { id: number; cmd: string; args?: Record<string, unknown> };
    try {
      req = JSON.parse(line);
    } catch {
      return;
    }
    try {
      let result: unknown = null;
      switch (req.cmd) {
        case 'get-status':
          result = {
            settingsVisible: settingsWindow.isVisible,
            detailVisible: detailWindow.isVisible,
            islandCount: islandManager.windows.length,
            islandVisibleCount: islandManager.windows.filter((w) => w.isVisible()).length,
            state: buildDisplayState(),
          };
          break;
        case 'close-settings':
          settingsWindow.browserWindow?.close();
          result = { settingsVisible: settingsWindow.isVisible };
          break;
        case 'reopen-second-instance':
          settingsWindow.show();
          result = { settingsVisible: settingsWindow.isVisible };
          break;
        case 'close-detail':
          detailWindow.browserWindow?.close();
          result = { detailVisible: detailWindow.isVisible };
          break;
        case 'island-eval': {
          const w = islandManager.windows[0];
          const code = String(req.args?.code ?? 'null');
          result = w ? await w.webContents.executeJavaScript(code) : null;
          break;
        }
        case 'settings-eval': {
          const w = settingsWindow.browserWindow;
          const code = String(req.args?.code ?? 'null');
          result = w ? await w.webContents.executeJavaScript(code) : null;
          break;
        }
        case 'refresh-now':
          hubStore.refreshNow();
          result = { ok: true };
          break;
        case 'quit':
          result = { quitting: true };
          process.stdout.write(JSON.stringify({ id: req.id, ok: true, result }) + '\n');
          app.quit();
          return;
      }
      process.stdout.write(JSON.stringify({ id: req.id, ok: true, result }) + '\n');
    } catch (err) {
      process.stdout.write(
        JSON.stringify({ id: req.id, ok: false, error: String(err) }) + '\n'
      );
    }
  });
}

// Single-instance guard: launching again activates and directly opens Settings
const gotLock =
  process.env.AGENT_ISLAND_E2E_HARNESS === '1' ? true : app.requestSingleInstanceLock();
if (!gotLock) {
  app.quit();
} else {
  app.on('second-instance', () => {
    settingsWindow?.show();
  });

  app.on('window-all-closed', () => {
    // Keep alive in system tray + top island even when Settings/Detail windows are closed
  });

  app.on('before-quit', () => {
    hubStore.stop();
    if (transientRevealTimer) clearTimeout(transientRevealTimer);
    if (reminderTimer) clearTimeout(reminderTimer);
    if (hoverExpandTimer) clearTimeout(hoverExpandTimer);
    if (hoverCollapseTimer) clearTimeout(hoverCollapseTimer);
    settingsWindow?.setQuitting(true);
    detailWindow?.setQuitting(true);
    islandManager?.setQuitting(true);
    notificationService?.dispose();
    trayController?.destroy();
    islandManager?.destroyAll();
    settingsWindow?.destroy();
    detailWindow?.destroy();
  });

  process.on('uncaughtException', (err) => {
    console.error('[AgentIsland uncaughtException]', err);
  });
  process.on('unhandledRejection', (reason) => {
    console.error('[AgentIsland unhandledRejection]', reason);
  });

  void app.whenReady().then(() => {
    notificationService = new NotificationService((sessionId) => {
      settingsStore.update({ islandVisible: true });
      expandIsland(sessionId);
    });

    settingsWindow = new SettingsWindowController(
      preloadPath,
      settingsHtml,
      appIconPath,
      buildDisplayState
    );

    detailWindow = new DetailWindowController(
      preloadPath,
      detailHtml,
      appIconPath,
      buildDisplayState
    );

    islandManager = new IslandWindowManager(preloadPath, islandHtml, settingsStore, () => {
      if (isExpanded) collapseIsland(true);
    });

    trayController = new TrayController(trayIconPath, {
      onToggleExpand: () => {
        if (!settingsStore.data.islandVisible) {
          settingsStore.update({ islandVisible: true });
        }
        if (isExpanded) collapseIsland(true);
        else expandIsland();
      },
      onToggleVisible: () => {
        const next = !settingsStore.data.islandVisible;
        settingsStore.update({ islandVisible: next });
        if (!next) collapseIsland(false);
        broadcastState();
      },
      onRefreshNow: () => hubStore.refreshNow(),
      onOpenSettings: () => settingsWindow.show(),
      onQuit: () => app.quit(),
    });

    if (process.env.AGENT_ISLAND_E2E_HARNESS !== '1') {
      trayController.init();
    }

    ipcMain.handle(IPC_CHANNELS.GET_STATE, () => buildDisplayState());

    ipcMain.on(IPC_CHANNELS.ISLAND_ACTION, (_event, payload: Record<string, unknown>) => {
      if (payload && typeof payload === 'object') {
        handleIslandAction(payload);
      }
    });

    ipcMain.on(IPC_CHANNELS.ISLAND_MOUSE_CAPTURE, (event, capture: boolean) => {
      islandManager.setMouseCaptureForWindow(event.sender.id, Boolean(capture));
    });

    ipcMain.on(IPC_CHANNELS.ISLAND_RESIZE_FRAME, (_event, payload) => {
      if (payload && typeof payload === 'object') {
        islandManager.handleInteractiveResize(payload);
      }
    });

    ipcMain.handle(IPC_CHANNELS.SETTINGS_UPDATE, (_event, patch: Partial<AppSettingsData>) => {
      const prevLogin = settingsStore.data.launchAtLogin;
      const updated = settingsStore.update(patch);
      if (typeof patch.launchAtLogin === 'boolean' && patch.launchAtLogin !== prevLogin) {
        try {
          if (process.platform === 'win32' || process.platform === 'darwin') {
            app.setLoginItemSettings({
              openAtLogin: patch.launchAtLogin,
              args: ['--autostart'],
            });
          }
        } catch {
          // ignore
        }
      }
      broadcastState();
      return updated;
    });

    ipcMain.handle(
      IPC_CHANNELS.SETTINGS_ACTION,
      (_event, action: string, payload: Record<string, unknown>) => {
        switch (action) {
          case 'refresh-now':
            hubStore.refreshNow();
            return { ok: true };
          case 'reset-layout':
            settingsStore.resetLayoutPreferences();
            broadcastState();
            return { ok: true };
          case 'toggle-island-expand':
            if (!settingsStore.data.islandVisible) {
              settingsStore.update({ islandVisible: true });
            }
            if (isExpanded) collapseIsland(true);
            else expandIsland();
            return { ok: true };
          case 'preview-sound':
            if (typeof payload.soundId === 'string') {
              islandManager.playSound(payload.soundId);
            }
            return { ok: true };
          case 'open-host-app':
            if (typeof payload.sessionId === 'string') {
              const s = hubStore.sessions.find((x) => x.id === payload.sessionId);
              if (s) void HostAppNavigator.openSession(s, shellAdapter);
            }
            return { ok: true };
          case 'open-workspace':
            if (typeof payload.sessionId === 'string') {
              const s = hubStore.sessions.find((x) => x.id === payload.sessionId);
              if (s) void HostAppNavigator.revealWorkspace(s, shellAdapter);
            }
            return { ok: true };
          case 'locate-in-island':
            if (typeof payload.sessionId === 'string') {
              settingsStore.update({ islandVisible: true });
              expandIsland(payload.sessionId);
            }
            return { ok: true };
          case 'quit':
            app.quit();
            return { ok: true };
          default:
            return { ok: false };
        }
      }
    );

    hubStore.on('change', () => broadcastState());
    hubStore.on('transition', (ev: AgentTransitionEvent) => handleTransition(ev));
    hubStore.start();
    broadcastState();

    // Open Settings directly on manual click/launch (unless started silently at OS login)
    const launchedQuietly =
      process.argv.includes('--autostart') || process.argv.includes('--background');
    if (!launchedQuietly || process.argv.includes('--open-settings')) {
      settingsWindow.show();
    }

    setupE2EHarnessIfEnabled();

    // Prevent unused import warning for os
    void os.platform();
  });
}
