import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { analyze, parseSource } from '../out/src/core.js';
import { createNameResolver } from '../out/src/imports.js';
import { callCore } from '../out/src/rustBridge.js';

test('name resolver retains one indexed snapshot across queries and LRU rehydration', () => {
  const target = parseSource({uri: 'file:///target.axiom', text: 'Mode = {on, off}\n'});
  const entry = parseSource({uri: 'file:///entry.axiom', text: "import {Mode} from './target.axiom'\nx: Mode = on\n"});
  const before = callCore('analysisCount');
  const resolver = createNameResolver([target, entry]);
  assert.equal(callCore('analysisCount'), Math.min(8, before + 1));
  const reference = entry.references.find(reference => reference.path[0] === 'Mode');
  const {resolve, candidates, importTarget, importFindings, unvalidatedReference} = resolver;
  for (let i = 0; i < 40; i++) {
    assert.equal(resolve(reference)[0].uri, target.source.uri);
    assert.ok(candidates(reference, []).some(candidate => candidate.name === 'Mode'));
    assert.equal(importTarget(entry, entry.imports[0]), target);
    assert.deepEqual(importFindings(entry), []);
    assert.equal(unvalidatedReference(reference), false);
    assert.equal(callCore('analysisCount'), Math.min(8, before + 1), 'queries reuse their retained index');
  }
  assert.equal(resolver.declarationGroups.length, 2);
  // Evict the resolver with ordinary analyses, then verify detached callables
  // reacquire the same immutable resolver snapshot without altering its answers.
  for (let i = 0; i < 24; i++) analyze([{uri: `file:///other${i}.axiom`, text: 'Other\n'}]);
  assert.ok(callCore('analysisCount') <= 8);
  assert.equal(resolve(reference)[0].name, 'Mode');
  assert.equal(importTarget(entry, entry.imports[0]), target);
  assert.deepEqual(importFindings(entry), []);
  assert.ok(callCore('analysisCount') <= 8);
});
