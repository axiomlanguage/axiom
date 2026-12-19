// Compare the Axiom reader with its generated Rust projection in the editor.
// Every case in the direct group has to be answered by Axiom.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createAxiom } from './wasm-host.mjs';
import { wasmBridge } from './test-editor-bridge.mjs';

const api = await createAxiom(readFileSync(process.argv[2]));
const core = wasmBridge(process.argv[3]);
const totals = {direct:0, finite:0, empty:0, declined:0, labels:0};

function compare(expressions, direct = true, oracle) {
    const source = {uri:'file:///values.ax', group:'folder',
        text:expressions.map((s,i)=>'Item'+i+' = '+s).join('\n')};
    const model = core('parseSource',{source});
    assert.equal(model.declarations.length, expressions.length);
    const doc = api.parseDocument(source);
    assert(doc, 'incomplete document starting with '+expressions[0]);
    assert.deepEqual(doc,model);
    const queries = model.declarations.map(owner=>({uri:source.uri,owner,field:'value'}));
    const answers = api.lookup([model],queries);
    assert(answers);
    const {handle} = core('createNameResolver',{documents:[model]});
    try {
        for(const [i,{owner}] of queries.entries()){
            const expected = core('finiteValues',{handle,owner,tokens:owner.value}) ?? undefined;
            const answer = answers[i];
            if (oracle) assert.deepEqual(expected, oracle[i], expressions[i]);
            if (direct) {
                assert(!answer.unsupported,'declined '+expressions[i]);
                assert.deepEqual(answer.values,expected,expressions[i]);
                totals.direct++;
                if (expected) {
                    totals.finite++;
                    if(!expected.length) totals.empty++;
                    totals.labels += expected.length;
                }
            } else {
                assert.equal(answer.unsupported,true,expressions[i]);
                totals.declined++;
            }
        }
    } finally { core('release',{handle}); }
}

compare(['{1,2,3} ∖ {2} ∩ {3,1}', '{1} ∪ {2,3} ∖ {1,2}', '{"∖", "∪", "∩"} ∖ {"∪"}'],
    true, [['1','3'], ['1','3'], ['"∖"','"∩"']]);
// Empty candidates do not need the other domain's scalar predicate.
// A symbolic left operand of difference must never be enumerated from the right.
compare(['∅ ∩ Unit', 'Unit ∩ ∅', '∅ ∖ Unit', 'Unit ∖ ∅', '∅ ∪ Unit',
    '{3,1,2} ∪ {1,4,3,5}', '{3,1,2} ∩ {2,3}', '{3,1,2} ∖ {1}',
    'Natural ∩ {3,-1,2}', '{3,-1,2} ∖ Natural', 'Natural ∖ {3,-1,2}',
    '(∅ ∩ Unit) ∪ {7}', '∅ ∩ Missing', '∅ ∩ (1..2 by 0)'],
    true, [[], [], [], undefined, undefined, ['3','1','2','4','5'], ['3','2'], ['3','2'],
        ['3','2'], ['-1'], undefined, ['7'], undefined, undefined]);
const values = '{-3, -2.5, -1, -0, +0, 0.001, 3e-1, +1, 1.00, 2, 10, 100}';
const domains = ['Integer','Natural','Number','ℤ','ℕ','ℝ','ℚ',
    '..-1','0..','-3..+5','1.5..10.0','-0.1..0.6 by 0.2','-2.. by 2','..3 by 2',
    '1.5e-1..0.45 by 0.05','Natural by 2','Integer by +2','Number by 0.001','ℕ by 3','ℚ by 0.5',
    '-900000000000..900000000000 by 4'];
for (const op of ['&','∩','\\','∖','|','∪']) {
    compare(domains.flatMap(domain=>[domain+' '+op+' '+values, values+' '+op+' '+domain]));
}
for (const op of ['+','-','*']) {
    compare(['1','0','-0','100','0.1','-0.05','3.0e-1','-2','2.50'].flatMap(n=>[
        values+' '+op+' '+n, '({10, 20} '+op+' '+n+') ∪ {0,1.0,100}', '∅ '+op+' '+n
    ]));
}
compare([
    '0..1 by 0.01','{0,0.3,0.36,1,1.1} & Item0','Item1 * -100','Item2 \\ {0,-30}',
    '{1,2,3} * 0','0..10 * 0','{+10,-10} - 10','{1,2} * 0.5 + 0.25','(0..10) \\ {0,2}',
    '{10, -10} ∩ ℕ','{a,b} ∩ Text','{-1,1} & 0. .1','{-1,1} & (0.\n.1)',
    '{3} & (1..9 by 2)','{3} & (1..9 by 0)','{3} & (1..9 by -2)',
    'regex"[a-z]+"','language"markdown"','svg"<path/>"','regex"[a]" | {red}',
    '-9223372036854775808..9223372036854775807', 'Item0(5)', '2 of Colour', '10 * 0', '5 + 6', '{1, 2} & ..5 by 2',
    '{"x", x, "\\u0078", "🕊", "\\ud83d\\udd4a", "true", true, false, "false", null, "null"}',
    '{"\\\\", "\\u005c", "a\\tb", "a\\u0009b", "\\n", "\\b", "\\f", "\\/","/"}',
    "{'\\\\', '\\n', '\\t', 'name', name, '\\q'}", '{"\\uD800","\\ud800","\\uDC00"}',
    '"'+ 'a'.repeat(4097) +'"','svg"<path d=\'' + '0 '.repeat(2200) + '\'/>"',
    '{9223372036854775806} + 1','{-9223372036854775806} - 1',
    '{0.000000000000000001} * 10','{2} * -0.1','{3} & 1..9 by 2',
]);
compare(['{1} * 1e-19','{9223372036854775807} + 1','{0.000000000000000001} * 0.01',
    '{3} & (1..9 | 20..40)', '{"'+'a'.repeat(4097)+'"}','{2} & 0..1e30'],false);
// These expectations do not come from either implementation. In particular,
// both readers once could accept a wrong upper endpoint as a grid member.
compare([
    '{-6,-5,-4,-3,-2,-1,0} & ((1..6 by 2) * -1)',
    '{-1.4,-1,0,1} & (-0.5..0.7 by 0.5 * -2)',
    '{-9,-7.5,-6,1.5} & (..2.7 by 0.5 * -3)',
    '{2,1,2.0} | {3} & {4} \\ {2}',
    '{1,2,3} \\ {2} & {2,3}', '({1,2,3} \\ {2}) & {2,3}',
    '{} * 0', '(1..6 by 2) * 0', '{1,2} | {2.0,3.00}',
    '(Item4 | Item5) & Item4', 'Item10', 'Item11 | {1}',
], true, [
    ['-5','-3','-1'], ['-1','0','1'], ['-7.5','-6','1.5'],
    ['2','1'], ['3'], ['3'], [], ['0'], ['1','2.0','3.00'], ['3'], undefined, undefined,
]);
compare(['(0..3 & 4..7) * 0','(1..100 by 4 & 3..100 by 6) * 0',
    '(1..8 by 4 & 3..8 by 6) * 0','(0..50 by 4 & 3..50 by 6) * 0',
    '{0,1,2,3,5,7,9,11,21,33,45,57,69,81,93,105} & (1..100 by 4 & 3..100 by 6)',
    '{0,0.000002,0.0000036,0.000006,0.0000072} & (0..1 by 0.0000012 & 0..1 by 0.0000018)',
], true, [[], ['0'], [], [], ['9','21','33','45','57','69','81','93'], ['0','0.0000036','0.0000072']]);
compare(['((1..5 by 2) \\ {1,3,5}) * 0','Text * 0',
    '('.repeat(193)+'{42}'+')'.repeat(193)], false, Array(3).fill(undefined));

// Independent small-grid oracle. Enumeration belongs to this test only.
for (const stride of [2,3,5,11]) {
    const inputs = [], answers = [];
    for (const low of [-9,-1,0,3]) for (const width of [0,1,4,7,10]) {
        const high = low + width;
        const candidates = Array.from({length: 2*width+5}, (_, i) => i-2*high-2);
        inputs.push('{' + candidates + '} & (' + low + '..' + high + ' by ' + stride + ') * -2');
        const members = [];
        for (let x = low; x <= high; x += stride) members.unshift(String(-2*x));
        answers.push(members);
    }
    compare(inputs, true, answers);
}
console.log(JSON.stringify(totals));
