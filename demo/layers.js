// The drawing: one read of one page through the three layers of a machine's memory, twice. Nothing in it is recorded.
// Early Riser: a late page ends the search, and the processor waits for it. With one change in the module, made on purpose,
// late is taken for "not in this layer": the search goes on, and finds an old copy of the page.
import { House, C, big, clamp, out3 } from './house.js';

export const OLD = '#8CCBF2';                          // the light of an old copy: cold, never the lamps' yellow
const seg = (u, a, b) => clamp((u - a) / (b - a)), io3 = (x) => (x < .5 ? 4 * x ** 3 : 1 - (2 - 2 * x) ** 3 / 2), mix = (a, b, p) => a + (b - a) * p;
const V = { w: 948, h: 918, cols: 8, rows: 3, per_bay: 8, bay: 0, cw: 93.6, ch: 192, x: -186.4, base: 796.8, wide: .62 }, PAGE = 5;
const X = V.x + (PAGE + .5) * V.cw, Y = (r) => V.base - (r + .5) * V.ch, tip = (r) => Y(r) - V.ch * .37 - 5, AT = (r, c) => r * 8 + c;
const PAGES = [[2, 2], [2, 3], [2, 7], [1, 3], [1, 4], [1, PAGE], [0, 2], [0, PAGE], [0, 6], [0, 7]];      // which pages each layer has: the top one is the newest
export const WHEN = { none: .16, late: .4, part: .56, end: .96 };      // of the way: "not in this layer", "late", where the two part, what is read
export const WIDE = [0, 22, V.w, 890], NARROW = [158, 98, 340, 712];

function arrow(ctx, pts, p, color, lw = 7, head = 24) {
  if (p <= 0) return; const [[x, a], [, b]] = pts, y = mix(a, b, p); ctx.strokeStyle = ctx.fillStyle = color; ctx.lineWidth = lw;
  ctx.beginPath(); ctx.moveTo(x, a); ctx.lineTo(x, Math.max(a, y - head * .8)); ctx.stroke();
  if (y - a > head * .6) { ctx.beginPath(); ctx.moveTo(x, y); ctx.lineTo(x - head * .56, y - head); ctx.lineTo(x + head * .56, y - head); ctx.fill(); }
}
function oldCopy(ctx) {                                // hatched, so that it can be told without its colour
  const x = X - V.cw / 2, y = V.base - V.ch, iw = V.cw * V.wide + 14, ih = V.ch * .72 + 14, ix = x + (V.cw - iw) / 2, iy = y + V.ch * .11 - 7;
  ctx.save(); ctx.globalCompositeOperation = 'color'; const g = ctx.createRadialGradient(X, 0, V.cw * .36, X, 0, V.cw * .92); g.addColorStop(0, OLD); g.addColorStop(1, 'rgba(140,203,242,0)');
  ctx.save(); ctx.translate(0, y + V.ch * .47); ctx.scale(1, V.ch / V.cw * .82); ctx.fillStyle = g; ctx.fillRect(x - V.cw, -V.cw, V.cw * 3, V.cw * 2); ctx.restore(); ctx.fillStyle = OLD; ctx.fillRect(ix, iy, iw, ih);
  ctx.globalCompositeOperation = 'source-over'; ctx.beginPath(); ctx.rect(ix, iy, iw, ih); ctx.clip(); ctx.strokeStyle = C.night; ctx.globalAlpha = .62; ctx.lineWidth = 7;
  for (let i = -ih; i < iw; i += 21) { ctx.beginPath(); ctx.moveTo(ix + i, iy + ih); ctx.lineTo(ix + i + ih, iy); ctx.stroke(); } ctx.restore();
}
function bar(ctx, p, shake) {                          // what late is with Early Riser: the search does not pass
  if (p <= 0) return; const w = 220 * p; ctx.save(); ctx.translate(X, V.base - V.ch + 2 + shake * 7); ctx.shadowColor = 'rgba(5,10,20,.7)'; ctx.shadowBlur = 14; ctx.shadowOffsetY = 5;
  ctx.fillStyle = C.waited; ctx.fillRect(-w / 2, -11, w, 22); ctx.shadowColor = 'transparent'; ctx.beginPath(); ctx.rect(-w / 2, -11, w, 22); ctx.clip(); ctx.fillStyle = C.night;
  for (let i = -6; i < 7; i++) { ctx.beginPath(); ctx.moveTo(i * 36 - 6, 11); ctx.lineTo(i * 36 + 8, 11); ctx.lineTo(i * 36 + 22, -11); ctx.lineTo(i * 36 + 8, -11); ctx.fill(); } ctx.restore();
}
function parcel(ctx, x, y, color, alpha = 1) { if (alpha <= 0) return; ctx.save(); ctx.globalAlpha = alpha; ctx.fillStyle = color; ctx.strokeStyle = C.night; ctx.lineWidth = 5; ctx.fillRect(x - 27, y - 19, 54, 38); ctx.strokeRect(x - 27, y - 19, 54, 38); ctx.restore(); }

// One of these windows, dark, for pointing at a page: 172 high, its middle at 0. waits: somebody waits for it.
export function nearWindow(ctx, images, waits) {
  const sx = X - 62, sy = V.base - 2 * V.ch - 2; ctx.fillStyle = C.bg; ctx.fillRect(-200, 0, 400, 172); ctx.drawImage(images['layers-shut'], sx, sy, 124, 172, -62, 0, 124, 172); if (!waits) return;
  ctx.save(); ctx.translate(-X, -sy); new House(V, 'layers', images).ring(ctx, AT(1, PAGE), 1); ctx.restore();
}

// u: 0..1, how far the read has come; empty: late is taken for "not in this layer"; narrow: there is only room for the middle of it
export function layers(ctx, images, u, { empty = false, narrow = false } = {}) {
  const here = empty ? 0 : seg(u, .84, .87), st = Array.from({ length: 24 }, () => ({ s: 0 })), ring = seg(u, WHEN.late - .03, WHEN.late) * (1 - here) * (empty ? 1 - seg(u, .58, .62) : 1);
  for (const [r, c] of PAGES) st[AT(r, c)] = { s: c < 2 ? 1 : 3, on: r === 1 && c === PAGE ? here : r === 1 && c === 4 ? 0 : 1 };
  st[AT(1, PAGE)].ring = ring; big(ctx, V, 'layers', images, st); oldCopy(ctx);
  const w = V.cw * V.wide, h = V.ch * .72; ctx.save(); ctx.globalAlpha = seg(u, .1, WHEN.none); ctx.setLineDash([11, 9]); ctx.lineWidth = 4; ctx.strokeStyle = C.ink; ctx.strokeRect(X - w / 2, V.base - 3 * V.ch + V.ch * .11, w, h); ctx.restore();

  // the search: down the front, floor by floor
  const down = narrow ? 76 : 0, foot = 112 + down, one = io3(seg(u, .02, .14)), two = io3(seg(u, .22, .36)), stop = V.base - V.ch - 12;
  arrow(ctx, [[X, foot], [X, tip(2)]], one * (1 - seg(u, .2, .22)), C.ink); arrow(ctx, [[X, foot], [X, tip(1)]], two > 0 ? mix((tip(2) - foot) / (tip(1) - foot), 1, two) : 0, u < WHEN.part ? C.ink : empty ? OLD : C.waited);
  let shake = 0;
  if (empty) { const p = io3(seg(u, .58, .72)); if (p > 0) { ctx.fillStyle = OLD; ctx.fillRect(X - 3.5, tip(1) - 30, 7, 32); arrow(ctx, [[X, tip(1) - 2], [X, tip(0)]], p, OLD); } }
  else { const p = seg(u, .58, .62) * (1 - seg(u, .66, .7)); shake = u > .62 && u < .72 ? Math.exp(-(u - .62) * 60) * Math.cos((u - .62) * 320) : 0; if (p > 0) arrow(ctx, [[X, tip(1) - 2], [X, stop]], p, C.waited); bar(ctx, out3(seg(u, .5, .56)), shake); }
  // what is read goes up to the processor
  const up = seg(u, empty ? .76 : .88, WHEN.end); if (up > 0) parcel(ctx, X, mix(empty ? tip(0) : tip(1), foot + 4, io3(up)), empty ? OLD : C.after, 1 - seg(up, .94, 1));
  if (!empty) { const p = seg(u, .74, .84); if (p > 0 && p < 1) parcel(ctx, mix(narrow ? 520 : 990, X + 20, io3(p)), Y(1), C.after, 1); }

  // the processor
  const done = u >= WHEN.end, pw = narrow ? 262 : 300; ctx.save(); ctx.shadowColor = 'rgba(5,10,20,.6)'; ctx.shadowBlur = 12; ctx.shadowOffsetY = 5; ctx.fillStyle = done ? (empty ? OLD : C.after) : C.rim; ctx.beginPath(); ctx.roundRect(X - pw / 2, 30 + down, pw, 82, 9); ctx.fill(); ctx.shadowColor = 'transparent';
  if (!done) { ctx.fillStyle = C.enamel; ctx.beginPath(); ctx.roundRect(X - pw / 2 + 5, 35 + down, pw - 10, 72, 6); ctx.fill(); }
  ctx.fillStyle = done ? C.night : C.ink; ctx.font = '800 58px "Alumni Sans"'; ctx.textAlign = 'center'; ctx.textBaseline = 'alphabetic'; ctx.fillText(done && empty && !narrow ? 'WRONG BYTES' : done && empty ? 'WRONG' : done ? 'RIGHT' : 'PROCESSOR', X, 91 + down); ctx.restore();

  // what each layer says
  const late = u >= WHEN.part && empty, rows = [[2, 'the newest layer', 'NOT IN THIS LAYER', 'NOT HERE', 'look below', WHEN.none, C.ink], here > .5 ? [1, 'the layer below', 'HERE', 'HERE', 'the right page', 0, C.after] : [1, 'the layer below', 'LATE', 'LATE', late ? 'taken for “not in this layer”' : u >= WHEN.part ? 'the search ends here' : 'still on the disk', WHEN.late, C.waited], [0, 'the oldest layer', 'AN OLD COPY', 'OLD COPY', empty ? (u >= .76 ? 'is read, and used' : 'of the same page') : 'never used', 0, OLD]];
  for (const [r, small, large, short, sub, from, color] of rows) {
    const a = from ? seg(u, from - .02, from + .02) : 1;
    if (narrow) { if (a <= 0) continue; ctx.save(); ctx.globalAlpha = a; ctx.font = '800 50px "Alumni Sans"'; ctx.textAlign = 'center'; const tw = ctx.measureText(short).width + 30, y = Y(r) + 74; ctx.fillStyle = C.night; ctx.beginPath(); ctx.roundRect(X - tw / 2, y - 26, tw, 54, 6); ctx.fill(); ctx.fillStyle = color; ctx.fillText(short, X, y + 17); if (late && r === 1) { ctx.fillStyle = C.ink; ctx.fillRect(X - tw / 2 + 8, y - 2, tw - 16, 6); } ctx.restore(); continue; }
    const x = 622, y = Y(r); ctx.textAlign = 'left'; ctx.fillStyle = C.muted; ctx.font = '600 30px "Hanken Grotesk"'; ctx.fillText(small, x, y - 42); if (a <= 0) continue;
    ctx.save(); ctx.globalAlpha = a; ctx.fillStyle = color; const size = r === 1 ? 84 : large.length > 14 ? 50 : 64; ctx.font = `800 ${size}px "Alumni Sans"`; ctx.fillText(large, x - 2, y + (r === 1 ? 26 : 16)); if (late && r === 1) { const tw = ctx.measureText(large).width; ctx.fillStyle = C.ink; ctx.fillRect(x - 8, y - 6, tw + 12, 8); }
    ctx.fillStyle = C.ink; ctx.font = '600 30px "Hanken Grotesk"'; ctx.fillText(sub.length > 24 ? 'taken for “not here”' : sub, x, y + 66); ctx.restore();
  }
}
