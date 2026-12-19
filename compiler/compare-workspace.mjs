// Compare actual diagnostics on repository entries. This is a development
// test. Neither checker depends on the other. Run from the repository root.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { readFileSync, realpathSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { createAxiom } from './wasm-host.mjs';

const [compiler, cli, ...flags] = process.argv.slice(2);
const diagnostic = flags.includes('--diagnostics');
if (diagnostic) flags.splice(flags.indexOf('--diagnostics'), 1);
const option = flags.indexOf('--portable');
const seed = option < 0 ? undefined : flags.splice(option, 2)[1];
assert(option < 0 || seed, 'expected a portable module after --portable');
assert(compiler && cli && flags.every(f => ['--require-parity', '--together'].includes(f)),
    'usage: node compiler/compare-workspace.mjs AXIOMC AXIOM [--together] [--diagnostics] [--require-parity] [--portable MODULE]');
const root = realpathSync('.');
const all = execFileSync('git', ['ls-files', '-z', '--', '*.ax', '*.axiom'], { encoding: 'utf8' })
    .split('\0').filter(Boolean);
const files = all.filter(p => !p.startsWith('compiler/') &&
        !/^\uFEFF?@draft[ \t]*(?:\r?\n|$)/.test(readFileSync(p, 'utf8')));
assert(files.length > 0);

// Never give the portable reader a directory handle. It sees exactly
// the bytes supplied here, plus its own embedded standard library.
const portable = seed && await createAxiom(readFileSync(seed));
const buffers = new Map();
if (portable) {
    const paths = execFileSync('git', ['ls-files', '-z', '--', '*.ax', '*.axiom', '*.md', '*.mdx', '*.jsx', '*.nao', '*.pseudo'],
        { encoding: 'utf8' }).split('\0').filter(Boolean);
    for (const path of paths) buffers.set(path, readFileSync(path));
}

function run(command, args) {
    const result = spawnSync(resolve(command), args, { cwd: root, maxBuffer: 64 * 1024 * 1024 });
    if (result.error) throw result.error;
    assert(result.status !== null, result.signal || command);
    const report = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(result.stdout));
    assert.equal(report.version, 1);
    assert(Array.isArray(report.findings) && Array.isArray(report.errors));
    const expected = { status: result.status, ...report };
    if (command === compiler && portable) {
        const actual = diagnostic ? portable.check(buffers, args.slice(3)) : portable.workspace(buffers, args.slice(3));
        assert.deepEqual(actual, expected, 'portable and native workspace differ for ' + args[3]);
    }
    return expected;
}

const baseline = run(cli, ['check', '.', '--json']);
assert.deepEqual(baseline.errors, []);
assert([0, 1].includes(baseline.status));
const original = new Map();
for (const finding of baseline.findings) {
    if (!original.has(finding.uri)) original.set(finding.uri, []);
    original.get(finding.uri).push(finding);
}

// A multiset preserves repeated findings without imposing publication order.
// Converted coordinates cannot stand in for an original source position.
const fields = ({ start, end, code, message, severity }) => ({ start, end, code, message, severity });
const key = f => JSON.stringify([f.source ?? 'original', fields(f)]);
function compare(files, together) {
    const totals = { files: files.length, identical: 0, emptyBoth: 0, matched: 0, missing: 0, additional: 0, interrupted: 0 };
    const differences = [];
    for (const path of files) {
        const expected = original.get(pathToFileURL(resolve(root, path)).href) ?? [];
        const result = together ?? run(compiler, [diagnostic ? 'check' : 'workspace', '--json', root, path]);
        if (!result.complete || result.errors.length || ![0, 1].includes(result.status)) {
            totals.interrupted++;
            differences.push({ path, status: result.status, errors: result.errors });
            continue;
        }
        const outstanding = new Map();
        for (const f of result.findings.filter(f => f.path === path)) {
            assert(['original', 'converted'].includes(f.source));
            if (!outstanding.has(key(f))) outstanding.set(key(f), []);
            outstanding.get(key(f)).push({ source: f.source, ...fields(f) });
        }
        const missing = [];
        for (const f of expected) {
            if (outstanding.get(key(f))?.pop()) totals.matched++;
            else missing.push(fields(f));
        }
        const additional = [...outstanding.values()].flat();
        totals.missing += missing.length;
        totals.additional += additional.length;
        if (missing.length || additional.length) differences.push({ path, missing, additional });
        else {
            totals.identical++;
            if (!expected.length) totals.emptyBoth++;
        }
    }
    const parity = totals.identical === totals.files;
    return { parity, totals, differences };
}

// Imports still expand each group. Include drafts and compiler inputs
// in two ordinary workspaces. Also reverse the active entries to
// exercise owner identities independent of index allocation order.
function group(entries) {
    assert(entries.length > 0);
    const result = run(compiler, [diagnostic ? 'check' : 'workspace', '--json', root, ...entries]);
    return compare(entries, result);
}

function jointReports() {
    const groups = {
        active: group(files),
        reversed: group([...files].reverse()),
        product: group(all.filter(f => !f.startsWith('compiler/'))),
        compiler: group(all.filter(f => f.startsWith('compiler/'))),
    };
    return { parity: Object.values(groups).every(g => g.parity), groups };
}

const report = flags.includes('--together') ? jointReports() : compare(files);
console.log(JSON.stringify(report, null, 2));
if (flags.includes('--require-parity') && !report.parity) process.exitCode = 1;
