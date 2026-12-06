// After `vite build`: write max-level .gz (and .br, for CDNs and servers that serve Brotli) next to every text asset.
// nginx serves the .gz with gzip_static, so compression costs no CPU per request and is ~10% smaller than on-the-fly gzip.
import { readdir, readFile, writeFile, stat } from 'node:fs/promises';
import { gzipSync, brotliCompressSync, constants } from 'node:zlib';
import path from 'node:path';

const dist = new URL('../dist/', import.meta.url);
const TEXT = /\.(js|mjs|css|html|svg|json|webmanifest|txt|xml)$/;
let saved = 0, files = 0;
async function walk(dir) {
  for (const e of await readdir(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) { await walk(p); continue; }
    if (!TEXT.test(e.name) || (await stat(p)).size < 1024) continue;
    const buf = await readFile(p);
    const gz = gzipSync(buf, { level: 9 });
    const br = brotliCompressSync(buf, { params: { [constants.BROTLI_PARAM_QUALITY]: 11, [constants.BROTLI_PARAM_SIZE_HINT]: buf.length } });
    await writeFile(p + '.gz', gz);
    await writeFile(p + '.br', br);
    saved += buf.length - br.length; files++;
  }
}
await walk(path.resolve(new URL(dist).pathname));
console.log(`precompressed ${files} files (brotli saves ${(saved / 1024).toFixed(0)} kB)`);
