import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { closeSync, mkdtempSync, mkdirSync, openSync, readdirSync, readFileSync, writeFileSync, rmSync, realpathSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { spawnSync } from 'node:child_process';
import cargoArtifacts from '../scripts/cargo-artifact.cjs';
import { analyze } from '../out/src/core.js';
import { inspectProjectConfiguration } from '../out/src/projectConfiguration.js';
import { analyzeImplementationAnchors } from '../out/src/traceability.js';

// A standalone CLI should carry the actual compiler. Empty PATH and an
// empty working directory rule out a helper beside the user's program.
test('the CLI compiles in-process and reproduces its own compiler', {
  skip: !['darwin', 'linux'].includes(process.platform) || !['x64', 'arm64'].includes(process.arch),
}, async () => {
  const binary = cargoArtifacts.buildArtifact();
  const root = realpathSync(mkdtempSync(join(tmpdir(), 'axiom driver ')));
  const compiler = fileURLToPath(new URL('../compiler/', import.meta.url));
  const { runAxiom, createAxiom } = await import('../compiler/wasm-host.mjs');
  try {
    const invoke = (args, input = '', expected = 0) => {
      const stdin = typeof input === 'number' ? { stdio: [input, 'pipe', 'pipe'] } : { input };
      const result = spawnSync(binary, args, { cwd: root, ...stdin, maxBuffer: 32 << 20, env: { PATH: root } });
      assert.ifError(result.error);
      assert.equal(result.status, expected, result.stderr.toString() + result.stdout.toString('utf8', 0, 192));
      return result.stdout;
    };
    assert.match(invoke(['--help']).toString(), /axiom compile \[--target TARGET\]/);
    // Preserve final empty rows in both the implicit preview and direct output.
    const settings = join(compiler, '..', 'src', 'settings');
    const cargo = join(settings, 'Cargo.axiom');
    const expectedManifest = readFileSync(join(compiler, '..', 'Cargo.toml'));
    assert.deepEqual(invoke(['render', cargo, 'settings']), expectedManifest);
    assert.deepEqual(invoke(['render', cargo, 'settings', '--to', join(settings, 'toml.axiom'), 'TomlOutput']), expectedManifest);
    const help = invoke(['compiler', '--help']);
    assert.match(help.toString(), /^axiomc compile /);
    assert.deepEqual(invoke(['compiler']), help);
    // Help exits without reading stdin. A pipe writer can lose that race.
    // The inherited file offset tells us whether the child read any bytes.
    const ignored = join(root, 'ignored.stdin');
    writeFileSync(ignored, 'invalid');
    const fd = openSync(ignored, 'r');
    try {
      rmSync(ignored);
      assert.deepEqual(invoke(['compiler'], fd), help);
      const listings = 'x86_64-linux\naarch64-linux\nx86_64-macos\narm64-macos\n';
      assert.equal(invoke(['compiler', 'driver', '--list'], fd).toString(), listings);
      assert.equal(invoke(['compile', '--list'], fd).toString(),
        listings + 'wasm32\nx86_64-linux-elf\naarch64-linux-elf\n');
      assert.deepEqual(invoke(['compile', '--list', 'absent.ax'], fd, 2), help);
      assert.equal(readFileSync(fd, 'utf8'), 'invalid');
    } finally {
      closeSync(fd);
    }
    const file = 'Über den Test.ax';
    const source = 'main: Integer -> Integer ! {} = { n => byteAt("🐝", 3) }';
    writeFileSync(join(root, file), source);
    const wasm = ['compile', '--target', 'wasm32'];
    const result = invoke(wasm, source);
    assert.deepEqual(invoke([...wasm, file]), result);
    assert.equal(runAxiom(new WebAssembly.Module(result)).status, 157);
    assert.match(invoke(['flow', file]).toString(), /^AxiomFlow 1 /);
    assert.match(invoke(['signatures', file]).toString(), /^AxiomFrames 1 /);
    writeFileSync(join(root, 'example.ax'), source);
    assert.match(invoke(['compiler', 'gen', 'example.ax', '--to', 'cpp']).toString(), /AxiomListRead/);
    assert.match(invoke(wasm, 'main: Integer -> Integer ! {} = { n => "bad" }', 1).toString(), /^axiomc [0-9]+:/);
    assert.match(invoke(['compile','--target','unknown','missing.ax'], '', 2).toString(), /^axiomc compile /);
    assert.equal(invoke([...wasm, 'missing.ax'], '', 66).length, 0);

    const embedded = await createAxiom(invoke([...wasm, '--project', compiler, 'statements.ax']));
    const files = new Map([['main.ax', source]]);
    for (const target of ['arm64-macos', 'x86_64-macos', 'aarch64-linux', 'x86_64-linux', 'wasm32',
      'x86_64-linux-elf', 'aarch64-linux-elf']) {
      const bytes = invoke(['compile', '--target', target, file]);
      assert(bytes.equals(embedded.compile(files, 'main.ax', target)), target);
    }
    assert.deepEqual(readdirSync(root).map(name => name.normalize()).sort(), [file, "example.ax"].sort());
  } finally { rmSync(root, { recursive: true, force: true }); }
});

// The editor's synchronous WASM bridge and native executable must agree exactly,
// including UTF-16 spans after astral characters, imported domains, and warnings.
test('native CLI JSON agrees with the editor WASM core', () => {
  const binary = cargoArtifacts.buildArtifact();
  const root = realpathSync(mkdtempSync(join(tmpdir(), 'axiom-parity-')));
  try {
    const files = {
      'domain.axiom': 'Mode = {"ready", "busy"}\n',
      'target.axiom': 'project AxiomTarget {}\n',
      'mixed.axiom': 'import {Mode} from "./domain.axiom"\nimport {AxiomTarget} from "./target.axiom"\nproject Mixed { uses AxiomTarget; mode: Mode = "ready" }\n',
      'app.axiom': 'import {Mode} from "./domain.axiom"\nimport Guide from "./guide.mdx"\ndoc "🦀 $Missing"\nmode: Mode = "wrong"\nuses Unknown\n',
      'foreign.axiom': 'Color = regex"#[0-9a-f]{6}"\naccent: Color = "prefix#86d9ea"\nwhole: {false} = matches("x42", regex"\\d+")\npart: {true} = find("x42", regex"\\d+")\ncode: Snippet = glsl"""// 🦀\nvoid main() {}\n"""\ndata: Json = json\'{oops}\'\npattern = regex"["\n',
      'dist.axiom': 'Probability = Number & 0..1\nDist coin {\n    Outcomes = {heads, tails}\n    heads: Probability = 0.25\n    tails: Probability = 0.75\n}\nDist broken {\n    yes: Probability = 0.5\n}\n',
      'guide.mdx': '<Execute /> export const arbitrary = {\n',
      'old.pseudo': 'project Legacy { uses Missing }\n',
      'draft.axiom': '@draft\n🦀 arbitrary {{{\n',
      'code.rs': '// 🦀\n// @axiom implements "./domain.axiom#Missing"\n',
    };
    for (const [file, text] of Object.entries(files)) writeFileSync(join(root, file), text);
    mkdirSync(join(root, 'node_modules'));
    writeFileSync(join(root, 'node_modules', 'ignored.axiom'), Buffer.from([255]));
    const group = pathToFileURL(root).href;
    const sources = Object.entries(files).filter(([name]) => name !== 'code.rs').map(([name, text]) => ({ uri: pathToFileURL(join(root, name)).href, text, group }));
    const analysis = analyze(sources);
    const trace = analyzeImplementationAnchors([{ uri: pathToFileURL(join(root, 'code.rs')).href, text: files['code.rs'], group }], analysis);
    const expected = editorFindings(analysis, trace);
    const result = spawnSync(binary, ['check', '.', '--json'], { cwd: root, encoding: 'utf8' });
    assert.equal(result.status, 1, result.stderr);
    const actual = JSON.parse(result.stdout);
    assert.equal(actual.version, 1);
    assert.deepEqual(actual.errors, []);
    const sorted = items => items.map(item => JSON.stringify(Object.fromEntries(Object.entries(item).sort()))).sort();
    assert.deepEqual(sorted(actual.findings), sorted(expected));
    assert.deepEqual(spawnSync(binary, ['check', '.', '--json'], { cwd: root, encoding: 'utf8' }).stdout, result.stdout);
  } finally { rmSync(root, { recursive: true, force: true }); }
});

function editorFindings(analysis, trace = { findings: new Map() }) {
  const snapshot = inspectProjectConfiguration(analysis);
  const draftUris = new Set(analysis.documents.filter(document => document.draft).map(document => document.source.uri));
  const configuration = snapshot.findings.filter(finding => !draftUris.has(finding.uri)).map(({ path, ...finding }) => finding);
  return [...configuration, ...[...trace.findings].flatMap(([uri, findings]) => findings.map(finding => ({ uri, ...finding })))];
}

test('native configuration diagnostics match editor shape, type, cycle and imported-host findings', () => {
  const binary = cargoArtifacts.buildArtifact();
  const root = realpathSync(mkdtempSync(join(tmpdir(), 'axiom-config-parity-')));
  try {
    const files = {
      'host.axiom': 'config Host { name: Text = "machine" }\n',
      'shape.axiom': 'project Shape { repo = "wrong shape" }\n',
      'type.axiom': 'project Types { config repo { url = 123 } }\n',
      'cycle.axiom': 'value A = B\nvalue B = A\nproject Cycle { repo = A }\n',
      'import.axiom': 'import {Host} from "./host.axiom"\nproject Imported { config deployments { config prod { host = Host; runtime = false } } }\n',
      'missing.axiom': 'project Missing { config repo { url = Unknown } }\n',
      'draft.axiom': '@draft\nproject Draft { repo = 123 }\n',
      'code.rs': '// @axiom implements "./host.axiom#Host"\n// @axiom implements "./host.axiom#Missing"\n',
    };
    for (const [file, text] of Object.entries(files)) writeFileSync(join(root, file), text);
    const group = pathToFileURL(root).href;
    const sources = Object.entries(files).filter(([file]) => file !== 'code.rs').map(([file, text]) => ({ uri: pathToFileURL(join(root, file)).href, text, group }));
    const analysis = analyze(sources);
    const trace = analyzeImplementationAnchors([{uri: pathToFileURL(join(root, 'code.rs')).href, text: files['code.rs'], group}], analysis);
    assert.equal(trace.links.length, 1, 'ordinary // anchors still resolve');
    const expected = editorFindings(analysis, trace);
    assert.ok(expected.some(finding => finding.code === 'configuration-cycle'));
    assert.ok(expected.some(finding => finding.severity === 'warning'));
    assert.ok(!expected.some(finding => finding.code === 'unvalidated-configuration'));
    const result = spawnSync(binary, ['check', '.', '--json'], { cwd: root, encoding: 'utf8' });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    const actual = JSON.parse(result.stdout);
    assert.deepEqual(actual.errors, []);
    const sorted = items => items.map(item => JSON.stringify(Object.fromEntries(Object.entries(item).sort()))).sort();
    assert.deepEqual(sorted(actual.findings), sorted(expected));
    assert.equal(new Set(sorted(actual.findings)).size, actual.findings.length, 'core findings are not duplicated');
  } finally { rmSync(root, { recursive: true, force: true }); }
});

test('native artifact honors custom output directory and overrides a cross-build target', () => {
  const root = realpathSync(mkdtempSync(join(tmpdir(), 'axiom-cargo-target-')));
  try {
    const binary = cargoArtifacts.buildArtifact({env: {...process.env, CARGO_TARGET_DIR: root, CARGO_BUILD_TARGET: 'wasm32-unknown-unknown'}});
    assert.ok(binary.startsWith(root), binary);
    assert.ok(binary.includes(cargoArtifacts.nativeTarget()), binary);
    const result = spawnSync(binary, ['--version'], {encoding:'utf8'});
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /^axiom /);
  } finally { rmSync(root, {recursive:true, force:true}); }
});

// The formatter must not hold one descriptor per file: a tree with more files
// than the descriptor limit still formats, and the result is stable.
test('axiom fmt stays within a small descriptor limit', { skip: process.platform === 'win32' }, () => {
  const binary = cargoArtifacts.buildArtifact();
  const root = realpathSync(mkdtempSync(join(tmpdir(), 'axiom-fmt-fds-')));
  try {
    for (let d = 0; d < 6; d += 1) {
      mkdirSync(join(root, `d${d}`));
      for (let f = 0; f < 50; f += 1) {
        writeFileSync(join(root, `d${d}`, `f${f}.axiom`), 'project P {\ncomponent C {}\n}\n');
      }
    }
    const run = (...args) => spawnSync('sh', ['-c', 'ulimit -n 64 && exec "$0" "$@"', binary, ...args], { encoding: 'utf8' });
    const before = run('fmt', root, '--check');
    assert.equal(before.status, 1, before.stderr);
    assert.equal(before.stdout.trim().split('\n').length, 300);
    const write = run('fmt', root);
    assert.equal(write.status, 0, write.stderr);
    const after = run('fmt', root, '--check');
    assert.equal(after.status, 0, after.stderr);
    assert.equal(after.stdout, '');
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

// `axiom gen`: the code on standard output, what was left open on standard
// error at its place, and an exit code that says which of the three it was:
// 0 generated, 1 nothing generated because of the file, 2 usage or input.
test('axiom gen prints code, names every open place and tells the three exits apart', () => {
  const binary = cargoArtifacts.buildArtifact();
  const root = realpathSync(mkdtempSync(join(tmpdir(), 'axiom-gen-cli-')));
  try {
    const files = {
      'shared.axiom': 'Mode = {fast, safe}\n',
      'shop.axiom': 'import { Mode } from "./shared.axiom"\nOrder = {small, large}\nReceipt\n// 🦀 a place after an astral character is still counted in the editor\'s columns\nJob { mode: Mode = safe; proof: Receipt }\ncharge: Order -> Receipt | {declined} ! {}\n',
      'closed.axiom': 'Tone = {plain, loud}\ntone: Tone = loud\n',
      'draft.axiom': '@draft\nTone = {plain\n',
      'wrong.axiom': 'Mode = {"ready", "busy"}\nmode: Mode = "wrong"\n',
      'host.axiom': 'Nix\nSettings\nSettings pc {\n    Settings nixos {\n        host_name = "qa-pc"\n        p: Nix = "pkgs.tmux"\n    }\n}\n',
    };
    for (const [file, text] of Object.entries(files)) writeFileSync(join(root, file), text);
    const before = readdirSync(root).sort();
    const gen = (...args) => spawnSync(binary, ['gen', ...args], { cwd: root, encoding: 'utf8' });
    const shop = join(root, 'shop.axiom');

    const ts = gen('shop.axiom', '--to', 'typescript');
    assert.equal(ts.status, 0, ts.stderr);
    assert.match(ts.stdout, /^\/\/ Generated by `axiom gen` from shop\.axiom \(sha256:[0-9a-f]{64}\)\. Do not edit: change the Axiom file and generate again\.\n/);
    assert.match(ts.stdout, /export type Order = "small" \| "large";/);
    // The imported file is read and followed.
    assert.match(ts.stdout, /export type Mode = "fast" \| "safe";/);
    assert.deepEqual(ts.stderr.split('\n'), [
      `${shop}:3:1: note: open: Receipt`,
      `${shop}:6:1: note: open: charge`,
      'generated, 2 places left open',
      '',
    ]);
    const rust = gen('--to', 'rust', 'shop.axiom');
    assert.equal(rust.status, 0, rust.stderr);
    assert.match(rust.stdout, /pub enum Order \{\n {4}Small,\n {4}Large,\n\}/);
    assert.equal(rust.stderr, ts.stderr);
    // The same file gives the same bytes.
    assert.equal(gen('shop.axiom', '--to', 'rust').stdout, rust.stdout);

    const closed = gen('closed.axiom', '--to', 'typescript');
    assert.equal(closed.status, 0, closed.stderr);
    assert.equal(closed.stderr, 'generated, nothing left open\n');

    const json = gen('shop.axiom', '--to', 'typescript', '--json');
    assert.equal(json.status, 0, json.stderr);
    assert.equal(json.stderr, '');
    const answer = JSON.parse(json.stdout);
    assert.deepEqual(Object.keys(answer), ['language', 'text', 'notes']);
    assert.equal(answer.language, 'typescript');
    assert.equal(answer.text, ts.stdout);
    assert.deepEqual(answer.notes.map(note => [files['shop.axiom'].slice(note.start, note.end), note.message]), [['Receipt', 'open: Receipt'], ['charge', 'open: charge']]);

    const list = gen('--list');
    assert.equal(list.status, 0, list.stderr);
    assert.equal(list.stdout, 'typescript\nrust\ncpp\nnix\n');

    // Nix: one instance, named by its path in the file (docs/sketch/48-nixos.axiom).
    const nix = gen('host.axiom', 'pc.nixos', '--to', 'nix');
    assert.equal(nix.status, 0, nix.stderr);
    assert.equal(nix.stderr, 'generated, nothing left open\n');
    assert.match(nix.stdout, /\{ config, lib, pkgs, \.\.\. \}:\n\{\n  hostName = "qa-pc";\n  p = pkgs\.tmux;\n\}\n$/);
    const notThere = gen('host.axiom', 'pc.other', '--to', 'nix');
    assert.equal(notThere.status, 1);
    assert.equal(notThere.stderr, 'pc.other names no instance of host.axiom\n');

    // 1: the file itself is why nothing is generated. No code is printed.
    const draft = gen('draft.axiom', '--to', 'rust');
    assert.equal(draft.status, 1);
    assert.equal(draft.stdout, '');
    assert.equal(draft.stderr, 'draft.axiom is a @draft: its contents are not checked, so nothing is generated\n');
    const wrong = gen('wrong.axiom', '--to', 'typescript');
    assert.equal(wrong.status, 1);
    assert.equal(wrong.stdout, '');
    assert.deepEqual(wrong.stderr.split('\n'), [
      `${join(root, 'wrong.axiom')}:2:14: error [invalid-value] Value does not belong to the declared set for mode.`,
      'wrong.axiom does not read, so nothing is generated: Value does not belong to the declared set for mode. (invalid-value)',
      '',
    ]);
    const wrongJson = gen('wrong.axiom', '--to', 'typescript', '--json');
    assert.equal(wrongJson.status, 1);
    assert.deepEqual(Object.keys(JSON.parse(wrongJson.stdout)), ['error']);

    // 2: the command line or the input.
    for (const args of [[], ['shop.axiom'], ['shop.axiom', '--to'], ['shop.axiom', '--to', 'swift'], ['shop.axiom', 'x', '--to', 'rust'], ['shop.axiom', 'x', 'y', '--to', 'nix'], ['shop.axiom', '--to', 'rust', '--out', 'x.rs'], ['--list', 'shop.axiom']]) {
      const usage = gen(...args);
      assert.equal(usage.status, 2, args.join(' '));
      assert.equal(usage.stdout, '', args.join(' '));
      assert.match(usage.stderr, /^Usage: axiom gen <file> --to typescript\|rust\|cpp \[--json\]\n {7}axiom gen <file> \[instance\] --to nix \[--json\]\n {7}axiom gen --list\n$/, args.join(' '));
    }
    const missing = gen('missing.axiom', '--to', 'rust');
    assert.equal(missing.status, 2);
    assert.equal(missing.stdout, '');
    // It writes no file.
    assert.deepEqual(readdirSync(root).sort(), before);
  } finally { rmSync(root, { recursive: true, force: true }); }
});
