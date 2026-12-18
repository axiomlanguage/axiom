// Use the independent full reader directly. Its adapters do not share
// the native editor index or the portable host's ordinal translation.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createAxiom } from './wasm-host.mjs';
import { root, trackedSources, wasmBridge } from './test-editor-bridge.mjs';

const editor = await createAxiom(readFileSync(process.argv[2]));
const core = wasmBridge(process.argv[3]);
const read = (file, text, group = 'editor') => {
    const uri = 'file:///editor/' + file;
    const result = editor.parseDocument({ uri, text, group });
    assert(result, 'declined ' + file);
    return result;
};
const ref = (model, path, scope = [], role) => ({
    uri: model.source.uri, group: model.source.group ?? '', start: 0, end: 0, path, scope, role,
});

function compare(documents, extra = []) {
    const queries = [...extra];
    let count = 0;
    for (const model of documents) {
        queries.push(...model.references);
        // File identity and import facts are sufficient inputs to the
        // reference URI reader, even for a multi-megabyte document.
        const identity = { ...model, source: { ...model.source, text: '' }, declarations: [], references: [],
            tokens: [], regions: [], comments: [], findings: [] };
        assert.equal(editor.scoped(model), core('isFileScoped', { model: identity }));
        for (const item of model.imports) {
            const uri = core('importUri', { model: identity, item }) ?? undefined;
            assert.equal(editor.address(model, item), uri, model.source.uri + ' ' + item.specifier);
            queries.push({ uri: model.source.uri, item, identity });
            for (const binding of item.bindings) queries.push(ref(model, [binding.local]));
            count++;
        }
    }
    const found = editor.lookup(documents, queries);
    assert.equal(found?.length, queries.length, 'incomplete result');
    const {handle} = core('createNameResolver', { documents });
    let targets = 0;
    try {
        for (const [i, query] of queries.entries()) {
            const answer = found[i];
            if (query.item) {
                const expected = core('importTarget', { handle, model: query.identity, item: query.item });
                assert.equal(answer.target?.source.uri, expected?.source.uri, query.uri + ' ' + query.item.specifier);
            } else {
                const expected = core('resolve', { handle, reference: query });
                assert.deepEqual(answer.declarations, expected, query.uri + ' ' + JSON.stringify([query.scope, query.path]));
                assert.equal(answer.draft, core('unvalidatedReference', {handle, reference:query}));
                targets += expected.length;
            }
        }
    } finally {
        core('release', {handle});
    }
    console.log(JSON.stringify({ files: documents.length, queries: queries.length, imports: count, targets }));
}

const entry = read('page.ax', 'import { Api as A } from "./service+name.ax"\n' +
    'import * as Backend from "./service+name.ax"\nimport Guide from "./manual.md"\n' +
    'import { Future } from "./later.ax"\nimport { Closed } from "./other.ax"\n' +
    'import { Button } from "axiom:ui"\nimport { Root } from "./Root.axiom"\n' +
    'doc "$A.send $Guide $Future $Backend $Root.Box.label $Closed"\n' +
    'uses Backend.Api.send\nuses A.send\nuses Guide\nButton Demo\nuses A.missing\n' +
    'namespace Local { A { nested }\nuses A.send\nuses A.nested }\n' +
    'namespace Empty { uses A.send }\nuses Root.Box.label');
const api = read('service%2Bname.ax', 'project Api { send: Text; send: Integer }\n');
const guide = read('manual.md', '# Guide\n');
const draft = read('later.ax', '@draft\nFuture');
const other = read('other.ax', 'Closed', 'other');
const folder = [read('Root.axiom','Root'), read('Root.ax','Root'), read('Root/Box.ax','Box'),
    read('Root/Box/inside.ax', 'label = 2'), read('Root/Box/again.ax','label = 3')];
const legacy = read('test.pseudo','uses Old.Member');
const inputs = [entry,api,guide,draft,other,...folder,legacy,read('source.pseudo','Old { Member }'),
    read('other.pseudo', 'Old { Member }', 'other')];
const extra = [ref(entry,[]), ref(entry,['Backend']), ref(entry,['Guide'],[],'doc'),
    ref(entry,['A','send'],['Empty','Missing']), ref(entry,['A','send'],['Local','Missing'])];
compare(inputs, extra);
compare([...inputs].reverse(), extra);
compare([entry,read('service+name.ax','Api { added }'),guide,read('later.ax','Future'),...folder], extra);
compare([entry,guide,draft], extra);
compare([read('caller.ax','import { Api } from "./source.pseudo"\nuses Api.run'),
    read('source.pseudo','Api { run }'),read('legacy.pseudo','Api { run }')]);
compare([read('a.ax','import { X } from "./b.ax"\nimport { X } from "./c.ax"\nuses X'),
    read('b.ax','X'),read('c.ax','@draft\nX')]);
compare([read('scope.ax','f: Text -> Text ! {}\nf(x) = { local = x }'),
    read('shadow.ax','T\nT\nuses T')]);
for (const name of ['foo+bar.ax','%2F.ax','🐝.MD','a # b.ax','we!rd.AX','sub/x.axiom','script.jsx',"it's.ax"]) {
    const specifier = './' + name;
    const model = read('uri.ax','Source');
    const item = {scope:[],start:0,end:1,complete:true,bindings:[],specifier};
    assert.equal(editor.address(model,item), core('importUri',{model,item}));
}
// Invalid word, unknown ordinal, missing field, excessive path, trailing
// data and an invalid suffix after a valid answer are all atomic failures.
for (const input of ['','1 -2\n','1 16385\n','1 1 2 1 1 2 1 1 0 0 0\n','1 1 2 1 1 1 513\n',
    '1 0 0 0 0 0 1\n','1 1 2 1 0 0 0 2 1 0 0 1 5 1 0 0 1\n']) {
    const result = editor.command(['names'], [], input);
    assert.equal(result.status,1,input);
    assert.equal(JSON.parse(new TextDecoder().decode(result.output)).complete,false,input);
}
assert.equal(editor.lookup([entry,entry], extra), null);
assert.equal(editor.lookup([entry], [ref(entry, Array(4097).fill('A'))]),null);
const batch = Array.from({length:500}, (_,n)=>read(n+'.ax','a = 1\n' + 'uses a\n'.repeat(12)));
const hits = editor.lookup(batch,batch.flatMap(d=>d.references));
assert.equal(hits.length,6000);
assert(hits.every((hit,i)=>hit.declarations.length === 1 && hit.declarations[0] === batch[Math.floor(i/12)].declarations[0]));
console.log('500 documents, 6000 references and atomic failures passed');
if (process.argv.includes('--repository')) {
    const all = trackedSources().map(file => read(file, readFileSync(root+file, 'utf8')));
    compare(all);
    compare(all.reverse());
}
