import fs from 'node:fs';

export interface FileSignature {
  fileSize: number;
  mtimeMs: number;
}

export function getFileSignature(filePath: string): FileSignature | null {
  try {
    const st = fs.statSync(filePath);
    return { fileSize: st.size, mtimeMs: st.mtimeMs };
  } catch {
    return null;
  }
}

export function signaturesEqual(a: FileSignature, b: FileSignature): boolean {
  return a.fileSize === b.fileSize && Math.abs(a.mtimeMs - b.mtimeMs) < 0.001;
}

interface CacheEntry<T> {
  signature: FileSignature;
  value: T;
  lastAccessed: number;
}

export class ParsedFileCache<T> {
  private entries = new Map<string, CacheEntry<T>>();
  private clock = 0;

  constructor(private readonly maxEntries = 128) {}

  get size(): number {
    return this.entries.size;
  }

  getIfUnchanged(filePath: string, signature: FileSignature): T | undefined {
    const existing = this.entries.get(filePath);
    if (!existing || !signaturesEqual(existing.signature, signature)) {
      return undefined;
    }
    this.clock += 1;
    existing.lastAccessed = this.clock;
    return existing.value;
  }

  set(value: T, filePath: string, signature: FileSignature): void {
    this.clock += 1;
    this.entries.set(filePath, {
      signature,
      value,
      lastAccessed: this.clock,
    });
    if (this.entries.size > this.maxEntries) {
      const overflow = this.entries.size - this.maxEntries;
      const sorted = Array.from(this.entries.entries()).sort(
        (a, b) => a[1].lastAccessed - b[1].lastAccessed
      );
      for (let i = 0; i < overflow; i += 1) {
        this.entries.delete(sorted[i][0]);
      }
    }
  }

  clear(): void {
    this.entries.clear();
  }
}

export interface FileHeadTailSnapshot {
  headLines: string[];
  tailLines: string[];
  fileSize: number;
  modifiedAt: Date | null;
}

function splitLines(
  buf: Buffer,
  dropLeadingPartial: boolean,
  dropTrailingPartial: boolean
): string[] {
  if (buf.length === 0) return [];
  const text = buf.toString('utf8');
  const lines = text.split(/\r?\n/);
  if (dropLeadingPartial && lines.length > 0) {
    lines.shift();
  }
  if (dropTrailingPartial && lines.length > 0) {
    lines.pop();
  }
  return lines.filter((l) => l.trim().length > 0);
}

function readRangeSync(fd: number, offset: number, length: number): Buffer {
  if (length <= 0) return Buffer.alloc(0);
  const buf = Buffer.allocUnsafe(length);
  let totalRead = 0;
  while (totalRead < length) {
    const bytesRead = fs.readSync(fd, buf, totalRead, length - totalRead, offset + totalRead);
    if (bytesRead <= 0) break;
    totalRead += bytesRead;
  }
  return totalRead === length ? buf : buf.subarray(0, totalRead);
}

export function readHeadAndTail(
  filePath: string,
  headBytes = 16_384,
  tailBytes = 131_072
): FileHeadTailSnapshot | null {
  let fd: number | null = null;
  try {
    const st = fs.statSync(filePath);
    if (!st.isFile()) return null;
    const fileSize = st.size;
    const modifiedAt = st.mtime ?? new Date(st.mtimeMs);

    if (fileSize === 0) {
      return { headLines: [], tailLines: [], fileSize: 0, modifiedAt };
    }

    fd = fs.openSync(filePath, 'r');
    if (fileSize <= headBytes + tailBytes) {
      const buf = readRangeSync(fd, 0, fileSize);
      const lines = splitLines(buf, false, false);
      return { headLines: lines, tailLines: lines, fileSize, modifiedAt };
    }

    const headBuf = readRangeSync(fd, 0, headBytes);
    const headLines = splitLines(headBuf, false, true);

    const tailOffset = Math.max(0, fileSize - tailBytes);
    const tailLen = fileSize - tailOffset;
    const tailBuf = readRangeSync(fd, tailOffset, tailLen);
    const tailLines = splitLines(tailBuf, tailOffset > 0, false);

    return { headLines, tailLines, fileSize, modifiedAt };
  } catch {
    return null;
  } finally {
    if (fd !== null) {
      try {
        fs.closeSync(fd);
      } catch {
        // ignore
      }
    }
  }
}

export function readTailLines(
  filePath: string,
  maxBytes = 131_072
): { lines: string[]; modifiedAt: Date | null } | null {
  let fd: number | null = null;
  try {
    const st = fs.statSync(filePath);
    if (!st.isFile()) return null;
    const fileSize = st.size;
    const modifiedAt = st.mtime ?? new Date(st.mtimeMs);

    if (fileSize === 0) {
      return { lines: [], modifiedAt };
    }

    fd = fs.openSync(filePath, 'r');
    const offset = fileSize > maxBytes ? fileSize - maxBytes : 0;
    const len = fileSize - offset;
    const buf = readRangeSync(fd, offset, len);
    const lines = splitLines(buf, offset > 0, false);
    return { lines, modifiedAt };
  } catch {
    return null;
  } finally {
    if (fd !== null) {
      try {
        fs.closeSync(fd);
      } catch {
        // ignore
      }
    }
  }
}

export function parseDate(raw: unknown): Date | null {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  if (!trimmed) return null;

  let candidate = trimmed;
  // SQLite format: "2026-11-26 09:00:12+00:00" or "2026-11-26 09:00:12.123456+00:00"
  if (/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/.test(candidate)) {
    candidate = candidate.replace(' ', 'T');
  }
  const ms = Date.parse(candidate);
  if (Number.isFinite(ms)) {
    return new Date(ms);
  }
  return null;
}

export function baseNameCrossPlatform(filePath: string): string {
  const normalized = filePath.replace(/\\/g, '/').replace(/\/+$/, '');
  const idx = normalized.lastIndexOf('/');
  return idx >= 0 ? normalized.slice(idx + 1) : normalized;
}
