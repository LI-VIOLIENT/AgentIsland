import { Menu, Tray, nativeImage } from 'electron';
import { IslandDisplayState } from '../../shared/types';

export interface TrayCallbacks {
  onToggleExpand: () => void;
  onToggleVisible: () => void;
  onRefreshNow: () => void;
  onOpenSettings: () => void;
  onQuit: () => void;
}

export class TrayController {
  private tray: Tray | null = null;

  constructor(
    private readonly iconPath: string,
    private readonly callbacks: TrayCallbacks
  ) {}

  init(): void {
    if (this.tray) return;
    let img = nativeImage.createFromPath(this.iconPath);
    if (!img.isEmpty()) {
      img = img.resize({ width: 16, height: 16 });
    }
    this.tray = new Tray(img);
    this.tray.setToolTip('Agent Island — 本地只读 AI Agent 状态中心');

    this.tray.on('click', () => {
      this.callbacks.onToggleExpand();
    });
  }

  update(state: IslandDisplayState): void {
    if (!this.tray) return;
    const running = state.pillSnapshot.runningSessionCount;
    const attention = state.pillSnapshot.attentionCount;
    this.tray.setToolTip(
      `Agent Island (只读) · 运行中 ${running} · 待查看 ${attention}`
    );

    const menu = Menu.buildFromTemplate([
      {
        label: state.expanded ? '收起灵动岛' : '展开灵动岛',
        click: () => this.callbacks.onToggleExpand(),
      },
      {
        label: state.visible ? '隐藏顶部灵动岛' : '显示顶部灵动岛',
        click: () => this.callbacks.onToggleVisible(),
      },
      { type: 'separator' },
      {
        label: '立即扫描刷新',
        click: () => this.callbacks.onRefreshNow(),
      },
      {
        label: '偏好设置…',
        click: () => this.callbacks.onOpenSettings(),
      },
      { type: 'separator' },
      {
        label: '退出 Agent Island',
        click: () => this.callbacks.onQuit(),
      },
    ]);
    this.tray.setContextMenu(menu);
  }

  destroy(): void {
    if (this.tray) {
      this.tray.destroy();
      this.tray = null;
    }
  }
}
