// Runs tasks x conditions x models x repetitions and appends one JSON line
// per reply to the output file. A line that is already there is not run
// again, so a stopped run goes on where it stopped.
//
//   node run.mjs --tag main --models claude-haiku-5-5,gpt-6-luna \
//        --conds base,care,core,skill --reps 2 --effort low --out data/main.jsonl
//
// Claude models go through the Anthropic API (key from the environment, no
// tools, no system prompt). GPT models go through `codex exec` with the
// sign-in of the machine; the reply is the last agent message.
import { spawn } from 'node:child_process';
import { appendFileSync, existsSync, mkdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { tasks } from './tasks.mjs';
import { conditions, prompt } from './conditions.mjs';
import { grade } from "./grade.mjs";
import { codexCommand } from "./codex.mjs";

const arg = (name, fallback) => { const i = process.argv.indexOf('--' + name); return i < 0 ? fallback : process.argv[i + 1]; };
const tag = arg('tag', 'run');
const models = arg('models', '').split(',').filter(Boolean);
const conds = arg('conds', conditions.join(',')).split(',');
const reps = Number(arg('reps', '1'));
const effort = arg('effort', 'low');
const out = arg('out', `data/${tag}.jsonl`);
const only = arg('tasks', 'all');
const families = arg('families', 'all');
const limit = { anthropic: Number(arg("claude-parallel", "5")), codex: Number(arg("codex-parallel", "3")) };
const emptyDir = arg('codex-dir', path.resolve('codex-empty'));
const chosen = tasks.filter((t) => (only === 'all' || only.split(',').includes(t.id)) && (families === 'all' || families.includes(t.family)));
if (!models.length || !chosen.length) { console.error('nothing to run: give --models, and tasks that exist'); process.exit(2); }
for (const c of conds) if (!conditions.includes(c)) { console.error('unknown condition ' + c); process.exit(2); }

mkdirSync(path.dirname(out), { recursive: true }); mkdirSync(emptyDir, { recursive: true });
const keyOf = (r) => [r.model, r.effort, r.cond, r.task, r.rep].join('|');
const done = new Set(existsSync(out) ? readFileSync(out, 'utf8').split('\n').filter(Boolean).map((l) => keyOf(JSON.parse(l))) : []);

const provider = (m) => m.startsWith('claude-') ? 'anthropic' : 'codex';
let client = null;
async function askClaude(model, text) {
  if (!client) { const { default: Anthropic } = await import('@anthropic-ai/sdk'); client = new Anthropic({ maxRetries: 6 }); }
  // No fallback model on purpose: a reply from another model would be counted for this one. A refusal is recorded as such.
  // Claude Haiku 4.5 takes no effort setting and runs without extended thinking: it is the weakest model of the study.
  const r = await client.messages.create({ model, max_tokens: 16000, ...(model.includes("haiku-4-5") ? {} : { output_config: { effort } }), messages: [{ role: 'user', content: text }] });
  return { text: r.content.filter((b) => b.type === 'text').map((b) => b.text).join(''), stop: r.stop_reason, tools: 0,
    usage: { in: r.usage.input_tokens, out: r.usage.output_tokens, cache_read: r.usage.cache_read_input_tokens ?? 0 } };
}

function askCodex(model, text) {
  return new Promise((resolve, reject) => {
    const c = codexCommand({ model, effort, dir: emptyDir, shell: false });
    const p = spawn(c.cmd, c.args, { stdio: ["pipe", "pipe", "pipe"] });
    let so = '', se = ''; const timer = setTimeout(() => { p.kill('SIGKILL'); reject(new Error('codex: no reply within 600 s')); }, 600_000);
    p.stdout.on('data', (d) => { so += d; }); p.stderr.on('data', (d) => { se += d; });
    p.on('error', (e) => { clearTimeout(timer); reject(e); });
    p.on('close', (code) => { clearTimeout(timer);
      let last = null, usage = null, tools = 0; const kinds = [];
      for (const line of so.split('\n')) { if (!line.startsWith('{')) continue; let e; try { e = JSON.parse(line); } catch { continue; }
        if (e.type === 'item.completed') { const k = e.item?.type; if (k === 'agent_message') last = e.item.text; else if (k !== 'error' && k !== 'reasoning') { tools++; kinds.push(k); } }
        if (e.type === 'turn.completed') usage = e.usage; }
      if (code !== 0 || last === null || usage === null) return reject(new Error(`codex exit ${code}: ${(se || so).slice(-400)}`));
      resolve({ text: last, stop: "end_turn", tools, tool_kinds: kinds, harness: c.harness,
        usage: { in: usage.input_tokens, out: usage.output_tokens, cache_read: usage.cached_input_tokens ?? 0, reasoning: usage.reasoning_output_tokens ?? 0 } }); });
    p.stdin.end(text);
  });
}

// Jobs in a fixed shuffled order, so that conditions are spread over the time of the run.
let seed = 20261211; const rnd = () => { seed = (seed * 1664525 + 1013904223) >>> 0; return seed / 2 ** 32; };
const jobs = [];
for (const model of models) for (const cond of conds) for (const task of chosen) for (let rep = 1; rep <= reps; rep++) jobs.push({ model, cond, task, rep });
for (let i = jobs.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [jobs[i], jobs[j]] = [jobs[j], jobs[i]]; }
const todo = jobs.filter((j) => !done.has(keyOf({ model: j.model, effort, cond: j.cond, task: j.task.id, rep: j.rep })));
console.log(`${tag}: ${jobs.length} replies wanted, ${jobs.length - todo.length} there, ${todo.length} to run -> ${out}`);

let ok = 0, failed = 0;
async function one(job) {
  const text = prompt(job.cond, job.task); const t0 = Date.now();
  for (let attempt = 1; ; attempt++) {
    try {
      const r = provider(job.model) === 'anthropic' ? await askClaude(job.model, text) : await askCodex(job.model, text);
      const g = grade(job.task, r.text);
      appendFileSync(out, JSON.stringify({ tag, ts: new Date().toISOString(), model: job.model, effort, cond: job.cond, task: job.task.id, family: job.task.family, rep: job.rep,
        final: g.final, verdict: g.verdict, correct: g.correct, ms: Date.now() - t0, stop: r.stop, tools: r.tools, tool_kinds: r.tool_kinds, harness: r.harness ?? "api", usage: r.usage, text: r.text }) + '\n');
      ok++; return;
    } catch (e) {
      if (attempt >= 3) { failed++; console.error(`failed ${job.model} ${job.cond} ${job.task.id} #${job.rep}: ${String(e.message).slice(0, 300)}`); return; }
      await new Promise((r) => setTimeout(r, 5000 * attempt));
    }
  }
}
async function pool(list, n) { let i = 0; await Promise.all(Array.from({ length: Math.min(n, list.length) }, async () => { while (i < list.length) { const job = list[i++]; await one(job); if ((ok + failed) % 50 === 0) console.log(`  ${ok + failed}/${todo.length}`); } })); }
// One pool per model: a slow or rate-limited model does not hold up the others.
await Promise.all(models.map((m) => pool(todo.filter((j) => j.model === m), limit[provider(m)])));
console.log(`${tag}: ${ok} written, ${failed} failed`);
process.exit(failed ? 1 : 0);
