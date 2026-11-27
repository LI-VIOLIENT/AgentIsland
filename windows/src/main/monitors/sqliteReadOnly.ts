import fs from 'node:fs';
import { pathToFileURL } from 'node:url';
import { DatabaseSync } from 'node:sqlite';

export interface FileStamp {
  size: number;
  mtimeMs: number;
}

export interface SqliteFileFingerprint {
  db: FileStamp | null;
  wal: FileStamp | null;
  shm: FileStamp | null;
}

function getStamp(filePath: string): FileStamp | null {
  try {
    const st = fs.statSync(filePath);
    return { size: st.size, mtimeMs: st.mtimeMs };
  } catch {
    return null;
  }
}

export function getSqliteFileFingerprint(databasePath: string): SqliteFileFingerprint {
  return {
    db: getStamp(databasePath),
    wal: getStamp(`${databasePath}-wal`),
    shm: getStamp(`${databasePath}-shm`),
  };
}

export function fingerprintsEqual(a: SqliteFileFingerprint | null, b: SqliteFileFingerprint | null): boolean {
  if (!a || !b) return false;
  return (
    stampsEqual(a.db, b.db) &&
    stampsEqual(a.wal, b.wal) &&
    stampsEqual(a.shm, b.shm)
  );
}

function stampsEqual(a: FileStamp | null, b: FileStamp | null): boolean {
  if (!a && !b) return true;
  if (!a || !b) return false;
  return a.size === b.size && Math.abs(a.mtimeMs - b.mtimeMs) < 0.001;
}

export type SqliteRow = Record<string, string | number | Uint8Array | null>;

function executeReadOnlyQuery(target: string, sql: string): SqliteRow[] | null {
  let db: DatabaseSync | null = null;
  try {
    db = new DatabaseSync(target, { readOnly: true, timeout: 400 });
    const stmt = db.prepare(sql);
    const rows = stmt.all() as SqliteRow[];
    return rows;
  } catch {
    return null;
  } finally {
    if (db) {
      try {
        db.close();
      } catch {
        // Ignore close error on failed handle
      }
    }
  }
}

function sleepSync(ms: number): void {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    // Brief synchronous spin (60ms max) to match macOS SQLiteReadOnly retry
  }
}

/**
 * Strictly read-only SQLite query wrapper using Node's built-in `node:sqlite`.
 * Returns `null` when SQLite is temporarily locked/unreadable (e.g. during WAL checkpoint)
 * so callers can preserve the previous snapshot instead of dropping sessions.
 */
export function tryQuerySqliteReadOnly(databasePath: string, sql: string): SqliteRow[] | null {
  if (!fs.existsSync(databasePath)) {
    return null;
  }

  const first = executeReadOnlyQuery(databasePath, sql);
  if (first !== null) {
    return first;
  }

  const hasWal = fs.existsSync(`${databasePath}-wal`);
  if (!hasWal) {
    const immUri = `${pathToFileURL(databasePath).href}?immutable=1`;
    const imm = executeReadOnlyQuery(immUri, sql);
    if (imm !== null) {
      return imm;
    }
  }

  sleepSync(60);

  const retry = executeReadOnlyQuery(databasePath, sql);
  if (retry !== null) {
    return retry;
  }

  if (!fs.existsSync(`${databasePath}-wal`)) {
    const immUri = `${pathToFileURL(databasePath).href}?immutable=1`;
    return executeReadOnlyQuery(immUri, sql);
  }

  return null;
}

export function rowString(row: SqliteRow, key: string): string | null {
  const val = row[key];
  if (val === null || val === undefined) return null;
  if (typeof val === 'string') return val;
  if (typeof val === 'number') return String(val);
  return null;
}

export function rowInt(row: SqliteRow, key: string): number | null {
  const val = row[key];
  if (val === null || val === undefined) return null;
  if (typeof val === 'number') return Math.trunc(val);
  if (typeof val === 'string') {
    const parsed = Number.parseInt(val, 10);
    return Number.isFinite(parsed) ? parsed : null;
  }
  return null;
}

export function rowNumber(row: SqliteRow, key: string): number | null {
  const val = row[key];
  if (val === null || val === undefined) return null;
  if (typeof val === 'number') return Number.isFinite(val) ? val : null;
  if (typeof val === 'string') {
    const parsed = Number(val);
    return Number.isFinite(parsed) ? parsed : null;
  }
  return null;
}
