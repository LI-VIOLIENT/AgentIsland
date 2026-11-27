import { Notification } from 'electron';
import { MonitoredSession } from '../shared/types';

export function agentDisplayName(agent: MonitoredSession['agent']): string {
  switch (agent) {
    case 'agy':
      return 'agy';
    case 'codex':
      return 'Codex';
    case 'claude':
      return 'Claude';
  }
}

export class NotificationService {
  private activeNotifications = new Set<Notification>();

  constructor(private readonly onSelectSession: (sessionId: string) => void) {}

  postSessionAlert(session: MonitoredSession, isError: boolean): void {
    try {
      if (!Notification.isSupported()) return;
      const prefix = agentDisplayName(session.agent);
      const n = new Notification({
        title: isError ? `${prefix} 任务出错或中断` : `${prefix} 任务已完成`,
        subtitle: session.title,
        body: session.statusSummary,
        silent: true, // Sound is handled via Cindy MP3 player
      });
      this.activeNotifications.add(n);
      n.on('click', () => {
        this.onSelectSession(session.id);
      });
      n.on('close', () => {
        this.activeNotifications.delete(n);
      });
      n.show();
    } catch {
      // Ignore notification errors in headless/CI environments
    }
  }

  dispose(): void {
    for (const n of this.activeNotifications) {
      try {
        n.close();
      } catch {
        // ignore
      }
    }
    this.activeNotifications.clear();
  }
}
