// Headless browser integration. Include only the Axiom compiler,
// its buffers and the byte-stream adapter in a temporary local page.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const [chrome, binary, scratch] = process.argv.slice(2);
assert(chrome && binary && scratch, 'usage: node test-wasm-browser.mjs CHROMIUM MODULE SCRATCH');
const root = dirname(fileURLToPath(import.meta.url));
const dir = mkdtempSync(join(scratch, 'axiom-browser.'));
const file = join(dir, 'check.html');
const sources = readFileSync(join(root, 'units.txt'), 'utf8').trimEnd().split('\n')
    .map(name => [name, readFileSync(join(root, name), 'base64')]);
try {
    writeFileSync(file, `<!doctype html><meta charset="utf-8"><title>Check Axiom</title><body>Waiting
<script type="module">
import { createAxiom } from "data:text/javascript;base64,${readFileSync(join(root, 'wasm-host.mjs'), 'base64')}";
try {
    const bytes = text => Uint8Array.from(atob(text), c => c.charCodeAt(0));
    const seed = bytes("${readFileSync(binary, 'base64')}");
    const api = await createAxiom(new WebAssembly.Module(seed));
    const files = new Map(${JSON.stringify(sources)}.map(([k, v]) => [k, bytes(v)]));
    const module = api.compile(files, 'statements.ax');
    if (seed.length !== module.length || !seed.every((x, i) => x === module[i])) throw Error('self build');
    const again = await createAxiom(new WebAssembly.Module(module));
    const sample = 'import { Item } from "./lib.ax"\\n// 🐝\\nuses Item\\n';
    const buffers = new Map([['main.ax', sample], ['lib.ax', 'Item\\n']]);
    const valid = again.workspace(buffers, ['main.ax'], 'definitions');
    if (!valid.complete || valid.status || valid.items[0]?.targets[0]?.path !== 'lib.ax') throw Error('definition');
    buffers.set('lib.ax', 'Other\\n');
    const changed = again.workspace(buffers, ['main.ax']);
    if (!changed.complete || !changed.findings.some(f => f.code === 'missing-import-name')) throw Error('edit');
    buffers.delete('lib.ax');
    if (!again.workspace(buffers, ['main.ax']).findings.some(f => f.code === 'missing-import')) throw Error('remove');
    if (again.tokens('a = 1').tokens.length !== 3) throw Error('tokens');
    document.body.textContent = 'Axiom browser checks passed ' + module.length + ' bytes, ' + files.size + ' sources';
} catch (error) {
    document.body.textContent = 'Failure ' + error;
}
</script>`);
    const result = spawnSync(chrome, ['--headless', '--disable-background-networking', '--disable-component-update',
        '--no-first-run', '--disable-sync', '--user-data-dir=' + join(dir, 'profile'),
        '--dump-dom', pathToFileURL(file).href], { timeout: 60000, maxBuffer: 8 << 20, encoding: 'utf8' });
    assert.ifError(result.error);
    assert.equal(result.status, 0, result.stderr.slice(-1000));
    const answer = result.stdout.match(/<body>([^<]*)<\/body>/)?.[1] ?? '';
    assert.equal(answer, 'Axiom browser checks passed ' + readFileSync(binary).length + ' bytes, ' + sources.length + ' sources',
        result.stdout.slice(0, 220));
    console.log(answer);
} finally {
    rmSync(dir, { recursive: true, force: true });
}
