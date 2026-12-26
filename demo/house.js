// The house whose windows are a machine's memory. The stones are pictures (house/); which window is lit, waited for or dark comes from
// a log, for each moment anew:
//   lit = its saved pages are here, and as bright as the share of them that is;
//   outlined = somebody waits for a page in it that is not here;
//   dark = still on disk; blind = nothing was saved there.
// Where a log only counts pages, as many windows are lit as it says.

export const C = {
  bg: '#1C2A45', ink: '#F4EBDA', muted: '#A9B4C8', before: '#33456A', waited: '#FF7A5C', after: '#FFC861', rule: '#4A5D84',
  night: '#0F1828', paper: '#DDD3C2', enamel: '#1E3054', rim: '#D9D0BF',
};
export const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
export const out3 = (x) => 1 - (1 - clamp(x)) ** 3;

// "Somebody waits for this page": an open outline with a notch at the top, never a filled square.
function waitedRing(ctx, x, y, w, h, alpha = 1, lw = Math.max(2, w * .13)) {
  if (alpha <= 0) return;
  const n = w * .17, d = Math.max(lw * 1.4, h * .16);
  ctx.save(); ctx.globalAlpha *= alpha; ctx.strokeStyle = C.waited; ctx.lineWidth = lw; ctx.lineJoin = 'miter';
  ctx.beginPath(); ctx.moveTo(x + w / 2 - n, y); ctx.lineTo(x, y); ctx.lineTo(x, y + h); ctx.lineTo(x + w, y + h); ctx.lineTo(x + w, y); ctx.lineTo(x + w / 2 + n, y);
  ctx.lineTo(x + w / 2 + n, y + d); ctx.lineTo(x + w / 2 - n, y + d); ctx.closePath(); ctx.stroke(); ctx.restore();
}

export const LIGHT = .12;                              // seconds for a window to light up: no bounce
const KINDS = 23;

// 0..n-1 in an order without a pattern, the same each time.
function shuffled(n) {
  const a = Array.from({ length: n }, (_, i) => i); let x = 20261226;
  for (let i = n - 1; i > 0; i--) { x = (Math.imul(x, 1103515245) + 12345) >>> 0; const j = (x >>> 8) % (i + 1); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}

// A wake or a kill of data/run.json, made ready for n windows.
export function memory(wake, n = 1024) {
  const { pages } = wake, edge = (i) => Math.floor(i * pages / n), of = (p) => Math.min(n - 1, Math.floor(((p + 1) * n - 1) / pages));
  const declared = new Float64Array(n), here = new Float64Array(n), litAt = new Float64Array(n).fill(Infinity), glow = Array.from({ length: n }, () => []);    // glow: from when on how bright, [seconds, share of its pages]
  const spread = (into, first, count, then) => {
    for (let w = of(first); w < n && edge(w) < first + count; w++) {
      const c = Math.min(edge(w + 1), first + count) - Math.max(edge(w), first);
      if (c > 0) { into[w] += c; then?.(w); }
    }
  };
  for (const [f, c] of wake.declared) spread(declared, f, c);
  const total = declared.reduce((a, b) => a + b, 0), curve = [[0, 0]];
  const waits = new Map(), wait = (w, a, b) => waits.set(w, [...(waits.get(w) ?? []), [a, b]]);
  if (wake.which) {
    for (const s of wake.steps) { for (const [f, c] of s.add) spread(here, f, c, (w) => { if (litAt[w] === Infinity && 2 * here[w] >= declared[w]) litAt[w] = s.t; const g = glow[w]; if (g.at(-1)?.[0] === s.t) g.at(-1)[1] = here[w] / declared[w]; else g.push([s.t, here[w] / declared[w]]); }); curve.push([s.t, s.here]); }
    // until a look has seen it: the next one after the storage server had it
    for (const [page, a, b] of wake.waited ?? []) { const w = of(page), seen = glow[w].find(([t]) => t >= b - .02)?.[0] ?? b; wait(w, a, seen - b < .5 ? Math.max(b, seen) : b); }
  } else {
    // The log says how many, not which. As many windows are lit as it says: from the bottom up. A page somebody waited for
    // lies further up, anywhere; the pieces of 256 pages that came for waits before the first count are the only ones known by then.
    const far = shuffled(n).filter((w) => w > n * .3), todo = [...(wake.waited ?? [])].sort((x, y) => x[2] - y[2]);
    let lit = 0, low = 0, at = 0, share = 0;
    const dark = (t) => { let i = at; while (litAt[far[i % far.length]] <= t && i < at + far.length) i++; return far[i % far.length]; };
    const light = (w, t) => { if (litAt[w] === Infinity) { litAt[w] = t; glow[w].push([t, 1]); lit++; } };
    for (const s of wake.steps) {
      while (todo.length && todo[0][2] <= s.t) {
        const [, a, b] = todo.shift(), w = dark(a); wait(w, a, b); share += 256 * n / total;
        if (share >= at + 1) { light(w, b); at++; }
      }
      const most = Math.floor(n * s.here / total); while (lit < most) light(low++, s.t);
      curve.push([s.t, s.here]);
    }
    for (const [, a, b] of todo) { wait(dark(a), a, b); at++; }
  }
  const arrived = (t) => { let lo = 0, hi = curve.length - 1; while (lo < hi) { const m = (lo + hi + 1) >> 1; if (curve[m][0] <= t) lo = m; else hi = m - 1; } return curve[lo][1]; };
  return { n, pages, declared, litAt, glow, waits, total, arrived, share: (t) => arrived(t) / total, blind: (w) => declared[w] === 0, end: curve.at(-1)[0], counted: wake.which ? -1 : curve[1]?.[0] ?? 0, curve, which: wake.which };
}

export class House {
  constructor(view, name, images) { Object.assign(this, view); this.name = name; this.img = images; }
  cell(i) { const c = i % this.cols, r = Math.floor(i / this.cols); return [Math.round(this.x + c * this.cw + Math.floor(c / this.per_bay) * this.bay), Math.round(this.base - (r + 1) * this.ch), Math.round(this.cw), Math.round(this.ch)]; }
  ring(ctx, i, alpha, grow = 0) { const [x, y, cw, ch] = this.cell(i), w = cw * this.wide, h = ch * .72, o = Math.max(1.5, ch * .05) + grow; waitedRing(ctx, x + (cw - w) / 2 - o, y + ch * .11 - o, w + 2 * o, h + 2 * o, alpha); }

  // mem: memory(); t: seconds of the log; upto: nothing that was seen after this moment; fade: seconds for a window to light up; door, visitor: 0..1; waits: show the outlines
  draw(ctx, mem, t, { door = 0, visitor = 1, waits = true, all = 0, upto = Infinity, fade = LIGHT, dim = null } = {}) {
    const g = (k) => this.img[`${this.name}-${k}`];
    ctx.save();
    if (visitor < 1) ctx.drawImage(g('empty'), 0, 0);
    if (visitor > 0) { ctx.globalAlpha = visitor; ctx.drawImage(g('shut'), 0, 0); }
    if (door > 0) { ctx.globalAlpha = door; ctx.drawImage(g('open'), 0, 0); }
    ctx.globalAlpha = 1;
    if (mem) {
      const lit = new Float32Array(mem.n), column = new Float32Array(this.cols), blind = g('blind');
      for (let i = 0; i < mem.n; i++) {
        if (mem.blind(i)) { const [x, y, w, h] = this.cell(i); ctx.drawImage(blind, x, y, w, h, x, y, w, h); continue; }
        let had = 0; for (const [at, share] of mem.glow[i]) { if (at > t || at > upto) break; lit[i] += (share - had) * clamp((t - at) / fade); had = share; } if (dim) lit[i] *= dim(i); column[i % this.cols] += lit[i] / (mem.n / this.cols);
      }
      ctx.globalCompositeOperation = 'lighter';
      const sheet = g('lit'), cw = Math.round(this.cw), ch = Math.round(this.ch);
      for (let i = 0; i < mem.n; i++) if (lit[i] > 0) {
        const [x, y] = this.cell(i), v = (i * 7919) % KINDS;
        ctx.globalAlpha = lit[i]; ctx.drawImage(sheet, v * cw * 3, 0, cw * 3, ch * 3, x - cw, y - ch, cw * 3, ch * 3);
      }
      const wet = g('wet'), top = this.h - wet.height;  // the street shines under what is lit above it
      for (let x = 0; x < this.w; x += 8) {
        const c = clamp((x + 4 - this.x) / this.cw - .5, 0, this.cols - 1), i = Math.floor(c), f = c - i;
        const s = column[i] * (1 - f) + column[Math.min(this.cols - 1, i + 1)] * f;
        if (s > .002) { ctx.globalAlpha = Math.min(1, s ** .7); ctx.drawImage(wet, x, 0, 8, wet.height, x, top, 8, wet.height); }
      }
      ctx.globalCompositeOperation = 'source-over'; ctx.globalAlpha = 1;
      if (waits) for (const [w, spans] of mem.waits) for (const [a, b] of spans) if (t >= a && t < b + .06) this.ring(ctx, w, 1);
    }
    if (all > 0) for (let i = 0; i < this.cols * this.rows; i++) { const o = clamp(all * 1.35 - .35 * ((i * 7919) % 1024) / 1024 * 1.0); if (o > 0) this.ring(ctx, i, o * .9); }
    ctx.restore();
  }
}

// The house from close by, for drawings: each window's state is given. 0 blind, 1 dark, 2 waited for, 3 lit; `on` how far.
export function big(ctx, view, name, images, states) {
  const g = (k) => images[`${name}-${k}`], h = new House(view, name, images);
  ctx.drawImage(g('shut'), 0, 0);
  states.forEach(({ s, on = 1, ring = 0, blind = 0 }, i) => {
    const [x, y, cw, ch] = h.cell(i);
    if ((s === 0 || blind > 0) && images[`${name}-blind`]) { ctx.save(); ctx.globalAlpha = s === 0 ? 1 : blind; ctx.drawImage(g('blind'), x, y, cw, ch, x, y, cw, ch); ctx.restore(); }
    if (s === 3 && on > 0) {
      // its light on the wall too, but nothing of the lit windows at its four corners
      const c = i % view.cols, r = Math.floor(i / view.cols), m = Math.round(cw * .28), up = Math.round(ch * .13), dn = Math.round(ch * .08);
      ctx.save(); ctx.globalCompositeOperation = 'lighter'; ctx.globalAlpha = on;
      const sheet = g(`lit${(c + r) % 2}`), sx = Math.max(0, x - m), sy = Math.max(0, y - up), sw = Math.min(view.w - sx, cw + 2 * m), sh = Math.min(view.h - sy, ch + up + dn);
      ctx.drawImage(sheet, sx, sy, sw, sh, sx, sy, sw, sh); ctx.restore();
    }
    if (ring > 0) h.ring(ctx, i, ring);
  });
  return h;
}

// One window for a key, `size` high. state 0 bricked up, 1 dark, 2 waited for, 3 lit
export function keyWindow(ctx, views, images, state, x, y, size, alpha = 1) {
  const v = views.close, k = size / 86, cell = [v.x + v.cw * 2, v.base - v.ch * 2, v.cw, v.ch], sx = cell[0] + v.cw * .29, sw = v.cw * .42, sy = cell[1] + 2, sh = 86;
  ctx.save(); ctx.globalAlpha *= alpha;
  if (state === 0) { const f = views.floors, fw = f.cw * f.wide; ctx.drawImage(images['floors-blind'], f.x + f.cw * 5 + (f.cw - fw) / 2, f.base - f.ch * 2.89, fw, f.ch * .72, x, y, sw * k, size); ctx.restore(); return sw * k; }
  ctx.drawImage(images['close-shut'], sx, sy, sw, sh, x, y, sw * k, size);
  if (state === 3) { ctx.globalCompositeOperation = 'lighter'; ctx.drawImage(images['close-lit1'], sx, sy, sw, sh, x, y, sw * k, size); }
  ctx.restore();
  if (state === 2) waitedRing(ctx, x + sw * k * .05, y + size * .06, sw * k * .9, size * .84, alpha, size * .07);
  return sw * k;
}
