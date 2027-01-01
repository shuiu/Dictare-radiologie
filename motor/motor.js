// Fir separat: descarcă modelul o singură dată, îl ține în memoria browserului și transcrie. Sunetul nu pleacă de pe dispozitiv.
'use strict';
importScripts(...['ort.wasm.min.js', 'nucleu.js?v=158b4778', 'rostiri.js'].map(f => f + location.search)); // aceeași versiune cu pagina, nu una rămasă în memoria browserului
const say = (type, m = {}) => postMessage({ type, ...m });
let rec = null, loading = null, d = null, no = 0, profile = {}, kept = [], phrases = [], mr = false;
const personal = () => { rec.limba.setOwn(profile.words || []); rec.tune(profile.tune || {}); };

async function pieces() {
  const man = await fetch('model.json', { cache: 'no-cache' }).then(r => { if (!r.ok) throw new Error('model.json ' + r.status); return r.json(); }).catch(async e => {
    const r = await caches.match(new URL('model.json', location)); if (r) return r.json(); throw e; // fără internet, după prima descărcare
  });
  const cache = await caches.open('dictare-' + man.id).catch(() => null);
  cache?.put('model.json', new Response(JSON.stringify(man))).catch(() => {});
  return { man, cache };
}
async function download({ man, cache }) {
  const all = new Uint8Array(man.size); let at = 0;
  for (const p of man.parts) {
    const url = new URL(p.name, location).href, hit = await cache?.match(url);
    for (let go = 1; ; go++) try {
      const r = hit && go === 1 ? hit : await fetch(url); if (!r.ok) throw new Error(p.name + ' ' + r.status);
      const rd = r.body.getReader(); let n = 0;
      for (;;) { const { done, value } = await rd.read(); if (done) break; if (n + value.length > p.size) throw new Error('mărime greșită'); all.set(value, at + n); n += value.length; say('progress', { got: at + n, size: man.size, cached: r === hit }); }
      if (n !== p.size) throw new Error('descărcare incompletă');
      if (r !== hit) await cache?.put(url, new Response(all.slice(at, at + n))).catch(() => { say('log', { text: 'modelul nu a încăput în memoria browserului' }); });
      break;
    } catch (e) { if (go >= 4) throw e; await new Promise(r => setTimeout(r, 1000 * go)); }
    at += p.size;
  }
  for (const k of await caches.keys().catch(() => [])) if (k.startsWith('dictare-') && k !== 'dictare-' + man.id) caches.delete(k);
  return all;
}
async function load() {
  const t = Date.now(), p = await pieces(), { man } = p;
  let all = await download(p);
  say('loading');
  ort.env.wasm.numThreads = 1; ort.env.wasm.wasmPaths = new URL('.', location).href;
  const opt = { executionProviders: ['wasm'], enableCpuMemArena: false, enableMemPattern: false };
  const get = async f => { // și piesele mici rămân în memoria browserului, ca dictarea să meargă fără internet
    const url = new URL(f + '?v=' + man.files[f], location).href, hit = await p.cache?.match(url); if (hit) return hit;
    const r = await fetch(url); if (!r.ok) throw new Error(f + ' ' + r.status);
    await p.cache?.put(url, r.clone()).catch(() => {}); return r;
  };
  const open = async f => ort.InferenceSession.create(new Uint8Array(await (await get(f)).arrayBuffer()), opt);
  const vad = await open('silero_vad.onnx'), pred = await open('pred.onnx'), joint = await open('joint.onnx');
  const limba = new Limba(await new Response((await get('limba.bin.gz')).body.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer());
  const tokens = (await (await get('tokens.txt')).text()).trimEnd().split('\n').map(l => l.split('\t')[0]);
  const enc = await ort.InferenceSession.create(all, opt); all = null;
  rec = new Recognizer(ort, { enc, pred, joint, vad, limba }, tokens);
  rec.R = { SEMNE, PRESCURTARI, AFTER, MR, BEFORE, UNIT, ANY };
  rec.mr = mr; personal();
  const w = Date.now(); await rec.decode(new Float32Array(RATE)); // prima rulare este mai lentă
  say('ready', { seconds: (Date.now() - t) / 1000, first: Date.now() - w });
}
const waiting = [];
onmessage = async ({ data: m }) => {
  if (m.type === 'has') {
    let has = false; try { const { man, cache } = await pieces(); has = !!cache && (await Promise.all(man.parts.map(p => cache.match(new URL(p.name, location).href)))).every(Boolean); say('has', { has, size: man.total }); } catch (e) { say('has', { has, error: e.message }); }
    return;
  }
  if (m.type === 'load') {
    if (rec) return say('ready', {});
    loading ??= load().then(() => { for (const f of waiting.splice(0)) f(); }, e => { say('failed', { error: String(e?.message || e) }); }).finally(() => { loading = null; });
    return;
  }
  if (m.type === 'profile') { profile = m; if (rec) personal(); return; }
  if (m.type === 'phrases') { phrases = m.list; mr = m.mr; if (rec) rec.mr = mr; return; }
  if (m.type === 'score') return say('scored', { gains: m.list.map(([skip, a, b]) => rec.limba.fluency(b, skip) - rec.limba.fluency(a, skip)) });
  if (m.type === 'try') { // transcrie din nou frazele citite, cu fiecare reglaj
    const texts = m.tunes.map(t => { const b = new Beam(rec.tokens, rec.limba, t); return m.segments.map(ids => ids.map(i => b.run(kept[i]).words.map(w => w.w).join(' ')).join(' ')); });
    return say('tried', { texts });
  }
  if (m.type === 'start') {
    if (m.collect !== 'continuă') kept = []; // altfel continuă o citire întreruptă
    const n = m.n, begin = () => {
      const mine = f => (...a) => { if (n === no) f(...a); };
      d = new Dictation(rec, m.rate, {
        partial: mine((text, cost, len) => { say('partial', { n, text }); say('log', { text: `provizoriu: ${len.toFixed(1)} s de sunet în ${cost.toFixed(2)} s` }); }),
        keep: h => kept.push(h),
        final: mine((text, unsure, maybe) => {
          const x = kept.at(-1), short = !m.collect && phrases.length && x.T * 0.08 < 7; // numai un fragment scurt poate fi doar o cheie
          say('final', { n, text, unsure, maybe, k: kept.length - 1, hit: short ? rec.spot(x, phrases) : null });
        }), error: e => say('broken', { n, error: String(e?.message || e) }) });
      for (const x of early.splice(0)) d.push(x);
      if (over) end(n);
    };
    no = n; over = false; early.length = 0; d = null;
    rec ? begin() : waiting.push(begin);
    return;
  }
  if (m.type === 'audio' && m.n === no) return d ? d.push(m.x) : early.push(m.x);
  if (m.type === 'stop' && m.n === no) { over = true; if (d) end(m.n); }
};
const early = []; let over = false;
const end = n => d.stop().then(() => { let revised = []; try { revised = rec.revise(kept); } catch (e) { say('log', { text: 'corectura: ' + e.message }); } say('done', { n, revised }); });
