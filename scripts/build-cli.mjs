// Cold build for the file CLI. All artifacts must agree across the
// two self-built modules. Only the verified compiler reads Axiom text.
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { checkedSeed, compiler, rebuild, source, sources } from '../compiler/bootstrap.mjs';

const [out, ...steps] = process.argv.slice(2);
assert(steps.length, 'missing Axiom build plan');
const files = sources(true);
const { candidate, current } = await rebuild(await compiler(checkedSeed()), files);
for (const file of ['src/commands.axiom', 'src/build.spec.axiom']) {
    files.set(file, readFileSync(join(source, '../crates/axiom-cli', file)));
}

function artifact(path, args, input) {
    const emit = tool => {
        const result = tool.command(args, input);
        const bytes = Buffer.from(result.output);
        if (result.status !== 0) throw new Error(path + ': ' + bytes.toString('utf8', 0, 512));
        return bytes;
    };
    const bytes = emit(current);
    assert(bytes.equals(emit(candidate)), 'unstable compiler output for ' + path);
    writeFileSync(join(out, path), bytes);
}

// Cargo passes each vector with its length. No shell or string splitting.
for (let i = 0; i < steps.length;) {
    const path = steps[i++];
    const size = Number(steps[i++]);
    assert(/^[a-z_]+\.(rs|s)$/.test(path), 'invalid output name');
    assert(Number.isSafeInteger(size) && size > 0 && size <= steps.length - i, 'invalid argument count');
    artifact(path, steps.slice(i, i + size), files);
    i += size;
}
