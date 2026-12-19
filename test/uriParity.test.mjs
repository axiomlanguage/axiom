import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { mkdtempSync, writeFileSync, rmSync, realpathSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { spawnSync } from 'node:child_process';
import cargoArtifacts from '../scripts/cargo-artifact.cjs';
import { analyze } from '../out/src/core.js';
import { analyzeImplementationAnchors } from '../out/src/traceability.js';

const sorted = findings => findings.map(finding => JSON.stringify(Object.fromEntries(Object.entries(finding).sort()))).sort();

test('reserved filename imports and anchors agree between native CLI and editor WASM', () => {
  const binary = cargoArtifacts.buildArtifact();
  const names = ['plus+name.axiom', 'percent%name.axiom', 'hash#name.axiom', 'escaped%2Bname.axiom'];
  if (process.platform !== 'win32') names.push('question?name.axiom');
  for (const filename of names) {
    const root = realpathSync(mkdtempSync(join(tmpdir(), 'axiom-uri-parity-')));
    try {
      const files = {
        [filename]: 'Allowed = {1}\n',
        'entry+file.axiom': `import {Allowed} from './${filename}'\nx: Allowed = 2\n`,
        'code.rs': `// @axiom implements "./${filename}#Allowed"\n`,
      };
      for (const [name, text] of Object.entries(files)) writeFileSync(join(root, name), text);
      const group = pathToFileURL(root).href;
      const uri = name => pathToFileURL(join(root, name)).href;
      const sources = Object.entries(files).filter(([name]) => name !== 'code.rs').map(([name, text]) => ({uri: uri(name), text, group}));
      const analysis = analyze(sources);
      const trace = analyzeImplementationAnchors([{uri: uri('code.rs'), text: files['code.rs'], group}], analysis);
      assert.equal(trace.links.length, 1, filename);
      assert.equal(trace.links[0].target.uri, uri(filename), 'public URI retains caller spelling');
      assert.deepEqual([...trace.findings.values()].flat(), [], filename);
      const expected = [...analysis.findings].flatMap(([uri, findings]) => findings.map(finding => ({uri, ...finding})));
      assert.equal(expected.length, 1, filename);
      assert.equal(expected[0].code, 'invalid-value', filename);
      for (const path of ['entry+file.axiom', '.']) {
        const result = spawnSync(binary, ['check', path, '--json'], {cwd: root, encoding: 'utf8'});
        assert.equal(result.status, 1, `${filename}: ${result.stdout}${result.stderr}`);
        const report = JSON.parse(result.stdout);
        assert.deepEqual(report.errors, [], filename);
        assert.deepEqual(sorted(report.findings), sorted(expected), filename);
      }
    } finally { rmSync(root, {recursive: true, force: true}); }
  }
});

test('editor URI normalization is internal and preserves original definition URIs', () => {
  for (const spelling of ['plus+name.axiom', 'plus%2bname.axiom', 'plus%2Bname.axiom']) {
    const targetUri = `file:///workspace/${spelling}`;
    const analysis = analyze([
      {uri: targetUri, text: 'Allowed = {1}\n', group: 'workspace'},
      {uri: 'file:///workspace/entry.axiom', text: "import {Allowed} from './plus+name.axiom'\nx: Allowed = 2\n", group: 'workspace'},
    ]);
    const entry = analysis.documents[1];
    assert.equal(analysis.importTarget(entry, entry.imports[0]).source.uri, targetUri);
    assert.equal(analysis.resolve(entry.references[0])[0].uri, targetUri);
    assert.equal(analysis.findings.get(entry.source.uri)[0].code, 'invalid-value');
    assert.ok(analysis.findings.has(targetUri));
    const trace = analyzeImplementationAnchors([{uri: 'file:///workspace/code.rs', group: 'workspace', text: '// @axiom implements "./plus+name.axiom#Allowed"\n'}], analysis);
    assert.equal(trace.links.length, 1);
    assert.equal(trace.links[0].target.uri, targetUri);
    assert.deepEqual([...trace.findings.values()].flat(), []);
  }
});
