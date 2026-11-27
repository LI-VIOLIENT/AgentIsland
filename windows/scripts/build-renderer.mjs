import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import esbuild from 'esbuild';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const winRoot = path.resolve(__dirname, '..');
const srcRenderer = path.join(winRoot, 'src', 'renderer');
const distRenderer = path.join(winRoot, 'dist-renderer');

fs.mkdirSync(distRenderer, { recursive: true });

const pages = ['island', 'settings', 'detail'];

for (const page of pages) {
  const pageSrcDir = path.join(srcRenderer, page);
  const pageDistDir = path.join(distRenderer, page);
  fs.mkdirSync(pageDistDir, { recursive: true });

  for (const file of fs.readdirSync(pageSrcDir)) {
    if (file.endsWith('.html') || file.endsWith('.css')) {
      fs.copyFileSync(path.join(pageSrcDir, file), path.join(pageDistDir, file));
    }
  }

  const entryTs = path.join(pageSrcDir, 'app.ts');
  if (fs.existsSync(entryTs)) {
    await esbuild.build({
      entryPoints: [entryTs],
      bundle: true,
      platform: 'browser',
      target: 'chrome130',
      format: 'iife',
      outfile: path.join(pageDistDir, 'app.js'),
      sourcemap: false,
      minify: false,
    });
  }
}

console.log('Built renderer bundles into', distRenderer);
