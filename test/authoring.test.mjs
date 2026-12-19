import assert from 'node:assert/strict';
import { test } from 'node:test';
import { cp, lstat, mkdtemp, readFile, readdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, isAbsolute, join, relative, resolve, sep } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { analyze, parse } from '../out/src/core.js';
import { tokenize } from '../out/src/syntax.js';
import { graphFromAnalysis } from '../out/src/graph.js';
import { inspectProjectConfiguration } from '../out/src/projectConfiguration.js';
import { analyzeImplementationAnchors } from '../out/src/traceability.js';

const root = fileURLToPath(new URL('../', import.meta.url));
const skill = join(root, 'skills', 'axiom');
const mini = join(skill, 'assets', 'mini-project');
const algorithms = join(skill, 'assets', 'algorithms');
const guides = ['modeling.md', 'algorithms.md', 'syntax.md', 'support.md', 'workflow.md'];
async function files(directory) {
  const result = [];
  for (const entry of await readdir(directory, { withFileTypes: true })) {
    const path = join(directory, entry.name);
    assert.ok(!entry.isSymbolicLink(), `Portable source must not contain a symlink: ${path}`);
    result.push(...(entry.isDirectory() ? await files(path) : [path]));
  }
  return result.sort();
}
async function sources(directory, names) {
  return Promise.all(names.map(async name => ({
    uri: pathToFileURL(join(directory, name)).href,
    group: pathToFileURL(directory).href,
    text: await readFile(join(directory, name), 'utf8')
  })));
}
function codeOnly(text) {
  return text.replace(/```[\s\S]*?```/g, '');
}
async function assertLinks(path, boundary) {
  const text = codeOnly(await readFile(path, 'utf8'));
  for (const [, raw] of text.matchAll(/\]\(([^)\s]+)\)/g)) {
    if (/^(?:[a-z]+:|#)/i.test(raw)) continue;
    const target = resolve(dirname(path), decodeURIComponent(raw.split('#')[0]));
    const rel = relative(boundary, target);
    assert.ok(rel !== '..' && !rel.startsWith('..' + sep) && !isAbsolute(rel), `${path}: link escapes portable tree: ${raw}`);
    const info = await lstat(target);
    assert.ok(info.isFile() || info.isDirectory(), `${path}: broken link ${raw}`);
  }
}

test('all plugin guide/example links work from an isolated skill copy, without a repo checkout', async t => {
  const temp = await mkdtemp(join(tmpdir(), 'axiom-portable-guide-'));
  t.after(() => rm(temp, { recursive: true, force: true }));
  const standalone = join(temp, 'axiom');
  await cp(skill, standalone, { recursive: true });
  for (const path of await files(standalone)) if (path.endsWith('.md')) await assertLinks(path, standalone);
  for (const guide of guides) assert.ok((await lstat(join(standalone, 'references', guide))).size > 1500);
});

test('repository language entry links the same detailed guides and live doc paths', async () => {
  const language = await readFile(join(root, 'docs/language.md'), 'utf8');
  for (const guide of guides) assert.ok(language.includes('/references/' + guide), guide);
  for (const path of [join(root, 'docs/language.md'), join(root, 'docs/project-configuration.md'), join(root, 'README.md')]) await assertLinks(path, root);
});

test('skill and Copilot entry explicitly route feature scope and requested logic, not project-per-task templates', async () => {
  const entry = await readFile(join(skill, 'SKILL.md'), 'utf8');
  const agent = await readFile(join(root, 'com.github.copilot/agents/axiom.agent.md'), 'utf8');
  assert.match(entry, /Do not create a `project` for every feature/);
  assert.match(entry, /references\/modeling\.md/);
  assert.match(entry, /references\/algorithms\.md/);
  assert.match(entry, /not a fake project or component per checkbox/);
  assert.match(agent, /Do not create a new `project` for every feature/);
  assert.match(agent, /references\/algorithms\.md/);
  assert.match(agent, /first-line `@draft`/);
  assert.doesNotMatch(entry, /give each meaningful work item a `component`/);
});

test('checked feature and plan produce no project or deployment candidates', async () => {
  const analysis = analyze(await sources(mini, ['contract.spec.axiom', 'delivery.plan.axiom', 'rationale.md']));
  const declarations = analysis.documents.flatMap(d => d.declarations);
  assert.equal(declarations.filter(d => d.kind === 'project').length, 0);
  assert.equal(declarations.find(d => d.name === 'NoteSaving')?.kind, 'module');
  assert.equal(declarations.find(d => d.name === 'SaveNotePlan')?.kind, 'namespace');
  assert.equal(declarations.filter(d => ['Contract', 'Implement'].includes(d.name)).every(d => d.kind === 'namespace'), true);
  assert.deepEqual(inspectProjectConfiguration(analysis).projects, []);
  const graph = graphFromAnalysis(analysis);
  assert.equal(graph.nodes.filter(n => n.kind === 'project').length, 0);
  assert.ok(graph.nodes.some(n => n.kind === 'module' && n.label === 'NoteSaving'));
  assert.ok(graph.nodes.some(n => n.kind === 'namespace' && n.label === 'SaveNotePlan'));
});

test('the feature input remains a domain union, not a singleton type-name state or optional parameter', async () => {
  const analysis = analyze(await sources(mini, ['contract.spec.axiom']));
  const fn = analysis.documents[0].declarations.find(d => d.path.join('.') === 'NoteSaving.save');
  assert.deepEqual(fn.annotation.map(t => t.text), ['Draft', '|', '{', 'null', '}', '->', 'Outcome', '!', '{', 'Storage', '}']);
  assert.deepEqual([...analysis.findings.values()], [[]]);
});

test('all worked algorithms are explicit, opaque drafts, not automatically validated exports', async () => {
  const names = (await readdir(algorithms)).filter(name => name.endsWith('.axiom')).sort();
  assert.equal(names.length, 6);
  const input = await sources(algorithms, names);
  for (const source of input) {
    assert.ok(source.text.startsWith('@draft\n'));
    const lexical = tokenize(source.text.slice('@draft\n'.length));
    assert.deepEqual(lexical.findings, [], 'Balanced lexical structure only; not a behavior proof');
    assert.ok(lexical.tokens.some(t => t.text === '=>'));
    assert.ok(lexical.tokens.some(t => t.text === '->'));
    assert.ok(lexical.tokens.some(t => t.text === '!'));
    const model = parse(source);
    assert.equal(model.draft, true);
    assert.deepEqual(model.declarations, []);
    assert.deepEqual(model.findings, []);
  }
  const analysis = analyze(input);
  for (const model of analysis.documents) assert.deepEqual(analysis.exportsOf(model), []);
  const graph = graphFromAnalysis(analysis);
  assert.equal(graph.nodes.length, names.length);
  assert.equal(graph.nodes.every(n => n.status === 'unvalidated'), true);
});

test('draft teaching sources retain cases, intermediate steps and only the selected refinement task', async () => {
  const save = await readFile(join(algorithms, 'save.axiom'), 'utf8');
  assert.match(save, /null => invalid/);
  assert.match(save, /draft in Draft => \{/);
  assert.match(save, /let normalized = normalize\(draft\)/);
  assert.match(save, /match validate\(normalized\)/);
  assert.match(save, /invalid => return invalid/);
  assert.match(save, /valid => pass/);
  assert.match(save, /}\s+return persist\(normalized\)/);
  const sum = await readFile(join(algorithms, 'sum.axiom'), 'utf8');
  assert.match(sum, /sum: List\(Natural\) -> Natural ! \{\}/);
  assert.match(sum, /var total = 0/);
  assert.match(sum, /for value in values/);
  assert.match(sum, /return total/);
  const persist = await readFile(join(algorithms, 'persist.axiom'), 'utf8');
  assert.match(persist, /while attempts < 3/);
  assert.match(persist, /attempts = attempts \+ 1/);
  assert.match(persist, /durable => return saved/);
  assert.match(persist, /return unavailable/);
  assert.match(persist, /idempotent/);
  const clamp = await readFile(join(algorithms, 'clamp.axiom'), 'utf8');
  assert.match(clamp, /if count < 0/);
  assert.match(clamp, /else/);
  for (const [text, count] of [[save, 0], [sum, 0], [persist, 1], [clamp, 0]]) {
    assert.equal((text.match(/todo\[refine\]/g) ?? []).length, count);
    assert.doesNotMatch(text, /^\s*project\s/m);
  }
});

test('new source examples use ASCII tokens while ordinary descriptions may be Unicode', async () => {
  const paths = [...await files(join(skill, 'assets')), ...await files(join(root, 'examples'))].filter(p => p.endsWith('.axiom'));
  for (const path of paths) {
    const text = await readFile(path, 'utf8');
    for (const token of tokenize(text).tokens.filter(t => t.kind !== 'string')) assert.match(token.text, /^[\x00-\x7f]*$/, `${path}: non-ASCII syntax ${token.text}`);
  }
});

test('default editor example is one real project with two components and intentional missing reference', async () => {
  const analysis = analyze(await sources(join(root, 'examples'), ['notes.axiom']));
  const model = analysis.documents[0];
  assert.deepEqual(model.declarations.filter(d => d.kind === 'project').map(d => d.path.join('.')), ['Notes']);
  assert.deepEqual(model.declarations.filter(d => d.kind === 'component').map(d => d.path.join('.')), ['Notes.Web', 'Notes.Api']);
  const findings = [...analysis.findings.values()].flat();
  assert.equal(findings.filter(f => f.severity === 'error').length, 0);
  assert.deepEqual(findings.filter(f => f.code === 'missing-reference').map(f => f.message), ['Missing reference: Search']);
});

test('internal configuration feature is not a project and retains its implementation-anchor target', async () => {
  const analysis = analyze(await sources(join(root, 'docs'), ['project-configuration.spec.axiom', 'project-configuration.md']));
  const model = analysis.documents[0];
  assert.equal(model.declarations.find(d => d.name === 'ProjectConfiguration')?.kind, 'module');
  assert.equal(model.declarations.some(d => d.kind === 'project'), false);
  assert.equal(model.declarations.some(d => d.name === 'repo'), false);
  assert.equal([...analysis.findings.values()].flat().length, 0);
  const source = { uri: pathToFileURL(join(root, 'src/projectConfiguration.ts')).href,
    group: analysis.documents[0].source.group, text: await readFile(join(root, 'src/projectConfiguration.ts'), 'utf8') };
  const trace = analyzeImplementationAnchors([source], analysis);
  assert.ok(trace.links.some(l => l.target.path.join('.') === 'ProjectConfiguration.Reader'));
  assert.deepEqual([...trace.findings.values()], [[]]);
});

test('authoring material distinguishes plugin instructions, supported syntax and accepted algorithm design', async () => {
  const support = await readFile(join(skill, 'references/support.md'), 'utf8');
  const guide = await readFile(join(skill, 'references/algorithms.md'), 'utf8');
  assert.match(support, /Agent Plugin's 0\.6\.2 instruction version does not add language runtime/);
  for (const term of ['case', 'effect', 'Termination', 'first-match', 'surjectivity', 'forward', 'todo[refine]', '@draft']) assert.ok(guide.toLowerCase().includes(term.toLowerCase()), term);
  assert.match(guide, /not\s+an executable step/);
  assert.match(guide, /does not yield machine-extracted/);
  assert.match(support, /not a control-flow|not algorithm\/control-flow/i);
  const readme = await readFile(join(root, 'README.md'), 'utf8');
  assert.doesNotMatch(readme, /axiom-0\.5\.1\.vsix/);
  assert.doesNotMatch(readme, /compiler, visualizer/);
});

test('every finite match in the teaching fixtures states the helper contract domain locally', async () => {
  // Documentation consistency only: this is not a second algorithm parser or execution test.
  const names = (await readdir(algorithms)).filter(name => name.endsWith('.axiom'));
  const members = text => text.split(',').map(value => value.trim()).filter(Boolean).sort();
  let matches = 0;
  for (const name of names) {
    const text = await readFile(join(algorithms, name), 'utf8');
    const contracts = new Map([...text.matchAll(/^[ \t]*([A-Za-z_]\w*):[^=\r\n]*?->\s*\{([^}]*)\}\s*!/gm)]
      .map(([, helper, domain]) => [helper, members(domain)]));
    for (const line of text.split('\n').filter(line => /^[ \t]*match\b/.test(line))) {
      const header = /^[ \t]*match ([A-Za-z_]\w*)\([^\r\n]*\): \{([^{}]+)\} \{[ \t]*$/.exec(line);
      assert.ok(header, `${name}: every teaching match must have a visible finite domain`);
      assert.ok(contracts.has(header[1]), `${name}: the domain needs its helper contract, not guessed branches`);
      assert.deepEqual(members(header[2]), contracts.get(header[1]), `${name}: do not shrink the domain to conceal an unhandled case`);
      matches++;
    }
  }
  assert.equal(matches, 6);
});

test('neutral examples illustrate flat prerequisites and meaningful nesting without inventing projects', async () => {
  const tea = await readFile(join(algorithms, 'tea.axiom'), 'utf8');
  const nested = await readFile(join(algorithms, 'activity.axiom'), 'utf8');
  const indentation = text => [...text.matchAll(/^([ \t]*)match\b/gm)].map(match => match[1].length);
  assert.deepEqual(indentation(tea), [8, 8], 'prerequisite checks remain peers');
  assert.match(tea, /enough => pass/);
  assert.match(tea, /hot => pass/);
  assert.ok(tea.indexOf('return needsWater') < tea.indexOf('match heatWater(order)'));
  assert.ok(tea.indexOf('match heatWater(order)') < tea.indexOf('return pourTea(order)'));
  assert.deepEqual(indentation(nested), [8, 16], 'a genuinely conditional decision stays nested');
  assert.match(nested, /match weather\(day\): \{dry, wet\}/);
  assert.match(nested, /match energy\(day\): \{high, low\}/);
  for (const text of [tea, nested]) {
    assert.ok(text.startsWith('@draft\n'));
    assert.doesNotMatch(text, /^\s*project\s/m);
    assert.doesNotMatch(text, /todo\[refine\]/);
  }
});

test('portable guides and agent instructions teach visible domains and no-op continuation', async () => {
  const syntax = await readFile(join(skill, 'references/syntax.md'), 'utf8');
  const guide = await readFile(join(skill, 'references/algorithms.md'), 'utf8');
  const entry = await readFile(join(skill, 'SKILL.md'), 'utf8');
  const agent = await readFile(join(root, 'com.github.copilot/agents/axiom.agent.md'), 'utf8');
  assert.match(syntax, /evaluates the subject once/);
  assert.match(guide, /not loop `continue`/);
  assert.match(guide, /Statements after `pass` in the same branch still run/);
  assert.match(guide, /not merely repeat whichever branches/);
  assert.match(guide, /binding local to a case does not automatically escape/);
  assert.match(guide, /no automatic\s+insertion, equality check or inlay-hint implementation/);
  for (const text of [entry, agent]) {
    assert.match(text, /nested/);
    assert.match(text, /contract/);
    assert.match(text, /`pass`/);
    assert.match(text, /flat/);
  }
  const docs = [...await files(skill), ...await files(join(root, 'docs'))].filter(path => path.endsWith('.md'));
  for (const path of docs) {
    const text = await readFile(path, 'utf8');
    for (const [, block] of text.matchAll(/```(?:text|axiom)\n([\s\S]*?)```/g)) {
      for (const line of block.split('\n').filter(line => /^[ \t]*match\b/.test(line))) {
        assert.match(line, /match .+?: .+\{/, `${path}: an instructional match lacks its domain`);
      }
    }
  }
});

test('UI authoring keeps the example and interaction in axiom:ui', async () => {
  const guide = await readFile(join(skill, 'references/workflow.md'), 'utf8');
  const section = guide.split('## Design an interface')[1]?.split('\n## ')[0];
  const view = section?.match(/\x60\x60\x60axiom\n([\s\S]*?)\x60\x60\x60/)?.[1];
  assert.ok(view, 'show an interactive Axiom example');
  assert.match(view, /from "axiom:ui"/);
  assert.doesNotMatch(view, /Destination\s|<script|<style|<html/i);
  const [, flag] = view.match(/^(\w+): Flag = off$/m) ?? [];
  assert.ok(flag && view.includes('checked = ' + flag) && view.includes('$' + flag));
  const checked = analyze([{ uri: 'file:///design.axiom', group: 'file:///', text: view }]);
  assert.deepEqual([...checked.findings.values()].flat().filter(f => f.severity === 'error'), []);
  for (const path of [join(skill, 'SKILL.md'), join(root, 'com.github.copilot/agents/axiom.agent.md')]) {
    assert.match(await readFile(path, 'utf8'), /axiom:ui/);
  }
});
