// Offline Chromium, including the bytes handed to the download manager.
// Playwright is a test dependency only. Pass an empty scratch directory.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { resolve, join } from 'node:path';
import { sources } from '../bootstrap.mjs';
import { pathToFileURL } from 'node:url';

const [chrome, html, native, scratch] = process.argv.slice(2).map(p => resolve(p));
assert(scratch, 'usage: node test.mjs CHROMIUM PAGE AXIOMC EMPTY_DIR');
const { chromium } = createRequire(import.meta.url)('playwright-core');
const browser = await chromium.launch({ executablePath: chrome, headless: true });
try {
    const page = await browser.newPage({ offline: true, viewport: { width: 1320, height: 826 } });
    page.setDefaultTimeout(9000);
    const errors = [], external = [];
    page.on('pageerror', err => errors.push(err.message));
    page.on('request', req => { if (/^https?:/.test(req.url())) external.push(req.url()); });
    await page.goto(pathToFileURL(html).href);
    const input = page.locator('#input'), output = page.locator('#output');
    const ready = () => page.waitForSelector('#state.good');
    const rejected = () => page.waitForSelector('#state.error');
    const targets = await page.locator('#target option').evaluateAll(nodes => nodes.map(n => n.value));
    const platforms = ['aarch64-linux', 'x86_64-linux', 'arm64-macos', 'x86_64-macos',
        'wasm32', 'aarch64-linux-elf', 'x86_64-linux-elf'];
    assert.deepEqual(new Set(targets), new Set(['cpp', 'swift', 'rust', 'typescript', ...platforms]));
    let total = 0;
    const examples = [['identifier',0], ['fibonacci',55], ['search',4], ['utf8',4], ['square',42],
        ['remainder',6], ['rows',8], ['temperature',0], ['iterations',0], ['hallo',0]];
    for (const [sample, expected] of examples) {
        await page.selectOption('#example', sample + '.ax');
        await ready();
        const dir = join(scratch, sample);
        mkdirSync(dir);
        const text = await input.inputValue();
        writeFileSync(join(dir, 'main.ax'), text);
        for (const target of ['hallo', 'temperature', 'iterations'].includes(sample) ? platforms : targets) {
            await page.selectOption('#target', target);
            await ready();
            const [download] = await Promise.all([page.waitForEvent('download'), page.click('#save')]);
            const path = join(dir, download.suggestedFilename());
            await download.saveAs(path);
            const args = platforms.includes(target) ? ['compile', '--target', target, 'main.ax']
                : ['gen', 'main.ax', '--to', target];
            const bytes = execFileSync(native, [...args, '--from', 'compact'], { cwd: dir });
            assert(readFileSync(path).equals(bytes), sample + ' ' + target);
            assert.equal(await page.isDisabled('#copy'), target === 'wasm32' || target.endsWith('-elf'));
            if (target === 'cpp') assert.equal(await output.textContent(), bytes.toString());
            total++;
        }
        await page.click('#run');
        await page.waitForSelector('#console.result');
        assert((await page.locator('footer').innerText()).includes('Exit-Code ' + expected));
        if (sample === 'identifier') {
            await page.selectOption('#target', 'cpp');
            await ready();
            await page.screenshot({ path: join(scratch, 'cli.png') });
            for (const [id, code] of [['team 42',1], ['',1], ['ö',1], ['x'.repeat(64),0], ['x'.repeat(65),1], ['a-b_2',0]]) {
                await input.fill(text.replace('team.42', id));
                await ready();
                await page.click('#run');
                await page.waitForSelector('#console.result');
                assert.equal(await page.textContent('#console'), 'Exit-Code ' + code);
            }
            await page.click('#reset');
            await ready();
            assert.equal(await input.inputValue(), text);
            await page.setViewportSize({ width: 390, height: 844 });
            assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
            await page.screenshot({ path: join(scratch, 'cli-phone.png') });
            await page.setViewportSize({ width: 1320, height: 826 });
            await page.selectOption('#target', targets.at(-1));
            await ready();
        }
        if (sample === 'utf8') {
            for (const [word, width] of [['A',1], ['é',2], ['€',3], ['',0], ['🐝',4]]) {
                await input.fill(text.replace('🐝', word));
                await ready();
                await page.click('#run');
                await page.waitForSelector('#console.result');
                assert((await page.locator('footer').innerText()).includes('Exit-Code ' + width));
            }
        }
        if (sample === 'temperature') {
            assert.equal(await page.textContent('#console'), 'Mittlere Temperatur im Raum: 21.25 °C\n');
            await page.screenshot({ path: join(scratch, 'temperature.png') });
        }
        if (sample === 'iterations') {
            assert.equal(await page.textContent('#console'), '5000250000\n');
            await page.screenshot({ path: join(scratch, 'iterations.png') });
            await input.fill(text.replace('100000', '31776'));
            await ready();
            await page.click('#run');
            await page.waitForSelector('#console.result');
            assert.equal(await page.textContent('#console'), '504936528\n');
        }
        if (sample === 'hallo') assert.equal(await page.textContent('#console'), 'Hallo aus Axiom!\n');
        assert.equal(await page.inputValue('#target'), targets.at(-1));
    }

    // This is the real compiler project. Exercise the starting snapshot,
    // retain a changed file across tabs and run the altered compiler itself.
    page.setDefaultTimeout(35000);
    await page.selectOption('#example', 'compiler');
    const units = sources(), project = join(scratch, 'compiler');
    mkdirSync(project);
    for (const [name, source] of units) writeFileSync(join(project, name), source);
    assert.equal(await page.locator('#unit option').count(), units.size);
    assert.equal(await page.inputValue('#unit'), 'command.ax');
    const help = await input.inputValue();
    assert.equal(help, units.get('command.ax').toString());
    for (const target of [...platforms.slice(0,4), ...platforms.slice(5), 'wasm32']) {
        await page.selectOption('#target', target);
        await ready();
        const [download] = await Promise.all([page.waitForEvent('download'), page.click('#save')]);
        const path = join(scratch, download.suggestedFilename());
        assert(download.suggestedFilename().startsWith('axiomc'));
        await download.saveAs(path);
        const bytes = execFileSync(native, ['compile', '--target', target, '--project', project, 'statements.ax'],
            { maxBuffer: 32 << 20 });
        assert(readFileSync(path).equals(bytes), 'compiler ' + target);
        total++;
    }
    const identical = () => page.waitForSelector('#state.good:text("Bytegleich mit dem Startmodul")');
    await identical();
    await page.screenshot({ path: join(scratch, 'compiler.png') });
    const edit = help.replace('axiomc compile [', 'Mein Axiom [');
    assert.notEqual(edit, help);
    await input.fill(edit);
    assert(await page.isDisabled('#save'));
    await page.selectOption('#unit', 'statements.ax');
    assert.equal(await input.inputValue(), units.get('statements.ax').toString());
    await page.selectOption('#unit', 'command.ax');
    assert.equal(await input.inputValue(), edit);
    await ready();
    assert.equal(await page.textContent('#state'), 'Compiler geändert');
    await page.click('#run');
    await page.waitForSelector('#console.result');
    assert.match(await page.textContent('#console'), /^Mein Axiom \[/);
    await input.fill('broken(');
    await rejected();
    assert(await page.isDisabled('#save'));
    await page.click('#reset');
    await identical();
    assert.equal(await input.inputValue(), help);
    await page.click('#run');
    await page.waitForSelector('#console.result');
    assert.equal(await page.textContent('#console'), execFileSync(native, ['--help']).toString());
    await page.setViewportSize({ width: 390, height: 844 });
    await page.selectOption('#unit', 'source-scanner.ax');
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await page.screenshot({ path: join(scratch, 'compiler-phone.png') });
    await page.setViewportSize({ width: 1320, height: 826 });
    await page.selectOption('#example', 'hallo.ax');
    await ready();
    await page.selectOption('#target', 'cpp');
    await rejected();
    assert(await page.isDisabled('#save'));
    await page.selectOption('#example', 'square.ax');
    await ready();
    const original = await input.inputValue();
    await input.fill('broken(');
    assert(await page.isDisabled('#save'));
    await rejected();
    assert(await page.isDisabled('#copy'));
    assert(!(await output.textContent()).includes('square('));
    await input.fill(original.replace('square(6)', 'square(8)'));
    await page.selectOption('#target', 'swift');
    await page.selectOption('#target', 'cpp');
    await ready();
    assert.match(await output.textContent(), /square\(std::int64_t\(8\)\)/);
    await input.press('Control+Enter');
    await page.waitForSelector('#console.result');
    assert.match(await page.textContent('#console'), /Exit-Code 70/);
    await page.selectOption('#example', 'fibonacci.ax');
    await page.selectOption('#example', 'square.ax');
    assert((await input.inputValue()).includes('square(8)'));
    await page.click('#reset');
    assert.equal(await input.inputValue(), original);
    await page.selectOption('#target', 'wasm32');
    await input.fill('main(n: Integer) -> Integer ! {} = { var x = 0; while x == 0 { x = 0 }; return x }');
    await ready();
    await page.click('#run');
    await page.waitForSelector('#run.active');
    await page.click('#run');
    assert.equal(await page.textContent('#exit'), 'Gestoppt');
    await page.click('#run');
    await page.waitForSelector('#console.error');
    assert.match(await page.textContent('#console'), /Zeitlimit/);

    await page.selectOption('#example', 'fibonacci.ax');
    await ready();
    await page.click('#run');
    await page.waitForSelector('#console.result');
    await page.screenshot({ path: join(scratch, 'desktop.png') });
    await page.setViewportSize({ width: 390, height: 844 });
    await page.selectOption('#target', 'aarch64-linux');
    await ready();
    assert.match(await output.textContent(), /AxFn302/);
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await page.screenshot({ path: join(scratch, 'phone.png') });
    assert.deepEqual(errors, []);
    assert.deepEqual(external, []);
    console.log(total, 'downloads matched.', examples.length, 'examples, compiler self-build, edited help, invalid input, cancellation, timeout and recovery passed offline.');
} finally {
    await browser.close();
}
