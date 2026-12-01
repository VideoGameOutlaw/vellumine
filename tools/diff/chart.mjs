// Draws docs/conformance.svg from the JSON that run.mjs writes.
import { readFileSync, writeFileSync } from 'node:fs';
const [src, out] = process.argv.slice(2);
const data = JSON.parse(readFileSync(src));
const names = { html: 'HTML parsing', block: 'Block', positioned: 'Positioned', writing: 'Vertical writing', bidi: 'Bidirectional text', float: 'Floats', inline: 'Inline', grid: 'Grid', table: 'Tables', flex: 'Flexbox', multicol: 'Multi-column' };
const rows = Object.entries(data).map(([k, v]) => ({ name: names[k] ?? k, k, pct: 100 * v.boxOK / v.boxes, doc: 100 * v.docOK / v.docs, ...v })).sort((a, b) => b.pct - a.pct || b.doc - a.doc);
const W = 900, top = 92, rh = 38, x0 = 176, bw = 420, H = top + rows.length * rh + 52;
const X = (p) => x0 + bw * p / 100;
let s = `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" font-family="system-ui, sans-serif">
<rect width="${W}" height="${H}" rx="14" fill="#fbfaf7"/>
<text x="28" y="40" font-size="20" font-weight="700" fill="#1d2320">Agreement with headless Chromium</text>
<text x="28" y="64" font-size="13" fill="#68655b">Random documents, boxes compared with getBoundingClientRect to within 0.15 px. Bars show boxes, dots whole documents.</text>\n`;
for (const p of [0, 25, 50, 75, 100]) s += `<line x1="${X(p)}" y1="${top - 8}" x2="${X(p)}" y2="${H - 40}" stroke="#e4dfd3"/><text x="${X(p)}" y="${H - 20}" font-size="12" text-anchor="middle" fill="#8d8778">${p}%</text>\n`;
rows.forEach((r, i) => {
  const y = top + i * rh, c = r.pct >= 99 ? '#1f7a6b' : r.pct >= 90 ? '#3b78a8' : '#c08a3e';
  s += `<text x="${x0 - 14}" y="${y + 18}" font-size="14" text-anchor="end" fill="#1d2320">${r.name}</text>
<rect x="${x0}" y="${y + 4}" width="${(bw * r.pct / 100).toFixed(1)}" height="18" rx="4" fill="${c}"/>
<circle cx="${X(r.doc).toFixed(1)}" cy="${y + 13}" r="5.5" fill="#fbfaf7" stroke="#1d2320" stroke-width="2"/>
<text x="${x0 + bw + 18}" y="${y + 18}" font-size="14" font-weight="700" fill="#1d2320">${r.pct.toFixed(2)}%</text>
<text x="${x0 + bw + 92}" y="${y + 18}" font-size="12.5" fill="#68655b">${r.k === 'html' ? `${r.docOK} of ${r.docs} trees` : `${r.boxes} boxes in ${r.docs} pages`}</text>\n`;
});
writeFileSync(out, s + '</svg>\n');
