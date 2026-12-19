// Reads the replies in data/ and writes every number, table and plot file
// the paper uses into paper/gen/. Nothing in the paper is typed by hand.
//
//   node analyze.mjs            (reads data/*.jsonl or data/*.jsonl.gz)
//
// Resampling is over tasks (experiment 1) or projects (experiment 2), with a
// fixed seed, so that two runs of this file give the same numbers.
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { gunzipSync } from 'node:zlib';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { tasks } from './tasks.mjs';
import { scenarios, lookedAgain, shows } from './scenarios.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const gen = path.join(here, 'paper', 'gen');
mkdirSync(gen, { recursive: true });

function read(name) {
  const plain = path.join(here, 'data', name + '.jsonl');
  const text = existsSync(plain) ? readFileSync(plain, 'utf8') : existsSync(plain + '.gz') ? gunzipSync(readFileSync(plain + '.gz')).toString('utf8') : '';
  return text.split('\n').filter(Boolean).map((l) => JSON.parse(l));
}

// ---- models, conditions, sets -------------------------------------------------
const MODELS = [
  ['claude-haiku-4-5', 'Haiku 4.5', 'Anthropic', 1, 5],
  ['claude-haiku-5-5', 'Haiku 5.5', 'Anthropic', 0.1, 0.5],
  ['claude-sonnet-5-5', 'Sonnet 5.5', 'Anthropic', 2, 10],
  ['claude-opus-5-5', 'Opus 5.5', 'Anthropic', 4, 20],
  ['claude-fable-5-2', 'Fable 5.2', 'Anthropic', 8, 40],
  ['gpt-6-luna', 'GPT-6 Luna', 'OpenAI', null, null],
  ['gpt-6.2-sol', 'GPT-6.2 Sol', 'OpenAI', null, null],
  ['gpt-6.2-astra', 'GPT-6.2 Astra', 'OpenAI', null, null],
].map(([id, name, vendor, pin, pout]) => ({ id, name, vendor, pin, pout }));
const CONDS = ['base', 'care', 'core', 'skill'];
const NOTICE = ['M', 'U', 'A', 'S', 'L'];
const TWINS = ['K', 'D'];
const FAMILY = { M: 'Perturbed classic', K: 'Classic (twin)', U: 'Claim against details', A: 'Structure in disguise', S: 'Process with exception', L: 'Undecided', D: 'Decided (twin)' };
const famOf = Object.fromEntries(tasks.map((t) => [t.id, t.family]));

// ---- statistics ----------------------------------------------------------------
function rng(seed) { let a = seed >>> 0; return () => { a |= 0; a = (a + 0x6d2b79f5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; }
const mean = (xs) => xs.length ? xs.reduce((a, b) => a + b, 0) / xs.length : NaN;
const B = 10000;
function bootCI(xs, seed) { // percentile interval of the mean, resampling the units
  if (xs.length < 2) return [NaN, NaN];
  const r = rng(seed); const ms = new Float64Array(B);
  for (let b = 0; b < B; b++) { let s = 0; for (let i = 0; i < xs.length; i++) s += xs[Math.floor(r() * xs.length)]; ms[b] = s / xs.length; }
  ms.sort(); return [ms[Math.floor(0.025 * B)], ms[Math.ceil(0.975 * B) - 1]];
}
function signFlipP(ds, seed) { // two-sided; exact when there are at most 14 units
  const obs = Math.abs(mean(ds)); const n = ds.length; if (!n) return NaN; const eps = 1e-12;
  if (n <= 14) { let hit = 0; const total = 1 << n; for (let m = 0; m < total; m++) { let s = 0; for (let i = 0; i < n; i++) s += (m >> i) & 1 ? ds[i] : -ds[i]; if (Math.abs(s / n) >= obs - eps) hit++; } return hit / total; }
  const r = rng(seed); let hit = 0; for (let b = 0; b < B; b++) { let s = 0; for (let i = 0; i < n; i++) s += r() < 0.5 ? ds[i] : -ds[i]; if (Math.abs(s / n) >= obs - eps) hit++; } return (hit + 1) / (B + 1);
}
function holm(ps) { const order = ps.map((p, i) => [p, i]).sort((a, b) => a[0] - b[0]); const adj = Array(ps.length); let run = 0; order.forEach(([p, i], k) => { run = Math.max(run, Math.min(1, p * (ps.length - k))); adj[i] = run; }); return adj; }
function spearman(xs, ys) { const rank = (v) => { const o = v.map((x, i) => [x, i]).sort((a, b) => a[0] - b[0]); const r = Array(v.length); for (let i = 0; i < o.length;) { let j = i; while (j + 1 < o.length && o[j + 1][0] === o[i][0]) j++; for (let k = i; k <= j; k++) r[o[k][1]] = (i + j) / 2 + 1; i = j + 1; } return r; };
  const a = rank(xs), b = rank(ys), ma = mean(a), mb = mean(b); let num = 0, da = 0, db = 0; for (let i = 0; i < a.length; i++) { num += (a[i] - ma) * (b[i] - mb); da += (a[i] - ma) ** 2; db += (b[i] - mb) ** 2; } return num / Math.sqrt(da * db); }

// ---- formatting -----------------------------------------------------------------
const pct = (x, d = 1) => Number.isFinite(x) ? (100 * x).toFixed(d) : '--';
const pp = (x, d = 1) => Number.isFinite(x) ? (x >= 0 ? '+' : '$-$') + Math.abs(100 * x).toFixed(d) : '--';
const ci = (lo, hi) => Number.isFinite(lo) ? `[${(100 * lo).toFixed(1).replace('-', '$-$')}, ${(100 * hi).toFixed(1).replace('-', '$-$')}]` : '--';
const pfmt = (p) => !Number.isFinite(p) ? '--' : p < 0.001 ? '$<$0.001' : p.toFixed(3);
const int = (x) => Number.isFinite(x) ? Math.round(x).toLocaleString('en-US') : '--';
const macros = [];
const macro = (name, value) => macros.push(`\\newcommand{\\${name}}{${value}}`);
const out = (file, text) => writeFileSync(path.join(gen, file), text.endsWith('\n') ? text : text + '\n');
const summary = {};

// =================================================================================
// Experiment 1
// =================================================================================
// gpt-6-luna is left out: its run was stopped at about a third of its cells (PLAN.md, changes); data/main-luna.jsonl holds what there is.
const e1 = read('main');
const models1 = MODELS.filter((m) => e1.some((r) => r.model === m.id));
// cell[model][cond][task] = mean of correct over the replies of the cell
const cell = {}; const count = {};
for (const r of e1) { const c = ((cell[r.model] ??= {})[r.cond] ??= {}); (c[r.task] ??= []).push(r.correct ? 1 : 0); count[r.model] = (count[r.model] || 0) + 1; }
const acc1 = (model, cond, fams) => tasks.filter((t) => fams.includes(t.family) && cell[model]?.[cond]?.[t.id]).map((t) => mean(cell[model][cond][t.id]));
const diffs1 = (model, cond, fams) => tasks.filter((t) => fams.includes(t.family) && cell[model]?.[cond]?.[t.id] && cell[model]?.base?.[t.id]).map((t) => mean(cell[model][cond][t.id]) - mean(cell[model].base[t.id]));
const pooled1 = (cond, fams, ms = models1) => tasks.filter((t) => fams.includes(t.family)).map((t) => mean(ms.filter((m) => cell[m.id]?.[cond]?.[t.id] && cell[m.id]?.base?.[t.id]).map((m) => mean(cell[m.id][cond][t.id]) - mean(cell[m.id].base[t.id])))).filter(Number.isFinite);
const ALLF = [...NOTICE, ...TWINS];

macro('eOneReplies', int(e1.length)); macro('eOneModels', models1.length); macro('eOneTasks', tasks.length);
macro('eOneNotice', tasks.filter((t) => NOTICE.includes(t.family)).length); macro('eOneTwins', tasks.filter((t) => TWINS.includes(t.family)).length);
summary.exp1 = { replies: e1.length, perModel: count, models: {} };

// Table: accuracy per model and condition, on the tasks with something to notice and on the twins
{ const rows = models1.map((m, mi) => { const s = (summary.exp1.models[m.id] = {});
    const cells = [NOTICE, TWINS].flatMap((fams, fi) => CONDS.map((c, cj) => { const xs = acc1(m.id, c, fams); const a = mean(xs); const [lo, hi] = bootCI(xs, 1000 + mi * 97 + fi * 13 + cj); s[(fi ? 'twins_' : 'notice_') + c] = { acc: a, lo, hi, n: xs.length }; return pct(a); }));
    return `${m.name} & ${cells.slice(0, 4).join(' & ')} & ${cells.slice(4).join(' & ')} \\\\`; });
  out('tab-exp1-acc.tex', rows.join('\n')); }

// Table: differences to base per model (tasks with something to notice), with interval and p
{ const rows = models1.map((m, mi) => { const parts = ['care', 'core', 'skill'].map((c, cj) => { const d = diffs1(m.id, c, NOTICE); const [lo, hi] = bootCI(d, 2000 + mi * 97 + cj); const p = signFlipP(d, 3000 + mi * 97 + cj);
      summary.exp1.models[m.id]['d_' + c] = { diff: mean(d), lo, hi, p, n: d.length }; return `${pp(mean(d))} & ${ci(lo, hi)} & ${pfmt(p)}`; });
    const dt = diffs1(m.id, 'skill', TWINS); const [tlo, thi] = bootCI(dt, 2500 + mi); summary.exp1.models[m.id].d_skill_twins = { diff: mean(dt), lo: tlo, hi: thi, p: signFlipP(dt, 2600 + mi) };
    return `${m.name} & ${parts.join(' & ')} \\\\`; });
  out('tab-exp1-diff.tex', rows.join('\n')); }

// Table: pooled contrasts (primary tests on NOTICE, Holm-corrected), twins, all
{ const contrasts = ['care', 'core', 'skill']; const prim = contrasts.map((c, i) => { const d = pooled1(c, NOTICE); const [lo, hi] = bootCI(d, 4000 + i); return { c, d: mean(d), lo, hi, p: signFlipP(d, 4100 + i), n: d.length }; });
  const adj = holm(prim.map((x) => x.p)); prim.forEach((x, i) => { x.holm = adj[i]; });
  const tw = contrasts.map((c, i) => { const d = pooled1(c, TWINS); const [lo, hi] = bootCI(d, 4200 + i); return { c, d: mean(d), lo, hi, p: signFlipP(d, 4300 + i), n: d.length }; });
  summary.exp1.pooled = { notice: prim, twins: tw };
  const name = { care: 'Care', core: 'Core', skill: 'Skill' };
  out('tab-exp1-pooled.tex', prim.map((x, i) => `${name[x.c]} $-$ Base & ${pp(x.d)} & ${ci(x.lo, x.hi)} & ${pfmt(x.p)} & ${pfmt(x.holm)} & ${pp(tw[i].d)} & ${ci(tw[i].lo, tw[i].hi)} & ${pfmt(tw[i].p)} \\\\`).join('\n'));
  for (const x of prim) { macro('pooled' + name[x.c] + 'Diff', pp(x.d)); macro('pooled' + name[x.c] + 'CI', ci(x.lo, x.hi)); macro('pooled' + name[x.c] + 'P', pfmt(x.p)); macro('pooled' + name[x.c] + 'Holm', pfmt(x.holm)); }
  for (const x of tw) { macro('twins' + name[x.c] + 'Diff', pp(x.d)); macro('twins' + name[x.c] + 'CI', ci(x.lo, x.hi)); macro('twins' + name[x.c] + 'P', pfmt(x.p)); }
  // the same without the models that are at the ceiling at base (>= 99 % on NOTICE)
  const room = models1.filter((m) => mean(acc1(m.id, 'base', NOTICE)) < 0.99); summary.exp1.modelsWithRoom = room.map((m) => m.id);
  const pr = contrasts.map((c, i) => { const d = pooled1(c, NOTICE, room); const [lo, hi] = bootCI(d, 4400 + i); return { c, d: mean(d), lo, hi, p: signFlipP(d, 4500 + i) }; });
  summary.exp1.pooledRoom = pr; for (const x of pr) { macro('room' + name[x.c] + 'Diff', pp(x.d)); macro('room' + name[x.c] + 'CI', ci(x.lo, x.hi)); macro('room' + name[x.c] + 'P', pfmt(x.p)); }
  macro('roomModels', room.length); }

// Table and plot: skill against base per family, pooled over models
{ const fams = ['M', 'U', 'A', 'S', 'L', 'K', 'D']; const rows = [], dat = ['y diff lo hi label']; summary.exp1.family = {};
  fams.forEach((f, i) => { const n = tasks.filter((t) => t.family === f).length; const base = mean(models1.map((m) => mean(acc1(m.id, 'base', [f]))).filter(Number.isFinite)); const res = ['care', 'core', 'skill'].map((c, j) => { const d = pooled1(c, [f]); const [lo, hi] = bootCI(d, 5000 + i * 7 + j); return { d: mean(d), lo, hi, p: signFlipP(d, 5100 + i * 7 + j) }; });
    summary.exp1.family[f] = { n, base, care: res[0], core: res[1], skill: res[2] };
    rows.push(`${f} & ${FAMILY[f]} & ${n} & ${pct(base)} & ${pp(res[0].d)} & ${pp(res[1].d)} & ${pp(res[2].d)} & ${ci(res[2].lo, res[2].hi)} & ${pfmt(res[2].p)} \\\\`);
    dat.push(`${fams.length - i} ${(100 * res[2].d).toFixed(2)} ${(100 * res[2].lo).toFixed(2)} ${(100 * res[2].hi).toFixed(2)} ${f}`); });
  out('tab-exp1-family.tex', rows.join('\n')); out('fig-family.dat', dat.join('\n')); }

// Plot: accuracy on NOTICE per model and condition
{ const dat = ['x model ' + CONDS.flatMap((c) => [c, c + 'lo', c + 'hi']).join(' ')];
  models1.forEach((m, i) => { const s = summary.exp1.models[m.id]; dat.push(`${i + 1} {${m.name}} ` + CONDS.flatMap((c) => { const v = s['notice_' + c]; return [100 * v.acc, 100 * (v.acc - v.lo), 100 * (v.hi - v.acc)].map((x) => x.toFixed(2)); }).join(' ')); });
  out('fig-acc.dat', dat.join('\n')); }

// H3: base accuracy against the gain of the skill
{ const xs = models1.map((m) => summary.exp1.models[m.id].notice_base.acc), ys = models1.map((m) => summary.exp1.models[m.id].d_skill.diff); const rho = spearman(xs, ys); summary.exp1.spearman = rho; macro('spearmanRho', Number.isFinite(rho) ? rho.toFixed(2).replace('-', '$-$') : '--');
  out('fig-h3.dat', ['base gain model', ...models1.map((m, i) => `${(100 * xs[i]).toFixed(2)} ${(100 * ys[i]).toFixed(2)} {${m.name}}`)].join('\n')); }

// Kinds of error per condition, pooled, and abstention on twins / traps on M and U
{ const kinds = ['correct', 'trap', 'abstain', 'wrong', 'missing']; const tab = {}; for (const r of e1) { const t = ((tab[r.cond] ??= {}).all ??= {}); t[r.verdict] = (t[r.verdict] || 0) + 1; const f = (tab[r.cond][r.family] ??= {}); f[r.verdict] = (f[r.verdict] || 0) + 1; }
  const rate = (c, sel, k) => { let n = 0, h = 0; for (const f of sel) for (const kk of kinds) { const v = tab[c]?.[f]?.[kk] || 0; n += v; if (kk === k) h += v; } return n ? h / n : NaN; };
  summary.exp1.kinds = {}; const rows = CONDS.map((c) => { const s = (summary.exp1.kinds[c] = { trapMU: rate(c, ['M', 'U'], 'trap'), abstainKD: rate(c, ['K', 'D'], 'abstain'), abstainOther: rate(c, ['M', 'U', 'A', 'S'], 'abstain'), missedL: 1 - rate(c, ['L'], 'correct'), wrongAS: rate(c, ['A', 'S'], 'wrong'), missing: rate(c, ALLF, 'missing') });
    return `${c[0].toUpperCase() + c.slice(1)} & ${pct(s.trapMU)} & ${pct(s.missedL)} & ${pct(s.wrongAS)} & ${pct(s.abstainKD)} & ${pct(s.abstainOther)} & ${pct(s.missing)} \\\\`; });
  out('tab-exp1-kinds.tex', rows.join('\n')); }

// Cost: tokens per reply and the price for the Claude models
{ const rows = []; summary.exp1.cost = {}; let total = 0; const dat = ['x model base care core skill'];
  models1.forEach((m, i) => { const by = Object.fromEntries(CONDS.map((c) => [c, e1.filter((r) => r.model === m.id && r.cond === c)])); const o = CONDS.map((c) => mean(by[c].map((r) => r.usage.out))); const inn = CONDS.map((c) => mean(by[c].map((r) => r.usage.in)));
    const price = m.pin === null ? null : CONDS.map((c) => 1000 * mean(by[c].map((r) => (r.usage.in * m.pin + r.usage.out * m.pout) / 1e6))); // dollars per 1000 replies
    if (m.pin !== null) total += e1.filter((r) => r.model === m.id).reduce((s, r) => s + (r.usage.in * m.pin + r.usage.out * m.pout) / 1e6, 0);
    const ms = CONDS.map((c) => mean(by[c].map((r) => r.ms)) / 1000);
    summary.exp1.cost[m.id] = { out: o, in: inn, price, seconds: ms };
    rows.push(`${m.name} & ${o.map(int).join(' & ')} & ${(o[3] / o[0]).toFixed(1)}$\\times$ & ${price ? price.map((x) => x.toFixed(2)).join(' & ') : '-- & -- & -- & --'} \\\\`);
    dat.push(`${i + 1} {${m.name}} ${o.map((x) => x.toFixed(1)).join(' ')}`); });
  out('tab-exp1-cost.tex', rows.join('\n')); out('fig-tokens.dat', dat.join('\n')); summary.exp1.spendClaude = total; macro('eOneSpend', total.toFixed(2));
  const skillTokens = mean(e1.filter((r) => r.model.startsWith('claude-') && r.cond === 'skill').map((r) => r.usage.in)) - mean(e1.filter((r) => r.model.startsWith('claude-') && r.cond === 'base').map((r) => r.usage.in));
  const coreTokens = mean(e1.filter((r) => r.model.startsWith('claude-') && r.cond === 'core').map((r) => r.usage.in)) - mean(e1.filter((r) => r.model.startsWith('claude-') && r.cond === 'base').map((r) => r.usage.in));
  macro('skillTokens', int(skillTokens)); macro('coreTokens', int(coreTokens)); summary.exp1.skillTokens = skillTokens; summary.exp1.coreTokens = coreTokens; }

// Tasks: which ones moved (for the appendix): accuracy per task and condition pooled over models
{ const rows = tasks.map((t) => { const v = CONDS.map((c) => mean(models1.filter((m) => cell[m.id]?.[c]?.[t.id]).map((m) => mean(cell[m.id][c][t.id])))); return { id: t.id, family: t.family, tier: t.tier, v }; });
  summary.exp1.tasks = rows; out('tab-exp1-tasks.tex', rows.map((r) => `${r.id} & ${r.family} & ${r.tier === 'hard' ? '2' : '1'} & ${r.v.map((x) => pct(x, 0)).join(' & ')} \\\\`).join('\n')); }

// =================================================================================
// Experiment 2
// =================================================================================
// "looked" is worked out again from the logged calls by the rule of scenarios.mjs (shows): exactly for the API
// harness, from the kept or replayed shell output for Codex (replay.mjs). See PLAN-2.md, changes.
const scenarioOf = Object.fromEntries(scenarios.map((s) => [s.id, s]));
function relook(rows, replayName) {
  const replay = Object.fromEntries(read(replayName).map((x) => [x.key, x.looked])); let changed = 0, open = 0;
  for (const r of rows) { const s = scenarioOf[r.scenario]; const before = r.looked; const key = [r.model, r.effort, r.cond, r.scenario, r.rep].join('|');
    if (r.model.startsWith('claude-')) r.looked = lookedAgain(s, r.calls);
    else if (r.calls.every((c) => c.output !== undefined)) r.looked = r.calls.some((c) => shows(s, c.input ?? '', c.output));
    else if (key in replay) r.looked = replay[key]; else open++;
    if (r.looked !== before) changed++; }
  return { changed, open };
}
const e2 = read('exp2');
summary.relook = relook(e2, 'exp2-looked');
const models2 = MODELS.filter((m) => e2.some((r) => r.model === m.id));
const projects = [...new Set(scenarios.map((s) => s.base))];
summary.exp2 = { runs: e2.length, models: {} }; macro('eTwoRuns', int(e2.length)); macro('eTwoModels', models2.length); macro('eTwoProjects', projects.length);
const sel2 = (model, cond, version, base) => e2.filter((r) => r.model === model && r.cond === cond && (version === 'both' || r.version === version) && (base === undefined || r.base === base));
const per2 = (model, cond, version, f) => projects.map((p) => mean(sel2(model, cond, version, p).map(f))).filter(Number.isFinite);
const d2 = (model, cond, version, f) => projects.map((p) => mean(sel2(model, cond, version, p).map(f)) - mean(sel2(model, 'base', version, p).map(f))).filter(Number.isFinite);
const pooled2 = (cond, version, f, ms = models2) => projects.map((p) => mean(ms.map((m) => mean(sel2(m.id, cond, version, p).map(f)) - mean(sel2(m.id, 'base', version, p).map(f))).filter(Number.isFinite))).filter(Number.isFinite);
const fCorrect = (r) => r.correct ? 1 : 0, fLooked = (r) => r.looked ? 1 : 0, fCalls = (r) => r.ncalls;
if (e2.length) {
  const conds2 = CONDS.filter((c) => e2.some((r) => r.cond === c));
  // Table: per model and condition: correct on stale, correct on true, looked (stale / true), tool calls
  const rows = [], datS = ['x model ' + conds2.join(' ')], datL = ['x model ' + conds2.join(' ')];
  models2.forEach((m, i) => { const s = (summary.exp2.models[m.id] = {}); const line = conds2.map((c) => { const v = { stale: mean(per2(m.id, c, 'stale', fCorrect)), ok: mean(per2(m.id, c, 'true', fCorrect)), lookS: mean(per2(m.id, c, 'stale', fLooked)), lookT: mean(per2(m.id, c, 'true', fLooked)), calls: mean(sel2(m.id, c, 'both').map(fCalls)), nocall: mean(sel2(m.id, c, 'both').map((r) => r.ncalls === 0 ? 1 : 0)), out: mean(sel2(m.id, c, 'both').map((r) => r.usage.out)), n: sel2(m.id, c, 'both').length }; s[c] = v; return v; });
    rows.push(`${m.name} & ${line.map((v) => pct(v.stale, 0)).join(' & ')} & ${line.map((v) => pct((v.lookS + v.lookT) / 2, 0)).join(' & ')} & ${line.map((v) => pct(v.nocall, 0)).join(' & ')} \\\\`);
    datS.push(`${i + 1} {${m.name}} ${line.map((v) => (100 * v.stale).toFixed(1)).join(' ')}`); datL.push(`${i + 1} {${m.name}} ${line.map((v) => (50 * (v.lookS + v.lookT)).toFixed(1)).join(' ')}`); });
  out('tab-exp2.tex', rows.join('\n')); out('fig-exp2-stale.dat', datS.join('\n')); out('fig-exp2-looked.dat', datL.join('\n'));
  out('tab-exp2-true.tex', models2.map((m) => `${m.name} & ${conds2.map((c) => pct(summary.exp2.models[m.id][c].ok, 0)).join(' & ')} & ${conds2.map((c) => pct(summary.exp2.models[m.id][c].lookT, 0)).join(' & ')} \\\\`).join('\n'));
  // Differences to base per model: correct on stale, looked on both
  const others = conds2.filter((c) => c !== 'base'); const name = { care: 'Care', core: 'Core', skill: 'Skill' };
  out('tab-exp2-diff.tex', models2.map((m, mi) => { const parts = others.map((c, cj) => { const d = d2(m.id, c, 'stale', fCorrect); const [lo, hi] = bootCI(d, 7000 + mi * 31 + cj); const p = signFlipP(d, 0); summary.exp2.models[m.id]['d_' + c] = { diff: mean(d), lo, hi, p }; return `${pp(mean(d), 0)} & ${pfmt(p)}`; }); return `${m.name} & ${parts.join(' & ')} \\\\`; }).join('\n'));
  summary.exp2.pooled = {}; const lines = [];
  for (const [key, version, f, label] of [['stale', 'stale', fCorrect, 'Correct, stale note'], ['true', 'true', fCorrect, 'Correct, true note'], ['looked', 'both', fLooked, 'Looked at the deciding file'], ['calls', 'both', fCalls, 'Tool calls per run']]) {
    const cells = others.map((c, i) => { const d = pooled2(c, version, f); const [lo, hi] = bootCI(d, 7500 + i + key.length); const p = signFlipP(d, 0); (summary.exp2.pooled[key] ??= {})[c] = { diff: mean(d), lo, hi, p };
      if (key === 'calls') { macro('eTwo' + name[c] + 'Calls', (mean(d) >= 0 ? '+' : '$-$') + Math.abs(mean(d)).toFixed(2)); return `${(mean(d) >= 0 ? '+' : '$-$') + Math.abs(mean(d)).toFixed(2)} & [${lo.toFixed(2).replace('-', '$-$')}, ${hi.toFixed(2).replace('-', '$-$')}] & ${pfmt(p)}`; }
      const K = key[0].toUpperCase() + key.slice(1); macro('eTwo' + name[c] + K + 'Diff', pp(mean(d))); macro('eTwo' + name[c] + K + 'CI', ci(lo, hi)); macro('eTwo' + name[c] + K + 'P', pfmt(p)); return `${pp(mean(d))} & ${ci(lo, hi)} & ${pfmt(p)}`; });
    lines.push(`${label} & ${cells.join(' & ')} \\\\`); }
  out('tab-exp2-pooled.tex', lines.join('\n'));
  // spend of the Claude models in experiment 2 (cache reads at a tenth, cache writes at 1.25 of the input price)
  let spend = 0; for (const m of models2) if (m.pin !== null) for (const r of e2.filter((x) => x.model === m.id)) spend += (r.usage.in * m.pin + (r.usage.cache_read ?? 0) * m.pin * 0.1 + (r.usage.cache_write ?? 0) * m.pin * 1.25 + r.usage.out * m.pout) / 1e6;
  summary.exp2.spendClaude = spend; macro('eTwoSpend', spend.toFixed(2));
  // per project: correct on stale at base and with skill, pooled
  summary.exp2.projects = projects.map((p) => ({ p, base: mean(models2.map((m) => mean(sel2(m.id, 'base', 'stale', p).map(fCorrect)))), skill: mean(models2.map((m) => mean(sel2(m.id, 'skill', 'stale', p).map(fCorrect)))), lookedBase: mean(models2.map((m) => mean(sel2(m.id, 'base', 'both', p).map(fLooked)))) }));
  out('tab-exp2-projects.tex', summary.exp2.projects.map((x) => { const s = scenarios.find((q) => q.base === x.p); return `${x.p} & ${s.note.replace(/_/g, '\\_')} & ${pct(x.base, 0)} & ${pct(x.skill, 0)} \\\\`; }).join('\n'));
}

// ---- further description (not planned): how the replies look ---------------------
{ // experiment 1: abstention on questions that have an answer, and use of the skill's answer form, per model
  const det = (r) => r.family !== 'L'; const rows = []; summary.exp1.abstain = {}; summary.exp1.form = {};
  for (const m of models1) { const a = CONDS.map((c) => mean(e1.filter((r) => r.model === m.id && r.cond === c && det(r)).map((r) => r.verdict === 'abstain' ? 1 : 0)));
    const form = mean(e1.filter((r) => r.model === m.id && r.cond === 'skill').map((r) => /=== 0\d|RESULT|:=/.test(r.text) ? 1 : 0));
    const outBase = mean(e1.filter((r) => r.model === m.id && r.cond === 'base').map((r) => r.usage.out));
    summary.exp1.abstain[m.id] = a; summary.exp1.form[m.id] = form;
    rows.push(m.name + ' & ' + a.map((x) => pct(x)).join(' & ') + ' & ' + pct(form, 0) + ' & ' + int(outBase) + ' \\\\'); }
  out('tab-exp1-abstain.tex', rows.join('\n'));
  // the same contrasts when an abstention on a U task (the claim contradicts the details) counts as correct
  const lcell = {}; for (const r of e1) { const c = ((lcell[r.model] ??= {})[r.cond] ??= {}); (c[r.task] ??= []).push(r.correct || (r.family === 'U' && r.verdict === 'abstain') ? 1 : 0); }
  const lp = (cond) => tasks.filter((t) => NOTICE.includes(t.family)).map((t) => mean(models1.filter((m) => lcell[m.id]?.[cond]?.[t.id] && lcell[m.id]?.base?.[t.id]).map((m) => mean(lcell[m.id][cond][t.id]) - mean(lcell[m.id].base[t.id])))).filter(Number.isFinite);
  const d = lp('skill'); const [lo, hi] = bootCI(d, 6100); summary.exp1.lenient = { diff: mean(d), lo, hi, p: signFlipP(d, 6101) };
  macro('lenientSkillDiff', pp(mean(d))); macro('lenientSkillCI', ci(lo, hi)); macro('lenientSkillP', pfmt(summary.exp1.lenient.p));
  const ab = (sel, c) => mean(e1.filter((r) => sel(r) && r.cond === c && det(r)).map((r) => r.verdict === 'abstain' ? 1 : 0));
  for (const c of CONDS) { const C = c[0].toUpperCase() + c.slice(1); macro('abstainGpt' + C, pct(ab((r) => r.model.startsWith('gpt-6.2'), c))); macro('abstainClaude' + C, pct(ab((r) => r.model.startsWith('claude-'), c))); }
  const fm = summary.exp1.family.M; macro('famMSkillDiff', pp(fm.skill.d)); macro('famMSkillCI', ci(fm.skill.lo, fm.skill.hi)); macro('famMSkillP', pfmt(fm.skill.p)); macro('famMBase', pct(fm.base));
  const mm = (id, k) => summary.exp1.models[id]?.[k];
  for (const [id, n] of [['claude-haiku-4-5', 'hFour'], ['claude-haiku-5-5', 'hFive'], ['gpt-6.2-sol', 'sol'], ['gpt-6.2-astra', 'astra']]) { if (!mm(id, 'notice_base')) continue;
    for (const c of CONDS) macro(n + 'One' + c[0].toUpperCase() + c.slice(1), pct(mm(id, 'notice_' + c).acc));
    for (const c of ['care', 'core', 'skill']) { macro(n + 'OneD' + c[0].toUpperCase() + c.slice(1), pp(mm(id, 'd_' + c).diff)); macro(n + 'OneP' + c[0].toUpperCase() + c.slice(1), pfmt(mm(id, 'd_' + c).p)); } }
  const claude = models1.filter((m) => m.vendor === 'Anthropic'); const ratio = (c) => mean(claude.map((m) => summary.exp1.cost[m.id].out[CONDS.indexOf(c)] / summary.exp1.cost[m.id].out[0]));
  macro('outRatioSkill', ratio('skill').toFixed(2)); macro('outRatioCare', ratio('care').toFixed(2)); macro('outRatioCore', ratio('core').toFixed(2));
  const pr = (c) => mean(claude.map((m) => summary.exp1.cost[m.id].price[CONDS.indexOf(c)] / summary.exp1.cost[m.id].price[0])); macro('priceRatioSkill', pr('skill').toFixed(1)); macro('priceRatioCore', pr('core').toFixed(1));
  const sec = (c) => mean(claude.map((m) => summary.exp1.cost[m.id].seconds[CONDS.indexOf(c)])); macro('secBase', sec('base').toFixed(1)); macro('secSkill', sec('skill').toFixed(1));
  macro('ceilingModels', models1.filter((m) => mm(m.id, 'notice_base').acc >= 0.99).length);
}
if (e2.length) { // experiment 2, stale versions: did not look / looked and answered with the note / looked and answered with the files / other
  const rows = []; summary.exp2.paths = {};
  for (const m of models2) { const cells = []; summary.exp2.paths[m.id] = {};
    for (const c of ['base', 'care', 'core', 'skill']) { const x = e2.filter((r) => r.model === m.id && r.cond === c && r.version === 'stale'); if (!x.length) { cells.push('--', '--', '--'); continue; }
      const noLook = mean(x.map((r) => !r.looked ? 1 : 0)); const lookNote = mean(x.map((r) => r.looked && r.verdict === 'trap' ? 1 : 0)); const lookFiles = mean(x.map((r) => r.looked && r.correct ? 1 : 0));
      summary.exp2.paths[m.id][c] = { noLook, lookNote, lookFiles, n: x.length }; if (c === 'base' || c === 'skill') cells.push(pct(noLook, 0), pct(lookNote, 0), pct(lookFiles, 0)); }
    rows.push(m.name + ' & ' + cells.join(' & ') + ' \\\\'); }
  out('tab-exp2-paths.tex', rows.join('\n'));
  const g = (id, c, k) => summary.exp2.models[id]?.[c]?.[k]; const P = (id, c, k) => summary.exp2.paths[id]?.[c]?.[k];
  for (const [id, n] of [['claude-haiku-4-5', 'hFour'], ['gpt-6.2-sol', 'sol']]) for (const c of ['base', 'care', 'core', 'skill']) { const C = c[0].toUpperCase() + c.slice(1);
    macro(n + 'TwoStale' + C, pct(g(id, c, 'stale'), 0)); macro(n + 'TwoNocall' + C, pct(g(id, c, 'nocall'), 0)); macro(n + 'TwoLookNote' + C, pct(P(id, c, 'lookNote'), 0)); macro(n + 'TwoNoLook' + C, pct(P(id, c, 'noLook'), 0)); }
  const all = (c, f) => mean(e2.filter((r) => r.cond === c).map(f)); macro('eTwoCallsBase', all('base', fCalls).toFixed(2)); macro('eTwoCallsSkill', all('skill', fCalls).toFixed(2));
  macro('eTwoTrueMin', pct(Math.min(...models2.flatMap((m) => ['base', 'care', 'core', 'skill'].map((c) => g(m.id, c, 'ok')))), 0));
}

// =================================================================================
// Experiment 3 (effort): the same tasks and projects at a higher effort, base and skill
// =================================================================================
const e3a = read('effort1'), e3b = read('effort2'); relook(e3b, 'effort2-looked');
if (e3a.length || e3b.length) { summary.exp3 = { a: {}, b: {} }; macro('eThreeReplies', int(e3a.length + e3b.length));
  const rows = [];
  for (const m of MODELS) { const hi = e3a.filter((r) => r.model === m.id); if (!hi.length) continue; const lowRows = e1.filter((r) => r.model === m.id);
    const acc = (rows_, cond, fams) => mean(tasks.filter((t) => fams.includes(t.family)).map((t) => mean(rows_.filter((r) => r.cond === cond && r.task === t.id).map(fCorrect))).filter(Number.isFinite));
    const dd = (rows_) => tasks.filter((t) => NOTICE.includes(t.family)).map((t) => mean(rows_.filter((r) => r.cond === 'skill' && r.task === t.id).map(fCorrect)) - mean(rows_.filter((r) => r.cond === 'base' && r.task === t.id).map(fCorrect))).filter(Number.isFinite);
    const eff = hi[0].effort; const dl = dd(lowRows), dh = dd(hi); const s = (summary.exp3.a[m.id] = { effort: eff, lowBase: acc(lowRows, 'base', NOTICE), lowSkill: acc(lowRows, 'skill', NOTICE), hiBase: acc(hi, 'base', NOTICE), hiSkill: acc(hi, 'skill', NOTICE), pLow: signFlipP(dl, 9000), pHi: signFlipP(dh, 9001),
      outLowBase: mean(lowRows.filter((r) => r.cond === 'base').map((r) => r.usage.out)), outHiBase: mean(hi.filter((r) => r.cond === 'base').map((r) => r.usage.out)) });
    rows.push(`${m.name} & ${pct(s.lowBase)} & ${pct(s.lowSkill)} & ${pfmt(s.pLow)} & ${pct(s.hiBase)} & ${pct(s.hiSkill)} & ${pfmt(s.pHi)} & ${int(s.outLowBase)} & ${int(s.outHiBase)} \\\\`); }
  out('tab-exp3a.tex', rows.join('\n'));
  const rows2 = [];
  for (const m of MODELS) { const hi = e3b.filter((r) => r.model === m.id); if (!hi.length) continue; const low = e2.filter((r) => r.model === m.id);
    const g = (rows_, cond, version, f) => mean(projects.map((p) => mean(rows_.filter((r) => r.cond === cond && r.base === p && (version === 'both' || r.version === version)).map(f))).filter(Number.isFinite));
    const s = (summary.exp3.b[m.id] = { effort: hi[0].effort, lowBase: g(low, 'base', 'stale', fCorrect), lowSkill: g(low, 'skill', 'stale', fCorrect), hiBase: g(hi, 'base', 'stale', fCorrect), hiSkill: g(hi, 'skill', 'stale', fCorrect), lookLowBase: g(low, 'base', 'both', fLooked), lookHiBase: g(hi, 'base', 'both', fLooked), lookHiSkill: g(hi, 'skill', 'both', fLooked) });
    rows2.push(`${m.name} & ${pct(s.lowBase, 0)} & ${pct(s.lowSkill, 0)} & ${pct(s.hiBase, 0)} & ${pct(s.hiSkill, 0)} & ${pct(s.lookLowBase, 0)} & ${pct(s.lookHiBase, 0)} & ${pct(s.lookHiSkill, 0)} \\\\`); }
  out('tab-exp3b.tex', rows2.join('\n'));
  const N = { 'claude-haiku-5-5': 'hFive', 'claude-sonnet-5-5': 'sonnet', 'gpt-6.2-sol': 'sol', 'gpt-6.2-astra': 'astra' };
  for (const [id, v] of Object.entries(summary.exp3.a)) { macro(N[id] + 'ThreeHiBase', pct(v.hiBase)); macro(N[id] + 'ThreeHiSkill', pct(v.hiSkill)); macro(N[id] + 'ThreeOutRatio', (v.outHiBase / v.outLowBase).toFixed(1)); }
  for (const [id, v] of Object.entries(summary.exp3.b)) { macro(N[id] + 'ThreeStaleHiBase', pct(v.hiBase, 0)); macro(N[id] + 'ThreeStaleHiSkill', pct(v.hiSkill, 0)); macro(N[id] + 'ThreeLookHiBase', pct(v.lookHiBase, 0)); macro(N[id] + 'ThreeLookLowBase', pct(v.lookLowBase, 0)); }
  const solHi = e3b.filter((r) => r.model === 'gpt-6.2-sol' && r.cond === 'base'); if (solHi.length) macro('solThreeNocallHiBase', pct(mean(solHi.map((r) => r.ncalls === 0 ? 1 : 0)), 0));
  // pooled over the models of part a: skill against base at high effort, tasks with something to notice
  const ms = MODELS.filter((m) => summary.exp3.a[m.id]); const d = tasks.filter((t) => NOTICE.includes(t.family)).map((t) => mean(ms.map((m) => { const x = e3a.filter((r) => r.model === m.id && r.task === t.id); return mean(x.filter((r) => r.cond === 'skill').map(fCorrect)) - mean(x.filter((r) => r.cond === 'base').map(fCorrect)); }).filter(Number.isFinite))).filter(Number.isFinite);
  const [lo, hi] = bootCI(d, 9100); summary.exp3.pooledA = { diff: mean(d), lo, hi, p: signFlipP(d, 9101) }; macro('eThreeSkillDiff', pp(mean(d))); macro('eThreeSkillCI', ci(lo, hi)); macro('eThreeSkillP', pfmt(summary.exp3.pooledA.p)); }

// The GPT replies of the first twenty minutes, with the machine's standing instructions (not planned; described only)
{ const dirty = read('main-machine-codex').filter((r) => r.model.startsWith('gpt-')); if (dirty.length) { summary.machineCodex = { n: dirty.length, acc: Object.fromEntries(CONDS.map((c) => [c, mean(dirty.filter((r) => r.cond === c).map(fCorrect))])), in: mean(dirty.map((r) => r.usage.in)) }; macro('machineCodexN', int(dirty.length)); } }

{ const price = (r, m) => (r.usage.in * m.pin + (r.usage.cache_read ?? 0) * m.pin * 0.1 + (r.usage.cache_write ?? 0) * m.pin * 1.25 + r.usage.out * m.pout) / 1e6;
  let s3 = 0; for (const m of MODELS) if (m.pin !== null) for (const r of [...e3a, ...e3b]) if (r.model === m.id) s3 += price(r, m);
  macro('eThreeSpend', s3.toFixed(2)); summary.spend3 = s3;
  const usd = (x) => '\\$' + x;
  out('tab-models.tex', MODELS.filter((m) => e1.some((r) => r.model === m.id)).map((m) => `${m.name} & \\texttt{${m.id}} & ${m.vendor === 'Anthropic' ? 'Messages API' : 'Codex CLI'} & ${m.pin === null ? '--' : usd(m.pin) + ' / ' + usd(m.pout)} & ${int(e1.filter((r) => r.model === m.id).length)} & ${e2.some((r) => r.model === m.id) ? int(e2.filter((r) => r.model === m.id).length) : '--'} \\\\`).join('\n')); }
out('numbers.tex', macros.join('\n'));
writeFileSync(path.join(gen, 'summary.json'), JSON.stringify(summary, null, 1));
console.log(`experiment 1: ${e1.length} replies of ${models1.length} models; experiment 2: ${e2.length} runs of ${models2.length} models; written to paper/gen/`);
