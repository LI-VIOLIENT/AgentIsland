import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { MonitoredSession } from '../../shared/types';

export function codexDeepLinkURL(sessionId: string): string | null {
  const trimmed = sessionId.trim();
  if (!trimmed) return null;
  return `codex://threads/${encodeURIComponent(trimmed)}`;
}

export function cmdDoubleQuoted(value: string): string {
  return `"${value.replace(/"/g, '\\"')}"`;
}

export function powerShellSingleQuoted(value: string): string {
  return `'${value.replace(/'/g, "''")}'`;
}

export function windowsResumeCommand(session: MonitoredSession): string | null {
  const sid = session.rawSessionId.trim();
  if (!sid) return null;
  let binCmd: string;
  if (session.agent === 'claude') {
    binCmd = `claude --resume ${powerShellSingleQuoted(sid)}`;
  } else if (session.agent === 'codex') {
    binCmd = `codex resume ${powerShellSingleQuoted(sid)}`;
  } else {
    return null;
  }
  const ws = session.workspacePath?.trim();
  if (ws) {
    return `Set-Location -LiteralPath ${powerShellSingleQuoted(ws)}; ${binCmd}`;
  }
  return binCmd;
}

export interface HostShellAdapter {
  openExternal(url: string): Promise<void>;
  openPath(targetPath: string): Promise<string>;
  showItemInFolder(targetPath: string): void;
}

export class HostAppNavigator {
  static async openSession(session: MonitoredSession, adapter: HostShellAdapter): Promise<void> {
    if (session.agent === 'codex') {
      const prefersDesktop =
        session.sourceLabel === 'Codex Desktop' ||
        session.sourceLabel === 'Codex App' ||
        session.sourceLabel === 'T3 Code';
      const deepLink = codexDeepLinkURL(session.rawSessionId);
      if (prefersDesktop && deepLink) {
        try {
          await adapter.openExternal(deepLink);
          return;
        } catch {
          // fallback to CLI resume
        }
      }
      const cmd = windowsResumeCommand(session);
      if (cmd && this.launchWindowsTerminalOrPowerShell(cmd, session.workspacePath)) {
        return;
      }
      if (deepLink) {
        await adapter.openExternal(deepLink).catch(() => undefined);
      }
      return;
    }

    if (session.agent === 'claude') {
      const cmd = windowsResumeCommand(session);
      if (cmd && this.launchWindowsTerminalOrPowerShell(cmd, session.workspacePath)) {
        return;
      }
      if (session.workspacePath && fs.existsSync(session.workspacePath)) {
        await adapter.openPath(session.workspacePath);
      }
      return;
    }

    // Antigravity (agy)
    if (process.platform === 'win32') {
      const localAppData = process.env.LOCALAPPDATA || path.join(os.homedir(), 'AppData', 'Local');
      const candidates = [
        path.join(localAppData, 'Programs', 'Antigravity', 'Antigravity.exe'),
        path.join(localAppData, 'Programs', 'Antigravity IDE', 'Antigravity IDE.exe'),
      ];
      for (const exe of candidates) {
        if (fs.existsSync(exe)) {
          const args =
            session.workspacePath && fs.existsSync(session.workspacePath)
              ? [session.workspacePath]
              : [];
          try {
            const child = spawn(exe, args, { detached: true, stdio: 'ignore', windowsHide: false });
            child.unref();
            return;
          } catch {
            // continue
          }
        }
      }
    }

    if (session.workspacePath && fs.existsSync(session.workspacePath)) {
      await adapter.openPath(session.workspacePath);
    }
  }

  static async revealWorkspace(session: MonitoredSession, adapter: HostShellAdapter): Promise<void> {
    if (session.workspacePath && fs.existsSync(session.workspacePath)) {
      await adapter.openPath(session.workspacePath);
    } else if (session.sourceFilePath && fs.existsSync(session.sourceFilePath)) {
      adapter.showItemInFolder(session.sourceFilePath);
    }
  }

  private static launchWindowsTerminalOrPowerShell(
    psCommand: string,
    workspacePath: string | null
  ): boolean {
    if (process.platform !== 'win32') {
      return false;
    }
    const cwd = workspacePath && fs.existsSync(workspacePath) ? workspacePath : os.homedir();
    try {
      // Prefer Windows Terminal (`wt.exe`) if available in PATH
      const child = spawn(
        'wt.exe',
        ['-d', cwd, 'powershell.exe', '-NoExit', '-Command', psCommand],
        { detached: true, stdio: 'ignore', windowsHide: false }
      );
      child.on('error', () => {
        try {
          const ps = spawn('powershell.exe', ['-NoExit', '-Command', psCommand], {
            cwd,
            detached: true,
            stdio: 'ignore',
            windowsHide: false,
          });
          ps.unref();
        } catch {
          // ignore
        }
      });
      child.unref();
      return true;
    } catch {
      try {
        const ps = spawn('powershell.exe', ['-NoExit', '-Command', psCommand], {
          cwd,
          detached: true,
          stdio: 'ignore',
          windowsHide: false,
        });
        ps.unref();
        return true;
      } catch {
        return false;
      }
    }
  }
}
