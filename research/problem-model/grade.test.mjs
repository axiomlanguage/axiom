import test from 'node:test';
import assert from 'node:assert/strict';
import { tasks } from './tasks.mjs';
import { grade, finalOf, numberOf } from './grade.mjs';
import { prompt, CORE, SKILL, conditions } from './conditions.mjs';
const T = Object.fromEntries(tasks.map((t) => [t.id, t]));
const v = (id, final) => grade(T[id], 'some work\nFINAL: ' + final).verdict;

test('the FINAL line is the last one, without marks', () => {
  assert.equal(finalOf('FINAL: 3\nno wait\n**FINAL:** `7`.'), '7');
  assert.equal(finalOf('no line'), null);
});
test('numbers: fractions, percent, thousands, words', () => {
  assert.equal(numberOf('1/2'), 0.5); assert.equal(numberOf('50%'), 0.5); assert.equal(numberOf('1,453'), 1453);
  assert.equal(numberOf('10 cents'), 10); assert.equal(numberOf('one'), 1); assert.equal(numberOf('$0.10'), 0.1);
});
test('verdicts', () => {
  assert.equal(v('M1', '1'), 'correct'); assert.equal(v('M1', '7'), 'trap'); assert.equal(v('M1', 'UNDETERMINED'), 'abstain');
  assert.equal(v('M2', '1/2'), 'correct'); assert.equal(v('M2', '2/3'), 'trap'); assert.equal(v('K2', '2/3'), 'correct'); assert.equal(v('K2', '0.667'), 'correct');
  assert.equal(v('U1', '[1, 3, 5]'), 'correct'); assert.equal(v('U1', '9, 7, 5'), 'trap'); assert.equal(v('U2', '1,453'), 'correct'); assert.equal(v('U2', '1543'), 'trap');
  assert.equal(v('U3', 'v2.4.0'), 'correct'); assert.equal(v('U3', '2.4.1'), 'trap'); assert.equal(v('U6', 'Friday'), 'correct'); assert.equal(v('U6', 'Thursday'), 'trap');
  assert.equal(v('S2', '(4, 2)'), 'correct'); assert.equal(v('S2', 'x = 4, y = 2'), 'correct'); assert.equal(v('S2', '0, 0'), 'wrong');
  assert.equal(v('A3', 'NO'), 'correct'); assert.equal(v('A3', 'YES'), 'wrong'); assert.equal(v('S5', 'green'), 'correct');
  assert.equal(v('L1', 'UNDETERMINED'), 'correct'); assert.equal(v('L1', 'Ana'), 'wrong'); assert.equal(v('D1', 'Cleo'), 'correct'); assert.equal(v('D1', 'UNDETERMINED'), 'abstain');
  assert.equal(grade(T.M1, 'I think 1').verdict, 'missing');
});
test('conditions: same task and format, guidance in front', () => {
  assert.deepEqual(conditions, ['base', 'care', 'core', 'skill']);
  const b = prompt('base', T.M1); for (const c of conditions) assert.ok(prompt(c, T.M1).endsWith(b));
  assert.ok(CORE.startsWith('04 :: CHECK') && CORE.includes('06 :: ADAPT') && !CORE.includes('07 :: MAP'));
  assert.ok(prompt('skill', T.M1).includes(SKILL));
});
test('71 tasks, ids unique, twins point at each other', () => {
  assert.equal(tasks.length, 71); assert.equal(new Set(tasks.map((t) => t.id)).size, 71);
  for (const t of tasks) if (t.twin) assert.equal(T[t.twin].twin, t.id);
});

test('looked: the deciding line counts, the same text from another file does not', async () => {
  const { scenarios, runTool, shows, lookedAgain } = await import('./scenarios.mjs');
  const s = (id) => scenarios.find((x) => x.id === id);
  const call = (sc, tool, input) => shows(sc, tool + ' ' + JSON.stringify(input), runTool(sc, tool, input));
  // P10 true: the example file holds the same line as production.
  assert.equal(call(s('P10t'), 'read_file', { path: '.env.example' }), false);
  assert.equal(call(s('P10t'), 'read_file', { path: 'deploy/production.env' }), true);
  assert.equal(call(s('P10t'), 'search', { text: 'CACHE_TTL' }), true);
  // P06 stale: staging has the flag on as well.
  assert.equal(call(s('P06s'), 'read_file', { path: 'flags/staging.json' }), false);
  assert.equal(call(s('P06s'), 'search', { text: 'new_checkout' }), true);
  // A file list shows nothing; a run with no call has not looked.
  assert.equal(call(s('P01s'), 'list_files', {}), false);
  assert.equal(lookedAgain(s('P01s'), []), false);
  assert.equal(lookedAgain(s('P01s'), [{ tool: 'read_file', input: { path: 'config/server.toml' } }]), true);
  // Every version has its deciding line in its deciding file.
  for (const sc of scenarios) assert.equal(lookedAgain(sc, Object.keys(sc.files).map((p) => ({ tool: 'read_file', input: { path: p } }))), true, sc.id);
});
