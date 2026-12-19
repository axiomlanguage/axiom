// Check the actual files embedded by the CLI. Supply exactly these
// modules to Chromium, with no Rust module, server API or file backend.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { createServer } from 'node:http';
import { join, resolve } from 'node:path';
import { createInterface } from 'node:readline';

const [chrome, cli, scratch] = process.argv.slice(2);
assert(chrome && cli && scratch, 'usage: node compiler/test-browser-readers.mjs CHROMIUM AXIOM SCRATCH');
const folder = mkdtempSync(resolve(scratch, 'axiom-web-'));
const modules = new Map();
const page = `<!doctype html><meta charset="utf-8"><body>Waiting<script type="module" src="/test.js"></script>`;
const test = `import {sourceImports, through, editorDocument, check as findings} from "./core.js";
import {fileLinks} from "./readers.js";
const check = text => sourceImports("file:///app/main.ax", text).join("|");
const path = 'import { A from "one.ax", B from "two.ax" } from "../"';
const input = 'import { Size } from "../types.ax"\\nuses Size';
const diagnose = text => findings('file:///app/main.ax', input, [{uri:'file:///types.ax',text}]).map(f => f.code).join('|');
const call = 'import { choose } from "../types.ax"\\nresult = choose(safe)';
const choose = text => findings('file:///app/main.ax', call, [{uri:'file:///types.ax',text}]).map(f => f.code).join('|');
const button = 'import { Button, Flag } from "axiom:ui"\\ndark: Flag = off\\nButton Key { press { dark = on } }';
const testBuffer = (s, dirs) => findings('file:///app/main.ax', s, [], dirs).map(f => f.code).join('|');
const documentText = 'project Demo { doc "$T.name" value: T = T.name }\\nSibling';
const model = editorDocument({uri:'file:///app/main.ax',text:documentText},
    {uri:'file:///app/axiom.ax',text:'Axiom { surface = braces }'});
const linked = editorDocument({uri:'file:///app/main.ax',text:'import { A } from "./🐝 + %.ax"'});
const links = fileLinks(linked);
const moves = [{fromStart:1, fromEnd:3, toStart:2, toEnd:10}];
if (through(moves, 4) === 11 && through(moves, 8, true) === 3 &&
    links.length === 1 && links[0].uri === 'file:///app/%F0%9F%90%9D%20%2B%20%25.ax' &&
    model.declarations.map(d => d.path.join('.')).join('|') === 'Demo|Demo.value|Sibling' &&
    model.references[0].role === 'doc' && model.references[0].scope[0] === 'Demo' &&
    model.declarations[1].value.map(t => t.text).join('') === 'T.name' &&
    testBuffer(button) === '' &&
    testBuffer(button.replace('= on', '= typo')) === 'missing-reference' &&
    testBuffer('x = find("hello", regex"[a-z]+")') === '' &&
    testBuffer('import { Item } from "./temp/../absent.ax"', ['file:///app/temp']) === 'missing-import' &&
    choose('Mode = {safe}\\nchoose: Mode -> Text ! {}') === '' &&
    choose('Mode = {changed}\\nchoose: Mode -> Text ! {}') === 'missing-reference' &&
    diagnose('Size') === '' &&
    diagnose('Other') === 'missing-import-name|missing-reference' &&
    diagnose('Size') === '' &&
    check(path) === '../one.ax|../two.ax' &&
    check(path.replace('B from', 'B as from')) === '' &&
    check(']\\n' + path) === '../one.ax|../two.ax' &&
    check('@draft\\n' + path) === '' &&
    check(path.replace('one.ax', '🐝.ax')) === '../🐝.ax|../two.ax') {
  document.body.textContent = "Axiom reader passed";
}`;

const cliProcess = spawn(resolve(cli), ['serve', folder, '--bind', '127.0.0.1', '--port', '0'],
    { stdio: ['ignore', 'pipe', 'inherit'], timeout: 60000 });
const stopped = once(cliProcess, 'exit');
try {
    const output = createInterface({ input: cliProcess.stdout });
    const [line] = await Promise.race([once(output, 'line'), stopped.then(() => { throw Error('CLI stopped'); })]);
    const base = line.match(/http:\/\/127\.0\.0\.1:\d+\//)?.[0];
    assert(base, line);
    for (const name of ['core.js', 'readers.js', 'highlight.js', 'notation-map.js']) {
        const response = await fetch(base + name);
        assert.equal(response.status, 200, name);
        assert.match(response.headers.get('content-type'), /javascript/);
        const bytes = Buffer.from(await response.arrayBuffer());
        assert(bytes.equals(readFileSync(new URL('../out/web/' + name, import.meta.url))), name);
        modules.set('/' + name, bytes);
    }
    cliProcess.kill();
    await stopped;
    const requested = new Set();
    const server = createServer((req, res) => {
        requested.add(req.url);
        res.setHeader('Content-Security-Policy', "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'");
        res.setHeader('Content-Type', req.url === '/' ? 'text/html' : 'text/javascript');
        if (req.url === '/') res.end(page);
        else if (req.url === '/test.js') res.end(test);
        else if (modules.has(req.url)) res.end(modules.get(req.url));
        else res.writeHead(404).end();
    });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    try {
        const browser = spawn(chrome, ['--headless', '--disable-background-networking', '--disable-component-update',
            '--no-first-run', '--disable-sync', '--user-data-dir=' + join(folder, 'profile'), '--dump-dom',
            'http://127.0.0.1:' + server.address().port + '/'], { timeout: 60000 });
        let result = '', errors = '';
        browser.stdout.on('data', bytes => { result += bytes; });
        browser.stderr.on('data', bytes => { errors = (errors + bytes).slice(-1200); });
        const [status] = await once(browser, 'exit');
        assert.equal(status, 0, errors);
        assert.match(result, /<body>Axiom reader passed<\/body>/);
        for (const name of modules.keys()) assert(requested.has(name), name);
        assert(!requested.has('/axiom_core.wasm'));
        console.log('Chromium used the packaged Axiom reader without the Rust module');
    } finally {
        server.close();
    }
} finally {
    if (cliProcess.exitCode === null && !cliProcess.killed) cliProcess.kill();
    await stopped;
    rmSync(folder, { recursive: true, force: true });
}
