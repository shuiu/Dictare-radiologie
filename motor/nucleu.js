// Nucleul recunoașterii locale, fără nimic legat de pagină: spectrogramă, decodare cu model de limbă, tăiere la pauze.
// Merge și în Node, ca să poată fi măsurat (vezi test_motor.js).
'use strict';
const RATE = 16000;

// ---------- eșantionare la 16 kHz, pe bucăți ----------
class Resampler {
  constructor(from) {
    this.r = from / RATE; this.pos = 0; this.tail = new Float32Array(0);
    const cut = Math.min(1, 1 / this.r) * 0.95; this.half = Math.ceil(16 / cut); this.steps = 128;
    this.table = Array.from({ length: this.steps + 1 }, (_, k) => {
      const f = k / this.steps, w = new Float32Array(2 * this.half); let sum = 0;
      for (let i = 0; i < w.length; i++) {
        const x = i - this.half + 1 - f, a = Math.PI * x * cut, t = x / this.half;
        w[i] = Math.abs(t) >= 1 ? 0 : (Math.abs(a) < 1e-9 ? 1 : Math.sin(a) / a) * (0.54 + 0.46 * Math.cos(Math.PI * t)); sum += w[i];
      }
      return w.map(v => v / sum);
    });
  }
  push(x) {
    if (this.r === 1) return x;
    const b = new Float32Array(this.tail.length + x.length); b.set(this.tail); b.set(x, this.tail.length);
    const out = []; let p = this.pos;
    for (; Math.floor(p) + 2 * this.half <= b.length; p += this.r) {
      const i = Math.floor(p), w = this.table[Math.round((p - i) * this.steps)]; let s = 0;
      for (let k = 0; k < w.length; k++) s += b[i + k] * w[k];
      out.push(s);
    }
    const drop = Math.min(b.length, Math.floor(p)); this.tail = b.slice(drop); this.pos = p - drop;
    return Float32Array.from(out);
  }
}

// ---------- log-mel ca în NeMo: 80 benzi, fereastră 25 ms, pas 10 ms, normalizare pe bandă ----------
const N = 512, HOP = 160, WIN = 400, MELS = 80, BINS = N / 2 + 1;
const hann = Float64Array.from({ length: WIN }, (_, i) => 0.5 - 0.5 * Math.cos(2 * Math.PI * i / (WIN - 1)));
const cosT = Float64Array.from({ length: N / 2 }, (_, i) => Math.cos(2 * Math.PI * i / N)), sinT = Float64Array.from({ length: N / 2 }, (_, i) => -Math.sin(2 * Math.PI * i / N));
const rev = Uint16Array.from({ length: N }, (_, i) => { let r = 0; for (let b = 1; b < N; b <<= 1) { r = r << 1 | i & 1; i >>= 1; } return r; });
const BANKS = (() => {
  const mel = f => f < 1000 ? f * 3 / 200 : 15 + Math.log(f / 1000) * 27 / Math.log(6.4), hz = m => m < 15 ? m * 200 / 3 : 1000 * Math.exp((m - 15) * Math.log(6.4) / 27);
  const p = Array.from({ length: MELS + 2 }, (_, i) => hz(mel(RATE / 2) * i / (MELS + 1)));
  return Array.from({ length: MELS }, (_, m) => {
    const [a, b, c] = p.slice(m, m + 3), w = []; let from = -1;
    for (let k = 0; k < BINS; k++) { const f = k * RATE / N, v = Math.min((f - a) / (b - a), (c - f) / (c - b)); if (v > 0) { if (from < 0) from = k; w.push(v * 2 / (c - a)); } }
    return { from, w };
  });
})();
function features(x) {
  const T = Math.floor(x.length / HOP),  out = new Float32Array(MELS * T), re = new Float64Array(N), im = new Float64Array(N), pw = new Float64Array(BINS);
  for (let t = 0; t < T; t++) {
    const at = t * HOP - WIN / 2; re.fill(0); im.fill(0);
    for (let i = 0; i < WIN; i++) { const j = at + i; if (j >= 0 && j < x.length) re[rev[i + (N - WIN) / 2]] = (x[j] - (j ? 0.97 * x[j - 1] : 0)) * hann[i]; }
    for (let len = 2; len <= N; len <<= 1) for (let i = 0, h = len >> 1, st = N / len; i < N; i += len) for (let k = 0; k < h; k++) {
      const c = cosT[k * st], s = sinT[k * st], a = i + k, b = a + h, u = re[b] * c - im[b] * s, v = re[b] * s + im[b] * c;
      re[b] = re[a] - u; im[b] = im[a] - v; re[a] += u; im[a] += v;
    }
    for (let k = 0; k < BINS; k++) pw[k] = re[k] * re[k] + im[k] * im[k];
    for (let m = 0; m < MELS; m++) { const { from, w } = BANKS[m]; let s = 0; for (let k = 0; k < w.length; k++) s += w[k] * pw[from + k]; out[m * T + t] = Math.log(s + 2 ** -24); }
  }
  for (let m = 0; m < MELS; m++) {
    let mean = 0, v = 0; const o = m * T, n = T;
    for (let t = 0; t < n; t++) mean += out[o + t]; mean /= n;
    for (let t = 0; t < n; t++) v += (out[o + t] - mean) ** 2;
    const sd = Math.sqrt(v / Math.max(1, n - 1)) + 1e-5;
    for (let t = 0; t < T; t++) out[o + t] = (out[o + t] - mean) / sd;
  }
  return { data: out, T };
}

// ---------- model de limbă pe cuvinte (trigrame), din limba.bin scris de limba.py ----------
const WORDS = /\d+(?:[.,]\d+)*|[\p{L}\p{N}]+/gu, DIGITS = /^\d[\d.,]*$/, LN10 = Math.LN10;
class Limba {
  constructor(buffer) {
    const [nu, nb, nt, text] = new Uint32Array(buffer, 0, 4); let o = 20;
    this.unk = new Float32Array(buffer, 16, 1)[0];
    this.words = new TextDecoder().decode(new Uint8Array(buffer, o, text)).trimEnd().split('\n'); o += text;
    const take = (A, n) => { const r = new A(buffer, o, n); o += r.byteLength; return r; };
    this.first = take(Uint32Array, nu + 1); this.w2 = take(Uint32Array, nb); this.w3 = take(Uint32Array, nt);
    const cnt = take(Uint16Array, nb); this.t1 = new Uint32Array(nb + 1); for (let i = 0; i < nb; i++) this.t1[i + 1] = this.t1[i] + cnt[i];
    this.p1 = take(Uint8Array, nu); this.b1 = take(Uint8Array, nu); this.p2 = take(Uint8Array, nb); this.b2 = take(Uint8Array, nb); this.p3 = take(Uint8Array, nt);
    this.ids = new Map(this.words.map((w, i) => [w, i])); this.own = new Map(); this.ownPre = new Set();
  }
  // termenii utilizatorului: cuvânt -> probabilitate (log10), ca să nu mai fie tratați drept necunoscuți
  setOwn(words) {
    this.own = new Map(); this.ownPre = new Set();
    for (const w of words) { const i = this.ids.get(w); this.own.set(w, -4.5); for (let k = 1; i === undefined && k <= w.length; k++) this.ownPre.add(w.slice(0, k)); }
  }
  find(a, lo, hi, v) { while (lo < hi) { const m = (lo + hi) >> 1; if (a[m] < v) lo = m + 1; else hi = m; } return lo; }
  bigram(a, b) { const hi = this.first[a + 1], i = this.find(this.w2, this.first[a], hi, b); return i < hi && this.w2[i] === b ? i : -1; }
  // câte litere de la început se potrivesc cu vreun cuvânt din vocabular
  reach(w) { let lo = 0, hi = w.length; while (lo < hi) { const m = (lo + hi + 1) >> 1; if (this.prefix(w.slice(0, m))) lo = m; else hi = m - 1; } return lo; }
  prefix(w) { const a = this.words; let lo = 0, hi = a.length; while (lo < hi) { const m = (lo + hi) >> 1; if (a[m] < w) lo = m + 1; else hi = m; } return lo < a.length && a[lo].startsWith(w) || this.ownPre.has(w); }
  // cât de firesc este un șir de cuvinte (log10); skip: primele cuvinte sunt numai context
  fluency(words, skip = 0) {
    let a = -1, b = -1, q = 0;
    words.forEach((w, i) => { const s = this.score(a, b, w); if (i >= skip) q += s ? s[0] : this.unk - 1.5; a = s ? s[1] : -1; b = s ? s[2] : -1; });
    return q;
  }
  // [log10 p, istoric nou]; istoricul este [cuvântul de dinainte, ultimul cuvânt], -1 = lipsă
  score(a, b, word) {
    const w = this.ids.get(word), mine = this.own.get(word);
    if (w === undefined) return mine === undefined ? null : [mine, -1, -1];
    let bo = 0, p = null;
    if (a >= 0) { const i = this.bigram(a, b); if (i >= 0) { const hi = this.t1[i + 1], t = this.find(this.w3, this.t1[i], hi, w); if (t < hi && this.w3[t] === w) p = -this.p3[t] / 32; else bo += this.b2[i] / 64 - 3; } }
    if (p === null && b >= 0) { const i = this.bigram(b, w); if (i >= 0) p = bo - this.p2[i] / 32; else bo += this.b1[b] / 64 - 3; }
    p ??= bo - this.p1[w] / 32;
    return [mine === undefined ? p : Math.max(p, mine), b, w];
  }
}

// ---------- decodare CTC cu fascicul: sunetul propune bucăți de cuvânt, modelul de limbă alege între variantele apropiate ----------
const add = (a, b) => a === -Infinity ? b : b === -Infinity ? a : a > b ? a + Math.log1p(Math.exp(b - a)) : b + Math.log1p(Math.exp(a - b));
const LOW = -20;
// din fiecare cadru rămân numai bucățile posibile, ca o dictare lungă să încapă în memorie
function sparse(lp, T, V, floor = -9) {
  const gap = new Float32Array(T), at = new Uint32Array(T + 1), ks = [], vs = [];
  for (let t = 0; t < T; t++) {
    const o = t * (V + 1); gap[t] = lp[o + V]; let top = 0;
    for (let k = 0; k < V; k++) { const v = lp[o + k]; if (v > floor) { ks.push(k); vs.push(v); } if (v > lp[o + top]) top = k; }
    if (ks.length === at[t]) { ks.push(top); vs.push(lp[o + top]); }
    at[t + 1] = ks.length;
  }
  return { T, gap, at, k: Uint16Array.from(ks), v: Float32Array.from(vs) };
}
const TUNE = { alpha: 0.5, beta: 2.5, unk: -3, more: -0.3, width: 24, floor: -9, span: 12 };
class Beam {
  constructor(tokens, limba, tune = {}) { Object.assign(this, { tokens, limba, ...TUNE, ...tune }); this.cache = new Map(); }
  word(a, b, w) {
    const key = a + ',' + b + ',' + w; let r = this.cache.get(key);
    if (!r) {
      let q = 0;
      for (const x of w.toLowerCase().match(WORDS) || []) {
        const s = DIGITS.test(x) ? [-3, -1, -1] : this.limba.score(a, b, x);
        q += s ? this.alpha * s[0] * LN10 + this.beta : this.alpha * this.limba.unk * LN10 + this.beta + this.strange(x);
        a = s ? s[1] : -1; b = s ? s[2] : -1;
      }
      if (this.cache.size > 60000) this.cache.clear();
      this.cache.set(key, r = [q, a, b]);
    }
    return r;
  }
  strange(x) { return this.unk + this.more * (x.length - this.limba.reach(x)); } // altfel un cuvânt necunoscut înghite cuvintele de după el
  part(w) { // un început de cuvânt care nu există în vocabular
    let r = this.cache.get(w);
    if (r === undefined) { const x = (w.toLowerCase().match(WORDS) || []).at(-1); this.cache.set(w, r = x && !DIGITS.test(x) && !this.limba.prefix(x) ? this.strange(x) : 0); }
    return r;
  }
  // x: cadre rărite de sparse(); from: ultimele două cuvinte dinainte, ca fragmentul să fie citit în contextul lui
  run(x, from = [-1, -1]) {
    const { floor, tokens } = this, { T } = x, f = new Float32Array(tokens.length).fill(LOW);
    const node = (up, k, lm, a, b, w, p) => ({ up, k, lm, a, b, w, p, kids: new Map(), pb: -Infinity, pn: -Infinity, nb: -Infinity, nn: -Infinity, on: -1 });
    const root = node(null, -1, 0, from[0], from[1], '', 0); root.pb = 0; let beam = [root];
    for (let t = 0; t < T; t++) {
      const gap = x.gap[t], ks = x.k.subarray(x.at[t], x.at[t + 1]);
      if (gap > -0.005) { for (const n of beam) { n.pb = add(n.pb, n.pn) + gap; n.pn = -Infinity; } continue; }
      for (let i = 0; i < ks.length; i++) f[ks[i]] = x.v[x.at[t] + i];
      const next = [], touch = n => { if (n.on !== t) { n.on = t; n.nb = n.nn = -Infinity; next.push(n); } };
      for (const n of beam) {
        const all = add(n.pb, n.pn); touch(n);
        n.nb = add(n.nb, all + gap); if (n.k >= 0) n.nn = add(n.nn, n.pn + f[n.k]);
        for (const k of ks) {
          if (f[k] <= floor && ks.length > 1) continue;
          const p = (k === n.k ? n.pb : all) + f[k]; if (p === -Infinity) continue;
          let m = n.kids.get(k);
          if (!m) {
            const s = tokens[k];
            if (s[0] === '▁') { const [d, a, b] = this.word(n.a, n.b, n.w); m = node(n, k, n.lm + d, a, b, s.slice(1), f[k]); } else m = node(n, k, n.lm, n.a, n.b, n.w + s, f[k]);
            n.kids.set(k, m);
          }
          touch(m); m.nn = add(m.nn, p); if (f[k] > m.p) m.p = f[k];
        }
      }
      for (const k of ks) f[k] = LOW;
      for (const n of next) { n.pb = n.nb; n.pn = n.nn; n.s = add(n.pb, n.pn) + n.lm + this.part(n.w); }
      next.sort((x, y) => y.s - x.s);
      beam = next.slice(0, this.width).filter(n => n.s > next[0].s - this.span);
    }
    let best = null, top = -Infinity;
    for (const n of beam) { const s = add(n.pb, n.pn) + n.lm + this.word(n.a, n.b, n.w)[0]; if (s > top) { top = s; best = n; } }
    const path = []; for (let n = best; n?.up; n = n.up) path.unshift(n);
    const ws = [];
    for (const n of path) { const x = tokens[n.k]; if (x[0] === '▁' || !ws.length) ws.push({ w: x.replace('▁', ''), p: n.p }); else { const w = ws.at(-1); w.w += x; w.p = Math.min(w.p, n.p); } }
    return { words: ws.filter(w => w.w), last: best ? this.word(best.a, best.b, best.w).slice(1) : from };
  }
}
// ---------- decodare TDT: la fiecare pas modelul alege o bucată de cuvânt și câte cadre sare ----------
// O frază-cheie căutată direct pe sunet: cât de probabil este ca tot fragmentul să fie exact fraza.
// Numele examenelor spuse singure ies des stâlcite în text („RMN genunchi” devine „rămâne genunchi”), dar pe sunet se recunosc.
const PAUSE = /^[▁.,;:?!]+$/;
function spot(x, tokens, text, best, limit) { // best: cel mai bun scor posibil până la fiecare cadru
  const goal = '▁' + text.replace(/ /g, '▁'), N = goal.length, B = 4096, key = (pos, k) => pos * B + k + 1;
  let cur = new Map([[0, 0]]);
  for (let t = 0; t < x.T; t++) {
    const next = new Map(), worst = best[t + 1] + limit * N - 3, gap = Math.max(x.gap[t], -14), from = x.at[t], to = x.at[t + 1];
    const put = (s, v) => { if (v < worst) return; const o = next.get(s); if (o === undefined || v > o) next.set(s, v); };
    for (const [s, v] of cur) {
      const pos = Math.floor(s / B), last = s % B - 1; put(key(pos, -1), v + gap);
      let same = -11;
      for (let i = from; i < to; i++) {
        const k = x.k[i], p = v + x.v[i]; if (k === last) { same = x.v[i]; continue; } if (p < worst) continue;
        const w = tokens[k];
        if (PAUSE.test(w)) put(key(pos, k), p);
        else if (goal.startsWith(w, pos)) put(key(pos + w.length, k), p);
        else if (goal[pos] === '▁' && goal.startsWith(w, pos + 1)) put(key(pos + 1 + w.length, k), p - 0.5); // cuvinte legate
        else if (w[0] === '▁' && goal.startsWith(w.slice(1), pos)) put(key(pos + w.length - 1, k), p - 0.5); // cuvânt rupt
      }
      if (last >= 0) put(s, v + same);
    }
    if (!next.size) return -Infinity;
    cur = next;
  }
  let out = -Infinity; for (const [s, v] of cur) if (Math.floor(s / B) === N && v > out) out = v;
  return out;
}
// Toate locurile din fragment unde se aude una dintre expresii: { q, a, b, r, whole }, cadrele a..b, r pe literă, whole: nu e bucată din alt cuvânt.
function find(x, tokens, list, limit = -0.8) {
  const B = 4096, out = [], top = new Float32Array(x.T), arg = new Int32Array(x.T).fill(-1);
  const all = list.map(q => ({ q, goal: '▁' + q.say.replace(/ /g, '▁'), cur: new Map() }));
  for (let t = 0; t < x.T; t++) { top[t] = x.gap[t]; for (let i = x.at[t]; i < x.at[t + 1]; i++) if (x.v[i] > top[t]) { top[t] = x.v[i]; arg[t] = x.k[i]; } }
  for (let t = 0; t < x.T; t++) {
    const from = x.at[t], to = x.at[t + 1], best = top[t], gap = Math.max(x.gap[t], -14) - best;
    for (const g of all) {
      const { goal } = g, N = goal.length, worst = limit * N - 1, next = new Map();
      const put = (s, v, a) => { if (v < worst) return; const o = next.get(s); if (!o || v > o[0]) next.set(s, [v, a]); };
      for (const [s, [v, a]] of g.cur) {
        const pos = Math.floor(s / B), last = s % B - 1; let same = -11;
        if (pos < N) put(pos * B, v + gap, a);
        for (let i = from; i < to; i++) {
          const k = x.k[i]; if (k === last) { same = x.v[i]; continue; }
          const p = v + x.v[i] - best; if (p < worst || pos >= N) continue;
          const w = tokens[k];
          if (PAUSE.test(w)) put(pos * B + k + 1, p, a);
          else if (goal.startsWith(w, pos)) put((pos + w.length) * B + k + 1, p, a);
          else if (goal[pos] === '▁' && goal.startsWith(w, pos + 1)) put((pos + 1 + w.length) * B + k + 1, p - 0.5, a);
          else if (w[0] === '▁' && goal.startsWith(w.slice(1), pos)) put((pos + w.length - 1) * B + k + 1, p - 0.5, a);
        }
        if (last >= 0) put(s, v + same - best, a);
      }
      for (let i = from; i < to; i++) { // expresia poate începe la orice cadru
        const k = x.k[i], w = tokens[k], p = x.v[i] - best; if (p < worst) continue;
        if (w === '▁') put(B + k + 1, p, t); else if (goal.startsWith(w)) put(w.length * B + k + 1, p, t); else if (goal.startsWith(w, 1)) put((1 + w.length) * B + k + 1, p - 1.5, t);
      }
      g.cur = next;
      for (const [s, [v, a]] of next) if (Math.floor(s / B) === N && v >= limit * N) out.push({ q: g.q, a, b: t, v, r: v / N, n: N });
    }
  }
  out.sort((p, q) => (q.v + q.n * 0.9) - (p.v + p.n * 0.9) || p.b - q.b); // din cele suprapuse rămâne cea mai lungă și mai sigură
  const keep = []; for (const o of out) if (!keep.some(k => o.a <= k.b && o.b >= k.a)) keep.push(o);
  const starts = t => { let k = -1; for (t++; t < x.T && (k = arg[t]) < 0; t++); return k < 0 || /^[▁.,;:?!]/.test(tokens[k]); };
  for (const f of keep) { let t = f.b + 1; while (t < x.T && arg[t] === arg[f.b] && arg[t] >= 0) t++; f.whole = starts(t - 1) && (arg[f.a] < 0 || /^[▁.,;:?!]/.test(tokens[arg[f.a]])); }
  return keep.sort((p, q) => p.a - q.a);
}
const bare = s => s.toLowerCase().replace(/[ăâ]/g, 'a').replace(/î/g, 'i').replace(/[șş]/g, 's').replace(/[țţ]/g, 't').replace(/[^a-z\d]/g, '');
function edits(a, b) { let p = Array.from({ length: b.length + 1 }, (_, j) => j); for (let i = 1; i <= a.length; i++) { const q = [i]; for (let j = 1; j <= b.length; j++) q[j] = Math.min(p[j] + 1, q[j - 1] + 1, p[j - 1] + (a[i - 1] !== b[j - 1])); p = q; } return p[b.length]; }
// Pune în textul auzit semnele și prescurtările găsite pe sunet. toks: [{ s, t, p }]; întoarce cuvintele și ce a rămas de întrebat.
function dress(toks, found, R, mr) {
  const maybe = [], text = l => l.map(t => t.s).join('').replace(/▁/g, ' ').trim(), clean = w => w.replace(/[.,;:?!]/g, '');
  const near = (i, d) => { let w = ''; if (d > 0) { for (; i < toks.length; i++) { if (w && toks[i].s[0] === '▁') break; w += toks[i].s; } } else for (i--; i >= 0; i--) { w = toks[i].s + w; if (toks[i].s[0] === '▁' && clean(w).length > 1) break; } return clean(w.replace('▁', '')); };
  mr = mr || R.MR.test(text(toks));
  for (const f of [...found].reverse()) {
    const { q } = f, goal = bare(q.say); let best = null;
    const lo = toks.findIndex(t => t.t >= f.a - 3), from = lo < 0 ? toks.length : lo; let hi = from; while (hi < toks.length && toks[hi].t <= f.b + 3) hi++;
    for (let i = from; i <= hi; i++) for (let j = i; j <= hi; j++) {
      let c = Math.min(edits(bare(text(toks.slice(i, j))), goal), edits(bare(text(toks.slice(i, j))), bare(q.to)));
      for (let k = from; k < hi; k++) { const t = toks[k].t, out = Math.max(f.a - t, t - f.b, 0); c += k >= i && k < j ? 0.5 * out : out ? 0 : 0.6; }
      if (q.sign && (i === j || c > 0.55 * goal.length)) continue;
      if (!best || c < best.c) best = { i, j, c };
    }
    if (!best) { // semnul s-a auzit, dar în text nu a rămas nimic din el: intră între cuvinte, fără să înlocuiască ceva
      let at = toks.length, d = Infinity; toks.push({ s: '▁', t: Infinity });
      toks.forEach((t, k) => { if (t.s[0] !== '▁') return; const x = Math.abs(t.t - f.b) / (t.t >= f.a ? 1 : 0.5); if (x < d || (k === toks.length - 1 && d > 8)) { d = x; at = k; } });
      toks.pop(); best = { i: at, j: at };
    }
    const { i, j } = best, prev = found.some(o => o !== f && !o.q.sign && o.b < f.a && f.a - o.b < 5) ? 'T1' : near(i, -1), next = near(j, 1);
    let sure;
    if (q.sign) sure = f.r > -0.7 && (f.whole || q.say !== 'punct');
    else {
      const any = R.ANY.has(q.to) && f.whole;
      if (!any && !mr && !(f.n >= 8 && f.whole && f.r > -0.35)) continue;
      if (/^T[12]$/.test(q.to) && R.UNIT.test(next)) continue;
      if (R.AFTER.has(q.to) && !R.BEFORE.test(prev)) continue;
      if (!f.whole && f.n < 7 && !R.BEFORE.test(prev)) continue;
      sure = (mr || any) && f.r > (R.ANY.has(q.to) ? -0.35 : f.whole ? -0.6 : -0.45);
    }
    if (q.sign && !sure) continue;
    let a = i, b = j; // pentru o sugestie se iau cuvintele întregi
    const rest = toks.slice(j); let tail = ''; if (j > i && rest.length && !/^[▁.,;:?!]/.test(rest[0].s)) { let e = j; while (e < toks.length && !/^[▁.,;:?!]/.test(toks[e].s)) tail += toks[e++].s; b = e; }
    if (sure) {
      const put = [{ s: '▁' + q.to, t: f.a, p: 0, own: true }]; if (tail.length === 1 && !/[aeiouăîș]/.test(tail)) toks.splice(j, b - j); else if (tail) toks[j] = { ...toks[j], s: '▁' + toks[j].s };
      toks.splice(i, j - i, ...put);
    } else {
      while (a > 0 && a < toks.length && toks[a].s[0] !== '▁') a--;
      const h = text(toks.slice(a, b)), head = text(toks.slice(a, i)); const t = [head, q.to, tail.length > 1 ? tail : ''].filter(Boolean).join(' '), was = h.replace(/[.,;:?!]+$/, ''); if (was && was !== t) maybe.push({ h: was, t });
    }
  }
  return { toks, maybe: maybe.reverse() };
}
class Recognizer {
  constructor(ort, m, tokens) { Object.assign(this, { ort, ...m, tokens }); this.tune({}); } // m: enc, pred, joint, vad, limba
  tune(t) { this.beam = new Beam(this.tokens, this.limba, t); }
  // Textul auzit, numai din sunet. keep primește ce trebuie pentru corectura de la sfârșit.
  async decode(x, keep) {
    const pad = Math.round(RATE / 3), all = new Float32Array(x.length + 2 * pad); all.set(x, pad);
    const { Tensor } = this.ort, { data, T } = features(all), V = this.tokens.length;
    const f32 = (a, d) => new Tensor('float32', a, d);
    const heard = await this.enc.run({ audio_signal: f32(data, [1, MELS, T]) }), e = heard.enc, E = e.data, n = e.dims[1], D = e.dims[2];
    const step = async (k, h, c0) => this.pred.run({ token: new Tensor('int64', BigInt64Array.of(BigInt(k)), [1, 1]), h, c: c0 });
    const seen = sparse(heard.logprobs.data, heard.logprobs.dims[1], V); keep?.(seen);
    let s = await this.begin(step, f32, V), here = 0; const ws = []; let toks = [], maybe = [];
    for (let t = 0; t < n;) {
      const l = (await this.joint.run({ e: f32(E.slice(t * D, t * D + D), [1, 1, D]), p: s.p })).logits.data;
      let k = 0, d = 0; for (let v = 1; v <= V; v++) if (l[v] > l[k]) k = v;
      for (let v = 1; v < l.length - V - 1; v++) if (l[V + 1 + v] > l[V + 1 + d]) d = v;
      if (k !== V) {
        let z = 0; for (let v = 0; v <= V; v++) z += Math.exp(l[v] - l[k]);
        toks.push({ s: this.tokens[k], t, p: -Math.log(z) });
        s = await step(k, s.h1, s.c1); here++;
      }
      if (!d && (k === V || here >= 10)) d = 1;
      if (d) here = 0;
      t += d;
    }
    if (this.R) ({ toks, maybe } = dress(toks, find(seen, this.low ??= this.tokens.map(t => t.toLowerCase()), this.list ??= [...this.R.SEMNE, ...this.R.PRESCURTARI]), this.R, this.mr));
    for (const { s: tok, p, own } of toks) if (tok[0] === '▁' || !ws.length || ws.at(-1).own) ws.push({ w: tok.replace('▁', ''), p, own }); else { const w = ws.at(-1); w.w += tok; w.p = Math.min(w.p, p); }
    const out = ws.filter(w => w.w);
    return { maybe, text: out.map(w => w.w).join(' ').replace(/ (?=[.,;:?!])/g, ''), unsure: out.filter(w => w.p < -0.9 && w.w.length > 2).map(w => w.w.replace(/[.,;:?!]/g, '')) };
  }
  async begin(step, f32, V) { return this.first ??= await step(V, f32(new Float32Array(640), [1, 1, 640]), f32(new Float32Array(640), [1, 1, 640])); }
  // list: { id, say, ... }. Întoarce cea mai bună potrivire: r pe literă (0 este perfect), m distanța până la următorul id.
  spot(x, list, limit = -1.6) {
    const low = this.low ??= this.tokens.map(t => t.toLowerCase()), best = new Float32Array(x.T + 1), top = new Map();
    for (let t = 0; t < x.T; t++) { let m = x.gap[t]; for (let i = x.at[t]; i < x.at[t + 1]; i++) if (x.v[i] > m) m = x.v[i]; best[t + 1] = best[t] + m; }
    for (const q of list) {
      if (q.say.length > 2 * x.T) continue;
      const v = spot(x, low, q.say, best, limit); if (v === -Infinity) continue;
      const o = top.get(q.id); if (!o || v > o.v) top.set(q.id, { v, r: (v - best[x.T]) / (q.say.length + 1), q });
    }
    const [a, b] = [...top.values()].sort((x, y) => y.v - x.v);
    return a ? { ...a.q, r: a.r, m: b ? a.v - b.v : 99, rival: b?.q.id } : null;
  }
  // Corectura de la sfârșit: toate fragmentele, în ordine, fiecare în contextul celui dinainte.
  revise(list) {
    let last = [-1, -1];
    return list.map(x => { const r = this.beam.run(x, last); last = r.last; return r.words.map(w => w.w).join(' '); });
  }
}

// ---------- o dictare: taie vocea la pauze, redă provizoriu fragmentul curent și definitiv pe cele încheiate ----------
class Dictation {
  constructor(rec, from, on) {
    Object.assign(this, { rec, on, buf: new Float32Array(0), rest: new Float32Array(0), speech: false, quiet: 0, loud: 0, decoded: 0, segment: 0, jobs: [], cost: 0 });
    this.res = new Resampler(from); this.inbox = []; this.state = null; this.stopped = false;
    this.idle = new Promise(r => { this.finish = r; });
  }
  push(x) { this.inbox.push(x); this.kick(); }
  stop() { this.stopped = true; this.kick(); return this.idle; }
  kick() { this.busy ??= this.work().catch(e => { this.on.error(e); this.finish(); }).finally(() => { this.busy = null; if (!this.over && (this.inbox.length || this.stopped)) this.kick(); }); }
  async work() {
    for (;;) {
      while (this.inbox.length) await this.hear(this.res.push(this.inbox.shift()));
      if (this.stopped && !this.over && !this.inbox.length) {
        if (this.speech && this.buf.length > RATE / 5) { this.buf = concat(this.buf, this.rest); this.cut(this.buf.length); }
        this.speech = false; this.buf = new Float32Array(0);
      }
      if (this.jobs.length) {
        const job = this.jobs.shift(), r = await this.rec.decode(job, this.on.keep);
        this.on.final(r.text, r.unsure, r.maybe);
        continue;
      }
      if (this.stopped) { this.over = true; return this.finish(); }
      // sunet nou destul și pentru ritmul pe care îl duce telefonul
      if (this.speech && this.buf.length - this.decoded >= RATE * Math.max(0.5, 1.3 * this.cost)) {
        const seg = this.segment, t = Date.now(); this.decoded = this.buf.length;
        const r = await this.rec.decode(this.buf.slice());
        this.cost = (Date.now() - t) / 1000;
        if (seg === this.segment) this.on.partial(r.text, this.cost, this.decoded / RATE);
        continue;
      }
      if (!this.inbox.length) return;
    }
  }
  async hear(x) {
    x = concat(this.rest, x); const n = x.length - x.length % 512; this.rest = x.slice(n);
    for (let i = 0; i < n; i += 512) await this.window(x.subarray(i, i + 512));
  }
  async window(w) {
    const p = await this.voice(w);
    this.buf = concat(this.buf, w);
    this.loud = p > 0.4 ? this.loud + 1 : p < 0.25 ? 0 : this.loud; this.quiet = p < 0.25 ? this.quiet + 1 : 0;
    if (!this.speech) { if (this.loud >= 3) this.speech = true; else this.buf = this.buf.slice(-Math.round(0.45 * RATE)); }
    else if (this.quiet * 512 >= 0.65 * RATE) { this.cut(this.buf.length); this.speech = false; this.loud = 0; }
    else if (this.buf.length >= 16 * RATE) this.cut(this.calm());
  }
  async voice(w) {
    const { Tensor } = this.rec.ort, s = this.state ??= { h: new Tensor('float32', new Float32Array(128), [2, 1, 64]), c: new Tensor('float32', new Float32Array(128), [2, 1, 64]) };
    const r = await this.rec.vad.run({ x: new Tensor('float32', w.slice(), [1, 512]), h: s.h, c: s.c });
    this.state = { h: r.new_h, c: r.new_c };
    return r.prob.data[0];
  }
  calm() { // cel mai liniștit loc din ultimele 6 secunde
    let best = Infinity, at = this.buf.length;
    for (let i = this.buf.length - 6 * RATE; i + 1600 < this.buf.length; i += 800) { let e = 0; for (let k = i; k < i + 1600; k++) e += this.buf[k] ** 2; if (e < best) { best = e; at = i + 800; } }
    return at;
  }
  cut(at) { this.jobs.push(this.buf.slice(0, at)); this.buf = this.buf.slice(at); this.segment++; this.decoded = 0; }
}
const concat = (a, b) => { const r = new Float32Array(a.length + b.length); r.set(a); r.set(b, a.length); return r; };
if (typeof module !== 'undefined') module.exports = { find, dress, Resampler, Recognizer, Limba, Beam, sparse, Dictation, features, RATE };
