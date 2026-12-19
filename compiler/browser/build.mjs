// Assemble a file:// page. Only checked-in models, the selected Wasm
// compiler and local browser adapters enter the build.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { sources } from '../bootstrap.mjs';
import { createAxiom } from '../wasm-host.mjs';

const root = fileURLToPath(new URL('../../', import.meta.url));
const read = path => readFileSync(resolve(root, path));
const local = file => read('compiler/browser/' + file).toString();
const [source = resolve(root, 'out/portable/axiomc.wasm'), file = resolve(root, 'out/portable/index.html')] = process.argv.slice(2);
const wasm = readFileSync(source);
const compiler = await createAxiom(wasm);
const transform = (args, path, source) => {
    const result = compiler.command([...args, path], new Map([[path, source]]));
    const text = new TextDecoder('utf-8', { fatal: true }).decode(result.output);
    assert.equal(result.status, 0, text.slice(0, 300));
    return text;
};
const render = path => transform(['render', '--project', '.'], path, local(path));

// Read only the dependency selected here. Use declaration spans so
// that edits to the actual compiler or CLI reach the examples verbatim.
function example(name, path) {
    const source = samples[name];
    const policy = local(path);
    const document = text => {
        const model = JSON.parse(transform(['document'], 'input.ax', text));
        assert(model.complete);
        return model.items;
    };
    const imports = document(source).filter(([kind]) => kind === 'imports');
    assert.equal(imports.length, 1);
    const [, request] = imports[0];
    assert(request.complete && request.specifier === path);
    const declarations = document(policy);
    const functions = request.bindings.map(binding => {
        assert(binding.kind === 'named' && binding.imported === binding.local);
        const matches = declarations.filter(([kind, d]) => kind === 'declarations'
            && d.kind === 'function' && !d.scope.length && d.name === binding.imported);
        assert.equal(matches.length, 1, binding.imported);
        const [, d] = matches[0];
        const last = d.value.at(-1);
        assert.equal(policy[last], '}');
        return policy.slice(d.start, last + 1);
    });
    const code = source.slice(0, request.start) + functions.join('\n\n') + source.slice(request.end);
    return transform(['view', '--as', 'compact'], name, code);
}
const page = render('page.axiom');
const style = render('style.axiom');
const script = local('client.js');
const samples = Object.fromEntries(Array.from(page.matchAll(/<option value="([-\w]+\.ax)" data-target="/g),
    ([, name]) => [name, local(name)]));
samples['identifier.ax'] = example('identifier.ax', '../../crates/axiom-cli/src/commands.axiom');
samples['pair.ax'] = example('pair.ax', '../source-scanner.ax');
assert(Object.keys(samples).length > 0);
const data = {
    binary: wasm.toString('base64'),
    // A classic blob worker also starts from an opaque file:// origin.
    worker: read('compiler/wasm-host.mjs').toString().replace(/^export /gm, '') + '\n' + local('worker.mjs'),
    examples: samples,
    units: Object.fromEntries(Array.from(sources(), ([name, text]) => [name, text.toString('utf8')]))
};
const font = read('web/fonts/JetBrainsMono-Variable.woff2');
const markers = {
    MARK: 'data:image/svg+xml;base64,' + read('site/mark.svg').toString('base64'),
    STYLE: style.replace('@@FONT@@', 'data:font/woff2;base64,' + font.toString('base64')),
    DATA: JSON.stringify(data).replaceAll('<', '\\u003c'),
    DIGEST: createHash('sha256').update(script).digest('base64'),
    CLIENT: script
};
const marker = /@@([A-Z]+)@@/g;
assert(!page.replace(marker, '').includes('@@'), 'unrecognized page placeholder');
const html = page.replace(marker, (_, key) => {
    assert(Object.hasOwn(markers, key) && markers[key]);
    return markers[key];
});
assert(!script.includes('</script'));
const licenses = ['LICENSE', 'compiler/LICENSE-UNICODE', 'web/fonts/JetBrainsMono.LICENSE.txt']
    .map(path => read(path).toString().replaceAll('--', '- -')).join('\n');
mkdirSync(dirname(file), { recursive: true });
assert.notEqual(resolve(source), resolve(file));
writeFileSync(file, html + '\n<!--\n' + licenses + '\n-->\n');
console.log('Axiom compiler page', file, wasm.length, 'Wasm bytes');
