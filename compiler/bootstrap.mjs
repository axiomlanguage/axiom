// Bootstrap transport shared by the native, portable and editor builds.
// Only the Axiom module interprets source text or emits instructions.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync, realpathSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createAxiom } from './wasm-host.mjs';

export const source = dirname(fileURLToPath(import.meta.url));
export const hash = bytes => createHash('sha256').update(bytes).digest('hex');
const entry = 'statements.ax';
const bundled = join(source, 'seed.wasm');

// Hash the same bytes we instantiate. An explicit external compiler is
// trusted by its caller, even when the bundled seed is unavailable.
export function checkedSeed(path = bundled) {
    const bytes = readFileSync(path);
    if (resolve(path) === bundled || realpathSync(path) === bundled) {
        const expected = readFileSync(join(source, 'seed.sha256'), 'utf8');
        assert.equal(hash(bytes) + '  seed.wasm\n', expected, 'Axiom seed digest mismatch');
    }
    return bytes;
}

export function sources(project = false) {
    // The graph build must work without units.txt. Give it a snapshot
    // of sibling files and let the Axiom reader follow the imports.
    const names = project
        ? readdirSync(source, { withFileTypes: true }).filter(f => f.isFile() && f.name.endsWith('.ax')).map(f => f.name)
        : readFileSync(join(source, 'units.txt'), 'utf8').trimEnd().split('\n');
    assert.equal(new Set(names).size, names.length, 'duplicate compiler unit');
    return new Map(names.map(name => {
        assert(/^[\w.-]+\.ax$/.test(name), 'Expected a compiler unit basename');
        return [name, readFileSync(join(source, name))];
    }));
}

export async function compiler(seed) {
    if (typeof seed !== 'string') return createAxiom(seed);
    if (seed.endsWith('.wasm')) return createAxiom(checkedSeed(seed));
    return {
        compile(_files, name, target = 'wasm32') {
            return execFileSync(resolve(seed), ['compile', '--target', target, '--project', source, name],
                { maxBuffer: 64 << 20 });
        },
    };
}

// A change to the emitter can legitimately change the first generation.
// Compare two generations made by the current program, on one snapshot.
export async function rebuild(first, files) {
    const candidate = await createAxiom(first.compile(files, entry));
    const binary = Buffer.from(candidate.compile(files, entry));
    const current = await createAxiom(binary);
    assert(binary.equals(current.compile(files, entry)), 'unstable Axiom compiler module');
    return { binary, candidate, current };
}
