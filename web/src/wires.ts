/**
 * What the editor shows on top of the text, computed from the text and the
 * marks of the core, without the page: the wiring (one colour per member of
 * a routed set, on every place the member is written), the ghost lines (what
 * is still open, as lines that are not in the text yet) and the folds of the
 * focus (the parts around the caret, each as one line with its path).
 */
import { lineIndex } from "./notation-map.js";
import type { Finding } from "./core.js";
import type { Node } from "./picture.js";

/** How many colours the wiring has (style.css, `.w0` to `.w6`). */
export const WIRE_COLOURS = 7;

/** One written member: text[from, to) is `name`, drawn in colour `index`. */
export interface Wire { from: number; to: number; index: number; name: string }

/** The name of the member a route mark belongs to (`key` is `<route>:<name>`). */
export const memberOf = (key: string | undefined): string => (key ? key.slice(key.indexOf(":") + 1) : "");

/**
 * The members of what a function gives: the set after `->`, written in
 * place or named (`Name = {a, b}` in the same text). The routes of the core
 * follow what goes in; these are the other end of the wire.
 */
export function results(text: string): string[] {
  const sets = new Map<string, string>();
  for (const m of text.matchAll(/^[ \t]*([A-Z][A-Za-z0-9_]*)[ \t]*=[ \t]*\{([^{}\n]*)\}/gm)) sets.set(m[1], m[2]);
  const names: string[] = [];
  for (const m of text.matchAll(/->[ \t]*(?:\{([^{}\n]*)\}|([A-Z][A-Za-z0-9_]*))/g)) {
    for (const name of (m[1] ?? sets.get(m[2]) ?? "").split(",")) names.push(name.trim());
  }
  return names;
}

/** The members a text wires, each with its colour: those of its routes in the order the text names them, then those its functions give. */
export function members(routes: Finding[], text = ""): Map<string, number> {
  const names = new Map<string, number>();
  // A combination (`white + black`) wires each of its members.
  const found = [...routes].sort((a, b) => a.start - b.start).flatMap(r => (r.code === "route" ? memberOf(r.key).split(" + ") : []));
  // A member is a word; a number or a text as a member is not followed through the file.
  for (const name of [...found, ...results(text)]) if (/^[A-Za-z_][A-Za-z0-9_]*$/.test(name) && !names.has(name)) names.set(name, names.size % WIRE_COLOURS);
  return names;
}

/** Every place a member is written, outside comments and texts. */
export function wires(text: string, names: Map<string, number>): Wire[] {
  const found: Wire[] = [];
  if (!names.size) return found;
  const word = /[A-Za-z_][A-Za-z0-9_]*/y;
  let i = 0;
  while (i < text.length) {
    const c = text[i];
    if (c === "/" && text[i + 1] === "/") {
      const end = text.indexOf("\n", i);
      i = end < 0 ? text.length : end;
    } else if (c === '"') {
      const long = text.startsWith('"""', i);
      if (long) {
        const end = text.indexOf('"""', i + 3);
        i = end < 0 ? text.length : end + 3;
      } else {
        i++;
        while (i < text.length && text[i] !== '"' && text[i] !== "\n") i += text[i] === "\\" ? 2 : 1;
        i++;
      }
    } else if (/[A-Za-z_]/.test(c)) {
      word.lastIndex = i;
      const name = word.exec(text)![0];
      const index = names.get(name);
      if (index !== undefined) found.push({ from: i, to: i + name.length, index, name });
      i += name.length;
    } else if (/[0-9]/.test(c)) {
      // A number and what hangs on it (12px, 0x1f) is no word.
      while (i < text.length && /[A-Za-z0-9_.]/.test(text[i])) i++;
    } else i++;
  }
  return found;
}

/**
 * What a route leaves open, as the core marks it (core.ts, `ghostMarks`):
 * `case` for members no case takes (start and end are the first and the last
 * case label of the body), `choice` for a value of a set (end is the end of
 * its line's declaration). `names` are the open members, or all members of a choice.
 */
export interface Ghost { kind: "case" | "choice"; start: number; end: number; names: string[]; open: boolean }

export function ghostsOf(routes: Finding[]): Ghost[] {
  return routes.filter(r => r.code === "ghost").map(r => ({
    kind: r.severity.startsWith("choice") ? "choice" as const : "case" as const,
    start: r.start, end: r.end, names: r.message ? r.message.split(",") : [], open: r.severity !== "choice",
  }));
}

/** One ghost line: after text line `after`, written with `indent` spaces, the case of `name`. */
export interface GhostLine { after: number; indent: number; name: string; first: number; ghost: Ghost }

const indentOf = (line: string): number => line.length - line.trimStart().length;

/**
 * The ghost lines of the cases that are missing: under the last case of the
 * body they belong to, one line per open member. `lines` are the lines of the text,
 * `starts` their offsets.
 */
export function ghostLines(lines: string[], starts: number[], ghosts: Ghost[]): GhostLine[] {
  const result: GhostLine[] = [];
  for (const ghost of ghosts) {
    if (ghost.kind !== "case" || !ghost.open) continue;
    const first = lineIndex(starts, ghost.start), last = lineIndex(starts, ghost.end);
    const indent = ghost.end - starts[last];
    // The last case reaches over the lines written deeper than its label, and the line that closes its block.
    let after = last;
    while (after + 1 < lines.length && (lines[after + 1].trim() === "" || indentOf(lines[after + 1]) > indent)) after++;
    while (after > last && lines[after].trim() === "") after--;
    if (after > last && after + 1 < lines.length && indentOf(lines[after + 1]) === indent && /^[})\]]/.test(lines[after + 1].trim())) after++;
    for (const name of ghost.names) result.push({ after, indent, name, first, ghost });
  }
  return result.sort((a, b) => a.after - b.after);
}

/** The ghost line Tab completes with the caret on line `line`: the first one of the innermost body around it. */
export function ghostAt(ghosts: GhostLine[], line: number): GhostLine | null {
  let best: GhostLine | null = null;
  for (const g of ghosts) if (g.first <= line && line <= g.after && (!best || g.first > best.first)) best = g;
  return best;
}

/** The choice whose value stands on the line of `offset`: its members, to pick from. */
export function choiceAt(ghosts: Ghost[], starts: number[], line: number): Ghost | null {
  const end = starts[line + 1] !== undefined ? starts[line + 1] - 1 : Infinity;
  return ghosts.find(g => g.kind === "choice" && g.start >= starts[line] && g.start <= end) ?? null;
}

/** The kinds of part the focus can stand in, and fold. */
const PARTS = new Set(["project", "namespace", "component", "config"]);

/** A run of lines shown as one: `from` to `to` inclusive, the path of the part and its state. */
export interface Fold { from: number; to: number; path: string; state: string }

export interface Focus {
  /** The part the caret is in, or null when it is in none. */
  part: Node | null;
  /** The parts around it, each folded to one line. */
  folds: Fold[];
  /** For focus 2: the first and last line that stay; everything else is left out. */
  only: [number, number] | null;
}

/**
 * The focus of the caret. Level 1 keeps the part the caret is in and folds
 * every part beside it, and beside its parents, to one line with its path.
 * Level 2 keeps that part alone. The part is the innermost namespace,
 * component or block of values around the caret; at the top of a file there
 * is none, and nothing is folded.
 */
export function focusOf(root: Node, caret: number, level: number, lineOf: (offset: number) => number): Focus {
  const none: Focus = { part: null, folds: [], only: null };
  if (level < 1) return none;
  let part: Node | null = null;
  const folds: Fold[] = [];
  const at = lineOf(caret);
  const walk = (node: Node): void => {
    for (const child of node.parts) {
      if (!PARTS.has(child.kind)) continue;
      const from = lineOf(child.start), to = lineOf(Math.max(child.end - 1, child.start));
      // By lines: the caret before the name of a part, or after its closing brace, is in it.
      if (from <= at && at <= to) {
        // A project only holds the parts; the focus is on what is inside it.
        if (child.kind !== "project") part = child;
        walk(child);
      } else if (to > from) folds.push({ from, to, path: child.path, state: child.state });
    }
  };
  walk(root);
  const found = part as Node | null;
  if (!found) return none;
  // Folds inside the part the caret is in are not made: it is shown whole.
  const kept = folds.filter(f => !(lineOf(found.start) <= f.from && f.to <= lineOf(Math.max(found.end - 1, found.start))));
  if (level === 1) return { part: found, folds: kept, only: null };
  return { part: found, folds: [], only: [lineOf(found.start), lineOf(Math.max(found.end - 1, found.start))] };
}

/** A path as the focus writes it: `Desk > Signal`. */
export const crumb = (path: string): string => path.split(".").join(" > ");
