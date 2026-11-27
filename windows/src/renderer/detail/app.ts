import {
  contextUsageAccentColorHex,
  contextUsageDetailText,
  contextUsageRatio,
  formattedTokens,
} from '../../shared/contextUsage';
import { IslandDisplayState, IslandSessionViewModel } from '../../shared/types';

interface DetailBridge {
  getState(): Promise<IslandDisplayState>;
  onStateUpdate(cb: (state: IslandDisplayState) => void): () => void;
  onDetailSession(cb: (sessionId: string) => void): () => void;
  sendSettingsAction(action: string, payload?: Record<string, unknown>): Promise<unknown>;
}

declare global {
  interface Window {
    agentIslandAPI: DetailBridge;
  }
}

const root = document.getElementById('detail-root') as HTMLElement;
let targetSessionId: string | null = null;
let latestState: IslandDisplayState | null = null;

function esc(t: string): string {
  return t
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
}

function findSession(state: IslandDisplayState): IslandSessionViewModel | null {
  if (targetSessionId) {
    return (
      state.historySessions.find((s) => s.sessionId === targetSessionId) ??
      state.sessions.find((s) => s.sessionId === targetSessionId) ??
      null
    );
  }
  return state.inspectedSession ?? state.historySessions[0] ?? state.sessions[0] ?? null;
}

function render(state: IslandDisplayState): void {
  latestState = state;
  const s = findSession(state);
  if (!s) {
    root.innerHTML = `<div style="opacity:0.6;padding:30px;text-align:center">暂无选中的会话记录</div>`;
    return;
  }

  const accent = s.phase === 'running' ? '#ff6600' : s.phase === 'error' ? '#ef4444' : '#22c55e';
  const phaseLabel = s.phase === 'running' ? '运行中' : s.phase === 'error' ? '出错 / 中断' : '已完成';

  let ctxHtml = '';
  if (s.contextUsage && s.contextUsage.usedTokens > 0) {
    const color = contextUsageAccentColorHex(
      s.contextUsage.usedTokens,
      state.contextWarningTokens,
      state.contextDangerTokens
    );
    const pct = Math.round(contextUsageRatio(s.contextUsage) * 100);
    ctxHtml = `
      <div>
        <div style="display:flex;justify-content:space-between;font-size:11px;margin-bottom:4px">
          <span style="opacity:0.6">上下文窗口 · 橙 ${formattedTokens(state.contextWarningTokens)} / 红 ${formattedTokens(state.contextDangerTokens)}</span>
          <span class="mono" style="color:${color};font-weight:600">${esc(contextUsageDetailText(s.contextUsage))}</span>
        </div>
        <div class="ctx-track"><div class="ctx-fill" style="width:${Math.max(2, pct)}%;background:${color}"></div></div>
      </div>
    `;
  }

  root.innerHTML = `
    <div class="header">
      <div>
        <div class="title">${esc(s.title)}</div>
        <div class="sub">${esc(s.sourceLabel)}${s.modelName ? ` · <span class="mono">${esc(s.modelName)}</span>` : ''}</div>
      </div>
      <span class="phase-pill" style="color:${accent};background:${accent}24">${phaseLabel}</span>
    </div>

    <div class="card">
      ${s.workspacePath ? `<div class="mono" style="font-size:11.5px;opacity:0.8">目录: ${esc(s.workspacePath)}</div>` : ''}
      ${s.gitBranch ? `<div class="mono" style="font-size:11.5px;opacity:0.75">分支: ${esc(s.gitBranch)}</div>` : ''}
      <div style="display:flex;gap:16px;font-size:11.5px">
        <span>步骤: <strong class="mono">${s.progress.completedSteps}</strong></span>
        ${s.progress.tokenCount > 0 ? `<span>Tokens: <strong class="mono">${s.progress.tokenCount}</strong></span>` : ''}
      </div>
      ${ctxHtml}
    </div>

    <div class="card" style="font-size:12.5px">${esc(s.detail)}</div>

    <div style="font-size:12px;font-weight:600;opacity:0.6">最近事件时间线（只读快照）</div>
    <div class="events-list">
      ${
        s.recentEvents.length === 0
          ? `<div style="opacity:0.45">暂无事件详情</div>`
          : [...s.recentEvents]
              .reverse()
              .map(
                (ev) => `
              <div class="event-row">
                <div style="display:flex;justify-content:space-between;font-weight:600;font-size:11.5px">
                  <span>${esc(ev.title)}</span>
                  <span class="mono" style="opacity:0.45">${new Date(ev.timestamp).toTimeString().slice(0, 8)}</span>
                </div>
                <div style="font-size:11.5px;opacity:0.72;margin-top:3px">${esc(ev.detail)}</div>
              </div>
            `
              )
              .join('')
      }
    </div>

    <div class="footer">
      <button class="btn primary" id="btn-jump">跳到对话</button>
      ${s.workspacePath ? `<button class="btn" id="btn-open-dir">打开目录</button>` : ''}
      <button class="btn" id="btn-locate">在灵动岛中展开</button>
      <span style="margin-left:auto;font-size:11px;opacity:0.45">只读监听模式 · 不干预工具审批</span>
    </div>
  `;

  document.getElementById('btn-jump')?.addEventListener('click', () => {
    void window.agentIslandAPI.sendSettingsAction('open-host-app', { sessionId: s.sessionId });
  });
  document.getElementById('btn-open-dir')?.addEventListener('click', () => {
    void window.agentIslandAPI.sendSettingsAction('open-workspace', { sessionId: s.sessionId });
  });
  document.getElementById('btn-locate')?.addEventListener('click', () => {
    void window.agentIslandAPI.sendSettingsAction('locate-in-island', { sessionId: s.sessionId });
  });
}

window.agentIslandAPI.onDetailSession((sid) => {
  targetSessionId = sid;
  if (latestState) render(latestState);
});

window.agentIslandAPI.onStateUpdate(render);
void window.agentIslandAPI.getState().then(render);
