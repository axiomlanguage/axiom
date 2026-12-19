// Compare the policy actually imported by VS Code with an executable
// program compiled from the same Axiom file. Node with TS support.
import assert from 'node:assert/strict';
import { readFileSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFileSync } from 'node:child_process';
import * as policy from '../src/editor-policy.ts';
import { createAxiom, runAxiom } from './wasm-host.mjs';

const api = await createAxiom(readFileSync(process.argv[2]));
const name = 'editor-policy.axiom';
const source = readFileSync(new URL('../src/'+name, import.meta.url));
const files = new Map([[name, source]]);
const generated = api.command(['gen',name,'--to','typescript'],files);
assert.equal(generated.status,0,new TextDecoder().decode(generated.output).slice(0,120));
assert(Buffer.from(generated.output).equals(readFileSync(new URL('../src/editor-policy.ts', import.meta.url))));

const kinds = ['project','component','module','namespace','service','document','config',
    'set','effect','function','parameter','instance','target','now','const','value','unknown'];
const contexts = ['doc','reference','uses','effect','type','value','general'];
const driver = `import { Terminal } from "axiom:effects"
import { editorWords, fixedRole, valueRole, ValueRole, offer, SuggestionFacts } from "./editor-policy.axiom"
main: Integer -> Integer ! {Terminal} = {
    unused in Integer => {
        for word in editorWords(false) {
            line(word)
        }
        let kinds: List(Text) = ${JSON.stringify(kinds)}
        let contexts: List(Text) = ${JSON.stringify(contexts)}
        let flags: List(Bool) = [false, true]
        for kind in kinds {
            for finite in flags {
                for local in flags {
                    var role = fixedRole(kind)
                    if role == "" {
                        role = valueRole(ValueRole(finite: finite, local: local))
                    }
                    line(role)
                    for context in contexts {
                        for same in flags {
                            let facts = SuggestionFacts(context: context, kind: kind, role: role, self: same)
                            if offer(facts) {
                                put(49)
                            } else {
                                put(48)
                            }
                        }
                    }
                    put(10)
                }
            }
        }
        return 0
    }
}
`;
files.set('driver.ax', driver);
const target = process.argv[3];
const platforms = ['arm64-macos','x86_64-macos','aarch64-linux','x86_64-linux'];
assert(platforms.includes(target), 'supply the Wasm compiler and a native target');
const assembly = api.compile(files,'driver.ax',target);
const expected = [...policy.editorWords(false)];
let decisions = 0;
for (const kind of kinds) for (const finite of [false,true]) for (const local of [false,true]) {
    const role = policy.fixedRole(kind) || policy.valueRole({finite,local});
    let flags = '';
    for (const context of contexts) for (const self of [false,true]) {
        flags += policy.offer({kind,role,context,self}) ? '1' : '0';
        decisions++;
    }
    expected.push(role,flags);
}
const portable = runAxiom(new WebAssembly.Module(api.compile(files,'driver.ax')));
assert.equal(portable.status,0);
assert.equal(Buffer.from(portable.output).toString(),expected.join('\n')+'\n');
const temp = mkdtempSync(join(tmpdir(),'axiom-rules-'));
try {
    const input = join(temp,'policy.s'), program = join(temp,'policy');
    writeFileSync(input,assembly);
    const platform = target.endsWith('-macos') ? ['-arch',target.split('-')[0]] : [];
    execFileSync(process.env.CC || 'cc',[...platform,input,'-o',program]);
    const run = process.env.AXIOM_RUNNER;
    const output = execFileSync(run || program,run ? [program] : [],{encoding:'utf8'});
    assert.equal(output,expected.join('\n')+'\n');
    console.log(decisions+' completion decisions matched Wasm, generated TypeScript and native Axiom on '+target);
} finally { rmSync(temp,{recursive:true,force:true}); }
