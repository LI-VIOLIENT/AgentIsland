import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const winRoot = path.resolve(__dirname, '..');
const electronBin = path.join(
  winRoot,
  'node_modules',
  '.bin',
  process.platform === 'win32' ? 'electron.cmd' : 'electron'
);

function createFixtures(homeDir) {
  const agyDir = path.join(homeDir, '.gemini', 'antigravity');
  const agyLogDir = path.join(agyDir, 'brain', 'conv-e2e', '.system_generated', 'logs');
  fs.mkdirSync(agyLogDir, { recursive: true });
  fs.writeFileSync(
    path.join(agyLogDir, 'transcript.jsonl'),
    '{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-27T12:00:00Z","model":"gemini-4-neon-high","input_tokens":180000,"output_tokens":500,"content":"Running E2E checks"}\n',
    'utf8'
  );
  const agyDb = new DatabaseSync(path.join(agyDir, 'conversation_summaries.db'));
  agyDb.exec(`
    PRAGMA journal_mode=WAL;
    CREATE TABLE conversation_summaries (
      conversation_id TEXT PRIMARY KEY,
      title TEXT,
      preview TEXT,
      step_count INTEGER,
      last_modified_time TEXT,
      workspace_uris TEXT,
      status TEXT,
      not_fully_idle INTEGER,
      killed INTEGER,
      last_user_input_time TEXT,
      parent_conversation_id TEXT
    );
    INSERT INTO conversation_summaries VALUES (
      'conv-e2e', 'E2E Antigravity Task', 'Running E2E checks', 4, '${new Date().toISOString()}',
      '["file:///C:/work/AgentIsland"]', 'CASCADE_RUN_STATUS_RUNNING', 1, 0,
      '${new Date().toISOString()}', ''
    );
  `);
  agyDb.close();

  const claudeProj = path.join(homeDir, '.claude', 'projects', 'C--work-AgentIsland');
  fs.mkdirSync(claudeProj, { recursive: true });
  const claudeFile = path.join(claudeProj, 'sess-e2e.jsonl');
  fs.writeFileSync(
    claudeFile,
    [
      `{"type":"user","sessionId":"sess-e2e","cwd":"C:\\\\work\\\\AgentIsland","timestamp":"${new Date().toISOString()}","message":{"role":"user","content":"Verify E2E"}}`,
      `{"type":"assistant","timestamp":"${new Date().toISOString()}","message":{"model":"claude-opus-4","stop_reason":"end_turn","usage":{"input_tokens":95000,"output_tokens":400},"content":[{"type":"text","text":"E2E ready"}]}}`,
    ].join('\n'),
    'utf8'
  );
}

async function runE2E() {
  const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'ai-win-e2e-'));
  const homeDir = path.join(tmpRoot, 'home');
  const configDir = path.join(tmpRoot, 'cfg');
  fs.mkdirSync(homeDir, { recursive: true });
  fs.mkdirSync(configDir, { recursive: true });
  createFixtures(homeDir);

  const env = {
    ...process.env,
    AGENT_ISLAND_TEST_HOME: homeDir,
    AGENT_ISLAND_CONFIG_DIR: configDir,
    AGENT_ISLAND_E2E_HARNESS: '1',
  };
  delete env.ELECTRON_RUN_AS_NODE;

  const child = spawn(electronBin, ['.'], {
    cwd: winRoot,
    env,
    stdio: ['pipe', 'pipe', 'pipe'],
  });

  const stderrLines = [];
  child.stderr.on('data', (d) => stderrLines.push(d.toString()));

  const pending = new Map();
  let nextId = 1;
  const rl = readline.createInterface({ input: child.stdout });
  rl.on('line', (line) => {
    try {
      const msg = JSON.parse(line);
      if (msg && typeof msg.id === 'number' && pending.has(msg.id)) {
        const { resolve, reject } = pending.get(msg.id);
        pending.delete(msg.id);
        if (msg.ok) resolve(msg.result);
        else reject(new Error(msg.error || 'RPC error'));
      }
    } catch {
      // ignore non-JSON stdout
    }
  });

  const rpc = (cmd, args = {}) =>
    new Promise((resolve, reject) => {
      const id = nextId++;
      const timer = setTimeout(() => {
        pending.delete(id);
        reject(new Error(`RPC timeout on ${cmd}`));
      }, 10000);
      pending.set(id, {
        resolve: (v) => {
          clearTimeout(timer);
          resolve(v);
        },
        reject: (e) => {
          clearTimeout(timer);
          reject(e);
        },
      });
      child.stdin.write(JSON.stringify({ id, cmd, args }) + '\n');
    });

  const timeoutGuard = setTimeout(() => {
    child.kill('SIGKILL');
    console.error('E2E timed out!');
    process.exit(1);
  }, 30000);

  try {
    // Wait until windows & renderer finish loading
    await new Promise((r) => setTimeout(r, 1400));

    // 1. Clicking/launching app directly opens Settings AND displays Island
    const s1 = await rpc('get-status');
    assert.equal(s1.settingsVisible, true, 'Settings must open automatically on launch');
    assert.ok(s1.islandVisibleCount >= 1, 'Island window must be visible');
    assert.ok(
      s1.state.sessions.some((x) => x.agent === 'agy') &&
        s1.state.sessions.some((x) => x.agent === 'claude'),
      'Read-only monitors must detect agy and claude sessions'
    );

    // 2. Clicking X closes/hides Settings WITHOUT quitting the app
    const s2 = await rpc('close-settings');
    assert.equal(s2.settingsVisible, false, 'Closing Settings with X must hide it');
    const s2b = await rpc('get-status');
    assert.ok(s2b.islandVisibleCount >= 1, 'Island must stay alive after closing Settings');

    // 3. Re-clicking app (second-instance) reopens Settings directly
    const s3 = await rpc('reopen-second-instance');
    assert.equal(s3.settingsVisible, true, 'Re-launching must reopen Settings');
    await rpc('close-settings');

    // 4. Expanding Island & clicking Gear button opens Settings
    await rpc('island-eval', {
      code: `document.getElementById('compact-pill')?.click(); true;`,
    });
    await new Promise((r) => setTimeout(r, 250));
    await rpc('island-eval', {
      code: `document.getElementById('btn-open-settings')?.click(); true;`,
    });
    await new Promise((r) => setTimeout(r, 250));
    const s4 = await rpc('get-status');
    assert.equal(s4.settingsVisible, true, 'Clicking Island gear button must open Settings');

    // 5. Slider sync & persistence in Settings UI (dragging slider updates adjacent number input)
    const sliderResult = await rpc('settings-eval', {
      code: `(() => {
        const sl = document.getElementById('slider-warn');
        const inp = document.getElementById('input-warn-k');
        sl.value = '260';
        sl.dispatchEvent(new Event('input', { bubbles: true }));
        return { sliderVal: sl.value, inputVal: inp.value, badgeText: document.getElementById('badge-warn')?.textContent };
      })()`,
    });
    assert.equal(sliderResult.inputVal, '260', 'Slider drag must immediately sync adjacent input');
    assert.ok(sliderResult.badgeText.includes('260k'), 'Preview badge must update to 260k');

    await new Promise((r) => setTimeout(r, 200));
    const persisted = JSON.parse(fs.readFileSync(path.join(configDir, 'settings.json'), 'utf8'));
    assert.equal(persisted.contextWarningTokens, 260_000);
    assert.equal(persisted.contextDangerTokens, 260_000);

    // 6. Verify Zero-Hook guarantee: no hooks.json or settings.json created in mock ~/.claude
    assert.equal(fs.existsSync(path.join(homeDir, '.claude', 'hooks.json')), false);
    assert.equal(fs.existsSync(path.join(homeDir, '.claude', 'settings.json')), false);

    // 7. Sustained 30-cycle rapid IPC & refresh churn stability check
    for (let i = 0; i < 30; i += 1) {
      await rpc('refresh-now');
    }
    const finalStatus = await rpc('get-status');
    assert.ok(finalStatus.islandVisibleCount >= 1);

    // 8. Clean quit
    await rpc('quit');
    const exitCode = await new Promise((resolve) => child.once('exit', resolve));
    assert.equal(exitCode, 0, `Expected clean exit 0, got ${exitCode}`);

    // Filter out harmless Chromium macOS headless GPU/dbus stderr logs if any, assert no uncaught JS errors
    const fatalStderr = stderrLines
      .join('\n')
      .split('\n')
      .filter((l) => l.includes('uncaughtException') || l.includes('unhandledRejection'));
    assert.equal(fatalStderr.length, 0, `Unexpected fatal stderr: ${fatalStderr.join('\n')}`);

    console.log('ALL LIVE ELECTRON E2E CHECKS PASSED!');
  } finally {
    clearTimeout(timeoutGuard);
    rl.close();
    if (!child.killed) {
      child.kill('SIGTERM');
    }
    fs.rmSync(tmpRoot, { recursive: true, force: true });
  }
}

runE2E().catch((err) => {
  console.error('E2E FAILED:', err);
  process.exit(1);
});
