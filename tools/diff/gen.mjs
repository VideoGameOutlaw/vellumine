// Deterministic random documents, one generator per layout feature.
export function rng(seed) {
  let s = seed >>> 0 || 1;
  const next = () => { s ^= s << 13; s >>>= 0; s ^= s >>> 17; s ^= s << 5; s >>>= 0; return s / 4294967296; };
  for (let i = 0; i < 12; i++) next();
  const r = { next, int: (a, b) => a + Math.floor(next() * (b - a + 1)), pick: (a) => a[Math.floor(next() * a.length)], chance: (p) => next() < p };
  return r;
}
let tag = 0;
const T = () => ` data-t="${tag++}"`;
const words = (r, n, max = 6) => Array.from({ length: n }, () => 'x'.repeat(r.int(1, max))).join(' ');
const len = (r, lo = 0, hi = 60) => r.int(lo, hi) + 'px';
const size = (r) => r.pick([len(r, 10, 120), len(r, 10, 120), r.int(10, 100) + '%', 'auto', 'auto', 'auto']);
const st = (o) => ` style="${Object.entries(o).filter(([, v]) => v !== undefined).map(([k, v]) => `${k}:${v}`).join(';')}"`;

function boxy(r, o = {}, p = 0.25) {
  if (r.chance(p)) o.margin = [r.int(-8, 24) + 'px', r.int(0, 20) + 'px', r.int(-8, 24) + 'px', r.int(0, 20) + 'px'].join(' ');
  if (r.chance(p)) o.padding = [len(r, 0, 12), len(r, 0, 12), len(r, 0, 12), len(r, 0, 12)].join(' ');
  if (r.chance(p * 0.8)) o.border = r.int(1, 5) + 'px solid';
  if (r.chance(p * 0.6)) o['box-sizing'] = 'border-box';
  if (r.chance(p * 0.3)) o['min-width'] = r.pick([len(r, 10, 100), r.int(5, 60) + '%']);
  if (r.chance(p * 0.3)) o['max-width'] = r.pick([len(r, 20, 120), r.int(20, 100) + '%']);
  if (r.chance(p * 0.3)) o['min-height'] = len(r, 5, 60);
  if (r.chance(p * 0.3)) o['max-height'] = len(r, 10, 60);
  return o;
}
function block(r, d) {
  const o = boxy(r, {}, 0.4);
  if (r.chance(0.2)) o.width = size(r);
  if (r.chance(0.2)) o.height = r.pick([len(r, 0, 60), '50%', 'auto']);
  if (r.chance(0.08)) o.margin = '0 auto';
  if (r.chance(0.08)) o.overflow = 'hidden';
  if (r.chance(0.05)) o.display = 'flow-root';
  let inner = '';
  if (d > 0 && r.chance(0.75)) for (let i = r.int(1, 4); i > 0; i--) inner += block(r, d - 1);
  else if (r.chance(0.6)) inner = words(r, r.int(1, 8));
  return `<div${T()}${st(o)}>${inner}</div>`;
}
function floats(r, d) {
  const o = boxy(r, {}, 0.25);
  if (r.chance(0.4)) { o.float = r.pick(['left', 'right']); if (r.chance(0.7)) o.width = len(r, 10, 110); if (r.chance(0.6)) o.height = len(r, 5, 60); }
  if (r.chance(0.2)) o.clear = r.pick(['left', 'right', 'both']);
  if (!o.float && r.chance(0.12)) o.overflow = 'hidden';
  if (!o.float && r.chance(0.12)) o.width = len(r, 20, 150);
  let inner = '';
  if (d > 0 && r.chance(0.7)) for (let i = r.int(1, 4); i > 0; i--) inner += floats(r, d - 1);
  else if (r.chance(0.7)) inner = words(r, r.int(1, 10), 5);
  return `<div${T()}${st(o)}>${inner}</div>`;
}
function inlineContent(r, d) {
  let s = '';
  for (let i = r.int(1, 5); i > 0; i--) {
    const k = r.next();
    if (k < 0.45 || d === 0) s += words(r, r.int(1, 5)) + r.pick([' ', '', ' ']);
    else if (k < 0.75) {
      const o = {};
      if (r.chance(0.3)) o['font-size'] = r.int(6, 24) + 'px';
      if (r.chance(0.25)) o['line-height'] = r.pick(['1.5', '0.8', '20px', 'normal', '2']);
      if (r.chance(0.3)) o['vertical-align'] = r.pick(['top', 'bottom', 'middle', 'sub', 'super', 'text-top', 'text-bottom', '5px', '-3px', '50%']);
      if (r.chance(0.3)) o.padding = `${len(r, 0, 5)} ${len(r, 0, 9)}`;
      if (r.chance(0.2)) o.margin = `0 ${len(r, 0, 9)}`;
      if (r.chance(0.2)) o.border = r.int(1, 3) + 'px solid';
      if (r.chance(0.1)) o['white-space'] = r.pick(['nowrap', 'pre', 'pre-wrap']);
      if (r.chance(0.1)) { o.position = 'relative'; o.left = r.int(-9, 9) + 'px'; o.top = r.int(-9, 9) + 'px'; }
      s += `<span${T()}${st(o)}>${inlineContent(r, d - 1)}</span>` + r.pick(['', ' ']);
    } else if (k < 0.92) {
      const o = { display: 'inline-block' };
      if (r.chance(0.6)) o.width = len(r, 5, 60);
      if (r.chance(0.5)) o.height = len(r, 5, 40);
      if (r.chance(0.3)) o['vertical-align'] = r.pick(['top', 'bottom', 'middle', 'sub', 'super', '4px']);
      if (r.chance(0.3)) o.margin = `${len(r, 0, 8)} ${len(r, 0, 8)}`;
      if (r.chance(0.2)) o.padding = len(r, 0, 6);
      if (r.chance(0.15)) o.overflow = 'hidden';
      s += `<span${T()}${st(o)}>${r.chance(0.6) ? words(r, r.int(1, 4), 4) : ''}</span>` + r.pick(['', ' ']);
    } else s += '<br>';
  }
  return s;
}
function inline(r) {
  const o = { width: len(r, 60, 320) };
  if (r.chance(0.4)) o['line-height'] = r.pick(['1.2', '1.5', '18px', 'normal', '13px']);
  if (r.chance(0.5)) o['text-align'] = r.pick(['left', 'right', 'center', 'justify', 'end']);
  if (r.chance(0.2)) o['text-indent'] = r.int(-10, 30) + 'px';
  if (r.chance(0.15)) o['white-space'] = r.pick(['nowrap', 'pre', 'pre-wrap', 'pre-line']);
  if (r.chance(0.15)) o['overflow-wrap'] = r.pick(['break-word', 'anywhere']);
  if (r.chance(0.1)) o['word-break'] = r.pick(['break-all', 'keep-all']);
  if (r.chance(0.15)) o['letter-spacing'] = r.int(-1, 4) + 'px';
  if (r.chance(0.1)) o['word-spacing'] = r.int(-2, 8) + 'px';
  if (r.chance(0.12)) o.direction = 'rtl';
  return `<div${T()}${st(o)}>${inlineContent(r, 2)}</div>`;
}
function positioned(r, d) {
  const o = boxy(r, {}, 0.2);
  const k = r.next();
  if (k < 0.35) {
    o.position = r.pick(['absolute', 'absolute', 'absolute', 'fixed']);
    for (const e of ['left', 'right', 'top', 'bottom']) if (r.chance(0.45)) o[e] = r.pick([r.int(-10, 60) + 'px', r.int(0, 60) + '%', 'auto']);
    if (r.chance(0.4)) o.width = size(r);
    if (r.chance(0.4)) o.height = size(r);
    if (r.chance(0.2)) o.margin = r.pick(['auto', '0 auto', 'auto 0', '5px auto']);
  } else if (k < 0.7) {
    o.position = 'relative';
    for (const e of ['left', 'right', 'top', 'bottom']) if (r.chance(0.3)) o[e] = r.pick([r.int(-20, 20) + 'px', r.int(-20, 20) + '%']);
    if (r.chance(0.5)) o.height = len(r, 20, 120);
    if (r.chance(0.3)) o.width = size(r);
  } else if (r.chance(0.3)) o.height = len(r, 5, 50);
  let inner = '';
  if (d > 0 && r.chance(0.8)) for (let i = r.int(1, 3); i > 0; i--) inner += positioned(r, d - 1);
  else if (r.chance(0.6)) inner = words(r, r.int(1, 5));
  return `<div${T()}${st(o)}>${inner}</div>`;
}
const JC = ['flex-start', 'flex-end', 'center', 'space-between', 'space-around', 'space-evenly', 'start', 'end', 'left', 'right', 'normal'];
const AI = ['stretch', 'flex-start', 'flex-end', 'center', 'baseline', 'start', 'end', 'normal'];
function flexItem(r, d) {
  const o = boxy(r, {}, 0.2);
  if (r.chance(0.35)) o.flex = r.pick(['1', '2', '1 1 auto', '0 0 auto', '1 0 40px', '0 1 50%', 'none', '1 1 0', '0.3', '3 2 20px', '1 1 content']);
  if (r.chance(0.3)) o.width = size(r);
  if (r.chance(0.3)) o.height = size(r);
  if (r.chance(0.25)) o['align-self'] = r.pick(AI);
  if (r.chance(0.1)) o.order = r.int(-2, 2);
  if (r.chance(0.12)) o.margin = r.pick(['auto', '0 auto', 'auto 0', '0 0 0 auto', '5px auto 0 3px']);
  if (r.chance(0.12)) o['min-width'] = r.pick(['0', 'auto', len(r, 10, 60), 'min-content']);
  if (r.chance(0.08)) o['min-height'] = r.pick(['0', len(r, 10, 60)]);
  if (r.chance(0.06)) o.overflow = 'hidden';
  if (r.chance(0.06)) o['aspect-ratio'] = r.pick(['1', '2', '1/2']);
  if (d > 0 && r.chance(0.3)) return flex(r, d - 1, o);
  const inner = r.chance(0.7) ? words(r, r.int(1, 5), 5) : r.chance(0.5) ? block(r, 1) : '';
  return `<div${T()}${st(o)}>${inner}</div>`;
}
function flex(r, d, o = {}) {
  o.display = r.pick(['flex', 'flex', 'flex', 'inline-flex']);
  if (r.chance(0.6)) o['flex-direction'] = r.pick(['row', 'row-reverse', 'column', 'column-reverse']);
  if (r.chance(0.5)) o['flex-wrap'] = r.pick(['wrap', 'wrap-reverse', 'nowrap']);
  if (r.chance(0.5)) o['justify-content'] = r.pick(JC);
  if (r.chance(0.5)) o['align-items'] = r.pick(AI);
  if (r.chance(0.4)) o['align-content'] = r.pick([...JC.filter((x) => x !== 'left' && x !== 'right'), 'stretch']);
  if (r.chance(0.3)) o.gap = r.pick(['5px', '10px 4px', '3px']);
  if (o.width === undefined && r.chance(0.6)) o.width = r.pick([len(r, 60, 300), '80%', 'max-content', 'min-content']);
  if (o.height === undefined && r.chance(0.45)) o.height = len(r, 40, 200);
  if (r.chance(0.1)) o.direction = 'rtl';
  boxy(r, o, 0.12);
  let inner = '';
  for (let i = r.int(1, 6); i > 0; i--) inner += flexItem(r, d);
  return `<div${T()}${st(o)}>${inner}</div>`;
}
const track = (r) => r.pick(['auto', 'auto', '1fr', '2fr', len(r, 10, 90), '30%', 'min-content', 'max-content', 'minmax(20px, 1fr)', 'minmax(10px, 50px)', 'minmax(auto, 60px)', 'fit-content(50px)', 'minmax(min-content, max-content)', '0.5fr']);
const tracks = (r) => r.chance(0.12) ? `repeat(${r.pick(['auto-fill', 'auto-fit'])}, ${r.pick(['40px', 'minmax(50px, 1fr)', '30px 20px'])})` : r.chance(0.15) ? `repeat(${r.int(2, 3)}, ${track(r)})` : Array.from({ length: r.int(1, 4) }, () => track(r)).join(' ');
function gridItem(r, d) {
  const o = boxy(r, {}, 0.18);
  if (r.chance(0.3)) o['grid-column'] = r.pick(['1', '2', '3', 'span 2', '1 / 3', '2 / span 2', '-1', '1 / -1', 'auto', 'span 3', '-2 / span 1']);
  if (r.chance(0.25)) o['grid-row'] = r.pick(['1', '2', 'span 2', '1 / 3', 'auto', '3', '-1']);
  if (r.chance(0.2)) o['justify-self'] = r.pick(['start', 'end', 'center', 'stretch', 'baseline', 'left', 'right']);
  if (r.chance(0.2)) o['align-self'] = r.pick(['start', 'end', 'center', 'stretch', 'baseline']);
  if (r.chance(0.2)) o.width = size(r);
  if (r.chance(0.2)) o.height = size(r);
  if (r.chance(0.08)) o.margin = r.pick(['auto', '0 auto', 'auto 0']);
  if (r.chance(0.08)) o['min-width'] = r.pick(['0', len(r, 10, 80)]);
  if (r.chance(0.06)) o.overflow = 'hidden';
  if (r.chance(0.05)) o.order = r.int(-1, 1);
  if (d > 0 && r.chance(0.15)) return grid(r, d - 1, o);
  if (d > 0 && r.chance(0.08)) return flex(r, 0, o);
  return `<div${T()}${st(o)}>${r.chance(0.8) ? words(r, r.int(1, 5), 5) : ''}</div>`;
}
function grid(r, d, o = {}) {
  o.display = r.pick(['grid', 'grid', 'grid', 'inline-grid']);
  if (r.chance(0.85)) o['grid-template-columns'] = tracks(r);
  if (r.chance(0.45)) o['grid-template-rows'] = tracks(r);
  if (r.chance(0.25)) o['grid-auto-flow'] = r.pick(['row', 'column', 'row dense', 'column dense']);
  if (r.chance(0.2)) o['grid-auto-rows'] = track(r);
  if (r.chance(0.2)) o['grid-auto-columns'] = track(r);
  if (r.chance(0.4)) o.gap = r.pick(['5px', '10px 4px', '3px']);
  if (r.chance(0.3)) o['justify-content'] = r.pick(['start', 'end', 'center', 'stretch', 'space-between', 'space-around', 'space-evenly']);
  if (r.chance(0.3)) o['align-content'] = r.pick(['start', 'end', 'center', 'stretch', 'space-between', 'space-around', 'space-evenly']);
  if (r.chance(0.25)) o['justify-items'] = r.pick(['start', 'end', 'center', 'stretch', 'baseline']);
  if (r.chance(0.25)) o['align-items'] = r.pick(['start', 'end', 'center', 'stretch', 'baseline']);
  if (o.width === undefined && r.chance(0.6)) o.width = r.pick([len(r, 60, 320), '80%', 'max-content', 'min-content']);
  if (o.height === undefined && r.chance(0.4)) o.height = len(r, 40, 240);
  if (r.chance(0.08)) o.direction = 'rtl';
  boxy(r, o, 0.1);
  let inner = '';
  for (let i = r.int(1, 7); i > 0; i--) inner += gridItem(r, d);
  return `<div${T()}${st(o)}>${inner}</div>`;
}
function table(r) {
  const o = {};
  if (r.chance(0.5)) o['border-collapse'] = 'collapse'; else if (r.chance(0.6)) o['border-spacing'] = r.pick(['0', '4px', '3px 6px']);
  if (r.chance(0.4)) o.width = r.pick([len(r, 100, 360), '70%', '100%']);
  if (r.chance(0.2)) o['table-layout'] = 'fixed';
  if (r.chance(0.2)) o.height = len(r, 40, 200);
  if (r.chance(0.4)) o.border = r.int(1, 6) + 'px solid';
  if (r.chance(0.2)) o.padding = len(r, 0, 8);
  if (r.chance(0.08)) o.direction = 'rtl';
  const cols = r.int(1, 5), rows = r.int(1, 5);
  let s = '';
  if (r.chance(0.15)) s += `<caption${T()}${st(r.chance(0.3) ? { 'caption-side': 'bottom' } : {})}>${words(r, r.int(1, 4))}</caption>`;
  if (r.chance(0.2)) { s += '<colgroup>'; for (let i = 0; i < cols; i++) s += `<col${st(r.chance(0.5) ? { width: r.pick([len(r, 10, 90), r.int(5, 50) + '%']) } : {})}>`; s += '</colgroup>'; }
  // Rows fill the grid exactly; row spans stay inside their group.
  let busy = [];
  const row = (left) => {
    const ro = {};
    if (r.chance(0.15)) ro.height = len(r, 10, 50);
    let t = `<tr${T()}${st(ro)}>`;
    let c = 0;
    while (c < cols) {
      if (busy[c] > 0) { busy[c]--; c++; continue; }
      let room = 1;
      while (c + room < cols && !(busy[c + room] > 0)) room++;
      const cs = r.chance(0.15) ? r.int(1, Math.min(3, room)) : 1;
      const rs = r.chance(0.1) ? Math.min(left, r.int(2, 3)) : 1;
      for (let k = 0; k < cs; k++) busy[c + k] = rs - 1;
      const co = {};
      if (r.chance(0.2)) co.width = r.pick([len(r, 10, 100), r.int(10, 50) + '%']);
      if (r.chance(0.15)) co.height = len(r, 10, 50);
      if (r.chance(0.3)) co.padding = len(r, 0, 9);
      if (r.chance(0.35)) co.border = r.int(1, 5) + 'px solid';
      if (r.chance(0.3)) co['vertical-align'] = r.pick(['top', 'middle', 'bottom', 'baseline']);
      if (r.chance(0.15)) co['font-size'] = r.int(6, 20) + 'px';
      const inner = r.chance(0.85) ? words(r, r.int(1, 4), 5) : r.chance(0.5) ? `<div${T()}${st({ height: len(r, 5, 30), width: r.pick(['auto', len(r, 5, 60)]) })}></div>` : '';
      t += `<td${T()}${cs > 1 ? ` colspan=${cs}` : ''}${rs > 1 ? ` rowspan=${rs}` : ''}${st(co)}>${inner}</td>`;
      c += cs;
    }
    return t + '</tr>';
  };
  const groups = r.chance(0.25) ? ['thead', 'tbody', 'tfoot'] : ['tbody'];
  for (const g of groups) { s += `<${g}${T()}>`; busy = []; for (let i = g === 'tbody' ? rows : 1; i > 0; i--) s += row(i); s += `</${g}>`; }
  return `<table${T()}${st(o)}>${s}</table>`;
}
function multicol(r) {
  const o = { width: len(r, 150, 400) };
  if (r.chance(0.7)) o['column-count'] = r.int(2, 4); else o['column-width'] = len(r, 40, 120);
  if (r.chance(0.5)) o['column-gap'] = len(r, 0, 20);
  if (r.chance(0.3)) o.height = len(r, 60, 120);
  if (o.height && r.chance(0.5)) o['column-fill'] = 'auto';
  let s = '';
  for (let i = r.int(1, 5); i > 0; i--) s += r.chance(0.6) ? `<div${T()}${st(r.chance(0.4) ? { margin: len(r, 0, 12) + ' 0' } : {})}>${words(r, r.int(2, 16), 5)}</div>` : `<div${T()}${st({ height: len(r, 5, 25), 'break-inside': 'avoid' })}></div>`;
  return `<div${T()}${st(o)}>${s}</div>`;
}
function writing(r) {
  const vertical = (d) => {
    const o = boxy(r, {}, 0.25);
    if (r.chance(0.25)) o.width = len(r, 20, 100);
    if (r.chance(0.25)) o.height = len(r, 20, 100);
    let inner = '';
    if (d > 0 && r.chance(0.6)) for (let i = r.int(1, 3); i > 0; i--) inner += vertical(d - 1); else inner = words(r, r.int(1, 7), 5);
    return `<div${T()}${st(o)}>${inner}</div>`;
  };
  const o = { 'writing-mode': r.pick(['vertical-rl', 'vertical-lr']), width: len(r, 100, 300), height: len(r, 60, 200) };
  return `<div${T()}${st(o)}>${vertical(2)}${vertical(1)}</div>`;
}
function bidi(r) {
  const heb = 'אבגדהוזחטי', ar = 'ހށނރބޅ';
  const word = () => { const k = r.next(); const pick = (a, n) => Array.from({ length: n }, () => r.pick([...a])).join(''); return k < 0.35 ? pick('abcdef', r.int(1, 4)) : k < 0.65 ? pick(heb, r.int(1, 4)) : k < 0.8 ? pick(ar, r.int(1, 3)) : k < 0.92 ? pick('0123456789', r.int(1, 3)) : r.pick(['(a', 'ב)', '+1', '-', '!', '"ג"', '1,2', '$5']); };
  const run = (d) => { let s = ''; for (let i = r.int(1, 6); i > 0; i--) s += d > 0 && r.chance(0.3) ? `<span${T()}${st(r.chance(0.5) ? { 'unicode-bidi': r.pick(['isolate', 'embed', 'bidi-override', 'normal']), direction: r.pick(['ltr', 'rtl']) } : {})}>${run(d - 1)}</span> ` : word() + r.pick([' ', ' ', '']); return s; };
  return `<div${T()}${st({ width: len(r, 200, 600), direction: r.pick(['ltr', 'rtl']) })}>${run(2)}</div>`;
}
const gens = {
  block: (r) => block(r, 3), float: (r) => `<div${T()} style="width:${r.int(120, 300)}px">${floats(r, 2)}${floats(r, 2)}</div>`, inline: (r) => inline(r), positioned: (r) => `<div${T()} style="position:relative;width:${r.int(100, 400)}px;height:${r.int(80, 300)}px">${positioned(r, 2)}${positioned(r, 2)}</div>`,
  flex: (r) => flex(r, 1), grid: (r) => grid(r, 1), table: (r) => table(r), multicol, writing, bidi,
};
export const features = Object.keys(gens);
export function document_(feature, seed) {
  tag = 0;
  const r = rng(seed * 7919 + feature.length * 104729 + feature.charCodeAt(0) * 31);
  return gens[feature](r);
}
// Tag soup for the HTML parser.
const TAGS = ['a', 'b', 'i', 'p', 'div', 'span', 'table', 'tr', 'td', 'th', 'tbody', 'caption', 'colgroup', 'col', 'ul', 'li', 'dl', 'dd', 'dt', 'h1', 'h2', 'form', 'button', 'nobr', 'font', 'em', 'select', 'option', 'optgroup', 'template', 'svg', 'math', 'mi', 'title', 'style', 'script', 'textarea', 'pre', 'br', 'hr', 'img', 'input', 'html', 'head', 'body', 'object', 'marquee', 'ruby', 'rt', 'rp', 'center', 'foreignObject', 'desc', 'annotation-xml', 'plaintext', 'frameset', 'noframes', 'iframe', 'xmp', 'address', 'section', 'mglyph', 'code', 'a', 'b', 'p', 'table', 'td', 'tr', 'i'];
export function soup(seed) {
  const r = rng(seed * 31337 + 17);
  let s = r.chance(0.5) ? '<!doctype html>' : '';
  for (let i = r.int(3, 26); i > 0; i--) {
    const k = r.next(), t = r.pick(TAGS);
    if (k < 0.5) s += `<${t}${r.chance(0.15) ? r.pick([' class=x', ' id="a b"', " a='&amp;' b", ' href=&copy=1', ' type=hidden', ' encoding=text/html', ' color=red']) : ''}${r.chance(0.06) ? '/' : ''}>`;
    else if (k < 0.72) s += `</${t}>`;
    else if (k < 0.9) s += r.pick(['x', ' ', 'foo', '\n', ' bar ', '&amp;', '&lt', '&notit;', '&#x41;', '&#128;', '&nosuch;', '\n\n', 'a&b']);
    else s += r.pick(['<!--c-->', '<!-->', '<!--a--!>', '<?pi>', '</ >', '<![CDATA[x]]>', '<!x>', '<!doctype foo>', '<', '</', '<!---->', '<!-- a - b -->']);
  }
  return s;
}
