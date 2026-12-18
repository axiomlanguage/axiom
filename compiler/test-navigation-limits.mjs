// Exercise the same protocol through the actual native binary and
// the compiler-generated Wasm module. No reference core is needed.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { resolve } from 'node:path';
import { createAxiom } from './wasm-host.mjs';

const executable = resolve(process.argv[2]);
const editor = await createAxiom(readFileSync(process.argv[3]));
let cases = 0;
function compare(args, input = '', status = 0) {
    const native = spawnSync(process.env.AXIOM_RUNNER || executable,
        process.env.AXIOM_RUNNER ? [executable, ...args] : args,
        { input, encoding:'utf8', maxBuffer: 16 << 20 });
    assert.equal(native.status, status, String(native.error || native.stderr || native.stdout).slice(0,160));
    const result = editor.command(args, [], input);
    assert.equal(result.status, status);
    assert.equal(new TextDecoder().decode(result.output),native.stdout);
    cases++;
    return native.stdout;
}
function check(input, expected) {
    const raw = compare(['names'], input + '\n', expected ? 0 : 1);
    const batch = JSON.parse(raw);
    assert.equal(batch.complete, !!expected);
    if (expected) assert.deepEqual(batch.items, [1,...expected]);
}
const file = '1 1 2 5 ';
const one = file + '1 1 1 1 0 0 ';
check('1 0 0 0 0 0', []);
check(file + '0 0 0 1 1 0 0 0', [[0]]);
check(one + '1 1 0 0 1 1', [[0,1]]);
// Different IDs in the same hash bucket, including one duplicate.
check(file + '3 1 1 1 1 1 65522 1 1 1 0 0 3 1 0 0 1 65522 1 0 0 1 1 1 0 0 1 131043', [[0,2],[0,1,3],[0]]);
check(file + '1 1 1 2147483647 0 0 1 1 0 0 1 2147483647',[[0,1]]);
check(file + '1 1 1 2147483648 0 0 0');
check(one + '1 1 0 0 4096 ' + '1 '.repeat(4095) + '1',[[0]]);
check(one + '1 1 0 0 4097');
check(one + '2 1 0 0 1 1 1 0 0 1');
check(one + '1 1 0 0 1 1 9');
check(file + '1 1 512 ' + '1 '.repeat(512) + '0 0 1 1 0 511 ' + '1 '.repeat(511) + '1 1',[[0,1]]);
check(file + '1 1 513');
check('1 16384 ' + '2 1 '.repeat(16384) + '0 0 0 1 16384 2 16384',[[4,16384]]);
check('1 16385');
const occupied = Array.from({length:65520},(_,n)=>'1 1 ' + (n + 1)).join(' ');
check(file + '65520 ' + occupied + ' 0 0 2 1 0 0 1 65520 1 0 0 1 65521', [[0,65520],[0]]);
check(file + '65521 ' + occupied + ' 1 1 65521 0 0 0');
// Both legacy indices consume list cells. An extra row must decline
// the batch even when there are many unused spelling slots.
check('1 1 1 1 166666 ' + '1 1 9 '.repeat(166666) + '0 0 1 1 0 0 1 8',[[0]]);
check('1 1 1 1 166667 ' + '1 1 9 '.repeat(166667) + '0 0 0');
check(file + '333333 ' + '1 1 9 '.repeat(333333) + '0 0 1 1 0 0 1 8',[[0]]);
check(file + '333334');
check('1 1 2 1 1 2 1 1 0 0 0');
check('1 1 2 1 0 0 1 1 1 2 2 0');
// The editor arena grows from both ends. In a scoped file, each
// root declaration needs four metadata cells and two three-cell links.
function editorCheck(input, expected) {
    const report = JSON.parse(compare(['names'], input + '\n', expected ? 0 : 1));
    assert.equal(report.complete, !!expected);
    if (expected) assert.deepEqual(report.items, [2, ...expected]);
}
const prefix = '2 1 2 1 ';
const single = prefix + '1 1 1 1 0 0 ';
const list = single + '3 2 4 1 { 3 1 1 a 4 4 1 } 1 1 0 3 2 3 4 ';
editorCheck(prefix + '0 0 0 0 0 1 1 3 0 0', [[5]]);
editorCheck(single + '0 0 2 1 3 0 0 1 6 1', [[5,[1,[0,1]]],[0,1]]);
editorCheck(list + '3 1 5 1 0 1 5 1 1 1 5 1 0', [[6,9],[7],[6,9]]);
// Reuse the same list and class addresses for different fields. Each
// query must see a fresh membership chain even when the keys repeat.
const alternating = single + '4 2 4 1 { 3 1 1 a 4 4 1 } 5 1 1 b 2 1 0 3 2 3 4 1 1 3 2 5 4 ';
editorCheck(alternating + '128 ' + '1 5 1 0 1 5 1 1 '.repeat(64).trimEnd(),
    Array.from({length:128}, (_,i) => [6, i % 2 ? 15 : 9]));
editorCheck(list + '2 1 5 1 0 1 5 2 0');
editorCheck(single + '2 1 1 1 a 1 1 1 a 0 0');
editorCheck(single + '1 3 1 1 b 1 1 0 1 4 0');
editorCheck(single + '1 1 3 4097');
editorCheck(single + '1 1 1 1 x 2 1 0 1 1 1 0 1 1 0');
editorCheck(single + '1 0 1 1 b 0 0');
editorCheck(single + '0 1 1 0 4097');
editorCheck(prefix + '1 1 1 65521 0 0 0 0 1 1 3 0 0');
editorCheck(prefix + '97000 ' + '1 1 1 '.repeat(97000) + '0 0 0 0 1 1 0 0 1 2', [[0]]);
editorCheck(prefix + '97001 ' + '1 1 1 '.repeat(97001) + '0 0 0 0 0');
editorCheck('2 2 2 1 2 1 1 1 1 1 0 0 0 0 1 2 5 1 0');
editorCheck('2 0 0 0 0 0 0 0', []);
// Version 3 preserves adjacency. Invalid inputs must fail atomically
// even after a successful earlier request in the same instance.
function domainCheck(input, expected) {
    const report = JSON.parse(compare(['names'], input + '\n', expected ? 0 : 1));
    assert.equal(report.complete, !!expected);
    if (expected) assert.deepEqual(report.items, [3, ...expected]);
}
const domain = single.replace(/^2 /,'3 ');
const numbers = domain + '7 1 4 1 { 2 2 1 1 3 4 1 } 4 4 1 & 5 4 1 . 6 4 1 * 7 2 1 0 1 1 0 ';
const oneValue = ' 1 1 5 1 0';
domainCheck(numbers + '5 1 2 3 6 7' + oneValue, [[6,'0']]);
domainCheck(numbers + '8 1 2 3 4 7 5 5 2' + oneValue, [[6,6]]);
domainCheck(numbers + '8 1 2 3 4 7 5 65526 2' + oneValue, [[7]]);
domainCheck(numbers + '5 1 2 3 6 7 3 1 5 1 0 1 5 1 1 1 5 1 0', [[6,'0'],[7],[6,'0']]);
domainCheck(numbers + '5 1 2 3 6 7 2 1 5 1 0 1 5 1 2');
domainCheck(domain + '1 65520 1 1 x 1 1 0 1 131041' + oneValue, [[7]]);
domainCheck(domain + '1 65520 1 1 x 1 1 0 1 131042' + oneValue);
domainCheck(domain + '1 1 1 1 x 1 1 0 1 65521' + oneValue);
domainCheck(domain + '1 1 7 0  1 1 0 1 1' + oneValue, [[7]]);
domainCheck(domain + '1 1 8 0  1 1 0 1 1' + oneValue, [[7]]);
domainCheck(domain + '1 1 7 1 x 1 1 0 1 1' + oneValue);
domainCheck(domain + '1 1 3 1 🐝 0 0');
domainCheck(domain + '1 1 1 4096 ' + 'x'.repeat(4096) + ' 1 1 0 1 1' + oneValue, [[7]]);
domainCheck(domain + '1 1 4 1 ( 1 1 0 4096 ' + '1 '.repeat(4095) + '1' + oneValue, [[8]]);
const truncated = Buffer.concat([Buffer.from(domain + '1 1 3 1 '),Buffer.from([0xc3]),Buffer.from(' 0 0\n')]);
assert.equal(JSON.parse(compare(['names'], truncated, 1)).complete, false);
const links = JSON.parse(compare(['links','./🐝 + %.ax','axiom:net','axiom:unknown','../a.MDX','file.AX','bad','./a\\b.ax']));
assert.deepEqual(links, [[true,'./%F0%9F%90%9D%20%2B%20%25.ax',false],
    [false,'axiom:///net.axiom',true],[false,'axiom:///unknown.axiom',false],
    [false,'../a.MDX',false],[false,null,false],[false,null,false],[true,null,false]]);
compare(['links', 'a'.repeat(4095)]);
compare(['links', 'a'.repeat(4096)], '', 1);
compare(['library','axiom:net']);
compare(['library','axiom:unknown'], '', 1);
console.log(cases + ' navigation protocol and storage checks passed');
