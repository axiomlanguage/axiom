import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFile, readdir, mkdtemp, mkdir, writeFile, rm, symlink, realpath, lstat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { spawnSync } from 'node:child_process';
import { analyze } from '../out/src/core.js';
import { analyzeImplementationAnchors } from '../out/src/traceability.js';

const skill = fileURLToPath(new URL('../.agents/skills/axiom/', import.meta.url));
const pluginSkill = fileURLToPath(new URL('../skills/axiom/', import.meta.url));
const pluginManifest = fileURLToPath(new URL('../plugin.json', import.meta.url));
const copilotAgent = fileURLToPath(new URL('../com.github.copilot/agents/axiom.agent.md', import.meta.url));
const bootstrapInstaller = fileURLToPath(new URL('../install.sh', import.meta.url));
const installer = fileURLToPath(new URL('../scripts/install-skill.mjs', import.meta.url));
const mini = join(skill, 'assets', 'mini-project');
const run = (...args) => spawnSync(process.execPath, [installer, ...args], { encoding: 'utf8' });
async function sandbox(t) {
  const root = await mkdtemp(join(await realpath(tmpdir()), 'axiom skill ü 空 '));
  t.after(() => rm(root, { recursive: true, force: true }));
  return root;
}
async function snapshot(root) {
  const result = {};
  for (const name of (await readdir(root)).sort()) {
    const path = join(root, name), info = await lstat(path);
    result[name] = info.isDirectory() ? await snapshot(path) : (await readFile(path)).toString('base64');
  }
  return result;
}

test('bootstrap installer is valid Bash and installs extension plus Agent Plugin', async () => {
  const syntax = spawnSync('bash', ['-n', bootstrapInstaller], { encoding: 'utf8' });
  assert.equal(syntax.status, 0, syntax.stderr);

  const text = await readFile(bootstrapInstaller, 'utf8');
  assert.match(text, /BASH_SOURCE/);
  assert.match(text, /--install-extension/);
  assert.ok(text.includes('chat-plugin/install'));
  assert.match(text, /vscode-insiders/);
  assert.match(text, /trap cleanup/);
  assert.doesNotMatch(text, /gh repo clone/);
});

test('portable skill metadata and packaged references exist', async () => {
  const text = await readFile(join(skill, 'SKILL.md'), 'utf8');
  const frontmatter = /^---\r?\n([\s\S]*?)\r?\n---\r?\n/.exec(text);
  assert.ok(frontmatter);
  const fields = Object.fromEntries(frontmatter[1].split(/\r?\n/).map(line => {
    const split = line.indexOf(':');
    assert.ok(split > 0);
    return [line.slice(0, split), line.slice(split + 1).trim()];
  }));
  assert.deepEqual(Object.keys(fields).sort(), ['description', 'name']);
  assert.equal(fields.name, 'axiom');
  assert.ok(fields.description.length > 30);
  for (const [, link] of text.matchAll(/\]\(([^)]+)\)/g)) {
    assert.ok((await lstat(join(skill, link))).isDirectory() || (await lstat(join(skill, link))).isFile());
  }
});

test('agent plugin packages the canonical skill and VS Code Axiom agent', async () => {
  const manifest = JSON.parse(await readFile(pluginManifest, 'utf8'));
  assert.equal(manifest.$schema, 'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json');
  assert.equal(manifest.name, 'axiom');
  assert.equal(manifest.version, '0.6.3');
  assert.deepEqual(await snapshot(pluginSkill), await snapshot(skill));

  const agent = await readFile(copilotAgent, 'utf8');
  assert.match(agent, /^---\r?\n[\s\S]+?\r?\n---\r?\n/);
  assert.match(agent, /name: Axiom/);
  assert.match(agent, /axiom/);
});

test('mini-project has exact declarations, imports, dependencies, open finding and anchor', async () => {
  const names = ['contract.spec.axiom', 'delivery.plan.axiom', 'rationale.md'];
  const group = pathToFileURL(mini).href;
  const sources = await Promise.all(names.map(async name => ({
    uri: pathToFileURL(join(mini, name)).href, group, text: await readFile(join(mini, name), 'utf8')
  })));
  const analysis = analyze(sources);
  const [contract, plan, rationale] = analysis.documents;
  assert.deepEqual(contract.declarations.map(d => [d.path.join('.'), d.kind]), [
    ['Draft', 'set'], ['Storage', 'effect'], ['Outcome', 'value'], ['NoteSaving', 'module'], ['NoteSaving.save', 'function']
  ]);
  assert.deepEqual(plan.declarations.map(d => [d.path.join('.'), d.kind]), [
    ['SaveNotePlan', 'namespace'], ['SaveNotePlan.status', 'value'], ['SaveNotePlan.Contract', 'namespace'],
    ['SaveNotePlan.Contract.order', 'value'], ['SaveNotePlan.Implement', 'namespace'], ['SaveNotePlan.Implement.order', 'value']
  ]);
  assert.equal(rationale.document.format, 'markdown');
  assert.deepEqual(rationale.declarations, []);
  assert.deepEqual(rationale.references, []);
  assert.deepEqual(plan.imports.map(i => [i.complete, i.specifier, i.bindings.map(b => [b.kind, b.local]), analysis.importTarget(plan, i)?.source.uri]), [
    [true, './contract.spec.axiom', [['named', 'NoteSaving']], contract.source.uri],
    [true, './rationale.md', [['document', 'Rationale']], rationale.source.uri]
  ]);
  assert.deepEqual(plan.references.map(r => [r.scope.join('.'), r.path.join('.'), r.role ?? 'structure',
    analysis.resolve(r).map(d => [d.uri, d.path.join('.'), d.kind])]), [
    // The parser collects the finite state token; analysis treats it as a literal.
    ['SaveNotePlan', 'proposed', 'structure', []],
    ['SaveNotePlan', 'Rationale', 'doc', [[rationale.source.uri, '', 'document']]],
    ['SaveNotePlan.Contract', 'NoteSaving', 'structure', [[contract.source.uri, 'NoteSaving', 'module']]],
    ['SaveNotePlan.Contract', 'NoteSaving.save', 'doc', [[contract.source.uri, 'NoteSaving.save', 'function']]],
    ['SaveNotePlan.Implement', 'Contract', 'structure', [[plan.source.uri, 'SaveNotePlan.Contract', 'namespace']]],
    ['SaveNotePlan.Implement', 'NoteSaving.save', 'structure', [[contract.source.uri, 'NoteSaving.save', 'function']]]
  ]);
  for (const ref of contract.references) assert.equal(analysis.resolve(ref).length, 1);
  const status = plan.declarations.find(d => d.name === 'status');
  assert.deepEqual(analysis.finiteValues(status.annotation, status), ['proposed', 'verified']);
  assert.equal(status.value[0].text, 'proposed');
  assert.deepEqual([...analysis.findings].map(([uri, findings]) => [uri, findings.map(f => [f.code, f.severity])]), [
    [contract.source.uri, []], [plan.source.uri, [['open-description', 'information']]], [rationale.source.uri, []]
  ]);
  const source = { uri: pathToFileURL(join(mini, 'save.ts')).href, group, text: await readFile(join(mini, 'save.ts'), 'utf8') };
  const trace = analyzeImplementationAnchors([source], analysis);
  assert.deepEqual(trace.links.map(l => [l.target.uri, l.target.path.join('.')]), [[contract.source.uri, 'NoteSaving.save']]);
  assert.deepEqual([...trace.findings.values()], [[]]);
});

test('installer copies exactly into Unicode skills directory and is idempotent', async t => {
  const root = await sandbox(t), skills = join(root, 'nested', 'skills');
  assert.equal(run(skills).status, 0);
  assert.deepEqual(await snapshot(join(skills, 'problem-model')), await snapshot(join(skill, '..', 'problem-model')));
  const installed = join(skills, 'axiom');
  assert.deepEqual(await snapshot(installed), await snapshot(skill));
  const before = await lstat(join(installed, 'SKILL.md'));
  const second = run(skills);
  assert.equal(second.status, 0, second.stderr);
  assert.match(second.stdout, /Already installed/);
  assert.equal((await lstat(join(installed, 'SKILL.md'))).mtimeMs, before.mtimeMs);
  assert.deepEqual(await snapshot(installed), await snapshot(skill));
});

test('a conflict in problem-model blocks both copies before writing', async t => {
  const root = await sandbox(t);
  await mkdir(join(root, 'problem-model'));
  await writeFile(join(root, 'problem-model', 'SKILL.md'), 'personal');
  const before = await snapshot(root), result = run(root);
  assert.equal(result.status, 1);
  assert.match(result.stderr, /Refusing differing existing target/);
  assert.deepEqual(await snapshot(root), before);
});

test('installer refuses differing, partial, and extra-file targets without changing bytes', async t => {
  const root = await sandbox(t);
  for (const mode of ['differing', 'partial', 'extra']) {
    const skills = join(root, mode), target = join(skills, 'axiom');
    if (mode === 'partial') await mkdir(target, { recursive: true });
    else assert.equal(run(skills).status, 0);
    await writeFile(join(target, mode === 'extra' ? 'unrelated.txt' : 'SKILL.md'), 'user work');
    await writeFile(join(skills, 'settings.json'), 'unrelated settings');
    const before = await snapshot(skills), result = run(skills);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /Refusing differing existing target/);
    assert.deepEqual(await snapshot(skills), before);
  }
});

test('installer refuses file collisions and invalid argument counts', async t => {
  const root = await sandbox(t);
  await writeFile(join(root, 'axiom'), 'unrelated');
  assert.equal(run(root).status, 1);
  assert.equal(await readFile(join(root, 'axiom'), 'utf8'), 'unrelated');
  assert.equal(run(root, 'extra').status, 1);
  assert.equal(run('').status, 1);
});

test('installer refuses ancestor, target, dangling, and nested symlinks', async t => {
  const root = await sandbox(t), outside = join(root, 'outside');
  await mkdir(outside);
  await writeFile(join(outside, 'sentinel'), 'preserve');
  const alias = join(root, 'alias');
  try { await symlink(outside, alias, process.platform === 'win32' ? 'junction' : 'dir'); }
  catch (error) {
    if (['EPERM', 'EACCES', 'ENOTSUP'].includes(error.code)) return t.skip(`Symlinks unavailable: ${error.code}`);
    throw error;
  }
  assert.equal(run(join(alias, 'new', 'skills')).status, 1);
  for (const mode of ['target', 'dangling', 'nested']) {
    const skills = join(root, mode), target = join(skills, 'axiom');
    await mkdir(skills);
    if (mode === 'nested') {
      assert.equal(run(skills).status, 0);
      await symlink(outside, join(target, 'extra'), process.platform === 'win32' ? 'junction' : 'dir');
    } else await symlink(mode === 'dangling' ? join(root, 'absent') : outside, target, process.platform === 'win32' ? 'junction' : 'dir');
    const result = run(skills);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /symlink/);
  }
  assert.deepEqual(await readdir(outside), ['sentinel']);
  assert.equal(await readFile(join(outside, 'sentinel'), 'utf8'), 'preserve');
});

// Redirect the child process home to an isolated temporary directory, never the host.
test('installer default targets only the child process home skills directory', async t => {
  const root = await sandbox(t);
  const result = spawnSync(process.execPath, [installer], {
    encoding: 'utf8', env: { ...process.env, HOME: root, USERPROFILE: root }
  });
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(await snapshot(join(root, '.agents', 'skills', 'axiom')), await snapshot(skill));
  assert.deepEqual(await readdir(root), ['.agents']);
});

// Stand-in tools are bash scripts. `/bin/bash` does not exist on every system
// (NixOS), so the interpreter line names the bash that is actually installed.
const bash = spawnSync('sh', ['-c', 'command -v bash'], {encoding:'utf8'}).stdout?.trim() || '/bin/bash';

async function installerSandbox(t) {
  const root = await sandbox(t), bin = join(root, 'tools'), destination = join(root, 'native bin');
  await mkdir(bin);
  const log = join(root, 'calls');
  const executable = async (name, body) => writeFile(join(bin, name), `#!${bash}\nset -e\n` + body, { mode: 0o755 });
  const wasm = join(root, 'wasm');
  await mkdir(wasm);
  await writeFile(join(wasm, 'libcore-fixture.rlib'), 'fixture');
  await executable('rustc', `if [[ "$1" == -vV ]]; then printf 'host: test-native-host\\n'; else printf '%s\\n' "$AXIOM_TEST_WASM"; fi`);
  await executable('rustup', `printf 'rustup %s\\n' "$*" >> "$AXIOM_TEST_LOG"
if [[ "\${AXIOM_TEST_RUSTUP_FAIL:-}" == 1 ]]; then exit 23; fi
printf fixture > "$AXIOM_TEST_WASM/libcore-fixture.rlib"`);
  await executable('cargo', `printf 'cargo %s\\n' "$*" >> "$AXIOM_TEST_LOG"
if [[ "\${AXIOM_TEST_CARGO_FAIL:-}" == 1 ]]; then exit 17; fi
while (( $# )); do
  if [[ "$1" == --target-dir ]]; then shift; target="$1";
  elif [[ "$1" == --target ]]; then shift; platform="$1"; fi
  shift
done
[[ "$platform" == test-native-host ]] || exit 24
mkdir -p "$target/$platform/release"
printf '#!/bin/sh\\nprintf "axiom fixture\\\\n"\\n' > "$target/$platform/release/axiom"
`);
  await executable('node', `printf 'node %s\\n' "$*" >> "$AXIOM_TEST_LOG"; printf '22\\n'`);
  await executable('npm', `printf 'npm %s\\n' "$*" >> "$AXIOM_TEST_LOG"; if [[ "\${AXIOM_TEST_NPM_FAIL:-}" == 1 ]]; then exit 19; fi`);
  const caller = join(root, 'caller'), argumentsLog = join(root, 'arguments');
  await mkdir(caller);
  await executable('uname', `printf '%s\\n' "$AXIOM_TEST_PLATFORM"`);
  for (const name of ['code-insiders', 'code', 'open', 'powershell.exe']) {
    await executable(name, `printf '${name} %s\\n' "$*" >> "$AXIOM_TEST_LOG"
"$AXIOM_TEST_NODE" -e '
const fs = require("node:fs"), path = require("node:path"), args = process.argv.slice(1);
fs.appendFileSync(process.env.AXIOM_TEST_ARGUMENTS, JSON.stringify(args) + "\\n");
// Model the remote CLI treating an unsupported --open-url as a file argument.
if (process.env.VSCODE_IPC_HOOK_CLI && args[1] === "--open-url") {
  fs.writeFileSync(path.join(process.env.AXIOM_TEST_CALLER, "https%3A%2F%2Fgithub.com%2Fexample%2Funrelated.git"), "opened as file");
}
if (process.env.AXIOM_TEST_OPEN_FAIL === "1" && args[1] !== "--install-extension") process.exit(29);
' '${name}' "$@"`);
  }
  return { root, destination, log, wasm, caller, argumentsLog, env: {
    ...process.env, PATH: bin + ':' + process.env.PATH, AXIOM_BIN_DIR: destination,
    AXIOM_TEST_LOG: log, AXIOM_TEST_WASM: wasm, AXIOM_CLI_ONLY: '0', AXIOM_CODE: join(bin, 'code-insiders'),
    AXIOM_TEST_NODE: process.execPath, AXIOM_TEST_ARGUMENTS: argumentsLog, AXIOM_TEST_CALLER: caller,
    AXIOM_TEST_PLATFORM: 'Linux', AXIOM_TEST_OPEN_FAIL: '0', VSCODE_IPC_HOOK_CLI: '',
    VSCODE_CLIENT_COMMAND: '', WSL_DISTRO_NAME: '', WSL_INTEROP: ''
  } };
}

test('standalone installer installs native binary without invoking Node or VS Code', async t => {
  const fixture = await installerSandbox(t);
  const result = spawnSync('bash', [bootstrapInstaller, '--cli-only'], { encoding: 'utf8', env: fixture.env });
  assert.equal(result.status, 0, result.stderr);
  const calls = await readFile(fixture.log, 'utf8');
  assert.match(calls, /cargo build --locked --release -p axiom-cli/);
  assert.doesNotMatch(calls, /^(node|npm|code-insiders) /m);
  const run = spawnSync(join(fixture.destination, 'axiom'), [], { encoding: 'utf8', env: { PATH: '/usr/bin:/bin' } });
  assert.equal(run.status, 0, run.stderr);
  assert.equal(run.stdout, 'axiom fixture\n');
  // One program, one name.
  assert.deepEqual((await readdir(fixture.destination)).sort(), ['axiom']);
});

test('standard installer preserves extension and plugin installation alongside native CLI', async t => {
  const fixture = await installerSandbox(t);
  const result = spawnSync('bash', [bootstrapInstaller], { encoding: 'utf8', env: fixture.env });
  assert.equal(result.status, 0, result.stderr);
  const calls = await readFile(fixture.log, 'utf8');
  assert.match(calls, /cargo build --locked --release -p axiom-cli/);
  assert.match(calls, /npm ci --no-audit --no-fund/);
  assert.match(calls, /npm run package -- --out /);
  assert.match(calls, /code-insiders --install-extension .* --force/);
  assert.match(calls, /code-insiders --open-url -- vscode-insiders:\/\/chat-plugin\/install/);
});

test('native build failure preserves the previously installed executable', async t => {
  const fixture = await installerSandbox(t);
  await mkdir(fixture.destination);
  await writeFile(join(fixture.destination, 'axiom'), 'previous executable');
  const result = spawnSync('bash', [bootstrapInstaller, '--cli-only'], { encoding: 'utf8', env: { ...fixture.env, AXIOM_TEST_CARGO_FAIL: '1' } });
  assert.notEqual(result.status, 0);
  assert.equal(await readFile(join(fixture.destination, 'axiom'), 'utf8'), 'previous executable');
  assert.deepEqual(await readdir(fixture.destination), ['axiom']);
});

test('native installer explicitly overrides cross-compilation targets and target directories', async t => {
  const fixture = await installerSandbox(t);
  const result = spawnSync('bash', [bootstrapInstaller, '--cli-only'], {encoding:'utf8', env:{...fixture.env, CARGO_BUILD_TARGET:'wasm32-unknown-unknown', CARGO_TARGET_DIR:join(fixture.root,'stale-output')}});
  assert.equal(result.status,0,result.stderr);
  const calls = await readFile(fixture.log,'utf8');
  assert.match(calls,/--target test-native-host --target-dir /);
  assert.equal(spawnSync(join(fixture.destination,'axiom'),[],{encoding:'utf8'}).stdout,'axiom fixture\n');
});

test('installer refuses destination directories including symlinks before building', async t => {
  for (const linked of [false,true]) {
    const fixture = await installerSandbox(t);
    await mkdir(fixture.destination);
    const directory = linked ? join(fixture.root,'real-directory') : join(fixture.destination,'axiom');
    await mkdir(directory);
    await writeFile(join(directory,'keep'),'unchanged');
    if(linked) await symlink(directory,join(fixture.destination,'axiom'));
    const result = spawnSync('bash',[bootstrapInstaller,'--cli-only'],{encoding:'utf8',env:fixture.env});
    assert.notEqual(result.status,0);
    assert.match(result.stderr,/directory/);
    assert.equal(await readFile(join(directory,'keep'),'utf8'),'unchanged');
    await assert.rejects(readFile(fixture.log),{code:'ENOENT'});
  }
});

test('standard installer preflights missing WASM before native replacement', async t => {
  const fixture = await installerSandbox(t);
  await rm(join(fixture.wasm,'libcore-fixture.rlib'));
  await mkdir(fixture.destination);
  await writeFile(join(fixture.destination,'axiom'),'previous executable');
  const failed = spawnSync('bash',[bootstrapInstaller],{encoding:'utf8',env:{...fixture.env,AXIOM_TEST_RUSTUP_FAIL:'1'}});
  assert.notEqual(failed.status,0);
  assert.match(failed.stderr,/wasm32-unknown-unknown/);
  assert.equal(await readFile(join(fixture.destination,'axiom'),'utf8'),'previous executable');
  assert.doesNotMatch(await readFile(fixture.log,'utf8'),/^cargo /m);
  const repaired = spawnSync('bash',[bootstrapInstaller],{encoding:'utf8',env:fixture.env});
  assert.equal(repaired.status,0,repaired.stderr);
  assert.match(await readFile(fixture.log,'utf8'),/rustup target add wasm32-unknown-unknown/);
});

test('extension build failure preserves the previous native executable', async t => {
  const fixture = await installerSandbox(t);
  await mkdir(fixture.destination);
  await writeFile(join(fixture.destination,'axiom'),'previous executable');
  const result = spawnSync('bash',[bootstrapInstaller],{encoding:'utf8',env:{...fixture.env,AXIOM_TEST_NPM_FAIL:'1'}});
  assert.notEqual(result.status,0);
  assert.equal(await readFile(join(fixture.destination,'axiom'),'utf8'),'previous executable');
  assert.deepEqual(await readdir(fixture.destination),['axiom']);
});

test('Cargo JSON artifact paths are authoritative for configured output directories', async t => {
  const fixture = await installerSandbox(t);
  const helper = await import('../scripts/cargo-artifact.cjs');
  const reportedNative = join(fixture.root, 'configured output', 'test-native-host', 'debug', 'axiom');
  const reportedWasm = join(fixture.root, 'another configured output', 'axiom_core.wasm');
  await writeFile(join(fixture.root,'tools','cargo'), `#!${bash}\nexec "$AXIOM_TEST_NODE" -e 'const wasm=process.argv.includes("wasm32-unknown-unknown"); console.log(JSON.stringify({reason:"compiler-artifact",target:{name:wasm?"axiom_core":"axiom"},filenames:wasm?[process.env.AXIOM_TEST_WASM_ARTIFACT]:[],executable:wasm?null:process.env.AXIOM_TEST_NATIVE_ARTIFACT}));' -- "$@"\n`, {mode:0o755});
  const env = {...fixture.env, AXIOM_TEST_NODE:process.execPath, AXIOM_TEST_NATIVE_ARTIFACT:reportedNative, AXIOM_TEST_WASM_ARTIFACT:reportedWasm};
  assert.equal(helper.default.buildArtifact({env}),reportedNative);
  assert.equal(helper.default.buildArtifact({env,wasm:true}),reportedWasm);
  await writeFile(join(fixture.root,'tools','cargo'),`#!${bash}\nprintf "{\\"reason\\":\\"build-finished\\",\\"success\\":true}\\n"\n`,{mode:0o755});
  assert.throws(()=>helper.default.buildArtifact({env}),/exactly one/,'never fall back to a stale guessed path');
});

const pluginUrl = scheme => `${scheme}://chat-plugin/install?source=axiomlanguage/axiom`;
const windowsOpen = url => ['powershell.exe', '-NoProfile', '-NonInteractive', '-Command', `$ErrorActionPreference = 'Stop'; Start-Process -FilePath '${url}'`];
async function pluginCalls(fixture) {
  const lines = (await readFile(fixture.argumentsLog, 'utf8')).trim().split('\n');
  return lines.map(line => JSON.parse(line)).filter(args => args[1] !== '--install-extension');
}

test('plugin URL routing never opens a file on repeated installation', async t => {
  const url = pluginUrl('vscode-insiders');
  const cases = [
    { name: 'local Linux', env: {}, expected: ['code-insiders', '--open-url', '--', url] },
    { name: 'local macOS', env: { AXIOM_TEST_PLATFORM: 'Darwin' }, expected: ['open', url] },
    { name: 'external WSL', env: { WSL_DISTRO_NAME: 'Ubuntu' }, expected: windowsOpen(url) },
    { name: 'WSL interop without distro name', env: { WSL_INTEROP: '/run/WSL/test_interop' }, expected: windowsOpen(url) },
    { name: 'remote terminal', env: { VSCODE_IPC_HOOK_CLI: '/tmp/mock-vscode.sock' }, expected: ['code-insiders', '--openExternal', '--', url] },
    { name: 'integrated WSL terminal', env: { VSCODE_IPC_HOOK_CLI: '/tmp/mock-vscode.sock', WSL_DISTRO_NAME: 'Ubuntu' }, expected: ['code-insiders', '--openExternal', '--', url] },
    { name: 'stable VS Code override', env: {}, stable: true, expected: ['code', '--open-url', '--', pluginUrl('vscode')] }
  ];
  for (const item of cases) await t.test(item.name, async t => {
    const fixture = await installerSandbox(t);
    const env = { ...fixture.env, ...item.env };
    if (item.stable) env.AXIOM_CODE = join(fixture.root, 'tools', 'code');
    for (let attempt = 0; attempt < 2; attempt++) {
      const result = spawnSync('bash', [bootstrapInstaller], { cwd: fixture.caller, encoding: 'utf8', env });
      assert.equal(result.status, 0, result.stderr);
      assert.deepEqual(await readdir(fixture.caller), [], 'URL dispatch must not create caller files');
    }
    assert.deepEqual(await pluginCalls(fixture), [item.expected, item.expected]);
  });
});

test('plugin URL opener failures do not fall back to opening files or report success', async t => {
  for (const env of [{ AXIOM_TEST_PLATFORM: 'Darwin' }, { WSL_DISTRO_NAME: 'Ubuntu' }, { VSCODE_IPC_HOOK_CLI: '/tmp/mock-vscode.sock' }]) {
    const fixture = await installerSandbox(t);
    const result = spawnSync('bash', [bootstrapInstaller], {
      cwd: fixture.caller, encoding: 'utf8', env: { ...fixture.env, ...env, AXIOM_TEST_OPEN_FAIL: '1' }
    });
    assert.equal(result.status, 29, result.stderr);
    assert.doesNotMatch(result.stdout, /Axiom CLI and extension installed/);
    assert.equal((await pluginCalls(fixture)).length, 1, 'failed URL opening must not fall back to another CLI');
    assert.deepEqual(await readdir(fixture.caller), []);
  }
});

test('plugin URL fix preserves existing caller files and CLI-only mode opens nothing', async t => {
  const fixture = await installerSandbox(t);
  const unwantedName = 'https%3A%2F%2Fgithub.com%2Fexample%2Funrelated.git';
  await writeFile(join(fixture.caller, unwantedName), 'preserve existing content');
  const env = { ...fixture.env, VSCODE_IPC_HOOK_CLI: '/tmp/mock-vscode.sock' };
  const cli = spawnSync('bash', [bootstrapInstaller, '--cli-only'], { cwd: fixture.caller, encoding: 'utf8', env });
  assert.equal(cli.status, 0, cli.stderr);
  await assert.rejects(readFile(fixture.argumentsLog), { code: 'ENOENT' });
  const full = spawnSync('bash', [bootstrapInstaller], { cwd: fixture.caller, encoding: 'utf8', env });
  assert.equal(full.status, 0, full.stderr);
  assert.equal(await readFile(join(fixture.caller, unwantedName), 'utf8'), 'preserve existing content');
  assert.deepEqual(await readdir(fixture.caller), [unwantedName]);
});

test('get.sh is valid Bash, refuses without the GitHub CLI and changes nothing then', async (t) => {
  const getSh = fileURLToPath(new URL('../get.sh', import.meta.url));
  const publish = fileURLToPath(new URL('../scripts/publish-binary.sh', import.meta.url));
  const downloads = fileURLToPath(new URL('../scripts/publish-get.sh', import.meta.url));
  for (const file of [getSh, publish, downloads]) {
    const syntax = spawnSync(bash, ['-n', file], { encoding: 'utf8' });
    assert.equal(syntax.status, 0, syntax.stderr);
  }
  const text = await readFile(getSh, 'utf8');
  // After the command, everything is `axiom setup`'s: get.sh installs no
  // skill and no extension of its own.
  assert.match(text, /"\$bin_dir\/axiom" setup \$\{args\[@\]\+"\$\{args\[@\]\}"\}/);
  assert.doesNotMatch(text, /skills add|--install-extension/);
  // From the downloads it needs no GitHub CLI and checks every checksum.
  assert.match(text, /INSTALL_BASE/);
  assert.match(text, /matches "\$work\/bin\/axiom-\$platform" \|\| fail/);
  // In setup: the skill comes from the binary's own files, skills.sh is told
  // nothing and keeps one copy that agents link to. Nothing is removed unasked:
  // other skills and extensions stay installed.
  const setup = await readFile(fileURLToPath(new URL('../crates/axiom-cli/src/setup.rs', import.meta.url)), 'utf8');
  assert.match(setup, /"add", &from, "--skill", name, "--global", "--yes", "--quiet"/);
  assert.match(setup, /\("axiom", SKILL\), \("problem-model", PROBLEM_MODEL\)/);
  assert.doesNotMatch(setup, /"--copy"/);
  assert.doesNotMatch(setup, /"remove", "/);
  assert.equal(setup.match(/"--uninstall-extension"/g).length, 1, 'only axiom uninstall removes an extension');
  assert.match(setup, /"DISABLE_TELEMETRY", "1"/);
  // "The newest build" is decided here, not by the order the forge lists releases in.
  assert.match(text, /sort_by\(\[\.created_at, \.published_at\]\) \| reverse/);
  // Nothing runs before the whole file has arrived.
  assert.match(text, /\nmain "\$@"\n$/);

  const root = await sandbox(t);
  const bin = join(root, 'bin'), empty = join(root, 'empty');
  await mkdir(empty);
  const env = { PATH: empty, HOME: root, AXIOM_BIN_DIR: bin };
  const missing = spawnSync(bash, [getSh], { encoding: 'utf8', env });
  assert.equal(missing.status, 1, missing.stderr);
  assert.match(missing.stderr, /GitHub CLI is needed/);
  const args = spawnSync(bash, [getSh, 'extra'], { encoding: 'utf8', env });
  assert.equal(args.status, 1);
  assert.match(args.stderr, /takes no arguments/);
  const flag = spawnSync(bash, [getSh], { encoding: 'utf8', env: { ...env, AXIOM_SKILLS: 'yes' } });
  assert.equal(flag.status, 1);
  assert.match(flag.stderr, /AXIOM_SKILLS must be 0 or 1/);
  assert.deepEqual((await readdir(root)).sort(), ['empty']);
});

test('get.sh brings the installed skill to the files of the repository, twice the same, and removes nothing', async (t) => {
  const { createHash } = await import('node:crypto');
  const { chmod, stat, utimes } = await import('node:fs/promises');
  const getSh = fileURLToPath(new URL('../get.sh', import.meta.url));
  const root = await sandbox(t);
  const home = join(root, 'home'), served = join(root, 'served'), tools = join(root, 'tools');
  const installed = join(home, '.agents', 'skills', 'axiom');
  await mkdir(join(served, 'blobs'), { recursive: true });
  await mkdir(tools);
  await mkdir(home);

  // What the forge holds: skills/axiom of this checkout, each file under the name git gives it.
  const files = [];
  async function walk(dir, prefix) {
    for (const name of (await readdir(dir)).sort()) {
      const path = join(dir, name), rel = prefix ? `${prefix}/${name}` : name;
      if ((await lstat(path)).isDirectory()) await walk(path, rel);
      else {
        const bytes = await readFile(path);
        const sha = createHash('sha1').update(`blob ${bytes.length}\0`).update(bytes).digest('hex');
        await writeFile(join(served, 'blobs', sha), bytes);
        files.push({ sha, rel, bytes });
      }
    }
  }
  await walk(pluginSkill, '');
  await writeFile(join(served, 'tree'), files.map(f => `${f.sha} ${f.rel}`).join('\n') + '\n');
  // The second skill, problem-model, under a tree of its own.
  const axiomFiles = files.splice(0);
  await walk(fileURLToPath(new URL('../skills/problem-model/', import.meta.url)), '');
  const modelFiles = files.splice(0);
  files.push(...axiomFiles);
  await writeFile(join(served, 'tree2'), modelFiles.map(f => `${f.sha} ${f.rel}`).join('\n') + '\n');
  const model = join(home, '.agents', 'skills', 'problem-model');
  // A GitHub CLI that answers from there and writes down what it was asked.
  const gh = join(tools, 'gh');
  await writeFile(gh, `#!/usr/bin/env bash
served=${JSON.stringify(served)}
printf '%s\\n' "$*" >> "$served/asked"
[ ! -e "$served/signed-out" ] || exit 1
case "$*" in
  "auth status"*) exit 0 ;;
  *"/contents/skills?ref="*problem-model*) printf '%s\\n' "${'d'.repeat(40)}" ;;
  *"/contents/skills?ref="*) printf '%s\\n' "${'c'.repeat(40)}" ;;
  *"/git/trees/${'d'.repeat(40)}"*) cat "$served/tree2" ;;
  *"/git/trees/"*) cat "$served/tree" ;;
  *"/git/blobs/"*) all="$*"; sha="\${all##*/git/blobs/}"; [ ! -e "$served/broken" ] || { printf 'other bytes'; exit 0; }; cat "$served/blobs/$sha" ;;
  *) exit 1 ;;
esac
`);
  await chmod(gh, 0o755);
  const env = {
    PATH: `${tools}:${process.env.PATH}`, HOME: home, TMPDIR: root,
    AXIOM_ONLY: 'skill', INSTALL_COMMIT: 'a'.repeat(40), AXIOM_BIN_DIR: join(root, 'bin'),
  };
  const refresh = (extra = {}) => spawnSync(bash, [getSh], { encoding: 'utf8', env: { ...env, ...extra } });
  const asked = async () => (await readFile(join(served, 'asked'), 'utf8').catch(() => '')).split('\n').filter(Boolean);

  // No skill installed: it says so and creates nothing.
  const none = refresh();
  assert.equal(none.status, 0, none.stderr);
  assert.match(none.stderr, /the skill is not installed/);
  assert.deepEqual((await readdir(home)).sort(), []);

  // An older skill: one file differs, one is missing, one is not part of the skill.
  await mkdir(join(installed, 'references'), { recursive: true });
  for (const f of files) {
    if (f.rel === 'references/model.md') continue;
    await mkdir(join(installed, f.rel, '..'), { recursive: true });
    await writeFile(join(installed, f.rel), f.rel === 'SKILL.md' ? 'an older skill\n' : f.bytes);
  }
  await writeFile(join(installed, 'notes of my own.md'), 'keep me\n');
  await writeFile(join(installed, 'references', 'former.md'), 'a file an older skill had\n');
  const before = await snapshot(installed);

  // Not signed in, and a file that does not arrive whole: nothing is written.
  await writeFile(join(served, 'signed-out'), '');
  const out = refresh();
  assert.equal(out.status, 0, out.stderr);
  assert.match(out.stderr, /the skill stays as installed: the GitHub CLI is not signed in/);
  assert.deepEqual(await snapshot(installed), before);
  await rm(join(served, 'signed-out'));
  await writeFile(join(served, 'broken'), '');
  const broken = refresh();
  assert.equal(broken.status, 0, broken.stderr);
  assert.match(broken.stderr, /the skill stays as installed: '.+' of skills\/axiom at a{12} could not be fetched/);
  assert.deepEqual(await snapshot(installed), before);
  await rm(join(served, 'broken'));

  // The first run writes the two files that differ and leaves the rest.
  const first = refresh();
  assert.equal(first.status, 0, first.stderr);
  assert.match(first.stderr, new RegExp(`the skill was brought to a{12}: wrote 2 of ${files.length} files \\(`));
  assert.match(first.stderr, /left where it is, no file of the skill: notes of my own\.md, references\/former\.md/);
  for (const f of files) assert.deepEqual(await readFile(join(installed, f.rel)), f.bytes, f.rel);
  assert.equal(await readFile(join(installed, 'notes of my own.md'), 'utf8'), 'keep me\n');
  assert.equal(await readFile(join(installed, 'references', 'former.md'), 'utf8'), 'a file an older skill had\n');
  assert.equal((await readdir(root)).filter(n => n.startsWith('axiom-get.')).length, 0);

  // The second skill is not installed here: get.sh says so and does not install it,
  // which is `axiom setup`'s. Once it is installed, it is kept current the same way.
  assert.match(first.stderr, /the skill problem-model is not installed/);
  await assert.rejects(lstat(model), { code: 'ENOENT' });
  await mkdir(model, { recursive: true });
  await writeFile(join(model, 'SKILL.md'), 'an older one\n');
  await writeFile(join(model, 'mine.md'), 'keep me too\n');
  const both = refresh();
  assert.equal(both.status, 0, both.stderr);
  assert.match(both.stderr, /the skill was brought to a{12}: wrote 2 of 2 files \((SKILL\.md, model\.axiom|model\.axiom, SKILL\.md)\) in .*problem-model/);
  assert.match(both.stderr, /left where it is, no file of the skill: mine\.md/);
  assert.deepEqual(modelFiles.map(f => f.rel).sort(), ['SKILL.md', 'model.axiom']);
  for (const f of modelFiles) assert.deepEqual(await readFile(join(model, f.rel)), f.bytes, f.rel);
  assert.equal(await readFile(join(model, 'mine.md'), 'utf8'), 'keep me too\n');

  // The second run fetches no file and writes none.
  const then = new Date('2020-01-01T00:00:00Z');
  for (const f of files) await utimes(join(installed, f.rel), then, then);
  const after = await snapshot(installed);
  const fetched = (await asked()).filter(l => l.includes('/git/blobs/')).length;
  const second = refresh();
  assert.equal(second.status, 0, second.stderr);
  assert.match(second.stderr, new RegExp(`the skill is current: the ${files.length} files of skills/axiom at a{12}`));
  assert.match(second.stderr, /the skill is current: the 2 files of skills\/problem-model at a{12}/);
  for (const f of modelFiles) assert.deepEqual(await readFile(join(model, f.rel)), f.bytes, f.rel);
  assert.match(second.stderr, /left where it is, no file of the skill: notes of my own\.md, references\/former\.md/);
  assert.deepEqual(await snapshot(installed), after);
  assert.equal((await asked()).filter(l => l.includes('/git/blobs/')).length, fetched);
  for (const f of files) assert.equal((await stat(join(installed, f.rel))).mtime.getTime(), then.getTime(), f.rel);

  // A skill folder that is a link to another place is left alone.
  const elsewhere = join(root, 'elsewhere');
  await mkdir(elsewhere);
  await writeFile(join(elsewhere, 'SKILL.md'), 'somebody else\n');
  const linkedHome = join(root, 'linked');
  await mkdir(join(linkedHome, '.agents', 'skills'), { recursive: true });
  await symlink(elsewhere, join(linkedHome, '.agents', 'skills', 'axiom'));
  const linked = refresh({ HOME: linkedHome });
  assert.equal(linked.status, 0, linked.stderr);
  assert.match(linked.stderr, /is a link to another place/);
  assert.deepEqual(await readdir(elsewhere), ['SKILL.md']);
  assert.equal(await readFile(join(elsewhere, 'SKILL.md'), 'utf8'), 'somebody else\n');
});

test('the skill problem-model is the same in both places and says when it is used', async () => {
  const a = fileURLToPath(new URL('../skills/problem-model/', import.meta.url));
  const b = fileURLToPath(new URL('../.agents/skills/problem-model/', import.meta.url));
  assert.deepEqual(await snapshot(a), await snapshot(b));
  const text = await readFile(join(a, 'SKILL.md'), 'utf8');
  const frontmatter = /^---\r?\n([\s\S]*?)\r?\n---\r?\n/.exec(text);
  assert.ok(frontmatter);
  assert.match(frontmatter[1], /^name: problem-model$/m);
  assert.match(frontmatter[1], /^description: .{80,}$/m);
  // The way of working, the signals, the moves, the map between models, and the answer
  // like a program that ends in code, a formula or a diagram.
  for (const part of ['PROCEDURE', 'SOURCES', 'LIMITS', 'STANDING RULES', 'ROADMAP', '04 :: CHECK', '06 :: ADAPT', 'STAY   :=', '07 :: MAP', 'OUTPUT CONTRACT', '=== 05 RESULT', 'kind      := CODE | FORMULA | DIAGRAM', 'delivered := requirement -> met | partly | open | dropped, where', 'One part is not from the menu.']) {
    assert.ok(text.includes(part), part);
  }
});

test('the skill problem-model stands on Axiom: its blocks are model.axiom, and every case has a step', async () => {
  const dir = fileURLToPath(new URL('../skills/problem-model/', import.meta.url));
  const text = await readFile(join(dir, 'SKILL.md'), 'utf8');
  const model = await readFile(join(dir, 'model.axiom'), 'utf8');
  const blocks = [...text.matchAll(/```axiom\n([\s\S]*?)\n```/g)].map(m => m[1]);
  assert.ok(blocks.length >= 10, String(blocks.length));
  assert.equal(blocks.join('\n\n') + '\n', model);
  assert.doesNotMatch(model, /^@draft/);

  // A map with cases names every member of its input set exactly once, and only
  // members of its result set. The checker does not prove this yet; this test counts it.
  const sets = new Map([...model.matchAll(/^([A-Z][A-Za-z]*) = \{([^}]*)\}$/gm)].map(m => [m[1], m[2].split(',').map(x => x.trim())]));
  const maps = [...model.matchAll(/^([a-z][A-Za-z]*): (\(?[A-Za-z, ]+\)?) -> ([A-Z][A-Za-z]*) ! \{\} = \{\n([\s\S]*?)\n\}$/gm)];
  assert.deepEqual(maps.map(m => m[1]), ['sourceStep', 'limitStep', 'ruleStep', 'deliveryStep', 'afterCheck', 'nextStep']);
  for (const [, name, input, output, body] of maps) {
    const inputs = input.replace(/[()]/g, '').split(',').map(x => x.trim());
    for (const set of [...inputs, output]) assert.ok(sets.has(set), `${name}: ${set}`);
    const wanted = inputs.reduce((all, set) => all.flatMap(a => sets.get(set).map(b => (a ? a + ', ' : '') + b)), ['']).sort();
    const cases = body.split('\n').map(line => /^\s*\(?([A-Za-z, ]+?)\)? => ([A-Za-z]+)/.exec(line)).filter(Boolean);
    assert.deepEqual(cases.map(c => c[1]).sort(), wanted, name);
    for (const c of cases) assert.ok(sets.get(output).includes(c[2]), `${name}: ${c[2]}`);
  }
  // The three things that were one drawer: what cannot be got, a limit, and a rule.
  assert.deepEqual(sets.get('Reach'), ['have', 'lookUp', 'decision', 'hand', 'estimate', 'later', 'ruled', 'never']);
  assert.deepEqual(sets.get('Basis'), ['tried', 'ruleRead', 'recalled']);
  assert.deepEqual(sets.get('Origin'), ['ownWords', 'bareYes', 'secondHand', 'agentWritten']);
  // The roadmap: from the givens to what is handed in, and a state for every requirement
  assert.match(model, /^roadmap: Given -> Requirement ! \{\}$/m);
  assert.match(model, /^delivery: Requirement -> Delivery ! \{\}$/m);
  assert.deepEqual(sets.get('Delivery'), ['met', 'partly', 'open', 'dropped']);
});

test('the Axiom plugin carries both skills', async () => {
  const claude = JSON.parse(await readFile(fileURLToPath(new URL('../.claude-plugin/plugin.json', import.meta.url)), 'utf8'));
  assert.equal(claude.name, 'axiom');
  assert.equal(claude.skills, './skills/');
  assert.equal(claude.mcpServers, './mcp.json');
  const mcp = JSON.parse(await readFile(new URL('../mcp.json', import.meta.url), 'utf8'));
  assert.equal(mcp.$schema, 'https://agent-plugins.org/schemas/1.0.0/mcp.schema.json');
  assert.deepEqual(mcp.mcpServers, { axiom: { type: 'stdio', command: 'axiom', args: ['mcp'] } });
  const root = fileURLToPath(new URL('../skills/', import.meta.url));
  assert.deepEqual((await readdir(root)).sort(), ['axiom', 'problem-model']);
  for (const name of ['axiom', 'problem-model']) {
    const head = /^---\r?\n([\s\S]*?)\r?\n---\r?\n/.exec(await readFile(join(root, name, 'SKILL.md'), 'utf8'));
    const description = /^description: (.+)$/m.exec(head[1])[1];
    assert.ok(description.length <= 200, 'Claude skill descriptions allow at most 200 characters');
    assert.doesNotMatch(description, /: | #/, 'Keep the unquoted YAML value a single string');
    assert.match(head[1], new RegExp(`^name: ${name}$`, 'm'));
  }
  await lstat(join(root, 'problem-model', 'model.axiom'));
  const market = JSON.parse(await readFile(fileURLToPath(new URL('../.claude-plugin/marketplace.json', import.meta.url)), 'utf8'));
  // No version in the manifest or in the entry: Claude Code then takes the
  // commit as the version, and `claude plugin update` brings every commit to
  // an install. With "0.6.3" set, an install stayed on its first commit
  // (tried 2026-12-12: "axiom is already at the latest version (0.6.3)").
  assert.equal('version' in claude, false);
  assert.equal('version' in market.plugins[0], false);
  for (const said of [claude.description, market.description, market.plugins[0].description, JSON.parse(await readFile(pluginManifest, 'utf8')).description]) {
    assert.match(said, /problem-model/);
  }
});
