/**
 * Find, replace and go to a line in the open text (2026-12-10). What is found where, and which
 * is next; the bar that asks for it is web/parts.axiom's Workbench and
 * web/src/app.ts. Tested in test/find.test.mjs.
 */

/** A place of a match: [start, end). */
export type Match = [number, number];

/** Every place `query` stands in `text`, none overlapping, case ignored unless `exact`. */
export function matchesOf(text: string, query: string, exact = false): Match[] {
  if (!query) return [];
  const hay = exact ? text : text.toLowerCase();
  const needle = exact ? query : query.toLowerCase();
  const found: Match[] = [];
  for (let at = hay.indexOf(needle); at >= 0; at = hay.indexOf(needle, at + needle.length)) found.push([at, at + needle.length]);
  return found;
}

/**
 * The match to go to from the selection [start, end): forward, the first
 * that starts after `start` (or at it, when the selection is not that very
 * match); backward, the last that starts before `start`. Past the last it
 * goes round to the first, and the other way. -1 when there is none.
 */
export function nextMatch(matches: Match[], start: number, end: number, way: 1 | -1): number {
  if (!matches.length) return -1;
  if (way > 0) {
    const on = matches.findIndex(([s, e]) => s === start && e === end);
    const index = on >= 0 ? on + 1 : matches.findIndex(([s]) => s >= start);
    return index < 0 || index >= matches.length ? 0 : index;
  }
  for (let i = matches.length - 1; i >= 0; i--) if (matches[i][0] < start) return i;
  return matches.length - 1;
}

/** Which match the selection is, counted from 1, or 0. */
export function matchAt(matches: Match[], start: number, end: number): number {
  return matches.findIndex(([s, e]) => s === start && e === end) + 1;
}

/** The text with every match replaced by `by`. */
export function replaceAll(text: string, matches: Match[], by: string): string {
  let out = "", from = 0;
  for (const [s, e] of matches) { out += text.slice(from, s) + by; from = e; }
  return out + text.slice(from);
}

/**
 * Where a line starts, for "go to line": `line` counted from 1, kept
 * between the first and the last line; null when what was typed is not a
 * number. `line:column` puts the caret on that column, counted from 1.
 */
export function lineOffset(text: string, typed: string): number | null {
  const found = /^\s*(\d+)(?:\s*[:,]\s*(\d+))?\s*$/.exec(typed);
  if (!found) return null;
  const starts = [0];
  for (let i = text.indexOf("\n"); i >= 0; i = text.indexOf("\n", i + 1)) starts.push(i + 1);
  const index = Math.min(Math.max(Number(found[1]), 1), starts.length) - 1;
  const lineEnd = index + 1 < starts.length ? starts[index + 1] - 1 : text.length;
  const column = found[2] ? Math.max(Number(found[2]), 1) - 1 : 0;
  return Math.min(starts[index] + column, lineEnd);
}
