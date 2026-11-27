import { AgentKind, ContextUsage, ContextUsageLevel } from './types';

export const MIN_CONTEXT_THRESHOLD_TOKENS = 10_000;
export const MAX_CONTEXT_THRESHOLD_TOKENS = 2_000_000;

export function formattedTokens(count: number): string {
  const value = Math.max(0, Math.floor(count));
  if (value >= 1_000_000) {
    const m = value / 1_000_000;
    const formatted = m.toFixed(2).replace(/0+$/, '').replace(/\.$/, '');
    return `${formatted}M`;
  }
  if (value >= 1_000) {
    const k = value / 1_000;
    if (k >= 100 || value % 1_000 === 0) {
      return `${Math.round(k)}k`;
    }
    return `${k.toFixed(1)}k`;
  }
  return `${value}`;
}

export function contextUsageRatio(ctx: ContextUsage): number {
  if (ctx.maxTokens <= 0) return 0;
  return Math.min(1.0, Math.max(0.0, ctx.usedTokens / ctx.maxTokens));
}

export function contextUsagePercent(ctx: ContextUsage): number {
  return Math.round(contextUsageRatio(ctx) * 100);
}

export function contextUsageDetailText(ctx: ContextUsage): string {
  const prefix = ctx.isEstimatedMax ? '~' : '';
  return `${formattedTokens(ctx.usedTokens)} / ${prefix}${formattedTokens(ctx.maxTokens)} (${contextUsagePercent(ctx)}%)`;
}

export function getContextUsageLevel(
  usedTokens: number,
  warningTokens: number,
  dangerTokens: number
): ContextUsageLevel {
  const safeWarning = Math.max(1_000, warningTokens);
  const safeDanger = Math.max(safeWarning, dangerTokens);
  if (usedTokens >= safeDanger) return 'danger';
  if (usedTokens >= safeWarning) return 'warning';
  return 'normal';
}

export function contextUsageAccentColorHex(
  usedTokens: number,
  warningTokens: number,
  dangerTokens: number
): string {
  switch (getContextUsageLevel(usedTokens, warningTokens, dangerTokens)) {
    case 'danger':
      return '#ef4444';
    case 'warning':
      return '#ff6600';
    case 'normal':
      return '#66c7f5';
  }
}

export function clampContextThresholds(warningTokens: number, dangerTokens: number): {
  warningTokens: number;
  dangerTokens: number;
} {
  const w = Math.min(MAX_CONTEXT_THRESHOLD_TOKENS, Math.max(MIN_CONTEXT_THRESHOLD_TOKENS, Math.round(warningTokens)));
  const d = Math.min(MAX_CONTEXT_THRESHOLD_TOKENS, Math.max(w, Math.round(dangerTokens)));
  return { warningTokens: w, dangerTokens: d };
}

export const ContextWindowEstimator = {
  estimate(agent: AgentKind, modelName: string | null | undefined, usedTokens: number): number {
    const lower = (modelName ?? '').toLowerCase();
    switch (agent) {
      case 'agy':
        if (lower.includes('claude')) {
          if (usedTokens > 200_000 || lower.includes('1m') || lower.includes('5-') || lower.includes('5.')) {
            return 1_000_000;
          }
          return 200_000;
        }
        if (usedTokens > 1_000_000) {
          return 2_000_000;
        }
        return 1_000_000;

      case 'codex':
        if (usedTokens > 272_000 || lower.includes('1m') || lower.includes('4.1')) {
          return 1_000_000;
        }
        if (lower.includes('gpt-5') || lower.includes('gpt-6') || lower.includes('codex')) {
          return 272_000;
        }
        return 200_000;

      case 'claude':
        if (
          usedTokens > 200_000 ||
          lower.includes('1m') ||
          lower.includes('opus-5') ||
          lower.includes('sonnet-5')
        ) {
          return 1_000_000;
        }
        return 200_000;
    }
  },
};
