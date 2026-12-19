// Cold build for the file CLI. Both artifacts must agree across the
// two self-built modules. Only the verified compiler reads Axiom text.
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { checkedSeed, compiler, rebuild, source, sources } from '../compiler/bootstrap.mjs';

const [out, target] = process.argv.slice(2);
const files = sources(true);
const { candidate, current } = await rebuild(await compiler(checkedSeed()), files);
const name = 'commands.axiom';
const policy = new Map([[name, readFileSync(join(source, '../crates/axiom-cli/src', name))]]);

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

artifact('commands.rs', ['gen', name, '--to', 'rust'], policy);
if (target) artifact('driver.s', ['driver', '--target', target, '--project', '.', 'statements.ax'], files);
