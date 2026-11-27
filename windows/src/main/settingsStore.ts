import fs from 'node:fs';
import path from 'node:path';
import { clampContextThresholds } from '../shared/contextUsage';
import { AppSettingsData, DisplayLayoutPreference } from '../shared/types';

export function defaultSettings(): AppSettingsData {
  return {
    mascotSkin: 'cindy',
    soundEnabled: true,
    notificationsEnabled: true,
    hoverToExpand: true,
    islandVisible: true,
    launchAtLogin: false,
    monitorAgy: true,
    monitorCodex: true,
    monitorClaude: true,
    hideCindyInternalBots: true,
    displayMode: 'activeAndRecent',
    displayTarget: 'allDisplays',
    subtleReminders: false,
    showHistoryInExpanded: false,
    soundComplete: 'gem-collect',
    soundError: 'error-buzz',
    soundStart: 'none',
    layoutByDisplayId: {},
    acknowledgedActivityById: {},
    contextWarningTokens: 120_000,
    contextDangerTokens: 200_000,
  };
}

export class SettingsStore {
  public data: AppSettingsData;
  private readonly filePath: string;

  constructor(configDir: string) {
    fs.mkdirSync(configDir, { recursive: true });
    this.filePath = path.join(configDir, 'settings.json');
    this.data = this.loadFromDisk();
  }

  private loadFromDisk(): AppSettingsData {
    const base = defaultSettings();
    try {
      if (!fs.existsSync(this.filePath)) {
        return base;
      }
      const raw = JSON.parse(fs.readFileSync(this.filePath, 'utf8')) as Partial<AppSettingsData>;
      const merged: AppSettingsData = {
        ...base,
        ...raw,
        layoutByDisplayId:
          raw.layoutByDisplayId && typeof raw.layoutByDisplayId === 'object'
            ? raw.layoutByDisplayId
            : {},
        acknowledgedActivityById:
          raw.acknowledgedActivityById && typeof raw.acknowledgedActivityById === 'object'
            ? raw.acknowledgedActivityById
            : {},
      };
      const clamped = clampContextThresholds(
        typeof merged.contextWarningTokens === 'number'
          ? merged.contextWarningTokens
          : base.contextWarningTokens,
        typeof merged.contextDangerTokens === 'number'
          ? merged.contextDangerTokens
          : base.contextDangerTokens
      );
      merged.contextWarningTokens = clamped.warningTokens;
      merged.contextDangerTokens = clamped.dangerTokens;
      return merged;
    } catch {
      return base;
    }
  }

  private persist(): void {
    const dir = path.dirname(this.filePath);
    fs.mkdirSync(dir, { recursive: true });
    const tmp = `${this.filePath}.tmp`;
    fs.writeFileSync(tmp, JSON.stringify(this.data, null, 2), 'utf8');
    fs.renameSync(tmp, this.filePath);
  }

  update(patch: Partial<AppSettingsData>): AppSettingsData {
    const next: AppSettingsData = {
      ...this.data,
      ...patch,
    };
    const clamped = clampContextThresholds(
      next.contextWarningTokens,
      next.contextDangerTokens
    );
    next.contextWarningTokens = clamped.warningTokens;
    next.contextDangerTokens = clamped.dangerTokens;
    this.data = next;
    this.persist();
    return this.data;
  }

  updateContextThresholds(warningTokens: number, dangerTokens: number): AppSettingsData {
    const clamped = clampContextThresholds(warningTokens, dangerTokens);
    return this.update({
      contextWarningTokens: clamped.warningTokens,
      contextDangerTokens: clamped.dangerTokens,
    });
  }

  recordAcknowledged(sessionId: string, activityTimestampSec: number): void {
    const next = { ...this.data.acknowledgedActivityById };
    const existing = next[sessionId] ?? 0;
    next[sessionId] = Math.max(existing, activityTimestampSec);
    const entries = Object.entries(next);
    if (entries.length > 300) {
      entries.sort((a, b) => b[1] - a[1]);
      const trimmed: Record<string, number> = {};
      for (const [k, v] of entries.slice(0, 300)) {
        trimmed[k] = v;
      }
      this.data.acknowledgedActivityById = trimmed;
    } else {
      this.data.acknowledgedActivityById = next;
    }
    this.persist();
  }

  layoutPreference(displayId: string | number): DisplayLayoutPreference {
    return this.data.layoutByDisplayId[String(displayId)] ?? {};
  }

  updateLayoutPreference(
    displayId: string | number,
    centerXRatio: number | undefined,
    contentWidth: number | undefined,
    expanded: boolean
  ): void {
    const key = String(displayId);
    const pref: DisplayLayoutPreference = { ...(this.data.layoutByDisplayId[key] ?? {}) };
    if (typeof centerXRatio === 'number' && Number.isFinite(centerXRatio)) {
      pref.centerXRatio = Math.min(1, Math.max(0, centerXRatio));
    }
    if (typeof contentWidth === 'number' && contentWidth > 0) {
      if (expanded) {
        pref.expandedContentWidth = contentWidth;
      } else {
        pref.compactContentWidth = contentWidth;
      }
    }
    this.data.layoutByDisplayId = {
      ...this.data.layoutByDisplayId,
      [key]: pref,
    };
    this.persist();
  }

  resetLayoutPreferences(): void {
    this.data.layoutByDisplayId = {};
    this.persist();
  }
}
