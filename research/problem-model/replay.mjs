// Works out "looked" again for the Codex runs of experiment 2 whose tool
// output was not kept: each logged shell command is run once more in the
// project's directory inside a read-only mount view without network, and its
// output is given to the same rule as in run2.mjs (scenarios.mjs, shows).
// Writes one line per run: the run's key, looked, and the outputs.
//
//   node replay.mjs data/exp2.jsonl /path/to/workspaces data/exp2-looked.jsonl
import { spawnSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { scenarios, shows } from './scenarios.mjs';

const [, , file, ws, out] = process.argv;
const byId = Object.fromEntries(scenarios.map((s) => [s.id, s]));
const rows = readFileSync(file, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l)).filter((r) => r.harness !== 'api');
const lines = []; let changed = 0;
for (const r of rows) {
  const s = byId[r.scenario]; let looked = false; const outputs = [];
  for (const c of r.calls) {
    let output = c.output;
    if (output === undefined) {
      const p = spawnSync('bwrap', ['--ro-bind', '/', '/', '--dev', '/dev', '--proc', '/proc', '--unshare-net', '--chdir', path.join(ws, s.id), 'bash', '-c', String(c.input ?? 'true')], { encoding: 'utf8', timeout: 20000, maxBuffer: 4 << 20, stdio: ['ignore', 'pipe', 'pipe'] });
      output = (p.stdout ?? '') + (p.stderr ?? '');
    }
    outputs.push(output.slice(0, 20000));
    if (shows(s, c.input ?? '', output)) looked = true;
  }
  if (looked !== r.looked) changed++;
  lines.push(JSON.stringify({ key: [r.model, r.effort, r.cond, r.scenario, r.rep].join('|'), looked, was: r.looked, outputs }));
}
writeFileSync(out, lines.join('\n') + '\n');
console.log(`${rows.length} runs, looked changed in ${changed}`);
