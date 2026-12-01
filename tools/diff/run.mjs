// Compares layouts with headless Chromium. Usage: node run.mjs CLI FONT.ttf [count] [feature...]
// PLAYWRIGHT names the directory of a playwright-core package when it is not installed here.
import { writeFileSync, readFileSync, mkdtempSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createRequire } from 'node:module';
import { features, document_, soup } from './gen.mjs';
const { chromium } = createRequire(import.meta.url)(process.env.PLAYWRIGHT || 'playwright-core');

const [cli, font, countArg, ...want] = process.argv.slice(2);
const count = +(countArg || 300), base = +(process.env.SEED || 1);
const list = want.length ? want : [...features, 'html'];
const dir = process.env.OUT || mkdtempSync(join(tmpdir(), 'vellumine-'));
const b = await chromium.launch({ args: ['--use-angle=swiftshader'] });
const page = await b.newPage({ viewport: { width: 800, height: 600 } });
const css = `body{margin:0;font:10px/1 "Vellumine Square"} td,th{padding:1px} span{background:#eee}`;
await page.setContent(`<!doctype html><html><head><style>@font-face{font-family:"Vellumine Square";src:url(data:font/ttf;base64,${readFileSync(font).toString('base64')})}${css}html{scrollbar-width:none}</style></head><body>x</body></html>`);
await page.evaluate(async () => { await document.fonts.load('10px "Vellumine Square"'); await document.fonts.ready; });
const wrap = (h) => `<!doctype html><html><head><style>${css}</style></head><body>${h}</body></html>`;
const results = {};
for (const f of list) {
  const seeds = Array.from({ length: count }, (_, i) => base + i);
  if (f === 'html') {
    const docs = seeds.map(soup);
    const theirs = await page.evaluate((docs) => docs.map((h) => {
      const d = new DOMParser().parseFromString(h, 'text/html');
      const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
      const dump = (n, k) => {
        const pad = '| ' + '  '.repeat(k);
        if (n.nodeType === 10) return pad + '<!DOCTYPE ' + n.name + (n.publicId || n.systemId ? ` "${n.publicId}" "${n.systemId}"` : '') + '>\n';
        if (n.nodeType === 3) return pad + '"' + n.data + '"\n';
        if (n.nodeType === 8) return pad + '<!-- ' + n.data + ' -->\n';
        // Newer Chromium keeps processing instructions; the standard's bogus comment is compared instead.
        if (n.nodeType === 7) return pad + '<!-- ?' + n.target + (n.data ? ' ' + n.data : '') + ' -->\n';
        const ns = n.namespaceURI.includes('svg') ? 'svg ' : n.namespaceURI.includes('Math') ? 'math ' : '';
        let s = pad + '<' + ns + n.localName + '>\n';
        for (const a of [...n.attributes].sort((x, y) => cmp(x.name, y.name))) s += '| ' + '  '.repeat(k + 1) + a.name + '="' + a.value + '"\n';
        if (n.localName === 'template' && n.content) { s += '| ' + '  '.repeat(k + 1) + 'content\n'; for (const c of n.content.childNodes) s += dump(c, k + 2); }
        for (const c of n.childNodes) s += dump(c, k + 1);
        return s;
      };
      return [...d.childNodes].map((c) => dump(c, 0)).join('');
    }), docs);
    const file = join(dir, 'html.jsonl');
    writeFileSync(file, docs.map((html) => JSON.stringify({ html, dom: 1 })).join('\n') + '\n');
    const ours = execFileSync(cli, ['batch', file], { maxBuffer: 1 << 30 }).toString().trim().split('\n').map((l) => JSON.parse(l)[0]);
    let ok = 0; const bad = [];
    theirs.forEach((t, i) => { if (t === ours[i]) ok++; else bad.push(i); });
    results[f] = { boxes: count, boxOK: ok, docs: count, docOK: ok };
    for (const i of bad.slice(0, +(process.env.SHOW || 0))) console.log('---', seeds[i], JSON.stringify(docs[i]), '\nCHROMIUM\n' + theirs[i] + 'VELLUMINE\n' + ours[i]);
  } else {
    const docs = seeds.map((s) => document_(f, s));
    const theirs = await page.evaluate((docs) => docs.map((h) => {
      document.body.innerHTML = h;
      return [...document.querySelectorAll('[data-t]')].map((e) => { const r = e.getBoundingClientRect(); return [e.dataset.t, r.x, r.y, r.width, r.height]; });
    }), docs);
    const file = join(dir, f + '.jsonl');
    writeFileSync(file, docs.map((h) => JSON.stringify({ html: wrap(h), w: 800, h: 600 })).join('\n') + '\n');
    let out = '';
    try { out = execFileSync(cli, ['batch', file], { maxBuffer: 1 << 30, timeout: 400000 }).toString(); } catch (e) { out = (e.stdout || '').toString(); console.log(f, 'FAILED', e.message.slice(0, 200)); }
    const ours = out.trim().split('\n').map((l) => { try { return JSON.parse(l); } catch { return []; } });
    let boxes = 0, boxOK = 0, docOK = 0; const bad = [];
    theirs.forEach((t, i) => {
      const m = new Map((ours[i] || []).map((x) => [String(x[0]), x]));
      let first = null;
      for (const x of t) {
        boxes++;
        const y = m.get(x[0]);
        if (y && [1, 2, 3, 4].every((k) => Math.abs(x[k] - y[k]) <= 0.15)) boxOK++; else if (!first) first = [x, y];
      }
      if (!first) docOK++; else bad.push([i, first, t, m]);
    });
    results[f] = { boxes, boxOK, docs: count, docOK };
    bad.sort((x, y) => docs[x[0]].length - docs[y[0]].length);
    for (const [i, [x, y], t, m] of bad.slice(0, +(process.env.SHOW || 0))) console.log('---', f, seeds[i], docs[i], '\n  chromium', JSON.stringify(x.map?.((v) => +v)), '\n  ours    ', JSON.stringify(y?.map((v) => +v)), process.env.ALL ? '\n' + t.map((q) => `    ${q.slice(0, 5).map((v) => Math.round(v * 100) / 100).join(' ')}  |  ${m.get(q[0])?.slice(1).join(' ')}`).join('\n') : '');
  }
  const q = results[f];
  console.log(f.padEnd(12), `boxes ${q.boxOK}/${q.boxes} ${(100 * q.boxOK / q.boxes).toFixed(2)}%`, ` documents ${q.docOK}/${q.docs} ${(100 * q.docOK / q.docs).toFixed(2)}%`);
}
await b.close();
if (process.env.JSON_OUT) writeFileSync(process.env.JSON_OUT, JSON.stringify(results, null, 1) + '\n');
