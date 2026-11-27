import { BrowserWindow, Display, screen } from 'electron';
import path from 'node:path';
import { IPC_CHANNELS, IslandDisplayState } from '../../shared/types';
import { SettingsStore } from '../settingsStore';

const CARRIER_INSET = 80;
const CARRIER_MAX_HEIGHT = 560;
const DEFAULT_COMPACT_WIDTH = 290;
const DEFAULT_EXPANDED_WIDTH = 476;
const MIN_EXPANDED_WIDTH = 380;
const MIN_COMPACT_WIDTH = 120;
const MAX_CONTENT_WIDTH = 900;

interface DisplayCarrier {
  displayId: number;
  win: BrowserWindow;
  displayBounds: Electron.Rectangle;
  lastWidth: number;
  lastX: number;
}

export class IslandWindowManager {
  private carriers = new Map<number, DisplayCarrier>();
  private displayListenersBound = false;
  private isQuitting = false;
  private latestState: IslandDisplayState | null = null;
  private expandedDisplayId: number | null = null;

  constructor(
    private readonly preloadPath: string,
    private readonly htmlPath: string,
    private readonly settings: SettingsStore,
    private readonly onOutsideClick: () => void
  ) {}

  setQuitting(quitting: boolean): void {
    this.isQuitting = quitting;
  }

  setExpandedDisplayId(displayId: number | null): void {
    this.expandedDisplayId = displayId;
  }

  get windows(): BrowserWindow[] {
    return Array.from(this.carriers.values())
      .map((c) => c.win)
      .filter((w) => !w.isDestroyed());
  }

  applyState(state: IslandDisplayState): void {
    this.latestState = state;
    if (!this.displayListenersBound) {
      this.displayListenersBound = true;
      screen.on('display-added', () => this.reconcileAndPublish());
      screen.on('display-removed', () => this.reconcileAndPublish());
      screen.on('display-metrics-changed', () => this.reconcileAndPublish());
    }

    const targets = this.targetDisplays();
    const targetIds = new Set(targets.map((d) => d.id));

    for (const [id, carrier] of this.carriers.entries()) {
      if (!targetIds.has(id)) {
        this.destroyCarrier(carrier);
        this.carriers.delete(id);
      }
    }

    for (const display of targets) {
      let carrier = this.carriers.get(display.id);
      if (!carrier || carrier.win.isDestroyed()) {
        carrier = this.createCarrier(display, state);
        this.carriers.set(display.id, carrier);
      }
      this.updateCarrierFrame(carrier, display, state);
      const displayState = this.stateForDisplay(display.id, state, targets.length);
      if (!carrier.win.webContents.isLoading()) {
        carrier.win.webContents.send(IPC_CHANNELS.STATE_UPDATE, displayState);
      }
      if (state.visible) {
        if (!carrier.win.isVisible()) {
          carrier.win.showInactive();
        }
        carrier.win.setAlwaysOnTop(true, 'screen-saver');
      } else if (carrier.win.isVisible()) {
        carrier.win.hide();
      }
    }
  }

  playSound(soundId: string): void {
    const first = this.windows[0];
    if (first && !first.webContents.isLoading()) {
      first.webContents.send(IPC_CHANNELS.PLAY_SOUND, soundId);
    }
  }

  setMouseCaptureForWindow(senderWebContentsId: number, capture: boolean): void {
    for (const carrier of this.carriers.values()) {
      if (!carrier.win.isDestroyed() && carrier.win.webContents.id === senderWebContentsId) {
        if (capture) {
          carrier.win.setIgnoreMouseEvents(false);
        } else {
          carrier.win.setIgnoreMouseEvents(true, { forward: true });
        }
      }
    }
  }

  handleInteractiveResize(payload: {
    displayId: number;
    centerXRatio?: number;
    contentWidth?: number;
    expanded: boolean;
    commit?: boolean;
  }): void {
    const display =
      screen.getAllDisplays().find((d) => d.id === payload.displayId) ?? screen.getPrimaryDisplay();
    this.settings.updateLayoutPreference(
      display.id,
      payload.centerXRatio,
      payload.contentWidth,
      payload.expanded
    );
    const carrier = this.carriers.get(display.id);
    if (carrier && this.latestState) {
      this.updateCarrierFrame(carrier, display, this.latestState);
    }
  }

  destroyAll(): void {
    this.isQuitting = true;
    for (const carrier of this.carriers.values()) {
      this.destroyCarrier(carrier);
    }
    this.carriers.clear();
  }

  private reconcileAndPublish(): void {
    if (this.latestState) {
      this.applyState(this.latestState);
    }
  }

  private targetDisplays(): Display[] {
    const all = screen.getAllDisplays();
    if (all.length === 0) return [screen.getPrimaryDisplay()];
    if (this.settings.data.displayTarget === 'primaryOnly') {
      return [screen.getPrimaryDisplay()];
    }
    return all;
  }

  private stateForDisplay(
    displayId: number,
    primaryState: IslandDisplayState,
    displayCount: number
  ): IslandDisplayState {
    if (
      primaryState.expanded &&
      primaryState.displaySurface !== 'transientCard' &&
      displayCount > 1 &&
      this.expandedDisplayId !== null &&
      this.expandedDisplayId !== displayId
    ) {
      return {
        ...primaryState,
        expanded: false,
        displaySurface: 'collapsed',
      };
    }
    return primaryState;
  }

  private computeCarrierBounds(display: Display, state: IslandDisplayState): Electron.Rectangle {
    const pref = this.settings.layoutPreference(display.id);
    const maxAvail = Math.max(MIN_EXPANDED_WIDTH, display.bounds.width - 80);
    const compactW = clamp(
      pref.compactContentWidth ?? (state.allVisibleCount > 0 ? DEFAULT_COMPACT_WIDTH : 210),
      MIN_COMPACT_WIDTH,
      Math.min(MAX_CONTENT_WIDTH, maxAvail)
    );
    const expandedW = clamp(
      pref.expandedContentWidth ?? DEFAULT_EXPANDED_WIDTH,
      MIN_EXPANDED_WIDTH,
      Math.min(MAX_CONTENT_WIDTH, maxAvail)
    );
    const carrierContentWidth = Math.max(compactW, expandedW);
    const carrierWidth = Math.round(carrierContentWidth + CARRIER_INSET * 2);
    const carrierHeight = Math.round(CARRIER_MAX_HEIGHT + CARRIER_INSET);

    const ratio = clamp(pref.centerXRatio ?? 0.5, 0, 1);
    const desiredCenterX = display.bounds.x + display.bounds.width * ratio;
    const minCenter = display.bounds.x + carrierWidth / 2;
    const maxCenter = display.bounds.x + display.bounds.width - carrierWidth / 2;
    const centerX =
      minCenter > maxCenter
        ? display.bounds.x + display.bounds.width / 2
        : clamp(desiredCenterX, minCenter, maxCenter);

    return {
      x: Math.round(centerX - carrierWidth / 2),
      y: display.bounds.y,
      width: carrierWidth,
      height: carrierHeight,
    };
  }

  private createCarrier(display: Display, state: IslandDisplayState): DisplayCarrier {
    const bounds = this.computeCarrierBounds(display, state);
    const win = new BrowserWindow({
      x: bounds.x,
      y: bounds.y,
      width: bounds.width,
      height: bounds.height,
      frame: false,
      transparent: true,
      alwaysOnTop: true,
      skipTaskbar: true,
      resizable: false,
      movable: false,
      focusable: false,
      hasShadow: false,
      show: false,
      backgroundColor: '#00000000',
      webPreferences: {
        preload: this.preloadPath,
        contextIsolation: true,
        nodeIntegration: false,
        sandbox: false,
      },
    });

    win.setAlwaysOnTop(true, 'screen-saver');
    win.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });
    win.setIgnoreMouseEvents(true, { forward: true });

    win.on('blur', () => {
      this.onOutsideClick();
    });

    win.on('close', (e) => {
      if (!this.isQuitting) {
        e.preventDefault();
        win.hide();
      }
    });

    win.webContents.on('did-finish-load', () => {
      if (this.latestState) {
        const targets = this.targetDisplays();
        const st = this.stateForDisplay(display.id, this.latestState, targets.length);
        win.webContents.send(IPC_CHANNELS.STATE_UPDATE, st);
        void win.webContents.executeJavaScript(
          `window.__AGENT_ISLAND_DISPLAY_ID = ${display.id};`
        );
      }
    });

    void win.loadFile(path.resolve(this.htmlPath));

    return {
      displayId: display.id,
      win,
      displayBounds: display.bounds,
      lastWidth: bounds.width,
      lastX: bounds.x,
    };
  }

  private updateCarrierFrame(
    carrier: DisplayCarrier,
    display: Display,
    state: IslandDisplayState
  ): void {
    const bounds = this.computeCarrierBounds(display, state);
    if (
      carrier.lastX !== bounds.x ||
      carrier.lastWidth !== bounds.width ||
      carrier.displayBounds.y !== display.bounds.y
    ) {
      carrier.lastX = bounds.x;
      carrier.lastWidth = bounds.width;
      carrier.displayBounds = display.bounds;
      if (!carrier.win.isDestroyed()) {
        carrier.win.setBounds(bounds, false);
      }
    }
  }

  private destroyCarrier(carrier: DisplayCarrier): void {
    if (!carrier.win.isDestroyed()) {
      carrier.win.destroy();
    }
  }
}

function clamp(val: number, min: number, max: number): number {
  if (max < min) return min;
  return Math.min(max, Math.max(min, val));
}
