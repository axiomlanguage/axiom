// Build both editor adapters from the same Axiom module.
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { checkedSeed, compiler, hash, rebuild, source, sources } from '../compiler/bootstrap.mjs';

const root = dirname(source);
const files = sources();
const cache = join(root, 'target/axiom-readers');
const modulePath = join(cache, 'axiomc.wasm');
const stamp = join(cache, 'sources.sha256');
const hostBytes = readFileSync(join(source, 'wasm-host.mjs'));

// Check the bundled seed even on a warm cache. An explicit compiler
// never consumes or changes the default cache.
async function load(seed) {
    if (seed) return (await rebuild(await compiler(seed), files)).binary;
    const bytes = checkedSeed();
    const key = hash(JSON.stringify([hash(bytes), hash(hostBytes), ...Array.from(files, ([name, data]) => [name, hash(data)])]));
    if (existsSync(stamp) && existsSync(modulePath)) {
        const cached = readFileSync(modulePath);
        if (readFileSync(stamp, 'utf8') === key + ' ' + hash(cached)) return cached;
    }
    const { binary } = await rebuild(await compiler(bytes), files);
    mkdirSync(cache, { recursive: true });
    writeFileSync(modulePath, binary);
    writeFileSync(stamp, key + ' ' + hash(binary));
    return binary;
}

const binary = await load(process.env.AXIOMC_SEED);
const host = hostBytes.toString('utf8').replace(/^export /gm, '');
// Keep each adapter self-contained. No second fetch, worker, dynamic
// code evaluation, or filesystem access on the editor request path.
const reader = 'createEditor(() => new WebAssembly.Module(Uint8Array.from(atob("' +
    binary.toString('base64') + '"), c => c.charCodeAt(0))))';
for (const [folder, expose] of [['src', 'module.exports = '], ['web', 'export const { read, diagnose, parseDocument, fileLinks } = ']]) {
    const dest = join(root, 'out', folder);
    mkdirSync(dest, { recursive: true });
    writeFileSync(join(dest, 'readers.js'), host + '\n' + expose + reader + ';\n');
}
console.log('Axiom editor module', hash(binary), binary.length, 'bytes');
