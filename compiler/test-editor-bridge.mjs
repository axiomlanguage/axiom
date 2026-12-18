// The Web client has no public tokenizer or standalone declaration reader.
// Call the same operations on the shipped Wasm and on optional frozen builds.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

export const root = fileURLToPath(new URL('../', import.meta.url));
export function trackedSources() {
    const files = execFileSync('git', ['ls-files', '-z', '--', '*.ax', '*.axiom'], { cwd: root })
        .toString().split('\0').filter(Boolean);
    assert(files.length > 0);
    return files;
}

// As in web/src/core.ts, lone UTF-16 units use reserved private scalars.
// Escape original scalars in that interval so the transport is reversible.
function encode(_, value) {
    if (typeof value !== 'string') return value;
    return value.replace(/[\ud800-\udfff\u{f0000}-\u{f0800}]/gu, c =>
        c.length === 2 ? '\u{f0800}' + c : String.fromCodePoint(0xf0000 + c.charCodeAt(0) - 0xd800));
}
function decode(_, value) {
    if (typeof value !== 'string') return value;
    return value.replace(/\u{f0800}.|[\u{f0000}-\u{f07ff}]/gsu, c =>
        c.length === 4 ? c.slice(2) : String.fromCharCode(c.codePointAt(0) - 0xf0000 + 0xd800));
}

export function wasmBridge(path = new URL('../out/web/axiom_core.wasm', import.meta.url)) {
    const core = new WebAssembly.Instance(new WebAssembly.Module(readFileSync(path)), {}).exports;
    const decoder = new TextDecoder('utf-8', { fatal: true });
    return (op, args) => {
        const input = Buffer.from(JSON.stringify({ op, ...args }, encode));
        const address = core.axiom_alloc(input.length);
        let output = 0, length = 0;
        try {
            new Uint8Array(core.memory.buffer, address, input.length).set(input);
            output = core.axiom_call(address, input.length);
            length = core.axiom_result_len();
            const json = decoder.decode(new Uint8Array(core.memory.buffer, output, length));
            const result = JSON.parse(json, /[\u{f0000}-\u{f0800}]/u.test(json) ? decode : undefined);
            assert.equal(result.error, undefined);
            return result.ok;
        } finally {
            if (output) core.axiom_free(output, length);
            core.axiom_free(address, input.length);
        }
    };
}
