import { MASCOT_SKINS, SOUND_CHOICES } from '../../shared/assets';
import { clampContextThresholds, formattedTokens } from '../../shared/contextUsage';
import { AppSettingsData, IslandDisplayState } from '../../shared/types';
import { MascotCanvasAnimator } from '../island/mascot';

interface SettingsBridge {
  getState(): Promise<IslandDisplayState>;
  onStateUpdate(cb: (state: IslandDisplayState) => void): () => void;
  updateSettings(patch: Partial<AppSettingsData>): Promise<AppSettingsData>;
  sendSettingsAction(action: string, payload?: Record<string, unknown>): Promise<unknown>;
}

declare global {
  interface Window {
    agentIslandAPI: SettingsBridge;
  }
}

const tabContentEl = document.getElementById('tab-content') as HTMLElement;
const tabButtons = Array.from(document.querySelectorAll<HTMLButtonElement>('.tab-btn'));
const btnToggleExpand = document.getElementById('btn-toggle-expand') as HTMLButtonElement;
const btnQuit = document.getElementById('btn-quit') as HTMLButtonElement;

let activeTab: 'appearance' | 'monitors' | 'alerts' = 'appearance';
let latestState: IslandDisplayState | null = null;
let animators: MascotCanvasAnimator[] = [];

function clearAnimators(): void {
  for (const a of animators) a.stop();
  animators = [];
}

function updateThresholdBadgesAndControls(warningTokens: number, dangerTokens: number): void {
  const warnSlider = document.getElementById('slider-warn') as HTMLInputElement | null;
  const warnInput = document.getElementById('input-warn-k') as HTMLInputElement | null;
  const dangerSlider = document.getElementById('slider-danger') as HTMLInputElement | null;
  const dangerInput = document.getElementById('input-danger-k') as HTMLInputElement | null;

  const warnK = Math.round(warningTokens / 1000);
  const dangerK = Math.round(dangerTokens / 1000);

  if (warnSlider) warnSlider.value = String(Math.min(1000, Math.max(10, warnK)));
  if (warnInput) warnInput.value = String(warnK);
  if (dangerSlider) dangerSlider.value = String(Math.min(1000, Math.max(10, dangerK)));
  if (dangerInput) dangerInput.value = String(dangerK);

  const badgeNormal = document.getElementById('badge-normal');
  const badgeWarn = document.getElementById('badge-warn');
  const badgeDanger = document.getElementById('badge-danger');
  if (badgeNormal) badgeNormal.textContent = `< ${formattedTokens(warningTokens)} 正常`;
  if (badgeWarn) badgeWarn.textContent = `≥ ${formattedTokens(warningTokens)} 提醒`;
  if (badgeDanger) badgeDanger.textContent = `≥ ${formattedTokens(dangerTokens)} 警告`;

  for (const btn of Array.from(document.querySelectorAll<HTMLButtonElement>('.preset-btn'))) {
    const pw = Number(btn.dataset.warn);
    const pd = Number(btn.dataset.danger);
    btn.classList.toggle('active', pw === warningTokens && pd === dangerTokens);
  }
}

function render(state: IslandDisplayState, forceFullRender = true): void {
  latestState = state;
  btnToggleExpand.textContent = state.expanded ? '收起灵动岛' : '展开灵动岛';

  if (!forceFullRender && activeTab === 'appearance') {
    updateThresholdBadgesAndControls(state.contextWarningTokens, state.contextDangerTokens);
    return;
  }

  clearAnimators();
  const s = state.settings;

  if (activeTab === 'appearance') {
    const warnK = Math.round(s.contextWarningTokens / 1000);
    const dangerK = Math.round(s.contextDangerTokens / 1000);

    const presets = [
      { title: '轻量 80k/150k', warn: 80_000, danger: 150_000 },
      { title: '推荐 120k/200k', warn: 120_000, danger: 200_000 },
      { title: '宽松 200k/400k', warn: 200_000, danger: 400_000 },
      { title: '长上下文 400k/700k', warn: 400_000, danger: 700_000 },
    ];

    tabContentEl.innerHTML = `
      <div class="group-box">
        <div class="group-title">灵动岛与系统行为</div>
        <label class="toggle-row"><span>显示顶部悬浮灵动岛</span><input type="checkbox" id="chk-visible" ${s.islandVisible ? 'checked' : ''} /></label>
        <label class="toggle-row"><span>鼠标悬停胶囊时自动展开（离开后自动收起）</span><input type="checkbox" id="chk-hover" ${s.hoverToExpand ? 'checked' : ''} /></label>
        <label class="toggle-row"><span>轻提醒模式（任务完成/出错时不自动弹出卡片，仅更新胶囊徽标）</span><input type="checkbox" id="chk-subtle" ${s.subtleReminders ? 'checked' : ''} /></label>
        <label class="toggle-row"><span>登录 Windows 时自动启动</span><input type="checkbox" id="chk-login" ${s.launchAtLogin ? 'checked' : ''} /></label>
        <div class="select-row">
          <span>显示屏幕</span>
          <select id="sel-target">
            <option value="allDisplays" ${s.displayTarget === 'allDisplays' ? 'selected' : ''}>全部显示器</option>
            <option value="primaryOnly" ${s.displayTarget === 'primaryOnly' ? 'selected' : ''}>仅主显示器</option>
          </select>
        </div>
        <div class="select-row">
          <span>灵动岛展示模式</span>
          <select id="sel-mode">
            <option value="activeAndRecent" ${s.displayMode === 'activeAndRecent' ? 'selected' : ''}>仅运行中与未处理结果（推荐）</option>
            <option value="active" ${s.displayMode === 'active' ? 'selected' : ''}>仅运行中与未读</option>
            <option value="primary" ${s.displayMode === 'primary' ? 'selected' : ''}>仅优先单任务</option>
            <option value="all" ${s.displayMode === 'all' ? 'selected' : ''}>显示全部 7 天会话</option>
          </select>
        </div>
        <div class="select-row">
          <span class="muted">可拖拽灵动岛顶部移动位置，或拖拽左右边缘调整宽度。</span>
          <button id="btn-reset-layout" class="btn-secondary">重置位置与宽度</button>
        </div>
      </div>

      <div class="group-box">
        <div class="group-title">上下文 Token 变色阈值</div>
        <div class="muted">按对话当前占用的 Token 数量变色（不再按窗口百分比），适合 1M 大上下文模型提前提醒压缩。</div>
        <div class="preset-row">
          <span class="muted">快捷预设</span>
          ${presets
            .map(
              (p) =>
                `<button class="preset-btn ${s.contextWarningTokens === p.warn && s.contextDangerTokens === p.danger ? 'active' : ''}" data-warn="${p.warn}" data-danger="${p.danger}">${p.title}</button>`
            )
            .join('')}
        </div>
        <div class="threshold-row">
          <div class="threshold-label"><span class="dot" style="background:#ff6600"></span><span>橙色提醒阈值</span></div>
          <input class="threshold-slider" id="slider-warn" type="range" min="10" max="1000" step="10" value="${Math.min(1000, Math.max(10, warnK))}" />
          <div class="k-input-wrap"><input class="k-input" id="input-warn-k" type="number" min="10" max="2000" step="10" value="${warnK}" /><span class="muted">k</span></div>
        </div>
        <div class="threshold-row">
          <div class="threshold-label"><span class="dot" style="background:#ef4444"></span><span>红色警告阈值</span></div>
          <input class="threshold-slider" id="slider-danger" type="range" min="10" max="1000" step="10" value="${Math.min(1000, Math.max(10, dangerK))}" />
          <div class="k-input-wrap"><input class="k-input" id="input-danger-k" type="number" min="10" max="2000" step="10" value="${dangerK}" /><span class="muted">k</span></div>
        </div>
        <div class="preview-badges">
          <span class="muted">颜色效果</span>
          <span id="badge-normal" class="preview-badge" style="color:#66c7f5;background:rgba(102,199,245,0.16)">&lt; ${formattedTokens(s.contextWarningTokens)} 正常</span>
          <span id="badge-warn" class="preview-badge" style="color:#ff6600;background:rgba(255,102,0,0.16)">≥ ${formattedTokens(s.contextWarningTokens)} 提醒</span>
          <span id="badge-danger" class="preview-badge" style="color:#ef4444;background:rgba(239,68,68,0.16)">≥ ${formattedTokens(s.contextDangerTokens)} 警告</span>
        </div>
      </div>

      <div class="group-box">
        <div class="group-title">角色皮肤（迁移自 Cindy）</div>
        <div class="skin-grid">
          ${MASCOT_SKINS.map(
            (skin) => `
            <button class="skin-card ${s.mascotSkin === skin.id ? 'selected' : ''}" data-skin="${skin.id}">
              <div class="skin-preview-box">
                <canvas class="skin-canvas" data-skin="${skin.id}" width="38" height="38"></canvas>
              </div>
              <span>${skin.displayName}</span>
            </button>
          `
          ).join('')}
        </div>
      </div>
    `;

    bindAppearanceHandlers();
  } else if (activeTab === 'monitors') {
    const agyCount = state.historySessions.filter((x) => x.agent === 'agy').length;
    const codexCount = state.historySessions.filter((x) => x.agent === 'codex').length;
    const claudeCount = state.historySessions.filter((x) => x.agent === 'claude').length;

    const badge = (ok: boolean, count: number) =>
      `<span class="status-chip" style="color:${ok ? '#4ade80' : '#9ca3af'};background:${ok ? 'rgba(74,222,128,0.14)' : 'rgba(156,163,175,0.14)'}">${ok ? `已就绪 (${count})` : '未检测到数据'}</span>`;

    tabContentEl.innerHTML = `
      <div class="shield-banner">
        <div class="shield-title">严格只读监听承诺（Zero-Hook）</div>
        <div class="muted">本应用绝不写入 hooks.json / settings.json，不插入任何工具审批 hook，不接管命令确认流程，不破坏您原有的 auto-approve / always allow 配置。</div>
      </div>
      <div class="group-box">
        <div class="group-title">已接入的本地 AI Coding Agent（Windows / 跨平台路径）</div>
        <div class="monitor-row">
          <div>
            <div><strong>Antigravity (agy)</strong>${badge(state.health.agyAvailable, agyCount)}</div>
            <div class="monitor-path">%USERPROFILE%\\.gemini\\antigravity\\conversation_summaries.db</div>
          </div>
          <input type="checkbox" id="chk-mon-agy" ${s.monitorAgy ? 'checked' : ''} />
        </div>
        <div class="monitor-row">
          <div>
            <div><strong>Codex CLI / Codex App</strong>${badge(state.health.codexAvailable, codexCount)}</div>
            <div class="monitor-path">%USERPROFILE%\\.codex\\state_5.sqlite + sessions\\*\\rollout-*.jsonl</div>
          </div>
          <input type="checkbox" id="chk-mon-codex" ${s.monitorCodex ? 'checked' : ''} />
        </div>
        <div class="monitor-row">
          <div>
            <div><strong>Claude Code</strong>${badge(state.health.claudeAvailable, claudeCount)}</div>
            <div class="monitor-path">%USERPROFILE%\\.claude\\projects\\*\\*.jsonl</div>
          </div>
          <input type="checkbox" id="chk-mon-claude" ${s.monitorClaude ? 'checked' : ''} />
        </div>
        <label class="toggle-row"><span>过滤 Cindy 内部机器人工作区会话</span><input type="checkbox" id="chk-hide-bots" ${s.hideCindyInternalBots ? 'checked' : ''} /></label>
      </div>
      <div class="select-row">
        <button id="btn-refresh-now" class="btn-secondary">立即扫描刷新</button>
        <span class="muted">活跃/未读 ${state.allVisibleCount} 项 · 近期索引 ${state.historySessions.length} 项</span>
      </div>
    `;

    document.getElementById('chk-mon-agy')?.addEventListener('change', (e) => {
      void window.agentIslandAPI.updateSettings({ monitorAgy: (e.target as HTMLInputElement).checked });
    });
    document.getElementById('chk-mon-codex')?.addEventListener('change', (e) => {
      void window.agentIslandAPI.updateSettings({ monitorCodex: (e.target as HTMLInputElement).checked });
    });
    document.getElementById('chk-mon-claude')?.addEventListener('change', (e) => {
      void window.agentIslandAPI.updateSettings({ monitorClaude: (e.target as HTMLInputElement).checked });
    });
    document.getElementById('chk-hide-bots')?.addEventListener('change', (e) => {
      void window.agentIslandAPI.updateSettings({ hideCindyInternalBots: (e.target as HTMLInputElement).checked });
    });
    document.getElementById('btn-refresh-now')?.addEventListener('click', () => {
      void window.agentIslandAPI.sendSettingsAction('refresh-now');
    });
  } else {
    const soundOptions = (selected: string) =>
      SOUND_CHOICES.map(
        (c) => `<option value="${c.id}" ${selected === c.id ? 'selected' : ''}>${c.label}</option>`
      ).join('');

    tabContentEl.innerHTML = `
      <div class="group-box">
        <div class="group-title">系统通知</div>
        <label class="toggle-row"><span>当任务完成或出错时发送 Windows 通知提醒</span><input type="checkbox" id="chk-notifs" ${s.notificationsEnabled ? 'checked' : ''} /></label>
        <div class="muted">点击通知可直接展开顶部灵动岛并定位到对应会话详情。</div>
      </div>
      <div class="group-box">
        <div class="group-title">提示音效（来自 Cindy 素材库）</div>
        <label class="toggle-row"><span>启用提示音</span><input type="checkbox" id="chk-sound" ${s.soundEnabled ? 'checked' : ''} /></label>
        <div class="select-row">
          <span>任务完成</span>
          <div style="display:flex;gap:8px;align-items:center">
            <select id="sel-sound-complete">${soundOptions(s.soundComplete)}</select>
            <button class="btn-secondary" data-preview-sound="sel-sound-complete">试听</button>
          </div>
        </div>
        <div class="select-row">
          <span>任务出错</span>
          <div style="display:flex;gap:8px;align-items:center">
            <select id="sel-sound-error">${soundOptions(s.soundError)}</select>
            <button class="btn-secondary" data-preview-sound="sel-sound-error">试听</button>
          </div>
        </div>
        <div class="select-row">
          <span>新任务启动</span>
          <div style="display:flex;gap:8px;align-items:center">
            <select id="sel-sound-start">${soundOptions(s.soundStart)}</select>
            <button class="btn-secondary" data-preview-sound="sel-sound-start">试听</button>
          </div>
        </div>
      </div>
    `;

    document.getElementById('chk-notifs')?.addEventListener('change', (e) => {
      void window.agentIslandAPI.updateSettings({ notificationsEnabled: (e.target as HTMLInputElement).checked });
    });
    document.getElementById('chk-sound')?.addEventListener('change', (e) => {
      void window.agentIslandAPI.updateSettings({ soundEnabled: (e.target as HTMLInputElement).checked });
    });
    document.getElementById('sel-sound-complete')?.addEventListener('change', (e) => {
      void window.agentIslandAPI.updateSettings({ soundComplete: (e.target as HTMLSelectElement).value });
    });
    document.getElementById('sel-sound-error')?.addEventListener('change', (e) => {
      void window.agentIslandAPI.updateSettings({ soundError: (e.target as HTMLSelectElement).value });
    });
    document.getElementById('sel-sound-start')?.addEventListener('change', (e) => {
      void window.agentIslandAPI.updateSettings({ soundStart: (e.target as HTMLSelectElement).value });
    });
    for (const btn of Array.from(document.querySelectorAll<HTMLButtonElement>('[data-preview-sound]'))) {
      btn.addEventListener('click', () => {
        const sel = document.getElementById(btn.dataset.previewSound!) as HTMLSelectElement | null;
        if (sel && sel.value !== 'none') {
          void window.agentIslandAPI.sendSettingsAction('preview-sound', { soundId: sel.value });
        }
      });
    }
  }
}

function bindAppearanceHandlers(): void {
  document.getElementById('chk-visible')?.addEventListener('change', (e) => {
    void window.agentIslandAPI.updateSettings({ islandVisible: (e.target as HTMLInputElement).checked });
  });
  document.getElementById('chk-hover')?.addEventListener('change', (e) => {
    void window.agentIslandAPI.updateSettings({ hoverToExpand: (e.target as HTMLInputElement).checked });
  });
  document.getElementById('chk-subtle')?.addEventListener('change', (e) => {
    void window.agentIslandAPI.updateSettings({ subtleReminders: (e.target as HTMLInputElement).checked });
  });
  document.getElementById('chk-login')?.addEventListener('change', (e) => {
    void window.agentIslandAPI.updateSettings({ launchAtLogin: (e.target as HTMLInputElement).checked });
  });
  document.getElementById('sel-target')?.addEventListener('change', (e) => {
    void window.agentIslandAPI.updateSettings({
      displayTarget: (e.target as HTMLSelectElement).value as AppSettingsData['displayTarget'],
    });
  });
  document.getElementById('sel-mode')?.addEventListener('change', (e) => {
    void window.agentIslandAPI.updateSettings({
      displayMode: (e.target as HTMLSelectElement).value as AppSettingsData['displayMode'],
    });
  });
  document.getElementById('btn-reset-layout')?.addEventListener('click', () => {
    void window.agentIslandAPI.sendSettingsAction('reset-layout');
  });

  const applyThresholds = (warnTokens: number, dangerTokens: number) => {
    const clamped = clampContextThresholds(warnTokens, dangerTokens);
    updateThresholdBadgesAndControls(clamped.warningTokens, clamped.dangerTokens);
    void window.agentIslandAPI.updateSettings({
      contextWarningTokens: clamped.warningTokens,
      contextDangerTokens: clamped.dangerTokens,
    });
  };

  for (const btn of Array.from(document.querySelectorAll<HTMLButtonElement>('.preset-btn'))) {
    btn.addEventListener('click', () => {
      applyThresholds(Number(btn.dataset.warn), Number(btn.dataset.danger));
    });
  }

  const warnSlider = document.getElementById('slider-warn') as HTMLInputElement | null;
  const warnInput = document.getElementById('input-warn-k') as HTMLInputElement | null;
  const dangerSlider = document.getElementById('slider-danger') as HTMLInputElement | null;
  const dangerInput = document.getElementById('input-danger-k') as HTMLInputElement | null;

  warnSlider?.addEventListener('input', () => {
    const newWarn = Number(warnSlider.value) * 1000;
    const curDanger = latestState?.contextDangerTokens ?? 200_000;
    applyThresholds(newWarn, Math.max(newWarn, curDanger));
  });

  dangerSlider?.addEventListener('input', () => {
    const newDanger = Number(dangerSlider.value) * 1000;
    const curWarn = latestState?.contextWarningTokens ?? 120_000;
    applyThresholds(Math.min(curWarn, newDanger), newDanger);
  });

  warnInput?.addEventListener('input', () => {
    const k = Number.parseInt(warnInput.value, 10);
    if (Number.isFinite(k) && k >= 10 && k <= 2000) {
      const newWarn = k * 1000;
      const curDanger = latestState?.contextDangerTokens ?? 200_000;
      const clamped = clampContextThresholds(newWarn, Math.max(newWarn, curDanger));
      if (warnSlider) warnSlider.value = String(Math.min(1000, Math.max(10, Math.round(clamped.warningTokens / 1000))));
      if (dangerSlider) dangerSlider.value = String(Math.min(1000, Math.max(10, Math.round(clamped.dangerTokens / 1000))));
      if (dangerInput) dangerInput.value = String(Math.round(clamped.dangerTokens / 1000));
      void window.agentIslandAPI.updateSettings({
        contextWarningTokens: clamped.warningTokens,
        contextDangerTokens: clamped.dangerTokens,
      });
    }
  });

  dangerInput?.addEventListener('input', () => {
    const k = Number.parseInt(dangerInput.value, 10);
    if (Number.isFinite(k) && k >= 10 && k <= 2000) {
      const newDanger = k * 1000;
      const curWarn = latestState?.contextWarningTokens ?? 120_000;
      const clamped = clampContextThresholds(Math.min(curWarn, newDanger), newDanger);
      if (warnSlider) warnSlider.value = String(Math.min(1000, Math.max(10, Math.round(clamped.warningTokens / 1000))));
      if (warnInput) warnInput.value = String(Math.round(clamped.warningTokens / 1000));
      if (dangerSlider) dangerSlider.value = String(Math.min(1000, Math.max(10, Math.round(clamped.dangerTokens / 1000))));
      void window.agentIslandAPI.updateSettings({
        contextWarningTokens: clamped.warningTokens,
        contextDangerTokens: clamped.dangerTokens,
      });
    }
  });

  for (const card of Array.from(document.querySelectorAll<HTMLButtonElement>('.skin-card'))) {
    card.addEventListener('click', () => {
      const skin = card.dataset.skin!;
      for (const c of Array.from(document.querySelectorAll('.skin-card'))) {
        c.classList.toggle('selected', (c as HTMLElement).dataset.skin === skin);
      }
      void window.agentIslandAPI.updateSettings({ mascotSkin: skin });
    });
  }

  for (const canvas of Array.from(document.querySelectorAll<HTMLCanvasElement>('.skin-canvas'))) {
    const skin = canvas.dataset.skin!;
    const selected = latestState?.settings.mascotSkin === skin;
    const anim = new MascotCanvasAnimator(canvas, skin, selected ? 'working' : 'idle');
    anim.start();
    animators.push(anim);
  }
}

for (const btn of tabButtons) {
  btn.addEventListener('click', () => {
    activeTab = btn.dataset.tab as typeof activeTab;
    for (const b of tabButtons) b.classList.toggle('active', b === btn);
    if (latestState) render(latestState, true);
  });
}

btnToggleExpand.addEventListener('click', () => {
  void window.agentIslandAPI.sendSettingsAction('toggle-island-expand');
});

btnQuit.addEventListener('click', () => {
  void window.agentIslandAPI.sendSettingsAction('quit');
});

window.agentIslandAPI.onStateUpdate((st) => {
  const activeEl = document.activeElement;
  const editingInputs =
    activeEl && (activeEl.id === 'input-warn-k' || activeEl.id === 'input-danger-k' || activeEl.id === 'slider-warn' || activeEl.id === 'slider-danger');
  render(st, !editingInputs && activeTab !== 'appearance' ? true : !latestState);
  if (latestState && activeTab === 'appearance') {
    updateThresholdBadgesAndControls(st.contextWarningTokens, st.contextDangerTokens);
  }
});

void window.agentIslandAPI.getState().then((st) => render(st, true));
