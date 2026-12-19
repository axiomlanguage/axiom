import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { spawnSync } from 'node:child_process';
import { analyze } from '../out/src/core.js';
import { callCore } from '../out/src/rustBridge.js';

test('retained analyses rehydrate within a bounded Rust snapshot cache', () => {
  const analyses = Array.from({ length: 64 }, (_, i) => analyze([
    { uri: `file:///model${i}.axiom`, text: `Mode = {on, off}\nx: Mode = on\n` }
  ]));
  for (const analysis of analyses) {
    assert.ok(callCore('analysisCount') <= 8);
    const model = analysis.documents[0];
    const reference = model.references.find(r => r.path[0] === 'Mode');
    assert.equal(analysis.resolve(reference)[0].uri, model.source.uri);
    assert.equal(analysis.exportsOf(model).length, 2);
    assert.ok(callCore('analysisCount') <= 8);
  }
});

test('detached callables keep their shared Rust owner after analysis collection', () => {
  const child = spawnSync(process.execPath, ['--expose-gc', '--input-type=module', '-e', `
    import { strict as assert } from 'node:assert';
    import { analyze } from './out/src/core.js';
    let analysis = analyze([{uri:'file:///a.axiom',text:'Mode = {on, off}\\nx: Mode = on\\n'}]);
    const weak = new WeakRef(analysis);
    const model = analysis.documents[0];
    const reference = model.references.find(r => r.path[0] === 'Mode');
    const {resolve,candidates,finiteValues,importTarget,exportsOf} = analysis;
    analysis = null;
    for (let i=0;i<40;i++) { await new Promise(setImmediate); global.gc(); }
    assert.equal(weak.deref(), undefined, 'analysis must be collectible independently of its methods');
    assert.equal(resolve(reference)[0].name, 'Mode');
    assert.ok(candidates(reference, []).some(c => c.name === 'Mode'));
    assert.deepEqual(finiteValues(model.declarations[0].value, model.declarations[0]), ['on','off']);
    assert.equal(exportsOf(model).length, 2);
    assert.equal(typeof importTarget, 'function');
  `], { cwd: new URL('..', import.meta.url), encoding: 'utf8' });
  assert.equal(child.status, 0, child.stderr || child.stdout);
});
