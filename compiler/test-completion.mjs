// Run after npm run build. An optional second directory contains
// frozen copies of the previous src/*.js and its axiom_core.wasm.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';
import { createAxiom } from './wasm-host.mjs';
import { root, trackedSources, wasmBridge } from './test-editor-bridge.mjs';

const require = createRequire(import.meta.url);
const folder = resolve(process.argv[3] ?? root + 'out/src');
const core = wasmBridge(folder + '/axiom_core.wasm');
const native = await createAxiom(readFileSync(process.argv[2]));
const before = require(folder + '/editor.js');
const previous = require(folder + '/core.js');
const actual = require(root + 'out/src/editor.js');
const editor = require(root + 'out/src/core.js');
const totals = { documents:0, candidates:0, definitions:0, requests:0, finite:0, unsupported:0,
    completions:0, suggestions:0, highlights:0, spans:0 };

const ref = (model, scope = [], path = [], role) => ({ uri:model.source.uri, group:model.source.group,
    start:0, end:0, path, scope, role, candidates:true });
const file = (path, text, group = 'w') => ({uri:'file:///project/' + path, text, group});
function compare(inputs, extra = []) {
    const docs = inputs.map(source => {
        const m = native.parseDocument(source);
        assert(m, source.uri);
        return m;
    });
    const queries = docs.filter(d => !d.draft).map(m => ref(m));
    for (const args of extra) queries.push(ref(docs[0], ...args));
    const values = [];
    for (const d of docs) for (const owner of d.declarations) {
        for (const field of ['annotation','value']) {
            if (owner[field]) values.push({uri:d.source.uri, owner, field});
        }
    }
    const {handle} = core('createNameResolver', {documents:docs});
    try {
        const result = native.lookup(docs, queries);
        assert(result, 'candidate snapshot declined');
        for (const [i, q] of queries.entries()) {
            const {path:parent, candidates, ...reference} = q;
            const expected = core('candidates', {handle, reference:{...reference,path:[]}, parent});
            assert.deepEqual(result[i].candidates, expected, JSON.stringify(q));
            totals.definitions += expected.reduce((n,v)=>n+v.definitions.length,0);
        }
        totals.documents += docs.length;
        totals.candidates += queries.length;
        const lists = native.lookup(docs, values);
        assert(lists, 'finite snapshot declined');
        for (const [i, {owner, field}] of values.entries()) {
            totals.requests++;
            if (lists[i].unsupported) { totals.unsupported++; continue; }
            const expected = core('finiteValues', {handle, owner, tokens:owner[field]}) ?? undefined;
            assert.deepEqual(lists[i].values, expected, JSON.stringify([owner.uri,owner.path,field]));
            if (expected) totals.finite++;
        }
    } finally { core('release', {handle}); }
}

function edit(marked, others = [], name = 'page.ax') {
    const pos = marked.indexOf('¦');
    assert(pos >= 0);
    const sources = [file(name, marked.replace('¦','')), ...others];
    const docs = sources.map(s=>editor.parseSource(s));
    const oldDocs = sources.map(s=>core('parseSource',{source:s}));
    const analysis = previous.analyzeDocuments(oldDocs);
    const wanted = before.complete(analysis, oldDocs[0], pos);
    assert.deepEqual(actual.complete(docs,docs[0],pos), wanted, marked);
    const spans = before.highlights(analysis, oldDocs[0]);
    assert.deepEqual(actual.highlights(docs,docs[0]), spans, marked);
    totals.completions++;
    totals.suggestions += wanted.length;
    totals.highlights++;
    totals.spans += spans.length;
}

const api = file('api.ax', 'project Api { field: Text\n mode: Mode }\nMode = {red, green, blue}\n');
const imports = 'import * as Remote from "./api.ax"\nimport { Mode as M } from "./api.ax"\n';
const local = file('local.ax',imports+'project Inner { M = {local}\n nested: M }\nx: Remote.Mode');
const paths = [[[],['Remote']], [[],['Remote','Api']], [[],['M']], [['Inner']], [['Inner'],['M']],
    [[],['Absent']], [[],['Missing','Api']], [[],[],'doc']];
compare([local,api],paths);
compare([local,file('api.ax','Mode = {changed}\nproject Api { fresh }')],paths);
compare([local,file('api.ax','Mode = {x}\nMode = {y}')],paths);
compare([local,file('api.ax','@draft\nX {')],paths);
compare([local,file('api.ax','Mode = {x}', 'other')],paths);
compare([file('doc.ax','import Help from "./guide.md"\ndoc "$Help"'),file('guide.md','# Intro')],[[[],[],'doc'],[[],['Help'],'doc']]);
compare([file('page.pseudo','project Inner { project Api { x } }'), file('api.pseudo', 'project Api { y }'),
    file('hidden.pseudo','Other','foreign')], [[[],['Api']],[['Inner'],['Api']], [['Inner']]]);
compare([file('use.ax','import { Root } from "./Root.ax"'), file('Root.ax','Root { top }'),
    file('Root/Box.ax','Box { f }'),file('Root/Box/more.ax', 'g')], [[[],['Root']],[[],['Root','Box']]]);
compare([file('sets.ax','A = {1, -2, +3, 4.0e-2, "x", x, true, "true", null, "null", -0}\n' +
    'B = {1.000, 3, 0.0400, x, +0}\nC = A ∪ B ∩ A\nD = (A & B) \\ {3}\n' +
    'E = (A | B) \\ A\nF = ∅\nG = H\nH = G\nnumber: Integer = 10')]);
for (const text of [
    'mode: M = ¦', 'mode: Remote.Mode = ¦', 'x = Remote.¦', 'x = Remote.Api.f¦ield',
    'doc "$Remote.Api.¦"', 'doc "$¦"', 'value: ¦', 'uses ¦', 'x = ¦', 'effect IO\nf: Text -> Text ! {¦}',
    'project Outer { project Remote { local }\nx = Remote.¦ }', 'project Inner { mode: M = red\nuses ¦ }',
    'doc markdown"literal text"\n// uses ¦', 'doc "read `$Remote.¦`"',
]) edit(imports + text, [api]);
for (const text of ['import { Api, ¦ } from "./api.ax"', 'from "./api.ax" import ¦', 'import { Api } from "./¦"',
    'import { Api as ¦ } from "./api.ax"', 'import { Api } from "./a¦pi.ax"', 'import { ¦ } from "./api.ax"']) edit(text, [api]);
for (const text of ['project Api {a}\nproject Api {b}\nx = Api.¦', 'project World { uses ¦', 'f: Text -> Text ! {}\nf(x) = { return ¦ }',
    'A = {a,b}\nT = A \\ {a}\nv: T = ¦', 'v: {x} ∩ {y} = ¦','v: {1,2} * 3 = ¦',
    'v: {+1,2.00,-2} & Integer = ¦', 'v: {1..2} = ¦', 'v: {"x\\ty", "x\\ty"} = ¦',
    'A = B\nB = A\nx: B = ¦', 'v: ∅ = ¦','@draft\nuses ¦']) edit(text);
edit('project World { uses ¦ }', [file('other.pseudo','project Server {}')], 'current.pseudo');
if (process.argv.includes('--repository')) {
    const sources = trackedSources().map(path => file(path,readFileSync(root + path,'utf8')));
    compare(sources);
    compare(sources.reverse());
}
console.log(JSON.stringify(totals));
