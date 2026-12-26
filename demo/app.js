// The replay: run.json (made from the public logs) drawn as two houses and two lanes. All of it is a function of `u`, 0 to 1:
// how much of the saved pages is here. Never of the clock: the clock of one wake on a shared runner says nothing about speed.
import { House, memory, LIGHT, C, clamp, out3 } from './house.js';
import { layers, nearWindow, WHEN, OLD, WIDE, NARROW } from './layers.js';

const $ = (s, at = document) => at.querySelector(s), $$ = (s, at = document) => [...at.querySelectorAll(s)], mix = (a, b, p) => a + (b - a) * p;
const get = async (p) => { const r = await fetch(p); if (!r.ok) throw new Error(`${p}: ${r.status}`); return r.json(); }, num = (n) => Math.round(n).toLocaleString('en-US'), NB = '\u00a0';
const picture = (name) => new Promise((ok, no) => { const i = new Image(); i.onload = () => ok(i); i.onerror = no; i.src = `house/${name}.webp`; });
const names = ['shut', 'open', 'blind', 'lit', 'wet'], plates = ['shut', 'blind', 'lit0', 'lit1'];
const loaded = await Promise.all([get('run.json'), get('house/view.json'), ...names.map(picture), ...plates.map((p) => picture(`layers-${p}`)), ...['800 20px "Alumni Sans"', '600 20px "Hanken Grotesk"', '500 20px "Red Hat Mono"'].map((f) => document.fonts.load(f))])
  .catch((e) => { document.body.classList.add('failed'); throw e; });
const [run, view, ...pictures] = loaded, house = new House(view, 'half', Object.fromEntries(names.map((n, i) => [`half-${n}`, pictures[i]]))), drawn = Object.fromEntries(plates.map((n, i) => [`layers-${n}`, pictures[names.length + i]]));
const calm = matchMedia('(prefers-reduced-motion: reduce)'), small = matchMedia('(max-width: 640px)');
const TOP = 150, LOW = 1040;                           // the part of the house's picture that is shown
const digits = (el, str) => { if (el.dataset.is !== str) { el.dataset.is = str; el.innerHTML = str.replace(/\d/g, '<i>$&</i>'); } };      // each digit in a place of its own width
const percent = (share) => Math.min(100, Math.ceil(share * 100 - 1e-9)), pc = (share) => `${percent(share)}${NB}%`;      // rounded up: never too little

// ------------------------------------------------------------------ the recordings
const { ours, stock } = run.shown, kills = run.kills, K = kills[0].kill_t, declared = ours.declared_pages, RUN = run.url.split('/').pop();
const mem = { ours: memory(ours), stock: memory(stock), kills: kills.map((k) => memory({ ...k, waited: [] })) };      // a kill's log counts pages and names none: its windows are lit from the bottom up, and who waits is said in words
// Between two looks of the log the pages came one after the other: which moment belongs to a share, and the other way round.
function when(m, share) { const c = m.curve; let i = 1; while (i < c.length - 1 && c[i][1] / m.total < share) i++; const [t0, h0] = c[i - 1], [t1, h1] = c[i]; return h1 > h0 ? mix(t0, t1, clamp((share * m.total - h0) / (h1 - h0))) : t1; }
function shareAt(m, t) { const c = m.curve; let i = 1; while (i < c.length - 1 && c[i][0] < t) i++; const [t0, h0] = c[i - 1], [t1, h1] = c[i]; return clamp(mix(h0, h1, clamp((t - t0) / (t1 - t0))) / m.total); }
const HOLD = 3.2;                                      // seconds that the way stands still at the late page, for reading
const early = mem.ours.share(ours.first_s);            // how much was here when Early Riser's machine answered
// The moment of each log that belongs to a share. At the answer it is the moment of the answer, which comes after the last look before it.
const clock = (i, u) => { const m = i ? mem.ours : mem.stock; if (u <= 0) return -1; const t = when(m, u); return u >= 1 ? t + 1 : i && u >= early - 1e-9 ? Math.max(t, ours.first_s) : t; };
// The late page that is pointed at: it lies far from what was coming in at that moment.
const seenAt = (wake, page) => { let had = 0; for (const s of wake.steps) { if (s.add.some(([f, c]) => page >= f && page < f + c)) return [had / declared, s.here / declared]; had = s.here; } return null; };
const jumper = ours.waited.map(([p, a, b]) => ({ p, a, b, u: shareAt(mem.ours, a) + 1e-5, late: seenAt(stock, p) })).filter((w) => w.late).sort((x, y) => x.a - y.a)[0];
const before = ours.waited.filter(([, , b]) => b <= ours.first_s).length;

// The kills. The way through them: the server is gone (nothing comes), then another one brings the rest, by the share that is here.
const A = .32, GAP = kills.map((k) => { let best = [0, 0], last = 0; for (const { t } of k.steps) if (t > K) { if (t - K - last > best[1] - best[0]) best = [last, t - K]; last = t - K; } return best; });      // the longest time without a new page
const at = kills.map((k) => k.at_kill.arrived / k.at_kill.declared), landed = kills.map((k, i) => mem.kills[i].share(K + GAP[i][0] + .01));
const share2 = (i, u) => (u <= 0 ? at[i] : u < A ? landed[i] : mix(landed[i], 1, (u - A) / (1 - A))), log2 = (i, u) => (u <= 0 ? K - .001 : u < A ? K + mix(.06, GAP[i][1] - .01, u / A) : u >= 1 ? 1e9 : Math.max(K + GAP[i][1] - .01, when(mem.kills[i], share2(i, u))));
const count = (i, u) => mem.kills[i].arrived(log2(i, u));      // as the log has it
const waiting = (i, u) => { if (u <= 0) return kills[i].at_kill.waiting; const t = log2(i, u); return kills[i].waited.filter(([, a, b]) => t >= a && t < b).length; }, waits = (n) => (n === 1 ? '1 processor waits' : n ? `${n} wait at once` : 'nobody waits');      // more than one: not all of them need be processors
const u2 = (i, t) => (t <= K ? 0 : t < K + GAP[i][1] ? (t - K) / GAP[i][1] * A : A + (1 - A) * clamp((shareAt(mem.kills[i], t) - landed[i]) / (1 - landed[i])));

const REPO = 'https://github.com/edycutjong/earlyriser/', file = (p, name) => `<a href="${REPO}blob/main/${p}">${name}</a>`;
const VIEWS = {
  wake: {
    begin: 'Wake both machines', next: ['kill', 'Now kill the storage server'], names: ['virtax', 'Early Riser'], doors: [1, early],
    order: 'The order, not the speed.', note: 'Each window is 3 MiB of the machine’s memory, and lights up as its pages arrive.', reads: 'Drag it. Across: the share of the saved pages that is here. Up: the page number. A red tick: somebody waits for that page.',
    source: `One recorded wake each, ${`<a href="${run.url}">run ${RUN}</a>`}. Logs: ${file('results/live/watched/stock.jsonl', 'virtax')}, ${file('results/live/watched/ours.jsonl', 'Early Riser')}, ${file('results/live/watched/ours-waited.log', 'the waits')}.`,
    way: [[0, 0], [.5, 0], [1.5, jumper.u], [1.5 + HOLD, jumper.u], [8, early], [10, early], [15.8, 1, 1.35], [17, 1]],
    moments: [
      { u: 0, short: 'Asleep', what: 'Both are asked to wake', why: 'It is the same machine, from the same saved state. All its memory is on the disk.' },
      { u: jumper.u, short: 'A page is late', what: 'A page is late, and jumps the queue', why: `Early Riser’s machine runs already, and one processor needs page ${num(jumper.p)}. Only that processor waits, and the page is brought next. To the module the page is late, not absent, so no older layer’s copy is read. In virtax’s wake it was here by ${pc(jumper.late[1])}.` },
      { u: early, short: 'Early Riser answers', what: 'Early Riser’s machine has answered', why: 'Its door is open with about a quarter of its memory here. The rest comes in behind the answer. virtax’s machine doesn’t run yet: it waits for all of it.' },
      { u: 1, short: 'virtax answers', what: 'virtax’s machine has answered', why: 'virtax lets a machine run when all of its memory is here. That is safe and simple. Early Riser changes it only when you switch it on. Now both hold the same pages.' },
    ],
    facts: (u) => {
      const t = clock(1, u), n = ours.waited.filter(([, a]) => a <= t).length, now = u < 1 ? ours.waited.filter(([, a, b]) => t >= a && t < b) : [];
      return [['Here', u >= 1 ? `all ${num(declared)} pages` : `${num(u * declared)} of ${num(declared)} pages`], ['Waited for', !n ? 'nothing yet' : `${now.some(([p]) => p === jumper.p) ? `page ${num(jumper.p)} now. ` : now.length ? `${now.length} now. ` : ''}${n} ${n === 1 ? 'page' : 'pages'} so far, all by Early Riser’s machine`], ['Answered', u >= 1 ? 'both' : u >= early - 1e-9 ? 'Early Riser, not yet virtax' : 'nobody yet']];
    },
  },
  kill: {
    begin: 'Kill the storage server', next: ['late', 'What if late meant empty?'], names: ['First kill', 'Second kill'], doors: [-1, -1],
    order: 'The order, not the speed.', note: 'a count, not which pages', reads: 'Drag it. Up: how many of the saved pages are here. The red line below: somebody waits. This log counts pages and doesn’t name them, so the windows are lit from the bottom up.',
    source: `One machine, two recorded kills, both in <a href="${run.url}">run ${RUN}</a>. Logs: ${file('results/live/killed/1.log', 'the first')}, ${file('results/live/killed/2.log', 'the second')}, ${file('results/live/killed/runs.tsv', 'the pages compared')}.`,
    way: [[0, 0], [.12, 0], [.3, .02], [3.3, A], [3.7, A], [9.6, 1, 1.15], [10.9, 1]],
    moments: [
      { u: 0, short: 'Pages are coming', what: 'Memory is still coming in', why: 'One machine, woken twice by Early Riser. Both times it runs already, and a processor waits for a page that is not here. The storage server is the program that brings the pages.' },
      { u: .02, short: 'Killed', what: 'The storage server is killed', why: `It gets SIGKILL. What has come stays: ${num(landed[0] * declared)} pages in the first wake, ${num(landed[1] * declared)} in the second. Whoever waits keeps waiting, and is never handed zeros or an older page. If no storage server came back, it would get an error after about a minute.` },
      { u: A, short: 'A new one goes on', what: 'A new storage server goes on', why: 'It asks the module what is missing and who waits, and brings only that.' },
      { u: 1, short: '0 wrong pages', what: 'All here, and none is wrong', why: 'The machine went on both times. Its 524,288 test pages were compared after each.' },
    ],
    facts: (u) => [['Here', u >= 1 ? `all ${num(declared)} pages, both times` : `${num(count(0, u))} and ${num(count(1, u))} of ${num(declared)} pages`], ['Storage server', u <= 0 ? 'brings pages' : u < A ? 'killed. Nothing comes' : 'a new one brings the rest'], ['Wrong pages', u >= 1 ? '0 and 0' : 'compared at the end']],
  },
  late: {
    begin: 'Read the late page', next: null, names: ['If late meant empty', 'Early Riser'], doors: [-1, -1],
    order: 'A drawing, not a recording.', reads: 'Drag it. One read of one page through three layers of memory, on both sides.',
    source: `The mistake was made on purpose, in ${file('checker/planted/1-late-is-not-here.patch', 'this patch')}. What the checker said: ${file('results/module/arm64/planted.tsv', 'arm64')}, ${file('results/module/x86-64/planted.tsv', 'x86-64')}. No virtax machine ran in these tests.`,
    way: [[0, 0], [.2, .02], [7.2, 1], [8, 1]],
    moments: [
      { u: 0, short: 'A page is asked for', what: 'A processor reads one page', why: 'A machine’s memory lies in layers. The newest has only what changed since the last sleep, and a page is looked for from there down.' },
      { u: WHEN.late, short: 'It is late', what: 'The layer below has it, but late', why: 'The newest layer doesn’t have the page. The one below does, and it is still on the disk. Further down lies an old copy.' },
      { u: .72, short: 'Two ways to go on', what: 'Late is not empty', why: 'Early Riser ends the search here, and the processor waits. If late meant empty, the search would go on and find the old copy.' },
      { u: 1, short: 'What is read', what: 'One is right, one is wrong', why: 'We made this mistake on purpose, one change in the module. The checker got wrong bytes after 38 ms on arm64 and after 55 ms on x86-64. It found all six mistakes made like this.' },
    ],
    facts: () => [],
  },
};

// The rings: one outlined window for each time a processor waited.
const ring = '<svg viewBox="0 0 14 18" aria-hidden="true"><path d="M4.5 1.5h-3v15h11v-15h-3v3h-5z"/></svg>', none = '<svg class="no" viewBox="0 0 14 18" aria-hidden="true"><path d="M5 8h4v2H5z"/></svg>';
$$('#waits .side').forEach((el, i) => { const list = i ? run.record.with : run.record.without; $('p', el).outerHTML = `<ol>${list.map((n, j) => `<li><span class="hush">Wake ${j + 1}: </span><b>${n}</b><span class="rings">${ring.repeat(n)}${none.repeat(Math.max(...run.record.without) - n)}</span></li>`).join('')}</ol>`; });
if (run.source !== 'real') $('.sample').hidden = false;

// ------------------------------------------------------------------ what is shown
const s = { view: 'wake', u: 0, t: 0, playing: false, begun: false, chosen: null, side: 1, ended: false };      // t: seconds of this page's own playing
const figures = [$('#left'), $('#right')], chart = $('#chart'), scrub = $('#scrub'), V = () => VIEWS[s.view];
let strip = null, last = null, asked = 0, told = '';

const place = (t) => { const w = V().way; for (let i = 1; i < w.length; i++) if (t < w[i][0]) return mix(w[i - 1][1], w[i][1], ((t - w[i - 1][0]) / (w[i][0] - w[i - 1][0])) ** (w[i][2] ?? 1)); return 1; };
const timeOf = (u) => { const w = V().way; let a = 0, b = w.at(-1)[0]; if (u <= 0) return 0; for (let i = 0; i < 40; i++) { const m = (a + b) / 2; if (place(m) < u - 1e-9) a = m; else b = m; } return b; };
const since = (u) => (u < 0 ? 99 : !s.playing || calm.matches ? (s.u >= u - 1e-9 ? 99 : -1) : s.t - timeOf(u));      // how long ago the way passed u, while it plays

function size(canvas, w, h) { const r = Math.min(3, devicePixelRatio || 1), W = Math.round(w * r), H = Math.round(h * r); if (canvas.width !== W || canvas.height !== H) { canvas.width = W; canvas.height = H; } return r; }
function glow(ctx, t) {                                // the light that falls out of the door as it opens
  if (t <= 0 || t > 1.2) return; const [dx, dy, dw, dh] = view.door, x = dx + dw / 2, y = dy + dh * .55, a = .66 * Math.exp(-t * 3.8) * clamp(t / .05), r = 700 * out3(t / .5) + 40, g = ctx.createRadialGradient(x, y, 0, x, y, r);
  g.addColorStop(0, `rgba(255,222,150,${a})`); g.addColorStop(.35, `rgba(255,196,105,${a * .42})`); g.addColorStop(1, 'rgba(255,190,90,0)'); ctx.save(); ctx.globalCompositeOperation = 'lighter'; ctx.fillStyle = g; ctx.fillRect(x - r, y - r, 2 * r, 2 * r); ctx.restore();
}
function front(canvas, i) {
  const box = canvas.getBoundingClientRect(); if (!box.width) return; size(canvas, box.width, box.height); const ctx = canvas.getContext('2d', { alpha: false }); ctx.imageSmoothingQuality = 'high';
  if (s.view === 'late') { const [x, y, w] = small.matches ? NARROW : WIDE, k = canvas.width / w; ctx.setTransform(k, 0, 0, k, -x * k, -y * k); layers(ctx, drawn, s.u, { empty: i === 0, narrow: small.matches }); return; }
  const k = canvas.width / view.w, still = calm.matches || !s.playing, wake = s.view === 'wake', m = wake ? [mem.stock, mem.ours][i] : mem.kills[i], t = wake ? clock(i, s.u) : log2(i, s.u), opened = since(V().doors[i]);
  ctx.setTransform(k, 0, 0, k, 0, -TOP * k); house.draw(ctx, m, t, { door: out3(clamp(opened / .28)), fade: still ? 1e-3 : LIGHT, waits: wake });
  if (wake) { glow(ctx, opened); const p = late(); if (p > 0) callout(ctx, i ? 'one processor waits' : `comes by ${pc(jumper.late[1])}`, p, i === 1); }
  if (s.chosen !== null) { const [x, y, w, h] = house.cell(s.chosen); ctx.strokeStyle = C.ink; ctx.lineWidth = Math.max(2, 1.5 / k); ctx.strokeRect(x - 1, y - 2, w + 1, h + 2); }
}
// Which window the late page is in, in both houses.
const windowOf = (p) => Math.min(1023, Math.floor(((p + 1) * 1024 - 1) / ours.pages));
// 0..1: how far the late page is pointed at. While it plays, for as long as the way stands still there.
function late() { if (s.chosen !== null || !s.begun || Math.abs(s.u - jumper.u) > .002) return 0; if (!s.playing || calm.matches) return 1; const t = since(jumper.u); return Math.min(out3(t / .3), clamp((HOLD - t) / .2)); }
function callout(ctx, words, p, waits) {
  const [x, y, w] = house.cell(windowOf(jumper.p)), dpr = Math.min(3, devicePixelRatio || 1), css = view.w / ctx.canvas.width * dpr, narrow = small.matches, px = narrow ? 13 * css : Math.max(36, 16 * css), lines = [`page ${num(jumper.p)}`, words], cx = x + w / 2, cy = y + view.ch / 2;
  ctx.font = `700 ${px}px "Hanken Grotesk"`; const pane = narrow ? 0 : px * 2.5, tall = narrow ? px * 2.95 : px * 4.9, wide = Math.max(...lines.map((l) => ctx.measureText(l).width)) + px * 1.3 + (narrow ? 0 : pane + px * .7), left = clamp(cx - wide / 2, view.x0, view.x1 - wide), top = y + view.ch + 34 + 16 * (1 - p);
  ctx.save(); ctx.globalAlpha = p; const dark = ctx.createRadialGradient(cx, cy, view.ch * 1.1, cx, cy, view.ch * 9); dark.addColorStop(0, 'rgba(12,18,32,0)'); dark.addColorStop(1, 'rgba(12,18,32,.5)'); ctx.fillStyle = dark; ctx.fillRect(0, 0, view.w, view.h);      // everything else steps back
  ctx.fillStyle = C.ink; ctx.beginPath(); ctx.roundRect(left, top, wide, tall, 7); ctx.fill(); ctx.fillRect(cx - 2, top - 30, 4, 30);
  if (pane) { ctx.save(); ctx.beginPath(); ctx.roundRect(left + px * .4, top + px * .4, pane, tall - px * .8, 4); ctx.clip(); const k = (tall - px * .8) / 172, at = left + px * .4 + pane / 2; ctx.translate(at, top + px * .4); ctx.scale(k, k); nearWindow(ctx, drawn, waits); ctx.restore(); }      // the same window from close by
  ctx.fillStyle = C.night; ctx.textAlign = 'left'; ctx.textBaseline = 'alphabetic'; lines.forEach((l, i) => ctx.fillText(l, left + px * .65 + (pane ? pane + px * .35 : 0), top + tall / 2 + px * (i * 1.2 - .25))); ctx.restore();
}

// ------------------------------------------------------------------ the two lanes. Drawn twice, faint and full: what has happened is cut out of the full one
const EDGE = 16, X = (u) => EDGE + u * (chart.clientWidth - 2 * EDGE);
function wakeLane(ctx, i, y0, tall, on) {                // the pages of one wake: across, between which two looks they came; up, their number
  const wake = i ? ours : stock, Y = (p) => y0 + tall - 3 - p / ours.pages * (tall - 6); ctx.globalAlpha = on ? 1 : .3; ctx.fillStyle = C.after; let had = 0;
  for (const step of wake.steps) { const a = X(had / declared), b = X(step.here / declared); for (const [f, c] of step.add) { const top = Y(f + c), bottom = Y(f), thick = Math.max(2, bottom - top); ctx.fillRect(a, (top + bottom - thick) / 2, Math.max(1, b - a), thick); } had = step.here; }
  ctx.fillStyle = C.waited; const high = tall > 50 ? 9 : 7; for (const [p, a] of wake.waited) ctx.fillRect(X(shareAt(mem.ours, a)) - .5, clamp(Y(p) - high / 2, y0 + 1, y0 + tall - high - 1), 1, high); ctx.globalAlpha = 1;      // a thin tick for each page that was waited for
}
function lanes() {
  const w = chart.clientWidth; strip = null; if (!w) return; const tall = small.matches ? 44 : 54, gap = 6, h = 2 * tall + gap + 26, r = (chart.style.height = `${h}px`, size(chart, w, h)), name = (ctx, i, right) => { ctx.font = `800 ${small.matches ? 18 : 22}px "Alumni Sans"`; ctx.textBaseline = 'alphabetic'; ctx.textAlign = right ? 'right' : 'left'; };
  const paper = (on) => {
    const c = document.createElement('canvas'); c.width = chart.width; c.height = chart.height; const ctx = c.getContext('2d'); ctx.scale(r, r);
    [0, 1].forEach((i) => {
      const y0 = i * (tall + gap); ctx.fillStyle = on ? '#1B2947' : '#131D32'; ctx.beginPath(); ctx.roundRect(0, y0, w, tall, 5); ctx.fill();
      if (s.view === 'wake') {
        wakeLane(ctx, i, y0, tall, on); const door = V().doors[i], x = X(door), words = `answers at ${percent(door)} %`;
        ctx.fillStyle = on ? C.ink : C.muted; ctx.fillRect(x - 1.5, y0, 3, tall); name(ctx, i); ctx.textAlign = 'left'; const from = X(early) + 12;      // right of the 25 % in both, where no moment's line crosses it
      ctx.fillText(V().names[i], from, y0 + 24); const wide = ctx.measureText(`${V().names[i]} `).width; ctx.font = `600 ${small.matches ? 13 : 15}px "Hanken Grotesk"`; if (!small.matches) ctx.fillText(words, from + wide + 4, y0 + 24);
      } else if (s.view === 'kill') {
        const Y = (q) => y0 + tall - 9 - q * (tall - 14); ctx.globalAlpha = on ? .62 : .2; ctx.fillStyle = C.after; ctx.beginPath(); ctx.moveTo(0, Y(0)); ctx.lineTo(0, Y(at[i])); ctx.lineTo(X(0), Y(at[i])); ctx.lineTo(X(.02), Y(landed[i])); ctx.lineTo(X(A), Y(landed[i])); ctx.lineTo(X(1), Y(1)); ctx.lineTo(w, Y(1)); ctx.lineTo(w, Y(0)); ctx.fill();
        ctx.save(); ctx.beginPath(); ctx.rect(X(0), y0, X(A) - X(0), tall - 9); ctx.clip(); ctx.globalAlpha = on ? .5 : .2; ctx.strokeStyle = C.waited; ctx.lineWidth = 1.5; for (let x = X(0) - tall; x < X(A); x += 11) { ctx.beginPath(); ctx.moveTo(x, y0 + tall); ctx.lineTo(x + tall, y0); ctx.stroke(); } ctx.restore();      // nobody brings anything
        ctx.globalAlpha = on ? 1 : .35; ctx.fillStyle = C.waited; for (const [, a, b] of kills[i].waited) if (b > K) ctx.fillRect(X(u2(i, a)), y0 + tall - 5, Math.max(1.5, X(u2(i, b)) - X(u2(i, a))), 3.5); ctx.globalAlpha = 1; ctx.fillStyle = on ? C.ink : C.muted; name(ctx, i); ctx.fillText(V().names[i], X(A) + 12, y0 + 22);
      } else {
        const parts = i ? [[0, WHEN.none, 'looks', C.ink], [WHEN.none, WHEN.late, 'looks below', C.ink], [WHEN.late, .88, 'late: waits', C.waited], [.88, 1, 'right', C.after]] : [[0, WHEN.none, 'looks', C.ink], [WHEN.none, WHEN.late, 'looks below', C.ink], [WHEN.late, .58, 'late', C.waited], [.58, .76, 'goes on', OLD], [.76, 1, 'reads the old copy', OLD]];
        parts.forEach(([a, b, words, color], j) => { ctx.globalAlpha = on ? 1 : .34; ctx.fillStyle = color; ctx.fillRect(j ? X(a) + 1 : X(a), y0 + tall - 14, X(b) - X(a) - 2, 8); ctx.font = `600 ${small.matches ? 13 : 15}px "Hanken Grotesk"`; ctx.textBaseline = 'alphabetic'; ctx.textAlign = 'left'; const room = X(b) - X(a) - 6, fits = ctx.measureText(words).width <= room; ctx.globalAlpha = on ? 1 : .6; if (fits) ctx.fillText(words, X(a) + 2, y0 + tall - 21); }); ctx.globalAlpha = 1;
      }
    });
    ctx.font = '600 13px "Hanken Grotesk"'; ctx.fillStyle = C.muted; ctx.textBaseline = 'alphabetic'; const marks = s.view === 'wake' ? [[0, '0 %'], [.25, '25 %'], [.5, '50 %'], [.75, '75 %'], [1, '100 %']] : s.view === 'kill' ? [[0, 'killed'], [A, 'a new one goes on'], [1, 'all here']] : [[0, 'asked'], [1, 'read']];
    for (const [u, words] of marks) { ctx.textAlign = u === 0 ? 'left' : u === 1 ? 'right' : 'center'; ctx.fillText(words, u === 0 ? 0 : u === 1 ? w : X(u), h - 4); } return c;
  };
  strip = { off: paper(false), on: paper(true), h, r, tall, gap };
}
function drawLanes() {
  if (!strip) lanes(); if (!strip) return; const ctx = chart.getContext('2d', { alpha: false }), { r, tall, gap } = strip, x = X(s.u) * r, W = chart.width, H = chart.height, low = (2 * tall + gap) * r, y = (tall + gap / 2) * r;
  ctx.setTransform(1, 0, 0, 1, 0, 0); ctx.fillStyle = C.night; ctx.fillRect(0, 0, W, H); ctx.drawImage(strip.off, 0, 0); if (s.begun && x > 0) ctx.drawImage(strip.on, 0, 0, x, H, 0, 0, x, H);
  if (s.chosen !== null && s.view === 'wake') { ctx.fillStyle = 'rgba(244,235,218,.6)'; [0, 1].forEach((i) => ctx.fillRect(0, (i * (tall + gap) + tall - 3 - (s.chosen + .5) / 1024 * (tall - 6)) * r, W, r)); }
  ctx.fillStyle = C.ink; ctx.fillRect(x - 1.5 * r, 0, 3 * r, low); ctx.shadowColor = 'rgba(0,0,0,.6)'; ctx.shadowBlur = 8 * r; ctx.beginPath(); ctx.arc(x, y, 14 * r, 0, 7); ctx.fill(); ctx.shadowColor = 'transparent';      // the handle
  ctx.strokeStyle = C.night; ctx.lineWidth = 2.4 * r; ctx.lineJoin = 'round'; for (const d of [-1, 1]) { ctx.beginPath(); ctx.moveTo(x + d * 4 * r, y - 4.5 * r); ctx.lineTo(x + d * 8.5 * r, y); ctx.lineTo(x + d * 4 * r, y + 4.5 * r); ctx.stroke(); }
}
// ------------------------------------------------------------------ the words
const moment = () => { let i = 0; V().moments.forEach((m, j) => { if (s.u >= m.u - 1e-9) i = j; }); return i; };
// What stands beside each door: [text, how it looks]
function says(i) {
  const u = s.u; if (s.view === 'wake') { const door = V().doors[i]; return u >= door - 1e-9 ? [`answered at ${percent(door)} %`, 'on'] : [!s.begun || u <= 0 ? 'asleep' : 'no answer yet', '']; }
  if (s.view === 'kill') return u >= 1 ? ['0 wrong pages', 'on'] : u <= 0 ? ['memory is coming', ''] : u < A ? ['keeps what has come', ''] : ['the rest is coming', ''];
  return u >= WHEN.end ? (i ? ['the right page', 'on'] : ['an old page is read', 'old']) : u < WHEN.late ? [s.begun && u > 0 ? 'looks for it' : 'asks for a page', ''] : i ? [u < .5 ? 'the page is late' : 'waits for it', ''] : [u < WHEN.part ? 'the page is late' : 'goes on looking', ''];
}
function sign() {                                      // the plate between the two names
  const el = $('#sign'), key = s.view === 'kill' ? (s.u <= 0 ? 'on' : s.u < A ? 'off' : 'new') : s.view;
  if (el.dataset.key !== key) { el.dataset.key = key; el.innerHTML = s.view === 'wake' ? '<b></b><span>of the saved pages<br>are here, in both</span>' : s.view === 'kill' ? `<b class="word">Storage server</b><span>${{ on: 'brings pages', off: 'killed', new: 'a new one' }[key]}</span>` : '<b class="word">A drawing</b><span>not a recording</span>'; delete el.dataset.is; }
  if (s.view === 'wake') digits($('b', el), `${percent(s.u)} %`);
}
function words() {
  const i = moment(), m = V().moments[i], facts = V().facts(s.u);
  if (told !== s.view + i) { told = s.view + i; $('#what').textContent = m.what; $('#why').textContent = m.why; $$('#moments button').forEach((b, j) => (j === i ? b.setAttribute('aria-current', 'step') : b.removeAttribute('aria-current'))); }
  if ($('#facts').dataset.of !== s.view) { $('#facts').dataset.of = s.view; $('#facts').innerHTML = facts.map(([a]) => `<dt>${a}</dt><dd></dd>`).join(''); } $$('#facts dd').forEach((d, j) => { if (d.textContent !== facts[j][1]) d.textContent = facts[j][1]; });
  figures.forEach((f, j) => {
    const [text, look] = says(j), plate = $('.plate', f); if (plate.textContent !== text) plate.textContent = text; plate.classList.toggle('on', look === 'on'); plate.classList.toggle('old', look === 'old');
    digits($('.share', f), s.view === 'kill' ? `${percent(count(j, s.u) / declared)} %` : '');
    $('canvas', f).setAttribute('aria-label', s.view === 'late' ? `${V().names[j]}, a drawing: ${text}` : `${V().names[j]}: ${percent(s.view === 'wake' ? s.u : count(j, s.u) / declared)} percent of the saved pages here, ${text}${s.view === 'kill' ? `, ${waits(waiting(j, s.u))}` : ''}`);
    const who = s.view === 'kill' ? waits(waiting(j, s.u)) : '', el = $(`#wait${j}`); if (el.textContent !== who) el.textContent = who; el.classList.toggle('some', who !== '' && who !== 'nobody waits');
  });
  sign(); scrub.value = s.u; scrub.setAttribute('aria-valuetext', `${s.view === 'wake' ? `${percent(s.u)} percent of the saved pages are here. ` : ''}${m.what}`);
  document.body.classList.toggle('ended', Boolean(V().next) && s.begun && !s.playing && s.u >= 1); document.body.classList.toggle('playing', s.playing); document.body.classList.toggle('begun', s.begun);
}

// One window is 768 pages: between which shares each was seen to come. -1: nothing was saved there.
const known = {};
function pagesOf(w, who) {
  const id = who + w; if (known[id]) return known[id]; const wake = run.shown[who], from = Math.floor(w * wake.pages / 1024), n = Math.floor((w + 1) * wake.pages / 1024) - from, a = new Float64Array(n).fill(-1), b = new Float64Array(n).fill(-1);
  const each = (runs, put) => { for (const [f, c] of runs) for (let p = Math.max(f, from); p < Math.min(f + c, from + n); p++) put(p - from); };
  each(wake.declared, (p) => { a[p] = b[p] = Infinity; }); let had = 0; for (const { here, add } of wake.steps) { each(add, (p) => { a[p] = had / declared; b[p] = here / declared; }); had = here; } return (known[id] = { from, n, a, b });
}
function detail() {
  const box = $('#window'), w = s.chosen, open = w !== null && s.view === 'wake'; box.hidden = !open; document.body.classList.toggle('picked', open); if (!open) return;
  const mine = pagesOf(w, 'ours'), theirs = pagesOf(w, 'stock'), { from, n } = mine, saved = mine.b.filter((x) => x >= 0).length, here = (g) => g.b.filter((x) => x >= 0 && x <= s.u + 1e-9).length;
  const reads = ({ a, b }) => { const lo = percent(Math.min(...a.filter((x) => x >= 0))), hi = percent(Math.max(...b)); return lo === hi ? `came at ${hi}${NB}%` : `came between ${lo} and ${hi}${NB}%`; }, waits = ours.waited.filter(([p]) => p >= from && p < from + n);
  $('#wpages').textContent = `Pages ${num(from)} to ${num(from + n - 1)}`;
  const rows = saved ? [['Saved', saved === n ? `all ${num(n)}` : `${num(saved)} of ${num(n)}`], ['virtax', reads(theirs)], ['Early Riser', reads(mine)], ...waits.slice(0, 2).map(([p, a]) => ['Waited for', `page ${num(p)}, at ${pc(shareAt(mem.ours, a))}`]), ...(waits.length > 2 ? [['', `and ${waits.length - 2} more`]] : [])] : [['Saved', 'nothing, so nothing has to come']];
  $('#wfacts').innerHTML = rows.map(([a, b]) => `<dt>${a}</dt><dd>${b}</dd>`).join('');
  const c = $('canvas', box), W = c.clientWidth, space = 14, k = Math.floor((W - space) / 64 * 4) / 4, r = (c.style.height = `${k * 24 + 22}px`, size(c, W, k * 24 + 22)), ctx = c.getContext('2d', { alpha: false }), t = clock(1, s.u);
  ctx.setTransform(r, 0, 0, r, 0, 0); ctx.fillStyle = C.night; ctx.fillRect(0, 0, W, 999); ctx.textBaseline = 'alphabetic';
  [['virtax', theirs], ['Early Riser', mine]].forEach(([name, g], i) => {
    const x0 = i * (32 * k + space); ctx.font = '600 13px "Hanken Grotesk"'; ctx.textAlign = 'left'; ctx.fillStyle = C.muted; ctx.fillText(name, x0, 13); ctx.textAlign = 'right'; ctx.fillStyle = C.ink; ctx.fillText(`${num(here(g))} here`, x0 + 32 * k, 13);
    g.b.forEach((x, p) => { ctx.fillStyle = x < 0 ? '#182338' : x <= s.u + 1e-9 ? C.after : C.before; ctx.fillRect(x0 + (p % 32) * k, 22 + (23 - Math.floor(p / 32)) * k, k - 1, k - 1); });
    if (i && s.u > 0) for (const [p, a, b] of waits) if (t >= a && t < b) { const q = p - from; ctx.strokeStyle = C.waited; ctx.lineWidth = 2; ctx.strokeRect(x0 + (q % 32) * k - 1, 21 + (23 - Math.floor(q / 32)) * k, k + 1, k + 1); }
  });
}

// ------------------------------------------------------------------ moving
function draw() { asked = 0; words(); figures.forEach((f, i) => front($('canvas', f), i)); drawLanes(); detail(); }
const ask = () => { if (!asked) asked = requestAnimationFrame(tick); };
function tick(now) {
  if (s.playing) {
    if (last !== null) s.t += Math.min(.1, (now - last) / 1000); last = now; s.u = place(s.t);
    if (calm.matches) s.u = V().moments.findLast((m) => m.u <= s.u + 1e-9)?.u ?? 0;      // less motion: from moment to moment
    if (s.t >= V().way.at(-1)[0]) { s.u = 1; stop(); }
  }
  draw(); if (s.playing) ask();
}
const say = () => { const m = V().moments[moment()]; $('#live').textContent = `${m.what}. ${m.why}`; };
function button() { const b = $('#play'), now = s.playing ? 'Pause' : s.u >= 1 ? 'Play again' : 'Play'; b.setAttribute('aria-label', now); $('#play2').textContent = now; }
function stop() { s.playing = false; last = null; button(); say(); mark(); ask(); }
function play() { if (s.passing) choose(null);      // a window the mouse only lay on does not hide what the wake shows; one that was clicked stays
  s.t = s.u >= 1 ? 0 : timeOf(s.u); if (s.u >= 1) s.u = 0; s.playing = true; s.begun = true; last = null; button(); address(); ask(); }
function go(u, quiet) { s.playing = false; last = null; s.begun = true; s.u = clamp(u); button(); if (!quiet) { say(); mark(); } ask(); }
const address = () => history.replaceState(null, '', `#${s.view}`), mark = () => history.replaceState(null, '', `#${s.view}=${+(s.u * 100).toFixed(2)}`);      // a link to this moment
function toggle() { if (s.playing) stop(); else play(); }
function choose(w, side, passing = false) { s.chosen = w; s.passing = passing; if (side !== undefined) s.side = side; ask(); }
function show(name, u = null) {
  s.playing = false; last = null; s.view = name; s.chosen = null; s.held = false; s.begun = u !== null; s.u = u ?? 0; told = ''; document.body.dataset.view = name; const v = V();
  figures.forEach((f, i) => { $('figcaption b', f).textContent = v.names[i]; $('canvas', f).tabIndex = name === 'wake' ? 0 : -1; }); $('#begin span').textContent = v.begin; if (v.next) $('#next span').textContent = v.next[1];
  $$('.which button').forEach((b) => b.setAttribute('aria-pressed', b.dataset.view === name)); $('#order').textContent = v.order; $('#reads').textContent = v.reads; $('#note').textContent = v.note ?? ''; $('#source').innerHTML = v.source; $('#diff').hidden = name !== 'late'; $('.k-blind span').textContent = name === 'late' ? 'not in this layer' : 'nothing saved';
  scrub.setAttribute('aria-label', name === 'wake' ? 'Share of the saved pages that is here' : name === 'kill' ? 'Before the kill, to all pages here' : 'From the question to what is read');
  $('#moments').innerHTML = v.moments.map((m, i) => `<li><button type="button" data-i="${i}"><span>${m.short}</span>${name === 'wake' ? ` <small>${pc(m.u)}</small>` : ''}</button></li>`).join(''); lanes(); button(); ask();
}

// ------------------------------------------------------------------ hands and keys
$('#play').onclick = $('#play2').onclick = toggle; $('#begin').onclick = () => { s.u = 0; play(); $('#play').focus({ preventScroll: true }); };
$('#next').onclick = () => { if (!document.body.classList.contains('ended')) return; show(V().next[0]); play(); $('#play').focus({ preventScroll: true }); $('.houses').scrollIntoView({ block: 'nearest', behavior: calm.matches ? 'auto' : 'smooth' }); };
$$('.which button').forEach((b) => (b.onclick = () => { if (b.dataset.view !== s.view) { show(b.dataset.view); address(); } }));
$('#moments').onclick = (e) => { const b = e.target.closest('button'); if (b) { s.held = false; choose(null); go(V().moments[+b.dataset.i].u); const h = $('.houses'); if (h.getBoundingClientRect().top < 0) h.scrollIntoView({ block: 'start', behavior: calm.matches ? 'auto' : 'smooth' }); } };      // what changes is brought into sight
scrub.oninput = () => go(+scrub.value, true); scrub.onchange = () => { say(); mark(); };
{ // the lanes under a finger or a mouse: the whole of them is the handle
  const drag = (e) => { const b = chart.getBoundingClientRect(); go((e.clientX - b.left - EDGE) / (b.width - 2 * EDGE), true); }, box = $('.chart'); let held = false;
  box.onpointerdown = (e) => { if (e.button) return; held = true; box.setPointerCapture(e.pointerId); drag(e); scrub.focus({ preventScroll: true }); e.preventDefault(); }; box.onpointermove = (e) => { if (held) drag(e); };
  box.onpointerup = box.onpointercancel = () => { if (held) { held = false; say(); mark(); } };
}
addEventListener('click', (e) => { if (e.detail && e.target.closest('#moments button, .which button')) document.activeElement.blur(); });      // after a mouse click the space bar plays again
$('#close').onclick = () => { s.held = false; const f = figures[s.side]; choose(null); $('canvas', f).focus({ preventScroll: true }); };
figures.forEach((f, i) => {
  const c = $('canvas', f);
  const spot = (e) => {                                // the nearest window, or none beside the house
    const b = c.getBoundingClientRect(), k = view.w / b.width, x = (e.clientX - b.left) * k, y = (e.clientY - b.top) * k + TOP; if (x < view.x0 || x > view.x1 || y < view.top - 8 || y > view.base + 8) return null;
    const bay = view.cw * view.per_bay + view.bay, n = clamp(Math.floor((x - view.x) / bay), 0, 3), col = n * view.per_bay + clamp(Math.floor((x - view.x - n * bay) / view.cw), 0, view.per_bay - 1); return clamp(Math.floor((view.base - y) / view.ch), 0, view.rows - 1) * view.cols + col;
  };
  c.onpointermove = (e) => { if (e.pointerType === 'mouse' && s.view === 'wake' && s.begun && !s.playing && !s.held) choose(spot(e), i, true); };
  c.onpointerleave = (e) => { if (e.pointerType === 'mouse' && !s.held) choose(null); };
  c.onclick = (e) => { if (s.view !== 'wake') return; const w = spot(e); s.held = w !== null && !(s.held && s.chosen === w); choose(s.held ? w : null, i); };
  c.onfocus = () => { if (s.view === 'wake' && s.chosen === null && c.matches(':focus-visible')) choose(windowOf(jumper.p), i); };
  c.onblur = () => { if (!s.held && !$('#window').matches(':hover')) choose(null); };
  c.onkeydown = (e) => {
    const step = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: 32, ArrowDown: -32 }[e.key]; if (s.view !== 'wake') return; if (e.key === 'Escape') { s.held = false; choose(null); c.blur(); e.preventDefault(); return; }
    if (!step) return; e.preventDefault(); e.stopPropagation(); choose(clamp((s.chosen ?? windowOf(jumper.p)) + step, 0, 1023), i); $('#live').textContent = ''; clearTimeout(c.wait); c.wait = setTimeout(() => { $('#live').textContent = `${$('#wpages').textContent}. ${$$('#wfacts dt').map((d) => `${d.textContent} ${d.nextSibling.textContent}`).join('. ')}`; }, 350);
  };
});
addEventListener('keydown', (e) => {
  if (e.metaKey || e.ctrlKey || e.altKey || e.defaultPrevented || e.target.matches('a')) return; const button = e.target.closest('button');
  if (e.key === ' ' && (!button || button.id === 'play')) { e.preventDefault(); toggle(); }
  else if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') {
    e.preventDefault(); const d = e.key === 'ArrowRight' ? 1 : -1, all = [0, ...V().moments.map((m) => m.u), 1]; go(e.shiftKey ? (d > 0 ? all.find((u) => u > s.u + 1e-6) ?? 1 : all.findLast((u) => u < s.u - 1e-6) ?? 0) : (Math.round(s.u * 100) + d) / 100);
  } else if (e.target === scrub && (e.key === 'ArrowUp' || e.key === 'ArrowDown' || e.key === 'PageUp' || e.key === 'PageDown')) { e.preventDefault(); go(s.u + { ArrowUp: .01, ArrowDown: -.01, PageUp: .1, PageDown: -.1 }[e.key]); }
  else if (e.key === 'Home') { e.preventDefault(); go(0); } else if (e.key === 'End') { e.preventDefault(); go(1); } else if (e.key === 'Escape' && s.chosen !== null) { s.held = false; choose(null); }
});
addEventListener('keyup', (e) => { if (e.key === ' ' && e.target.id === 'play') e.preventDefault(); });
new ResizeObserver(() => { lanes(); ask(); }).observe($('main')); calm.onchange = ask;
const [, name, u] = /^#(wake|kill|late)(?:=([\d.]+))?$/.exec(location.hash) ?? [, 'wake']; { const to = clamp(+(u ?? 0) / 100); show(name, u === undefined ? null : VIEWS[name].moments.find((m) => Math.abs(m.u - to) < 1e-4)?.u ?? to); }      // the address has two decimals
window.replay = { s, go, show, choose, play, timeOf, early, jumper, mem, run, VIEWS };      // for check.mjs
document.body.classList.add('ready');
