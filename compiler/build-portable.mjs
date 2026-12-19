// Start from the declared seed unless the caller supplies one.
import assert from 'node:assert/strict';
import { copyFileSync, existsSync, lstatSync, mkdirSync, readFileSync, realpathSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { checkedSeed, compiler, hash, rebuild, source, sources } from './bootstrap.mjs';

const args = process.argv.slice(2);
const entry = 'statements.ax';
const targets = ['arm64-macos', 'x86_64-macos', 'aarch64-linux', 'x86_64-linux', 'x86_64-linux-elf', 'aarch64-linux-elf'];

async function start(mode) {
    const seed = process.env.AXIOMC_SEED || undefined;
    if (mode === '--stdin') {
        const first = await compiler(checkedSeed(seed));
        const { status, output } = first.command([], new Map(), readFileSync(0));
        writeFileSync(status ? 2 : 1, output);
        process.exitCode = status;
        return;
    }
    const files = sources(mode === '--project');
    const first = await compiler(seed || checkedSeed());
    const { binary, current } = await rebuild(first, files);
    if (mode === '--module') return writeFileSync(1, binary);
    const target = process.env.AXIOM_TARGET || {
        'linux-x64': 'x86_64-linux', 'linux-arm64': 'aarch64-linux',
        'darwin-x64': 'x86_64-macos', 'darwin-arm64': 'arm64-macos',
    }[process.platform + '-' + process.arch];
    assert(targets.includes(target), 'Unsupported native target');
    writeFileSync(1, current.compile(files, entry, target));
}

async function portable() {
    const [seed = process.env.AXIOMC_SEED, dest = join(source, '../out/portable'), extra] = args;
    assert(!extra, 'usage: node compiler/build-portable.mjs [AXIOMC_OR_WASM [OUTPUT_DIRECTORY]]');
    const output = join(dest, 'axiomc.wasm');
    if (seed) assert.notEqual(resolve(output), resolve(seed), 'choose a separate output directory');
    const host = join(dest, 'wasm-host.mjs');
    for (const file of [host, output]) {
        const old = lstatSync(file, { throwIfNoEntry: false });
        if (old) assert(old.isFile() && old.nlink === 1, 'expected a regular, unshared output file');
        if (old && seed) assert.notEqual(realpathSync(file), realpathSync(seed), 'output would replace the seed');
    }
    if (existsSync(dest)) assert.notEqual(realpathSync(dest), source, 'choose a separate output directory');
    const files = sources();
    const first = await compiler(seed || checkedSeed());
    const { binary, candidate, current } = await rebuild(first, files);
    console.log(hash(binary), 'wasm32', binary.length);
    for (const target of targets) {
        const actual = Buffer.from(current.compile(files, entry, target));
        assert(actual.equals(candidate.compile(files, entry, target)), 'unstable output for ' + target);
        if (seed && !seed.endsWith('.wasm') && !target.endsWith('-elf')) {
            assert(actual.equals(first.compile(files, entry, target)), 'native disagreement for ' + target);
        }
        console.log(hash(actual), target, actual.length);
    }
    mkdirSync(dest, { recursive: true });
    copyFileSync(join(source, 'wasm-host.mjs'), host);
    writeFileSync(output, binary);
}

if (args.length === 1 && ['--stdin', '--module', '--project'].includes(args[0])) {
    await start(args[0]);
} else {
    await portable();
}
