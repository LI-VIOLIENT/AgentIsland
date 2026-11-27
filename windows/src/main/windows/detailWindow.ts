import { BrowserWindow, screen } from 'electron';
import path from 'node:path';
import { IPC_CHANNELS, IslandDisplayState } from '../../shared/types';

export class DetailWindowController {
  private win: BrowserWindow | null = null;
  private isQuitting = false;
  private currentSessionId: string | null = null;

  constructor(
    private readonly preloadPath: string,
    private readonly htmlPath: string,
    private readonly iconPath: string,
    private readonly getLatestState: () => IslandDisplayState
  ) {}

  setQuitting(quitting: boolean): void {
    this.isQuitting = quitting;
  }

  get isVisible(): boolean {
    return Boolean(this.win && !this.win.isDestroyed() && this.win.isVisible());
  }

  get browserWindow(): BrowserWindow | null {
    return this.win && !this.win.isDestroyed() ? this.win : null;
  }

  show(sessionId: string): void {
    this.currentSessionId = sessionId;
    const win = this.ensureWindow();
    if (win.isMinimized()) {
      win.restore();
    }

    if (!win.isVisible()) {
      const cursor = screen.getCursorScreenPoint();
      const targetDisplay = screen.getDisplayNearestPoint(cursor);
      const wa = targetDisplay.workArea;
      const [w, h] = win.getSize();
      win.setPosition(
        Math.round(wa.x + (wa.width - w) / 2),
        Math.round(wa.y + (wa.height - h) / 2)
      );
    }

    win.show();
    win.focus();

    if (!win.webContents.isLoading()) {
      win.webContents.send(IPC_CHANNELS.DETAIL_SHOW_SESSION, sessionId);
      win.webContents.send(IPC_CHANNELS.STATE_UPDATE, this.getLatestState());
    }
  }

  broadcastState(state: IslandDisplayState): void {
    if (this.win && !this.win.isDestroyed() && !this.win.webContents.isLoading()) {
      this.win.webContents.send(IPC_CHANNELS.STATE_UPDATE, state);
    }
  }

  destroy(): void {
    this.isQuitting = true;
    if (this.win && !this.win.isDestroyed()) {
      this.win.destroy();
    }
    this.win = null;
  }

  private ensureWindow(): BrowserWindow {
    if (this.win && !this.win.isDestroyed()) {
      return this.win;
    }

    const win = new BrowserWindow({
      width: 660,
      height: 580,
      minWidth: 540,
      minHeight: 460,
      title: 'Agent Island · 会话详情',
      icon: this.iconPath,
      backgroundColor: '#141418',
      autoHideMenuBar: true,
      show: false,
      webPreferences: {
        preload: this.preloadPath,
        contextIsolation: true,
        nodeIntegration: false,
        sandbox: false,
      },
    });

    win.setMenuBarVisibility(false);

    win.on('close', (e) => {
      if (!this.isQuitting) {
        e.preventDefault();
        win.hide();
      }
    });

    win.on('closed', () => {
      this.win = null;
    });

    win.webContents.on('did-finish-load', () => {
      if (this.currentSessionId) {
        win.webContents.send(IPC_CHANNELS.DETAIL_SHOW_SESSION, this.currentSessionId);
      }
      win.webContents.send(IPC_CHANNELS.STATE_UPDATE, this.getLatestState());
    });

    void win.loadFile(path.resolve(this.htmlPath));
    this.win = win;
    return win;
  }
}
