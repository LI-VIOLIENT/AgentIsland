export type AgentKind = 'agy' | 'codex' | 'claude';
export type AgentFilter = 'all' | AgentKind;
export type SessionPhase = 'running' | 'completed' | 'error' | 'idle';
export type AgentEventKind = 'user' | 'assistant' | 'tool' | 'thinking' | 'status' | 'error';
export type ContextUsageLevel = 'normal' | 'warning' | 'danger';
export type IslandDisplayMode = 'activeAndRecent' | 'active' | 'primary' | 'all';
export type IslandDisplayTarget = 'allDisplays' | 'primaryOnly' | 'notchedOnly';

export interface AgentEvent {
  id: string;
  timestamp: string; // ISO8601
  kind: AgentEventKind;
  title: string;
  detail: string;
}

export interface ContextUsage {
  usedTokens: number;
  maxTokens: number;
  isEstimatedMax: boolean;
}

export interface AgentProgress {
  completedSteps: number;
  activeStepLabel: string | null;
  subagentCount: number;
  tokenCount: number;
  contextUsage: ContextUsage | null;
  costUSD?: number;
  linesAdded?: number;
  linesRemoved?: number;
}

export interface MonitoredSession {
  id: string;
  rawSessionId: string;
  agent: AgentKind;
  title: string;
  projectName: string | null;
  workspacePath: string | null;
  gitBranch: string | null;
  modelName: string | null;
  sourceLabel: string | null;
  phase: SessionPhase;
  statusSummary: string;
  compactSummary: string;
  progress: AgentProgress;
  recentEvents: AgentEvent[];
  startedAt: string; // ISO8601
  lastActivityAt: string; // ISO8601
  sourceFilePath: string | null;
}

export interface DataSourceHealth {
  agyAvailable: boolean;
  codexAvailable: boolean;
  claudeAvailable: boolean;
}

export interface DisplayLayoutPreference {
  centerXRatio?: number;
  compactContentWidth?: number;
  expandedContentWidth?: number;
}

export interface AppSettingsData {
  mascotSkin: string;
  soundEnabled: boolean;
  notificationsEnabled: boolean;
  hoverToExpand: boolean;
  islandVisible: boolean;
  launchAtLogin: boolean;
  monitorAgy: boolean;
  monitorCodex: boolean;
  monitorClaude: boolean;
  hideCindyInternalBots: boolean;
  displayMode: IslandDisplayMode;
  displayTarget: IslandDisplayTarget;
  subtleReminders: boolean;
  showHistoryInExpanded: boolean;
  soundComplete: string;
  soundError: string;
  soundStart: string;
  layoutByDisplayId: Record<string, DisplayLayoutPreference>;
  acknowledgedActivityById: Record<string, number>;
  contextWarningTokens: number;
  contextDangerTokens: number;
}

export interface IslandCompactReminder {
  phase: 'completed' | 'error';
  until: number;
}

export interface IslandSessionViewModel {
  sessionId: string;
  rawSessionId: string;
  agent: AgentKind;
  title: string;
  projectName: string | null;
  detail: string;
  compactDetail: string;
  phase: 'running' | 'completed' | 'error';
  attention: boolean;
  startedAtMs: number;
  lastActivityAtMs: number;
  contextUsage: ContextUsage | null;
  sourceLabel: string;
  workspacePath: string | null;
  gitBranch: string | null;
  modelName: string | null;
  progress: AgentProgress;
  recentEvents: AgentEvent[];
}

export interface IslandPillSnapshot {
  priorityId: string | null;
  priorityStatus: 'running' | 'completed' | 'error' | 'idle';
  priorityTitle: string;
  prioritySubtitle: string;
  sessionCount: number;
  runningSessionCount: number;
  unreadCompletedCount: number;
  attentionCount: number;
}

export interface IslandDisplayState {
  visible: boolean;
  expanded: boolean;
  displaySurface: 'collapsed' | 'sessionList' | 'detail' | 'transientCard';
  compactReminder: IslandCompactReminder | null;
  pillSnapshot: IslandPillSnapshot;
  sessions: IslandSessionViewModel[];
  allVisibleCount: number;
  historySessions: IslandSessionViewModel[];
  selectedFilter: AgentFilter;
  filterCounts: Record<AgentFilter, number>;
  inspectedSession: IslandSessionViewModel | null;
  soundEnabled: boolean;
  mascotSkin: string;
  contextWarningTokens: number;
  contextDangerTokens: number;
  updatedAtMs: number;
  health: DataSourceHealth;
  settings: AppSettingsData;
}

export const IPC_CHANNELS = {
  STATE_UPDATE: 'agent-island:state-update',
  GET_STATE: 'agent-island:get-state',
  ISLAND_ACTION: 'agent-island:island-action',
  ISLAND_MOUSE_CAPTURE: 'agent-island:island-mouse-capture',
  ISLAND_RESIZE_FRAME: 'agent-island:island-resize-frame',
  SETTINGS_UPDATE: 'agent-island:settings-update',
  SETTINGS_ACTION: 'agent-island:settings-action',
  PLAY_SOUND: 'agent-island:play-sound',
  DETAIL_SHOW_SESSION: 'agent-island:detail-show-session',
} as const;
