import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const winRoot = path.resolve(__dirname, '..');
const repoRoot = path.resolve(winRoot, '..');
const srcRes = path.join(repoRoot, 'Sources', 'AgentIsland', 'Resources');
const destAssets = path.join(winRoot, 'assets');

function copyDir(src, dst) {
  fs.mkdirSync(dst, { recursive: true });
  for (const entry of fs.readdirSync(src, { withFileTypes: true })) {
    const srcPath = path.join(src, entry.name);
    const dstPath = path.join(dst, entry.name);
    if (entry.isDirectory()) {
      copyDir(srcPath, dstPath);
    } else if (entry.isFile()) {
      fs.copyFileSync(srcPath, dstPath);
    }
  }
}

/**
 * Wraps a PNG buffer inside a valid single-image Windows ICO container.
 * Windows Vista+ natively supports PNG-encoded ICO entries without external native tools.
 */
function buildPngIco(pngBuffer, width = 128, height = 128) {
  const header = Buffer.alloc(6);
  header.writeUInt16LE(0, 0); // reserved
  header.writeUInt16LE(1, 2); // type 1 = ICO
  header.writeUInt16LE(1, 4); // count = 1

  const entry = Buffer.alloc(16);
  entry.writeUInt8(width >= 256 ? 0 : width, 0);
  entry.writeUInt8(height >= 256 ? 0 : height, 1);
  entry.writeUInt8(0, 2); // palette
  entry.writeUInt8(0, 3); // reserved
  entry.writeUInt16LE(1, 4); // color planes
  entry.writeUInt16LE(32, 6); // bpp
  entry.writeUInt32LE(pngBuffer.length, 8);
  entry.writeUInt32LE(6 + 16, 12); // image offset

  return Buffer.concat([header, entry, pngBuffer]);
}

function readPngDimensions(buf) {
  // PNG IHDR width/height are big-endian at bytes 16..24
  if (buf.length >= 24 && buf.toString('ascii', 1, 4) === 'PNG') {
    return { width: buf.readUInt32BE(16), height: buf.readUInt32BE(20) };
  }
  return { width: 128, height: 128 };
}

fs.mkdirSync(destAssets, { recursive: true });
copyDir(path.join(srcRes, 'mascots'), path.join(destAssets, 'mascots'));
copyDir(path.join(srcRes, 'sounds'), path.join(destAssets, 'sounds'));

const gifSrc = path.join(srcRes, 'running-agent.gif');
if (fs.existsSync(gifSrc)) {
  fs.copyFileSync(gifSrc, path.join(destAssets, 'running-agent.gif'));
}

const cindyPngPath = path.join(destAssets, 'mascots', 'cindy.png');
if (fs.existsSync(cindyPngPath)) {
  const pngBuf = fs.readFileSync(cindyPngPath);
  const { width, height } = readPngDimensions(pngBuf);
  fs.writeFileSync(path.join(destAssets, 'icon.ico'), buildPngIco(pngBuf, width, height));
  fs.copyFileSync(cindyPngPath, path.join(destAssets, 'tray-icon.png'));
}

console.log('Synced Cindy assets and generated icon.ico in', destAssets);
