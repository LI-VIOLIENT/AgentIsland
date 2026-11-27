import { BrowserWindow, screen } from 'electron';
import path from 'node:path';
import { IPC_CHANNELS, IslandDisplayState } from '../../shared/types';

export class SettingsWindowController {
  private win: BrowserWindow | null = null;
  private isQuitting = false;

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

  show(): void {
    const win = this.ensureWindow();
    if (win.isMinimized()) {
      win.restore();
    }

    if (!win.isVisible()) {
      const cursor = screen.getCursorScreenPoint();
      const targetDisplay = screen.getDisplayNearestPoint(cursor);
      const wa = targetDisplay.workArea;
      const [w, h] = win.getSize();
      const x = Math.round(wa.x + (wa.width - w) / 2);
      const y = Math.round(wa.y + (wa.height - h) / 2);
      win.setPosition(x, y);
    }

    win.show();
    win.focus();
    // Brief top-most pulse helps Windows bring a background tray app's settings window to the front
    win.setAlwaysOnTop(true);
    setTimeout(() => {
      if (!win.isDestroyed()) {
        win.setAlwaysOnTop(false);
        win.focus();
      }
    }, 120);

    if (!win.webContents.isLoading()) {
      win.webContents.send(IPC_CHANNELS.STATE_UPDATE, this.getLatestState());
    }
  }

  hide(): void {
    if (this.win && !this.win.isDestroyed()) {
      this.win.hide();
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
      width: 680,
      height: 680,
      minWidth: 600,
      minHeight: 540,
      title: 'Agent Island 偏好设置',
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
      win.webContents.send(IPC_CHANNELS.STATE_UPDATE, this.getLatestState());
    });

    void win.loadFile(path.resolve(this.htmlPath));
    this.win = win;
    return win;
  }
}
