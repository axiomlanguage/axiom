/**
 * The command palette (2026-12-10): every command of the editor with its shortcut,
 * found by typing. The commands themselves are in web/src/app.ts; each
 * names the entry of web/features.axiom it belongs to, and
 * test/commands.test.mjs holds them to it.
 */

/** A command: what it is called, the entry of web/features.axiom it is part of, its shortcut and what it does. */
export interface Command {
  name: string;
  feature: string;
  key: string;
  run: () => void;
  /** Only in the context menus (web/src/menu.ts): it acts on what was right-clicked, a part of the picture. */
  palette?: false;
}

/**
 * The commands whose name holds every word typed, in the order the words
 * are typed best: a name that starts with the query first, then one where
 * a word starts with each typed word, then the rest; within each, as listed.
 */
export function matchCommands<T extends { name: string }>(commands: T[], query: string): T[] {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  if (!words.length) return commands;
  const rank = (name: string): number => {
    const lower = name.toLowerCase();
    if (!words.every(word => lower.includes(word))) return -1;
    if (lower.startsWith(words.join(" "))) return 0;
    const starts = lower.split(/[^a-z0-9]+/);
    return words.every(word => starts.some(start => start.startsWith(word))) ? 1 : 2;
  };
  return commands
    .map((command, index) => ({ command, index, rank: rank(command.name) }))
    .filter(entry => entry.rank >= 0)
    .sort((a, b) => a.rank - b.rank || a.index - b.index)
    .map(entry => entry.command);
}
