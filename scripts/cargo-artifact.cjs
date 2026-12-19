const { spawnSync } = require('node:child_process');
const { resolve } = require('node:path');
const { homedir } = require('node:os');
const root = resolve(__dirname, '..');

// The compiled core is public (the playground of the homepage runs it), and a build keeps the
// paths of the sources it was made from, for the messages of a panic. Paths below the home
// folder of whoever builds are written as `~`, so the file names no person and no machine.
function withoutHome(env) {
  const flags = ['--remap-path-prefix=' + homedir() + '=~'];
  for (const name of ['CARGO_HOME', 'RUSTUP_HOME']) if (env[name] && !env[name].startsWith(homedir())) flags.push('--remap-path-prefix=' + env[name] + '=' + name.toLowerCase());
  return { ...env, RUSTFLAGS: [env.RUSTFLAGS, ...flags].filter(Boolean).join(' ') };
}

function nativeTarget(env = process.env) {
  const result = spawnSync('rustc', ['-vV'], { cwd: root, env, encoding: 'utf8' });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(`rustc -vV failed: ${result.stderr}`);
  const host = /^host: ([A-Za-z0-9_.-]+)$/m.exec(result.stdout)?.[1];
  if (!host) throw new Error('Could not determine the native Rust host target.');
  return host;
}

function buildArtifact({ wasm = false, env = process.env } = {}) {
  const target = wasm ? 'wasm32-unknown-unknown' : nativeTarget(env);
  const name = wasm ? 'axiom-core' : 'axiom-cli';
  const args = ['build', '--locked', '--target', target, '-p', name, '--message-format=json-render-diagnostics'];
  if (wasm) args.push('--release');
  const result = spawnSync('cargo', args, { cwd: root, env: wasm ? withoutHome(env) : env, encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 });
  if (result.stderr) process.stderr.write(result.stderr);
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(`Cargo ${name} build failed (exit ${result.status}).`);
  const artifacts = result.stdout.split(/\r?\n/).filter(Boolean).map(line => JSON.parse(line))
    .filter(event => event.reason === 'compiler-artifact' && event.target?.name === (wasm ? 'axiom_core' : 'axiom'));
  const paths = artifacts.flatMap(event => wasm ? event.filenames.filter(path => path.endsWith('.wasm')) : event.executable ? [event.executable] : []);
  if (paths.length !== 1) throw new Error(`Cargo did not report exactly one ${name} artifact.`);
  return paths[0];
}
module.exports = { buildArtifact, nativeTarget };
