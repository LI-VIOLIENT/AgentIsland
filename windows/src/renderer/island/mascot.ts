import { MASCOT_SKINS, MascotSkinInfo } from '../../shared/assets';

export type MascotState = 'idle' | 'working' | 'completed' | 'error';

const imageCache = new Map<string, HTMLImageElement>();

function loadMascotImage(fileName: string): HTMLImageElement {
  const existing = imageCache.get(fileName);
  if (existing) return existing;
  const img = new Image();
  img.src = `../../assets/mascots/${fileName}`;
  imageCache.set(fileName, img);
  return img;
}

export function getSkinInfo(skinId: string): MascotSkinInfo {
  return MASCOT_SKINS.find((s) => s.id === skinId) ?? MASCOT_SKINS[0];
}

export class MascotCanvasAnimator {
  private rafId: number | null = null;
  private startTime = performance.now();

  constructor(
    private readonly canvas: HTMLCanvasElement,
    private skinId: string,
    private state: MascotState
  ) {
    this.update(skinId, state);
  }

  update(skinId: string, state: MascotState): void {
    this.skinId = skinId;
    this.state = state;
    this.drawFrame(performance.now());
  }

  start(): void {
    if (this.rafId !== null) return;
    let lastDraw = 0;
    const tick = (now: number) => {
      if (now - lastDraw >= 66) {
        lastDraw = now;
        this.drawFrame(now);
      }
      this.rafId = requestAnimationFrame(tick);
    };
    this.rafId = requestAnimationFrame(tick);
  }

  stop(): void {
    if (this.rafId !== null) {
      cancelAnimationFrame(this.rafId);
      this.rafId = null;
    }
  }

  private drawFrame(now: number): void {
    const ctx = this.canvas.getContext('2d');
    if (!ctx) return;

    const w = this.canvas.width;
    const h = this.canvas.height;
    ctx.clearRect(0, 0, w, h);

    const t = (now - this.startTime) / 1000;
    const skin = getSkinInfo(this.skinId);

    if (this.state === 'error') {
      ctx.save();
      ctx.fillStyle = '#ef4444';
      ctx.beginPath();
      ctx.arc(w / 2, h / 2, w * 0.42, 0, Math.PI * 2);
      ctx.fill();
      ctx.fillStyle = '#ffffff';
      ctx.font = `bold ${Math.round(w * 0.56)}px Segoe UI, sans-serif`;
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText('!', w / 2, h / 2 + 1);
      ctx.restore();
      return;
    }

    if (this.state === 'completed') {
      const cycle = (t % 2.1) / 2.1;
      if (cycle > 0.52) {
        const badgeScale = Math.min(1, (cycle - 0.52) / 0.16);
        const r = w * 0.39 * badgeScale;
        ctx.save();
        ctx.fillStyle = skin.completionBadgeColor;
        ctx.beginPath();
        ctx.arc(w / 2, h / 2, r, 0, Math.PI * 2);
        ctx.fill();
        ctx.strokeStyle = '#ffffff';
        ctx.lineWidth = Math.max(1.5, w * 0.11);
        ctx.lineCap = 'round';
        ctx.lineJoin = 'round';
        ctx.beginPath();
        ctx.moveTo(w * 0.34, h * 0.51);
        ctx.lineTo(w * 0.45, h * 0.63);
        ctx.lineTo(w * 0.68, h * 0.38);
        ctx.stroke();
        ctx.restore();
        return;
      }
    }

    let dy = 0;
    let scaleX = 1;
    let scaleY = 1;
    let eyeOpen = 1;

    if (this.state === 'working') {
      dy = Math.sin((t * Math.PI * 2) / 0.42) * 1.4;
      const blink = t % 3.2;
      eyeOpen = blink > 1.15 && blink < 1.26 ? 0.08 : 1.0;
    } else if (this.state === 'idle') {
      const idlePhase = (t % 4.8) / 4.8;
      dy = Math.sin(idlePhase * Math.PI * 2) * 0.8;
      eyeOpen = idlePhase > 0.25 && idlePhase < 0.92 ? 0.08 : 1.0;
      scaleX = 1 + Math.sin(idlePhase * Math.PI * 2) * 0.02;
      scaleY = 1 - Math.sin(idlePhase * Math.PI * 2) * 0.02;
    } else if (this.state === 'completed') {
      dy = -Math.abs(Math.sin(t * Math.PI * 3)) * 2.2;
    }

    const s = Math.min(w, h) / 16;

    ctx.save();
    ctx.translate(w / 2, h / 2 + dy);
    ctx.scale(scaleX * skin.bodyScale, scaleY * skin.bodyScale);
    ctx.translate(-w / 2, -h / 2);

    if (skin.fileName) {
      const img = loadMascotImage(skin.fileName);
      if (img.complete && img.naturalWidth > 0) {
        ctx.drawImage(img, 0, 0, w, h);
      } else {
        ctx.fillStyle = skin.fallbackColor;
        ctx.beginPath();
        ctx.arc(w / 2, h / 2, w * 0.4, 0, Math.PI * 2);
        ctx.fill();
      }
    } else {
      // Procedural Pululu
      ctx.fillStyle = '#e8edf5';
      ctx.beginPath();
      ctx.arc(8 * s, 8.15 * s, 5.95 * s, 0, Math.PI * 2);
      ctx.fill();
      ctx.fillStyle = '#4a4a57';
      ctx.beginPath();
      ctx.arc(8 * s, 6.95 * s, 4.15 * s, 0, Math.PI * 2);
      ctx.fill();
      ctx.fillStyle = '#f2d973';
      ctx.beginPath();
      ctx.ellipse(4.45 * s, 11.25 * s, 1.1 * s, 1.25 * s, 0, 0, Math.PI * 2);
      ctx.fill();
      ctx.beginPath();
      ctx.ellipse(11.55 * s, 11.25 * s, 1.1 * s, 1.25 * s, 0, 0, Math.PI * 2);
      ctx.fill();
    }

    // Animated eyes overlay
    const closed = 1 - eyeOpen;
    const rx = (skin.eyeRxBase + closed * skin.eyeRxClosedAdd) * s;
    const ry = Math.max(0.25, (skin.eyeRyMin + eyeOpen * (skin.eyeRyOpen - skin.eyeRyMin)) * s);
    ctx.fillStyle = skin.eyeColor;
    ctx.beginPath();
    ctx.ellipse(skin.eyeLeftX * s, skin.eyeY * s, rx, ry, 0, 0, Math.PI * 2);
    ctx.fill();
    ctx.beginPath();
    ctx.ellipse(skin.eyeRightX * s, skin.eyeY * s, rx, ry, 0, 0, Math.PI * 2);
    ctx.fill();

    ctx.restore();

    if (this.state === 'idle') {
      const zAlpha = 0.4 + 0.45 * Math.sin(t * 2);
      ctx.save();
      ctx.fillStyle = `rgba(255,255,255,${zAlpha.toFixed(2)})`;
      ctx.font = `900 ${Math.max(7, Math.round(w * 0.25))}px Consolas, monospace`;
      ctx.fillText('z', w * 0.72, h * 0.28);
      ctx.restore();
    }
  }
}
