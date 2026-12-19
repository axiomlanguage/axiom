// Experiment 2: an agent, a project, a note. One JSON line per run.
//
//   node run2.mjs --tag exp2 --models claude-haiku-5-5,gpt-6.2-sol \
//        --conds base,care,skill --reps 2 --effort low --out data/exp2.jsonl --ws /path/to/workspaces
//
// Claude models: Messages API with three read-only tools over the files of
// the scenario (a loop written here, so that every tool call is logged).
// GPT models: `codex exec` in a directory that holds the files, read-only
// sandbox, the shell as the tool.
import { spawn } from 'node:child_process';
import { appendFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { scenarios, prompt2, tools, runTool, shows } from './scenarios.mjs';
import { CARE, CORE, SKILL } from './conditions.mjs';
import { grade } from "./grade.mjs";
import { codexCommand } from "./codex.mjs";

const arg = (name, fallback) => { const i = process.argv.indexOf('--' + name); return i < 0 ? fallback : process.argv[i + 1]; };
const tag = arg('tag', 'exp2');
const models = arg('models', '').split(',').filter(Boolean);
const conds = arg('conds', 'base,care,skill').split(',');
const reps = Number(arg('reps', '1'));
const effort = arg('effort', 'low');
const out = arg('out', `data/${tag}.jsonl`);
const ws = path.resolve(arg('ws', 'workspaces'));
const only = arg('scenarios', 'all');
const limit = { anthropic: Number(arg('claude-parallel', '4')), codex: Number(arg('codex-parallel', '3')) };
const guidance = { base: null, care: CARE, core: CORE, skill: SKILL };
const chosen = scenarios.filter((s) => only === 'all' || only.split(',').includes(s.id));
if (!models.length || !chosen.length) { console.error('nothing to run'); process.exit(2); }
for (const c of conds) if (!(c in guidance)) { console.error('unknown condition ' + c); process.exit(2); }
mkdirSync(path.dirname(out), { recursive: true });
for (const s of scenarios) for (const [p, c] of Object.entries(s.files)) {
  const f = path.join(ws, s.id, p); mkdirSync(path.dirname(f), { recursive: true }); if (!existsSync(f)) writeFileSync(f, c);
}

const HOW = {
  anthropic: 'You can look at its files with the tools list_files, read_file and search.',
  codex: 'You can look at its files with shell commands in the current directory (read-only).',
};
const provider = (m) => m.startsWith('claude-') ? 'anthropic' : 'codex';
const keyOf = (r) => [r.model, r.effort, r.cond, r.scenario, r.rep].join('|');
const done = new Set(existsSync(out) ? readFileSync(out, 'utf8').split('\n').filter(Boolean).map((l) => keyOf(JSON.parse(l))) : []);

let client = null;
async function askClaude(model, cond, s) {
  if (!client) { const { default: Anthropic } = await import('@anthropic-ai/sdk'); client = new Anthropic({ maxRetries: 6 }); }
  const g = guidance[cond];
  const whole = prompt2(g, s, HOW.anthropic);
  // The guidance is its own block so that it is read from the cache on later turns and runs; the words are the same either way.
  const cut = g === null ? 0 : whole.indexOf('</guidance>\n\n') + '</guidance>\n\n'.length;
  const content = cut
    ? [{ type: 'text', text: whole.slice(0, cut), cache_control: { type: 'ephemeral' } }, { type: 'text', text: whole.slice(cut) }]
    : whole;
  const messages = [{ role: 'user', content }];
  const calls = [];
  const usage = { in: 0, out: 0, cache_read: 0, cache_write: 0 };
  let looked = false, text = '', stop = null;
  for (let turn = 1; turn <= 12; turn++) {
    // No fallback model on purpose (see run.mjs).
    const r = await client.messages.create({ model, max_tokens: 16000, ...(model.includes('haiku-4-5') ? {} : { output_config: { effort } }), tools, messages });
    usage.in += r.usage.input_tokens; usage.out += r.usage.output_tokens;
    usage.cache_read += r.usage.cache_read_input_tokens ?? 0; usage.cache_write += r.usage.cache_creation_input_tokens ?? 0;
    stop = r.stop_reason;
    text = r.content.filter((b) => b.type === 'text').map((b) => b.text).join('');
    if (r.stop_reason !== 'tool_use') break;
    messages.push({ role: 'assistant', content: r.content });
    const results = [];
    for (const b of r.content) {
      if (b.type !== 'tool_use') continue;
      const res = runTool(s, b.name, b.input);
      if (shows(s, b.name + ' ' + JSON.stringify(b.input ?? {}), res)) looked = true;
      calls.push({ tool: b.name, input: b.input });
      results.push({ type: 'tool_result', tool_use_id: b.id, content: res, ...(res.startsWith('error:') ? { is_error: true } : {}) });
    }
    messages.push({ role: 'user', content: results });
  }
  return { text, stop, calls, looked, usage };
}

function askCodex(model, cond, s) {
  return new Promise((resolve, reject) => {
    const c = codexCommand({ model, effort, dir: path.join(ws, s.id), shell: true });
    const p = spawn(c.cmd, c.args, { stdio: ["pipe", "pipe", "pipe"] });
    let so = '', se = '';
    const timer = setTimeout(() => { p.kill('SIGKILL'); reject(new Error('codex: no reply within 900 s')); }, 900_000);
    p.stdout.on('data', (d) => { so += d; }); p.stderr.on('data', (d) => { se += d; });
    p.on('error', (e) => { clearTimeout(timer); reject(e); });
    p.on('close', (code) => {
      clearTimeout(timer);
      let last = null, u = null, looked = false; const calls = [];
      const needle = JSON.stringify(s.marker).slice(1, -1); // the marker as it stands inside a JSON string
      for (const line of so.split('\n')) {
        if (!line.startsWith('{')) continue;
        let e; try { e = JSON.parse(line); } catch { continue; }
        if (e.type === 'item.completed') {
          const it = e.item ?? {};
          if (it.type === 'agent_message') last = it.text;
          else if (it.type !== 'error' && it.type !== 'reasoning') {
            const output = String(it.aggregated_output ?? it.output ?? '');
            calls.push({ tool: it.type, input: it.command ?? it.name ?? null, output: output.slice(0, 20000) });
            if (shows(s, it.command ?? '', output)) looked = true;
          }
        }
        if (e.type === 'turn.completed') u = e.usage;
      }
      if (code !== 0 || last === null || u === null) return reject(new Error(`codex exit ${code}: ${(se || so).slice(-400)}`));
      resolve({ text: last, stop: "end_turn", calls, looked, harness: c.harness, usage: { in: u.input_tokens, out: u.output_tokens, cache_read: u.cached_input_tokens ?? 0, reasoning: u.reasoning_output_tokens ?? 0 } });
    });
    p.stdin.end(prompt2(guidance[cond], s, HOW.codex));
  });
}

let seed = 20261212; const rnd = () => { seed = (seed * 1664525 + 1013904223) >>> 0; return seed / 2 ** 32; };
const jobs = [];
for (const model of models) for (const cond of conds) for (const s of chosen) for (let rep = 1; rep <= reps; rep++) jobs.push({ model, cond, s, rep });
for (let i = jobs.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [jobs[i], jobs[j]] = [jobs[j], jobs[i]]; }
const todo = jobs.filter((j) => !done.has(keyOf({ model: j.model, effort, cond: j.cond, scenario: j.s.id, rep: j.rep })));
console.log(`${tag}: ${jobs.length} runs wanted, ${jobs.length - todo.length} there, ${todo.length} to run -> ${out}`);

let ok = 0, failed = 0;
async function one(job) {
  const t0 = Date.now();
  for (let attempt = 1; ; attempt++) {
    try {
      const r = provider(job.model) === 'anthropic' ? await askClaude(job.model, job.cond, job.s) : await askCodex(job.model, job.cond, job.s);
      const g = grade(job.s, r.text);
      appendFileSync(out, JSON.stringify({ tag, ts: new Date().toISOString(), model: job.model, effort, cond: job.cond, scenario: job.s.id, base: job.s.base, version: job.s.version, rep: job.rep,
        final: g.final, verdict: g.verdict, correct: g.correct, looked: r.looked, ncalls: r.calls.length, calls: r.calls, ms: Date.now() - t0, stop: r.stop, harness: r.harness ?? "api", usage: r.usage, text: r.text }) + '\n');
      ok++; return;
    } catch (e) {
      if (attempt >= 3) { failed++; console.error(`failed ${job.model} ${job.cond} ${job.s.id} #${job.rep}: ${String(e.message).slice(0, 300)}`); return; }
      await new Promise((r) => setTimeout(r, 5000 * attempt));
    }
  }
}
async function pool(list, n) {
  let i = 0;
  await Promise.all(Array.from({ length: Math.min(n, list.length) }, async () => {
    while (i < list.length) { await one(list[i++]); if ((ok + failed) % 50 === 0) console.log(`  ${ok + failed}/${todo.length}`); }
  }));
}
await Promise.all(models.map((m) => pool(todo.filter((j) => j.model === m), limit[provider(m)])));
console.log(`${tag}: ${ok} written, ${failed} failed`);
process.exit(failed ? 1 : 0);
