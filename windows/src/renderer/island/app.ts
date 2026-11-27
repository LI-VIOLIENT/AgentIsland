import { VENDOR_SVG } from '../../shared/assets';
import {
  contextUsageAccentColorHex,
  contextUsageDetailText,
  contextUsageRatio,
  formattedTokens,
} from '../../shared/contextUsage';
import {
  AgentFilter,
  IslandDisplayState,
  IslandSessionViewModel,
} from '../../shared/types';
import { MascotCanvasAnimator, MascotState } from './mascot';

interface AgentIslandBridge {
  getState(): Promise<IslandDisplayState>;
  onStateUpdate(cb: (state: IslandDisplayState) => void): () => void;
  onPlaySound(cb: (soundId: string) => void): () => void;
  sendIslandAction(payload: Record<string, unknown>): void;
  setMouseCapture(capture: boolean): void;
  resizeIslandFrame(payload: {
    displayId: number;
    centerXRatio?: number;
    contentWidth?: number;
    expanded: boolean;
    commit?: boolean;
  }): void;
}

declare global {
  interface Window {
    agentIslandAPI: AgentIslandBridge;
    __AGENT_ISLAND_DISPLAY_ID?: number;
  }
}

const shell = document.getElementById('island-shell') as HTMLDivElement;
const notchBg = document.getElementById('notch-bg') as unknown as SVGSVGElement;
const contentEl = document.getElementById('island-content') as HTMLDivElement;
const resizeLeftEl = document.getElementById('resize-left') as HTMLDivElement;
const resizeRightEl = document.getElementById('resize-right') as HTMLDivElement;

let currentState: IslandDisplayState | null = null;
let mascotAnimators: MascotCanvasAnimator[] = [];
let mouseCaptured = false;
let isDraggingLayout = false;

function playSoundFile(soundId: string): void {
  if (!soundId || soundId === 'none') return;
  try {
    const audio = new Audio(`../../assets/sounds/${soundId}.mp3`);
    audio.volume = 0.58;
    void audio.play().catch(() => undefined);
  } catch {
    // ignore
  }
}

function updateNotchSvg(width: number, height: number, expanded: boolean): void {
  const ext = expanded ? 14 : 4;
  const br = Math.min(expanded ? 22 : 12, width / 4, height / 2);
  const k = 0.62;
  const d = [
    `M ${-ext} 0`,
    `L ${width + ext} 0`,
    `C ${width + ext * 0.35} 0 ${width} ${ext * 0.35} ${width} ${ext}`,
    `L ${width} ${height - br}`,
    `C ${width} ${height - br * (1 - k)} ${width - br * (1 - k)} ${height} ${width - br} ${height}`,
    `L ${br} ${height}`,
    `C ${br * (1 - k)} ${height} 0 ${height - br * (1 - k)} 0 ${height - br}`,
    `L 0 ${ext}`,
    `C 0 ${ext * 0.35} ${-ext * 0.35} 0 ${-ext} 0`,
    'Z',
  ].join(' ');
  notchBg.setAttribute('viewBox', `0 0 ${width} ${height}`);
  notchBg.innerHTML = `<path d="${d}" fill="#050507" stroke="rgba(255,255,255,0.09)" stroke-width="1" />`;
}

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function phaseColor(phase: string, attention = false): string {
  if (phase === 'running') return '#ff6600';
  if (phase === 'error') return '#ef4444';
  return attention ? '#22c55e' : 'rgba(255,255,255,0.88)';
}

function elapsedLabel(startedAtMs: number, updatedAtMs: number): string {
  const sec = Math.max(1, Math.floor(Math.max(0, updatedAtMs - startedAtMs) / 1000));
  if (sec < 60) return `${sec}s`;
  const min = Math.floor(sec / 60);
  if (min < 60) return `${min}m`;
  return `${Math.floor(min / 60)}h`;
}

function formatClock(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '--:--:--';
  return d.toTimeString().slice(0, 8);
}

function renderPillBadge(state: IslandDisplayState): string {
  const att = state.pillSnapshot.attentionCount;
  const run = state.pillSnapshot.runningSessionCount;
  if (att > 0 && run > 0) {
    return `<span class="pill-badge"><span style="color:#22c55e">${att}</span><span style="color:rgba(255,255,255,0.4)">·</span><span style="color:#ff6600">${run}</span></span>`;
  }
  if (att > 0) {
    return `<span class="pill-badge" style="color:#22c55e">${att}</span>`;
  }
  if (run > 0) {
    return `<span class="pill-badge" style="color:#ff6600">${run}</span>`;
  }
  return `<span class="pill-badge" style="color:rgba(255,255,255,0.9)">${Math.max(1, state.pillSnapshot.sessionCount)}</span>`;
}

function renderToolbar(state: IslandDisplayState): string {
  const soundSvg = state.soundEnabled
    ? `<svg width="11" height="11" viewBox="0 0 24 24" fill="currentColor"><path d="M3 9v6h4l5 5V4L7 9H3zm13.5 3c0-1.77-1.02-3.29-2.5-4.03v8.05c1.48-.73 2.5-2.25 2.5-4.02z"/></svg>`
    : `<svg width="11" height="11" viewBox="0 0 24 24" fill="currentColor"><path d="M16.5 12c0-1.77-1.02-3.29-2.5-4.03v2.21l2.45 2.45c.03-.2.05-.41.05-.63zm2.5 0c0 .94-.2 1.82-.54 2.64l1.51 1.51C20.63 14.91 21 13.5 21 12c0-4.28-2.99-7.86-7-8.77v2.06c2.89.86 5 3.54 5 6.71zM4.27 3L3 4.27 7.73 9H3v6h4l5 5v-6.73l4.25 4.25c-.67.52-1.42.93-2.25 1.18v2.06c1.38-.31 2.63-.95 3.69-1.81L19.73 21 21 19.73l-9-9L4.27 3zM12 4L9.91 6.09 12 8.18V4z"/></svg>`;
  return `
    <div class="toolbar-controls">
      <button class="tool-btn" data-action="toggle-sound" title="${state.soundEnabled ? '静音提醒音' : '开启提醒音'}">${soundSvg}</button>
      <button class="tool-btn" data-action="refresh-now" title="立即刷新">
        <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.3"><path d="M21 12a9 9 0 1 1-2.64-6.36"/><polyline points="21 3 21 9 15 9"/></svg>
      </button>
      <button class="tool-btn" id="btn-open-settings" data-action="open-settings" title="偏好设置">
        <svg width="11" height="11" viewBox="0 0 24 24" fill="currentColor"><path d="M19.14 12.94c.04-.31.06-.63.06-.94s-.02-.63-.06-.94l2.03-1.58a.49.49 0 0 0 .12-.61l-1.92-3.32a.49.49 0 0 0-.59-.22l-2.39.96a7.03 7.03 0 0 0-1.62-.94l-.36-2.54a.48.48 0 0 0-.48-.41h-3.84a.48.48 0 0 0-.48.41l-.36 2.54a7.03 7.03 0 0 0-1.62.94l-2.39-.96a.49.49 0 0 0-.59.22L2.74 8.87a.48.48 0 0 0 .12.61l2.03 1.58c-.04.31-.06.63-.06.94s.02.63.06.94l-2.03 1.58a.49.49 0 0 0-.12.61l1.92 3.32c.12.22.37.29.59.22l2.39-.96c.5.38 1.04.7 1.62.94l.36 2.54c.05.24.26.41.48.41h3.84c.22 0 .43-.17.48-.41l.36-2.54c.58-.24 1.12-.56 1.62-.94l2.39.96c.22.07.47 0 .59-.22l1.92-3.32a.49.49 0 0 0-.12-.61l-2.03-1.58zM12 15.6A3.6 3.6 0 1 1 12 8.4a3.6 3.6 0 0 1 0 7.2z"/></svg>
      </button>
      <button class="tool-btn" data-action="collapse" title="收起灵动岛">
        <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><polyline points="18 15 12 9 6 15"/></svg>
      </button>
    </div>
  `;
}

function renderSessionCard(s: IslandSessionViewModel, state: IslandDisplayState): string {
  const isRunning = s.phase === 'running';
  const accent = phaseColor(s.phase, s.attention);
  const canDismiss = s.phase === 'completed' || s.phase === 'error';
  const statusText =
    s.phase === 'running' ? '运行中' : s.phase === 'error' ? '出错' : s.attention ? '新完成' : '完成';

  let ctxMiniHtml = '';
  if (s.contextUsage && s.contextUsage.usedTokens > 0) {
    const color = contextUsageAccentColorHex(
      s.contextUsage.usedTokens,
      state.contextWarningTokens,
      state.contextDangerTokens
    );
    const fillPct = Math.min(
      100,
      Math.max(8, Math.round((s.contextUsage.usedTokens / Math.max(1, state.contextDangerTokens)) * 100))
    );
    const tip = `上下文占用 ${contextUsageDetailText(s.contextUsage)} · 变色阈值 橙 ${formattedTokens(state.contextWarningTokens)} / 红 ${formattedTokens(state.contextDangerTokens)}`;
    ctxMiniHtml = `
      <span class="ctx-mini-pill" style="background:${color}1f" title="${escapeHtml(tip)}">
        <span class="ctx-mini-track"><span class="ctx-mini-fill" style="width:${fillPct}%;background:${color}"></span></span>
      </span>
    `;
  }

  const cardClass = isRunning
    ? 'running'
    : s.phase === 'error'
      ? 'error'
      : s.attention
        ? 'attention-completed'
        : '';

  const innerCard = `
    <div class="session-card ${cardClass}" data-session-id="${escapeHtml(s.sessionId)}" data-can-dismiss="${canDismiss}">
      <div class="vendor-circle ${isRunning ? 'breathing' : ''}" style="background:${accent}22;color:${accent}">
        <div style="width:16px;height:16px">${VENDOR_SVG[s.agent]}</div>
      </div>
      <div class="session-main">
        <div class="session-header">
          <span class="session-title">${escapeHtml(s.title)}</span>
          <span class="source-badge">${escapeHtml(s.agent === 'agy' ? 'agy' : s.agent === 'codex' ? 'Codex' : 'Claude')}</span>
          ${ctxMiniHtml}
          <div class="session-right">
            <span class="status-group ${canDismiss ? 'dismissible' : ''}">
              <span class="status-label" style="color:${accent}">
                ${s.attention && s.phase === 'completed' ? `<span style="display:inline-block;width:6px;height:6px;border-radius:99px;background:#22c55e"></span>` : ''}
                ${statusText}
              </span>
              <span class="elapsed-text">${elapsedLabel(s.lastActivityAtMs, state.updatedAtMs)}</span>
            </span>
            ${canDismiss ? `<button class="dismiss-btn" data-dismiss-id="${escapeHtml(s.sessionId)}" title="忽略并隐藏此项">×</button>` : ''}
          </div>
        </div>
        <div class="session-summary">${escapeHtml(s.detail)}</div>
      </div>
    </div>
  `;

  if (!canDismiss) return innerCard;

  return `
    <div class="swipe-wrap" data-swipe-id="${escapeHtml(s.sessionId)}">
      <div class="swipe-backdrop">标为已读 / 忽略</div>
      ${innerCard}
    </div>
  `;
}

function renderFilterBar(state: IslandDisplayState): string {
  const hasTerminal = state.sessions.some((s) => s.phase === 'completed' || s.phase === 'error');
  const activeKinds = (['agy', 'codex', 'claude'] as AgentFilter[]).filter(
    (k) => (state.filterCounts[k] ?? 0) > 0
  ).length;
  if (activeKinds < 2 && state.selectedFilter === 'all' && !hasTerminal) {
    return '';
  }

  const labels: Record<AgentFilter, string> = {
    all: '全部',
    agy: 'agy',
    codex: 'Codex',
    claude: 'Claude',
  };

  const pills = (['all', 'agy', 'codex', 'claude'] as AgentFilter[])
    .filter((f) => f === 'all' || (state.filterCounts[f] ?? 0) > 0 || state.selectedFilter === f)
    .map((f) => {
      const count = state.filterCounts[f] ?? 0;
      return `<button class="filter-pill ${state.selectedFilter === f ? 'active' : ''}" data-filter="${f}">
        <span>${labels[f]}</span>
        ${count > 0 ? `<span class="filter-count">${count}</span>` : ''}
      </button>`;
    })
    .join('');

  return `
    <div class="filter-bar">
      ${pills}
      ${hasTerminal ? `<button class="clear-btn" data-action="mark-all-read">清空已完</button>` : ''}
    </div>
  `;
}

function renderDetailView(s: IslandSessionViewModel, state: IslandDisplayState): string {
  const accent = phaseColor(s.phase, s.attention);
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
      <div class="ctx-detail-block">
        <div class="ctx-detail-head">
          <span style="color:rgba(255,255,255,0.52)">上下文 · 橙 ${formattedTokens(state.contextWarningTokens)} / 红 ${formattedTokens(state.contextDangerTokens)}</span>
          <span style="color:${color};font-family:Consolas,monospace;font-weight:600">${escapeHtml(contextUsageDetailText(s.contextUsage))}</span>
        </div>
        <div class="ctx-detail-track"><div class="ctx-detail-fill" style="width:${Math.max(2, pct)}%;background:${color}"></div></div>
      </div>
    `;
  }

  const eventsHtml =
    s.recentEvents.length === 0
      ? `<div style="font-size:11px;color:rgba(255,255,255,0.38);padding:6px 0">暂无局部事件记录</div>`
      : [...s.recentEvents]
          .reverse()
          .map(
            (ev) => `
          <div class="event-item">
            <div class="event-item-head">
              <span>${escapeHtml(ev.title)}</span>
              <span class="event-item-time">${formatClock(ev.timestamp)}</span>
            </div>
            <div class="event-item-detail">${escapeHtml(ev.detail)}</div>
          </div>
        `
          )
          .join('');

  return `
    <div class="expanded-wrap">
      <div class="topbar" id="drag-topbar">
        <div class="topbar-left">
          <canvas class="mascot-canvas" data-mascot-state="${s.phase === 'running' ? 'working' : s.phase === 'error' ? 'error' : 'completed'}" width="20" height="20"></canvas>
          <span class="topbar-title">${escapeHtml(s.agent)} · 详情（只读）</span>
        </div>
        ${renderToolbar(state)}
      </div>
      <div class="detail-card">
        <div class="detail-top">
          <button class="pill-action-btn" data-action="back-to-list">‹ 返回列表</button>
          <span class="source-badge" style="color:${accent};background:${accent}24">${phaseLabel}</span>
        </div>
        <div class="detail-title">${escapeHtml(s.title)}</div>
        <div class="meta-chips">
          ${s.projectName ? `<span class="meta-chip">${escapeHtml(s.projectName)}</span>` : ''}
          ${s.modelName ? `<span class="meta-chip">${escapeHtml(s.modelName)}</span>` : ''}
          ${s.progress.completedSteps > 0 ? `<span class="meta-chip">${s.progress.completedSteps} 步</span>` : ''}
          ${s.progress.tokenCount > 0 ? `<span class="meta-chip">${formattedTokens(s.progress.tokenCount)} tok</span>` : ''}
          <span class="meta-chip">${elapsedLabel(s.startedAtMs, s.lastActivityAtMs)}</span>
        </div>
        ${ctxHtml}
        <div class="detail-status-box">${escapeHtml(s.detail)}</div>
        <div class="events-scroll">${eventsHtml}</div>
        <div class="detail-actions">
          <button class="pill-action-btn" data-action="open-host-app" data-session-id="${escapeHtml(s.sessionId)}">跳到对话</button>
          ${s.workspacePath ? `<button class="pill-action-btn" data-action="open-workspace" data-session-id="${escapeHtml(s.sessionId)}">打开目录</button>` : ''}
          <button class="pill-action-btn" data-action="open-detail-window" data-session-id="${escapeHtml(s.sessionId)}">独立窗口</button>
          ${s.phase !== 'running' ? `<button class="pill-action-btn" style="margin-left:auto" data-action="dismiss-session" data-session-id="${escapeHtml(s.sessionId)}">隐藏此条</button>` : ''}
        </div>
      </div>
    </div>
  `;
}

function render(state: IslandDisplayState): void {
  currentState = state;
  for (const a of mascotAnimators) a.stop();
  mascotAnimators = [];

  if (!state.visible) {
    shell.style.display = 'none';
    return;
  }
  shell.style.display = 'flex';

  const displayId = window.__AGENT_ISLAND_DISPLAY_ID ?? 0;
  const pref = state.settings.layoutByDisplayId[String(displayId)] ?? {};

  if (!state.expanded) {
    const active = state.sessions[0] ?? null;
    const width = Math.round(pref.compactContentWidth ?? (active ? 290 : 210));
    const height = 32;
    shell.className = 'island-shell compact';
    shell.style.width = `${width}px`;
    shell.style.height = `${height}px`;
    updateNotchSvg(width, height, false);

    if (state.compactReminder) {
      const mState: MascotState = state.compactReminder.phase === 'error' ? 'error' : 'completed';
      contentEl.innerHTML = `
        <div class="compact-row" id="compact-pill">
          <canvas class="mascot-canvas" data-mascot-state="${mState}" width="18" height="18"></canvas>
          <span class="compact-title" style="color:${mState === 'error' ? '#ef4444' : '#22c55e'}">${mState === 'error' ? '任务出错' : '任务完成'}</span>
          <span class="compact-subtitle">点击展开查看</span>
          ${renderPillBadge(state)}
        </div>
      `;
    } else if (active) {
      const mState: MascotState =
        active.phase === 'running' ? 'working' : active.phase === 'error' ? 'error' : 'completed';
      const titleClass = active.phase === 'running' ? 'compact-title running' : 'compact-title';
      contentEl.innerHTML = `
        <div class="compact-row" id="compact-pill">
          <canvas class="mascot-canvas" data-mascot-state="${mState}" width="18" height="18"></canvas>
          <span class="${titleClass}" style="${active.phase !== 'running' ? `color:${phaseColor(active.phase, active.attention)}` : ''}">${escapeHtml(active.title)}</span>
          <span class="compact-subtitle">${escapeHtml(active.compactDetail)}</span>
          ${renderPillBadge(state)}
        </div>
      `;
    } else {
      contentEl.innerHTML = `
        <div class="idle-mark" id="compact-pill">
          <canvas class="mascot-canvas" data-mascot-state="idle" width="16" height="16"></canvas>
          <span>Agent Island</span>
        </div>
      `;
    }
  } else {
    const width = Math.round(pref.expandedContentWidth ?? (state.sessions.length > 0 ? 476 : 400));
    shell.className = 'island-shell expanded';
    shell.style.width = `${width}px`;
    shell.style.height = 'auto';

    if (state.displaySurface === 'detail' && state.inspectedSession) {
      contentEl.innerHTML = renderDetailView(state.inspectedSession, state);
    } else if (state.displaySurface === 'transientCard' && state.sessions[0]) {
      const s = state.sessions[0];
      const mState: MascotState = s.phase === 'error' ? 'error' : 'completed';
      contentEl.innerHTML = `
        <div class="expanded-wrap">
          <div class="topbar" id="drag-topbar">
            <div class="topbar-left">
              <canvas class="mascot-canvas" data-mascot-state="${mState}" width="20" height="20"></canvas>
              <span class="topbar-title">${s.phase === 'error' ? '任务出错提醒' : '任务已完成'}</span>
            </div>
            ${renderToolbar(state)}
          </div>
          ${renderSessionCard(s, state)}
        </div>
      `;
    } else if (state.sessions.length > 0) {
      const hasRunning = state.sessions.some((s) => s.phase === 'running');
      const mState: MascotState = hasRunning ? 'working' : 'completed';
      contentEl.innerHTML = `
        <div class="expanded-wrap">
          <div class="topbar" id="drag-topbar">
            <div class="topbar-left">
              <canvas class="mascot-canvas" data-mascot-state="${mState}" width="20" height="20"></canvas>
              <span class="topbar-title">活跃与待查看 · ${state.sessions.length} 项</span>
            </div>
            ${renderToolbar(state)}
          </div>
          ${renderFilterBar(state)}
          <div class="session-list">
            ${state.sessions.map((s) => renderSessionCard(s, state)).join('')}
          </div>
        </div>
      `;
    } else {
      contentEl.innerHTML = `
        <div class="expanded-wrap">
          <div class="topbar" id="drag-topbar">
            <div class="topbar-left">
              <canvas class="mascot-canvas" data-mascot-state="idle" width="20" height="20"></canvas>
              <span class="topbar-title">Agent Island</span>
            </div>
            ${renderToolbar(state)}
          </div>
          ${renderFilterBar(state)}
          <div class="idle-card">
            <div class="idle-card-text">
              <div class="idle-card-title">${state.selectedFilter === 'all' ? '所有任务已处理 · 只读监听中' : `${state.selectedFilter} 暂无活跃或未读任务`}</div>
              <div class="idle-card-sub">当 agy、Codex 或 Claude 有新任务运行或完成时将自动出现</div>
            </div>
            <button class="pill-action-btn" data-action="${state.selectedFilter === 'all' ? 'refresh-now' : 'reset-filter'}">${state.selectedFilter === 'all' ? '刷新' : '看全部'}</button>
            <button class="pill-action-btn" data-action="open-settings">设置</button>
          </div>
        </div>
      `;
    }

    const measuredH = Math.max(96, Math.ceil(contentEl.scrollHeight));
    shell.style.height = `${measuredH}px`;
    updateNotchSvg(width, measuredH, true);
  }

  for (const canvas of Array.from(contentEl.querySelectorAll<HTMLCanvasElement>('.mascot-canvas'))) {
    const mState = (canvas.dataset.mascotState as MascotState) || 'idle';
    const anim = new MascotCanvasAnimator(canvas, state.mascotSkin, mState);
    anim.start();
    mascotAnimators.push(anim);
  }

  attachSwipeHandlers();
}

function attachSwipeHandlers(): void {
  for (const wrap of Array.from(contentEl.querySelectorAll<HTMLElement>('.swipe-wrap'))) {
    const card = wrap.querySelector<HTMLElement>('.session-card');
    const backdrop = wrap.querySelector<HTMLElement>('.swipe-backdrop');
    const sid = wrap.dataset.swipeId;
    if (!card || !backdrop || !sid) continue;

    let startX = 0;
    let dx = 0;
    let swiping = false;

    card.addEventListener('pointerdown', (ev) => {
      if ((ev.target as HTMLElement).closest('button')) return;
      startX = ev.clientX;
      dx = 0;
      swiping = true;
    });

    card.addEventListener('pointermove', (ev) => {
      if (!swiping) return;
      dx = ev.clientX - startX;
      if (Math.abs(dx) > 6) {
        card.style.transition = 'none';
        card.style.transform = `translateX(${dx}px)`;
        backdrop.style.opacity = '1';
        backdrop.style.background = dx >= 0 ? 'rgba(0, 217, 197, 0.85)' : 'rgba(59, 130, 246, 0.85)';
        backdrop.style.justifyContent = dx >= 0 ? 'flex-start' : 'flex-end';
        backdrop.textContent = dx >= 0 ? '标为已读' : '不再显示';
      }
    });

    const endSwipe = () => {
      if (!swiping) return;
      swiping = false;
      card.style.transition = '';
      if (Math.abs(dx) >= 110) {
        window.agentIslandAPI.sendIslandAction({ type: 'dismiss-session', sessionId: sid });
      } else {
        card.style.transform = '';
        backdrop.style.opacity = '0';
        if (Math.abs(dx) <= 4) {
          window.agentIslandAPI.sendIslandAction({ type: 'focus-session', sessionId: sid });
        }
      }
      dx = 0;
    };

    card.addEventListener('pointerup', endSwipe);
    card.addEventListener('pointercancel', endSwipe);
  }
}

// Pointer pass-through outside visual island
document.addEventListener('pointermove', (ev) => {
  if (isDraggingLayout) return;
  const rect = shell.getBoundingClientRect();
  const inside =
    ev.clientX >= rect.left - 8 &&
    ev.clientX <= rect.right + 8 &&
    ev.clientY >= rect.top &&
    ev.clientY <= rect.bottom + 4;
  if (inside !== mouseCaptured) {
    mouseCaptured = inside;
    window.agentIslandAPI.setMouseCapture(inside);
    window.agentIslandAPI.sendIslandAction({
      type: 'hover',
      inside,
      displayId: window.__AGENT_ISLAND_DISPLAY_ID ?? 0,
    });
  }
});

shell.addEventListener('pointerleave', () => {
  if (isDraggingLayout) return;
  if (mouseCaptured) {
    mouseCaptured = false;
    window.agentIslandAPI.setMouseCapture(false);
    window.agentIslandAPI.sendIslandAction({ type: 'hover', inside: false });
  }
});

// Click delegation
contentEl.addEventListener('click', (ev) => {
  const target = ev.target as HTMLElement;
  const dismissBtn = target.closest<HTMLElement>('[data-dismiss-id]');
  if (dismissBtn) {
    ev.stopPropagation();
    window.agentIslandAPI.sendIslandAction({
      type: 'dismiss-session',
      sessionId: dismissBtn.dataset.dismissId,
    });
    return;
  }

  const filterBtn = target.closest<HTMLElement>('[data-filter]');
  if (filterBtn) {
    ev.stopPropagation();
    window.agentIslandAPI.sendIslandAction({
      type: 'select-filter',
      filter: filterBtn.dataset.filter,
    });
    return;
  }

  const actionEl = target.closest<HTMLElement>('[data-action]');
  if (actionEl) {
    ev.stopPropagation();
    const action = actionEl.dataset.action;
    if (action === 'reset-filter') {
      window.agentIslandAPI.sendIslandAction({ type: 'select-filter', filter: 'all' });
    } else {
      window.agentIslandAPI.sendIslandAction({
        type: action,
        sessionId: actionEl.dataset.sessionId,
      });
    }
    return;
  }

  const cardEl = target.closest<HTMLElement>('.session-card[data-can-dismiss="false"]');
  if (cardEl && cardEl.dataset.sessionId) {
    window.agentIslandAPI.sendIslandAction({
      type: 'focus-session',
      sessionId: cardEl.dataset.sessionId,
    });
    return;
  }

  if (target.closest('#compact-pill')) {
    window.agentIslandAPI.sendIslandAction({
      type: 'expand',
      displayId: window.__AGENT_ISLAND_DISPLAY_ID ?? 0,
    });
  }
});

// Width resize handles
function setupResizeHandle(handle: HTMLElement, side: 'left' | 'right'): void {
  handle.addEventListener('pointerdown', (ev) => {
    if (!currentState) return;
    ev.preventDefault();
    ev.stopPropagation();
    isDraggingLayout = true;
    shell.classList.add('dragging');
    const startX = ev.screenX;
    const startWidth = shell.getBoundingClientRect().width;
    const expanded = currentState.expanded;
    const minW = expanded ? 380 : 120;
    const maxW = 900;

    const onMove = (moveEv: PointerEvent) => {
      const delta = side === 'right' ? moveEv.screenX - startX : startX - moveEv.screenX;
      const nextW = Math.round(Math.min(maxW, Math.max(minW, startWidth + delta * 2)));
      shell.style.width = `${nextW}px`;
      updateNotchSvg(nextW, shell.getBoundingClientRect().height, expanded);
    };

    const onUp = () => {
      window.removeEventListener('pointermove', onMove);
      window.removeEventListener('pointerup', onUp);
      isDraggingLayout = false;
      shell.classList.remove('dragging');
      const finalW = Math.round(shell.getBoundingClientRect().width);
      window.agentIslandAPI.resizeIslandFrame({
        displayId: window.__AGENT_ISLAND_DISPLAY_ID ?? 0,
        contentWidth: finalW,
        expanded,
        commit: true,
      });
    };

    window.addEventListener('pointermove', onMove);
    window.addEventListener('pointerup', onUp);
  });
}

setupResizeHandle(resizeLeftEl, 'left');
setupResizeHandle(resizeRightEl, 'right');

// Top bar horizontal move drag
contentEl.addEventListener('pointerdown', (ev) => {
  const target = ev.target as HTMLElement;
  if (!target.closest('#drag-topbar') || target.closest('button')) return;
  if (!currentState) return;
  const startX = ev.screenX;
  const startWinScreenLeft = window.screenX;
  const winW = window.outerWidth;
  const screenW = window.screen.width || 1920;
  let moved = false;

  const onMove = (moveEv: PointerEvent) => {
    if (Math.abs(moveEv.screenX - startX) > 4) {
      moved = true;
      isDraggingLayout = true;
      const nextCenter = startWinScreenLeft + winW / 2 + (moveEv.screenX - startX);
      const ratio = Math.min(1, Math.max(0, nextCenter / screenW));
      window.agentIslandAPI.resizeIslandFrame({
        displayId: window.__AGENT_ISLAND_DISPLAY_ID ?? 0,
        centerXRatio: ratio,
        expanded: currentState?.expanded ?? false,
      });
    }
  };

  const onUp = () => {
    window.removeEventListener('pointermove', onMove);
    window.removeEventListener('pointerup', onUp);
    if (moved) {
      isDraggingLayout = false;
    }
  };

  window.addEventListener('pointermove', onMove);
  window.addEventListener('pointerup', onUp);
});

window.agentIslandAPI.onStateUpdate(render);
window.agentIslandAPI.onPlaySound(playSoundFile);
void window.agentIslandAPI.getState().then(render);
