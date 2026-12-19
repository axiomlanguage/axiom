import { lstat, readdir, readFile, mkdir, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const skills = fileURLToPath(new URL('../.agents/skills/', import.meta.url));

async function stat(path) {
  try { return await lstat(path); }
  catch (error) { if (error.code === 'ENOENT') return undefined; throw error; }
}

// Check every existing ancestor, including dangling symlinks; never follow links.
async function directory(path, create = false) {
  const parent = dirname(path);
  if (parent !== path) await directory(parent, create);
  let info = await stat(path);
  if (!info && create) {
    try { await mkdir(path); }
    catch (error) { if (error.code !== 'EEXIST') throw error; }
    info = await stat(path);
  }
  if (info && (info.isSymbolicLink() || !info.isDirectory())) {
    throw new Error(`Refusing non-directory or symlink: ${path}`);
  }
}

async function tree(root, prefix = '') {
  const entries = new Map();
  for (const name of (await readdir(join(root, prefix))).sort()) {
    const relative = join(prefix, name);
    const info = await lstat(join(root, relative));
    if (info.isSymbolicLink()) throw new Error(`Refusing symlink: ${join(root, relative)}`);
    if (info.isDirectory()) {
      entries.set(relative, null);
      for (const [key, value] of await tree(root, relative)) entries.set(key, value);
    } else if (info.isFile()) entries.set(relative, await readFile(join(root, relative)));
    else throw new Error(`Refusing special file: ${join(root, relative)}`);
  }
  return entries;
}

// Check both trees before writing either one. A conflict in the second
// skill must leave the first one untouched.
async function inspect(root, name) {
  const source = join(skills, name);
  const target = join(root, name);
  await directory(source);
  const canonical = await tree(source);
  await directory(target);
  if (await stat(target)) {
    const existing = await tree(target);
    const exact = existing.size === canonical.size && [...canonical].every(([key, value]) =>
      existing.has(key) && (value === null ? existing.get(key) === null :
        Buffer.isBuffer(existing.get(key)) && value.equals(existing.get(key))));
    if (!exact) throw new Error(`Refusing differing existing target: ${target}. Review and relocate it manually before installing.`);
    return { target, installed: true };
  }
  return { target, canonical };
}

async function install({ target, installed, canonical }) {
  if (installed) {
    console.log(`Already installed (exact match): ${target}`);
    return;
  }
  await directory(dirname(target), true);
  // Exclusive creation and writes: a concurrent install is a collision, never an overwrite.
  await mkdir(target);
  for (const [relative, value] of canonical) {
    if (value === null) await mkdir(join(target, relative));
    else await writeFile(join(target, relative), value, { flag: 'wx' });
  }
  console.log(`Installed: ${target}`);
}

async function main() {
  if (process.argv.length > 3 || process.argv[2] === '') {
    throw new Error('Usage: node scripts/install-skill.mjs [target-skills-directory]');
  }
  const root = resolve(process.argv[2] ?? join(homedir(), '.agents', 'skills'));
  const pending = await Promise.all(['axiom', 'problem-model'].map(name => inspect(root, name)));
  for (const plan of pending) await install(plan);
}

main().catch(error => { console.error(error.message); process.exitCode = 1; });
