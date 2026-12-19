// How `codex exec` is started, the same for both experiments.
//
// The machine's Codex carries standing instructions of its owner (a global
// AGENTS.md of 55 KB), a list of about 130 skills and hooks. With
// CODEX_BLANK=<dir> the command runs inside a private mount view (bubblewrap)
// in which these three are blank; nothing on disk changes and the sign-in
// stays the real one. Without CODEX_BLANK it runs as the machine has it.
import { realpathSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const off = ['plugins', 'apps', 'browser_use', 'browser_use_external', 'remote_plugin', 'plugin_sharing', 'multi_agent', 'computer_use',
  'image_generation', 'goals', 'sleep_tool', 'view_image', 'in_app_browser', 'hooks'];
const base = ['--ignore-user-config', '--ignore-rules', '--ephemeral', '--skip-git-repo-check', '-s', 'read-only', '-c', 'project_doc_max_bytes=0'];

// shell: false switches the shell tool off as well (experiment 1: questions without tools).
export function codexCommand({ model, effort, dir, shell }) {
  const flags = [...base, ...[...off, ...(shell ? [] : ['shell_tool', 'unified_exec'])].flatMap((f) => ['--disable', f])];
  const exec = ['codex', 'exec', ...flags, '-m', model, '-c', `model_reasoning_effort="${effort}"`, '-C', dir, '--json', '-'];
  const blank = process.env.CODEX_BLANK;
  if (!blank) return { cmd: exec[0], args: exec.slice(1), harness: 'codex' };
  const home = path.join(os.homedir(), '.codex');
  const view = ['--dev-bind', '/', '/',
    '--ro-bind', path.join(blank, 'AGENTS.md'), realpathSync(path.join(home, 'AGENTS.md')),
    '--ro-bind', path.join(blank, 'skills'), realpathSync(path.join(home, 'skills')),
    '--ro-bind', path.join(blank, 'hooks.json'), realpathSync(path.join(home, 'hooks.json'))];
  return { cmd: 'bwrap', args: [...view, ...exec], harness: 'codex-blank' };
}
