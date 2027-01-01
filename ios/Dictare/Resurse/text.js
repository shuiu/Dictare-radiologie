// Prelucrarea textului dictat: comenzi de punctuație, corectarea termenilor, semnalări pentru verificare.
// Nu folosește nimic din pagină, ca să poată fi testat separat.
(function (root) {
  'use strict';

  // ---------- dicționar general (filtru Bloom, vezi LICENTE.txt) ----------
  let bits = null;
  function hash(w, seed) {
    let x = (2166136261 ^ seed) >>> 0;
    for (let i = 0; i < w.length; i++) x = Math.imul(x ^ w.charCodeAt(i), 16777619) >>> 0;
    x ^= x >>> 15; x = Math.imul(x, 2246822519) >>> 0; x ^= x >>> 13;
    return x >>> 0;
  }
  function inDictionary(w) {
    if (!bits) return true; // fără dicționar nu corectăm nimic
    const M = bits.length * 8, a = hash(w, 0), c = (hash(w, 0x9747b28c) | 1) >>> 0;
    for (let i = 0; i < 6; i++) {
      const p = (a + i * c) % M;
      if (!(bits[Math.floor(p / 8)] & (1 << (p % 8)))) return false;
    }
    return true;
  }

  // ---------- termeni ----------
  let terms = new Map();      // forma fără spații -> termenul scris corect
  let termWords = new Set();  // toate cuvintele din termeni
  const cedilla = s => s.replace(/ş/g, 'ș').replace(/ţ/g, 'ț').replace(/Ş/g, 'Ș').replace(/Ţ/g, 'Ț');
  const low = s => cedilla(s).toLowerCase();

  function parseTerms(txt) {
    return cedilla(txt).split(/\r?\n/).map(s => s.trim()).filter(s => s && s[0] !== '#');
  }
  function setTerms(list) {
    terms = new Map(); termWords = new Set();
    for (const t of list) {
      const words = t.split(/[\s]+/);
      for (const w of words) {
        termWords.add(low(w));
        // siglele (FLAIR, SWI) sunt prea scurte ca să fie ghicite prin asemănare
        if (w.length >= 6 && w !== w.toUpperCase()) terms.set(low(w), w);
      }
      if (words.length > 1 && t.length >= 8 && t.length < 30) terms.set(low(t).replace(/[\s-]/g, ''), t);
    }
  }
  function setup(bloomBytes, termList) { bits = bloomBytes; setTerms(termList); }

  const flat = s => s.replace(/[ăâ]/g, 'a').replace(/î/g, 'i').replace(/ș/g, 's').replace(/ț/g, 't');
  function distance(a, b, max) {
    if (Math.abs(a.length - b.length) > max) return max + 1;
    const fa = flat(a), fb = flat(b);
    let p = Array.from({ length: b.length + 1 }, (_, j) => j);
    for (let i = 1; i <= a.length; i++) {
      const q = [i]; let best = i;
      for (let j = 1; j <= b.length; j++) {
        const sub = a[i - 1] === b[j - 1] ? 0 : fa[i - 1] === fb[j - 1] ? 0.4 : 1;
        q[j] = Math.min(p[j] + 1, q[j - 1] + 1, p[j - 1] + sub);
        if (q[j] < best) best = q[j];
      }
      if (best > max) return max + 1;
      p = q;
    }
    return p[b.length];
  }

  // Cuvinte care schimbă sensul medical: nu intră niciodată într-o corectare automată.
  const PROTECTED = /^(drept|dreapta|dreaptă|drepte|drepți|stâng|stânga|stângă|stângi|stângul|dreptul|bilateral|bilaterală|bilaterale|fără|nu|nici|absent|absentă|cu|și|sau)$/;
  const OPPOSITE = [['hipo', 'hiper'], ['intra', 'extra'], ['supra', 'infra'], ['supra', 'sub'], ['antero', 'retro'], ['antero', 'postero'], ['endo', 'exo'], ['macro', 'micro']];
  const opposite = (a, b) => OPPOSITE.some(([x, y]) =>
    (a.startsWith(x) && b.startsWith(y) && a.slice(x.length) === b.slice(y.length)) ||
    (a.startsWith(y) && b.startsWith(x) && a.slice(y.length) === b.slice(x.length)));

  // litiazic / alitiazic, omogen / neomogen: o corectură nu adaugă și nu scoate o negație
  function flipsNegation(heard, term) {
    if (/alitia/.test(heard) !== /alitia/.test(term)) return true; // și în cuvinte lipite: „colecistalitiazic”
    const real = w => termWords.has(w) || inDictionary(w);
    for (const p of ['ne', 'an', 'a']) {
      if (term.startsWith(p) && !heard.startsWith(p) && real(term.slice(p.length))) return true;
      if (heard.startsWith(p) && !term.startsWith(p) && real(p + term)) return true;
    }
    return false;
  }

  function known(w) {
    const l = low(w);
    return w.length < 3 || /\d/.test(w) || (w.length < 7 && w === w.toUpperCase()) || termWords.has(l) || inDictionary(l) ||
      l.split('-').every(p => p.length < 3 || termWords.has(p) || inDictionary(p));
  }
  function nearest(joined, maxRatio) {
    const max = joined.length * maxRatio;
    let best = null, second = null;
    for (const [key, term] of terms) {
      const d = distance(joined, key, max);
      if (d > max) continue;
      if (!best || d < best.d) { second = best; best = { d, key, term }; }
      else if (!second || d < second.d) second = { d, key, term };
    }
    if (!best) return null;
    // egalitate, sau un termen cu sens opus aproape la fel de probabil: nu ghicim
    if (second && second.d - best.d < 0.3) return null;
    if (flipsNegation(joined, best.key)) return null;
    for (const [key] of terms) if (opposite(best.key, key) && distance(joined, key, max + 1) - best.d < 1.6) return null;
    return best;
  }
  const WORD = /[\p{L}\d]+(?:-[\p{L}\d]+)*/gu;

  // Întoarce textul corectat, corecturile făcute și cuvintele care nu există în dicționar.
  function correct(text, keep) {
    text = cedilla(text);
    const tok = [...text.matchAll(WORD)].map(m => ({ w: m[0], s: m.index, e: m.index + m[0].length, ok: known(m[0]) || !!keep?.has(low(m[0])) }));
    const fixes = [], unknown = [];
    let out = '', at = 0, i = 0;
    while (i < tok.length) {
      let pick = null;
      for (let n = 3; n >= 1; n--) {
        const win = tok.slice(i, i + n);
        if (win.length < n || win.every(t => t.ok) || win.some(t => PROTECTED.test(low(t.w)) || /\d/.test(t.w))) continue;
        if (win.some((t, k) => k && !/^\s+$/.test(text.slice(win[k - 1].e, t.s)))) continue;
        const joined = win.map(t => low(t.w)).join('').replace(/-/g, '');
        if (joined.length < 5) continue;
        const r = nearest(joined, n === 1 ? 0.25 : 0.2);
        if (!r) continue;
        const score = r.d / joined.length + (n - 1) * 0.02;
        if (!pick || score < pick.score) pick = { n, score, term: r.term };
      }
      if (!pick && !tok[i].ok && !tok[i].w.includes('-')) { // două cuvinte auzite legat: „șaptehepatic”
        const w = tok[i].w, l = low(w), cuts = [];
        for (let k = 4; k <= l.length - 4; k++) if (termWords.has(l.slice(k)) && l.slice(k).length > 3 && (inDictionary(l.slice(0, k)) || termWords.has(l.slice(0, k)))) cuts.push(k);
        if (cuts.length === 1) pick = { n: 1, term: w.slice(0, cuts[0]) + ' ' + w.slice(cuts[0]) };
      }
      if (pick) {
        const a = tok[i], b = tok[i + pick.n - 1], heard = text.slice(a.s, b.e);
        let to = pick.term;
        if (/^\p{Lu}/u.test(a.w)) to = to[0].toUpperCase() + to.slice(1);
        out += text.slice(at, a.s) + to; at = b.e; i += pick.n;
        if (low(heard) !== low(to)) fixes.push({ heard, to });
      } else {
        if (!tok[i].ok) unknown.push(tok[i].w);
        i++;
      }
    }
    return { text: out + text.slice(at), fixes, unknown };
  }

  // ---------- comenzi vocale și scriere ----------
  const NUM = { unu: 1, una: 1, doi: 2, două: 2, trei: 3, patru: 4, cinci: 5, șase: 6, șapte: 7, opt: 8, nouă: 9, zece: 10, unsprezece: 11, doisprezece: 12, douăsprezece: 12 };
  const numWords = Object.keys(NUM).join('|');
  const L = '(?<![\\p{L}\\d])', R = '(?![\\p{L}\\d])';
  const re = (s, f = 'giu') => new RegExp(s, f);

  function format(text) {
    let t = ' ' + cedilla(text).replace(/\s+/g, ' ') + ' ';
    const mark = (words, sign) => { t = t.replace(re(`[\\s,.;:]*${L}(?:${words})${R}[,.;:]*`), sign); };

    // măsurători și niveluri vertebrale
    t = t.replace(re(`${L}(${numWords})\\s+(?=(?:mm|cm|milimetr\\p{L}*|centimetr\\p{L}*)${R})`), (_, n) => NUM[n.toLowerCase()] + ' ');
    t = t.replace(re(`(\\d)\\s*,?\\s*virgul[ăa],?\\s*(\\d)`), '$1,$2');
    t = t.replace(re(`(\\d)\\s*milimetr(?:i|u)${R}`), '$1 mm').replace(re(`(\\d)\\s*centimetr(?:i|u)${R}`), '$1 cm');
    t = t.replace(re(`(\\d)(mm|cm)${R}`), '$1 $2');
    t = t.replace(re(`(\\d)\\s*(?:pe|/|x|ori)\\s*(?=\\d+(?:[.,]\\d+)?\\s*(?:(?:pe|/|x|ori)\\s*\\d+(?:[.,]\\d+)?\\s*)?(?:mm|cm)${R})`), '$1/');
    t = t.replace(re(`${L}([LCTS]) (${numWords})${R}`, 'gu'), (_, l, n) => l + NUM[n]);
    t = t.replace(re(`${L}([LCTS]) (\\d{1,2})${R}`, 'gu'), '$1$2');
    t = t.replace(re(`${L}([LCT]\\d{1,2})[ -]+([LCTS]\\d{1,2})${R}`, 'gu'), '$1-$2');

    mark('punct (?:și|si) virgul[ăa]', '; ');
    // „două puncte de calcificare”, „din punct de vedere” rămân cuvinte
    t = t.replace(re(`[\\s,.]*${L}două puncte${R}(?!\\s+(?:de|cu|în|la)${R})[,.:]*`), ': ');
    const lines = (words, sign) => { t = t.replace(re(`[\\s,]*${L}(?:${words})${R}[,.;:]*`), sign); }; // punctul dinainte rămâne
    lines('paragraf nou', '\n\n');
    lines('(?:linie|rând|rand|linia) (?:nou[ăa]?|9)', '\n');
    t = t.replace(re(`[\\s,]*${L}deschide parantez[ae]${R}[,.]*\\s*`), ' (').replace(re(`[\\s,.]*${L}(?:închide|inchide) parantez[ae]${R}`), ')');
    mark('semnul întrebării', '? ');
    mark('virgul[ăa]|virgă', ', ');
    t = t.replace(re(`(?<!${L}(?:un|din|în|la|acest|fiecare))[\\s,.]*${L}punct${R}(?!\\s+(?:de|cu|în|la|dureros|focal|hiperecogen|calcificat)${R})(?:[\\s,.]*${L}punct${R})*[,.]*`), '. ');

    // curățare: fără semne dublate, spații corecte
    t = t.replace(/[ \t]+([,.;:?)])/g, '$1').replace(/,(\s*,)+/g, ',').replace(/,\s*([.;:])/g, '$1').replace(/\.(\s*\.)+/g, '.')
      .replace(/([.;:])\s*,/g, '$1').replace(/([.;:?])(?=\p{L})/gu, '$1 ').replace(/,(?=\p{L})/gu, ', ').replace(/\( +/g, '(')
      .replace(/ *\n */g, '\n').replace(/\n[,.;: ]+/g, '\n').replace(/ {2,}/g, ' ').replace(/^ +| +$/g, '');
    t = t.replace(/([.?]\s+|\n)(\p{Ll})/gu, (_, a, b) => a + b.toUpperCase());
    return t;
  }

  // Leagă un fragment nou de textul dinainte și de după cursor.
  function join(before, piece, after) {
    if (!piece) return '';
    let p = piece;
    const prev = before.replace(/[ \t]+$/, '');
    const fresh = !prev || /[.?!\n]$/.test(prev);
    if (/^[,.;:?)\n]/.test(p)) {
      if (/^[,.;:]/.test(p) && (!prev || /[,.;:\n]$/.test(prev))) p = p.replace(/^[,.;:]\s*/, '');
    } else if (fresh) p = p[0].toUpperCase() + p.slice(1);
    // motorul pune majusculă la începutul fiecărui fragment, chiar dacă propoziția continuă
    else if (/^\p{Lu}\p{Ll}/u.test(p)) p = p[0].toLowerCase() + p.slice(1);
    if (before && !/[\s(]$/.test(before) && !/^[,.;:?)\n]/.test(p)) p = ' ' + p;
    if (after && !/^[\s,.;:?)]/.test(after) && !/\s$/.test(p)) p += ' ';
    return p;
  }

  // autoPunctuation: păstrează punctul pus de motor la sfârșitul fragmentului.
  // Altfel, pauza din vorbire nu înseamnă sfârșit de propoziție: punctul rămâne doar dacă a fost dictat.
  function process(raw, autoPunctuation, keep) {
    // O comandă spusă singură, între pauze, este ușor de recunoscut chiar dacă a fost auzită aproximativ.
    const alone = low(raw).replace(/[^\p{L}\d]/gu, '');
    for (const [say, sign] of [['linienouă', '\n'], ['linie9', '\n'], ['rândnou', '\n'], ['paragrafnou', '\n\n']])
      if (alone.length > 4 && distance(alone, say, 2.1) <= (say.length > 8 ? 2.1 : 2)) return { text: sign, fixes: [], unknown: [] };
    const c = correct(raw, keep);
    let t = format(c.text);
    const dictated = re(`${L}(?:punct|paragraf nou|linie nouă)${R}[\\s.,]*$`).test(cedilla(raw));
    if (!dictated && !autoPunctuation) t = t.replace(/\.$/, '');
    return { text: t, fixes: c.fixes, unknown: c.unknown };
  }

  // ---------- semnalări pentru verificare ----------
  const SUSPECT = [
    [`${L}(stând|stând|strâng|stang|stand)${R}`, 'stâng'],
    [`${L}locul(?= (?:superior|inferior|mediu|hepatic|tiroidian|caudat|frontal|temporal|parietal|occipital))`, 'lobul'],
    [`${L}factură(?= )`, 'fractură'], [`${L}modul(?= (?:pulmonar|tiroidian|hipo|hiper|solid|subpleural))`, 'nodul'],
    [`${L}(litit|lipit)(?= )`, 'lichid'], [`${L}ruptura de densitate${R}`, 'structura de densitate'],
  ].map(([s, to]) => [re(s), to]);
  const GROUPS = [
    ['side', re(`${L}(?:(?:drept|stâng|dreapt|stang)(?:ă|a|e|i|ul|ului|ei)?|drepte|drepți|bilateral(?:ă|e|i)?)${R}`)],
    ['num', re(`${L}(?:[LCTS]\\d{1,2}(?:-[LCTS]?\\d{1,2})?|\\d+(?:[.,/]\\d+)*(?:\\s*(?:mm|cm|ml|HU|UH|%))?)`)],
    ['neg', re(`${L}(?:fără|nu|nici|absent(?:ă|e|i|a)?|exclude|(?:a|ne)?litiazic(?:ă|e|i)?|(?:in)?compresibil(?:ă|e|i)?|(?:ne|im)?permeabil(?:ă|e|i)?)${R}`)],
  ];
  // words: cuvinte nesigure adunate în timpul dictării; fixes: corecturi automate
  function scan(text, words = [], fixes = []) {
    const found = [];
    const add = (kind, s, e, extra) => { if (!found.some(f => s < f.e && e > f.s)) found.push({ kind, s, e, t: text.slice(s, e), ...extra }); };
    const each = (r, f) => { r.lastIndex = 0; for (const m of text.matchAll(r)) f(m); };
    const esc = s => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    for (const [r, to] of SUSPECT) each(r, m => add('doubt', m.index, m.index + m[0].length, { suggest: to }));
    for (const f of fixes) if (f.to) each(re(L + esc(f.to) + R), m => add('fixed', m.index, m.index + m[0].length, { heard: f.heard }));
    for (const w of new Set(words)) if (w) each(re(L + esc(w) + R), m => add('doubt', m.index, m.index + m[0].length));
    for (const [k, r] of GROUPS) each(r, m => add(k, m.index, m.index + m[0].length));
    return found.sort((a, b) => a.s - b.s);
  }

  const api = { setup, setTerms, parseTerms, correct, format, process, join, scan, known };
  if (typeof module !== 'undefined') module.exports = api; else root.Text = api;
})(typeof self !== 'undefined' ? self : this);
