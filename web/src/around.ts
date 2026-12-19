/**
 * The files around the open one (docs/sketch/51-around.axiom): the other files
 * of its instance, in the order of the file list, to be shown above and below
 * it as ghost text. Pure: it is given the files, how they nest and the texts.
 */
import { rowsOf, type ListOptions } from "./files.js";
import type { Nesting } from "./standing.js";

/** One part of the document: a file (its lines, without its imports) or a folder that no file goes on with. */
export interface Section {
  path: string;
  /** How far it stands in, counted from the top owner (0). */
  depth: number;
  kind: "file" | "folder";
  /** `before` and `after` are ghosts; `current` is the open file, drawn by the editor itself. */
  role: "before" | "current" | "after";
  /** Whether its lines and what stands in it are shown; the open file and what it stands in always are. */
  open: boolean;
  /** Whether a click folds or unfolds it. */
  folds: boolean;
  /** Its lines, each with its number in the file (from 0); none for a folder, a folded file or a file not read. */
  lines: { no: number; text: string }[];
}

const ALL_OPEN: ListOptions = { shows: "tree", folders: "open", names: "full", hidden: "last", noMatch: "" };

/** The lines of a file without its imports, and without the empty lines right after them. */
export function withoutImports(text: string): { no: number; text: string }[] {
  const lines = text.split("\n");
  const out: { no: number; text: string }[] = [];
  let inImport = false, afterImports = false;
  lines.forEach((line, no) => {
    if (!inImport && /^\s*import\b/.test(line)) inImport = true;
    if (inImport) {
      // An import ends with the line that names its file.
      if (/\bfrom\s*["']/.test(line) || /^\s*import\s*["']/.test(line)) { inImport = false; afterImports = true; }
      return;
    }
    if (afterImports && line.trim() === "") return;
    afterImports = false;
    out.push({ no, text: line });
  });
  // A file ends with a line break: the empty line after it is not one of its lines.
  if (out.length && out[out.length - 1].text === "" && out[out.length - 1].no === lines.length - 1) out.pop();
  return out;
}

/**
 * The document of `current`: the top owner of its instance and everything that
 * stands in it, with `current` among them; null when no folder goes on with
 * it or with a file it stands in. `folds` are the files folded or unfolded by
 * hand; without one, the open file's owners and what stands in it are open,
 * everything else is folded.
 */
export function documentOf(
  current: string,
  files: string[],
  nesting: Nesting,
  textOf: (path: string) => string | undefined,
  folds: ReadonlyMap<string, boolean> = new Map(),
): Section[] | null {
  const ownerOf = new Map([...nesting.joined].map(([file, folder]) => [folder, file]));
  const folderOf = (path: string) => path.slice(0, Math.max(0, path.lastIndexOf("/")));
  // The top owner: up through the files whose folder goes on with the one above.
  let top = current;
  for (let up = ownerOf.get(folderOf(top)); up !== undefined && up !== top; up = ownerOf.get(folderOf(top))) top = up;
  if (top === current && !nesting.joined.has(current)) return null;
  const rows = rowsOf(files, nesting, { filter: "", current, chosen: new Map(), options: ALL_OPEN });
  const first = rows.findIndex(row => row.kind === "file" && row.path === top);
  if (first < 0) return null;
  const base = rows[first].depth;
  let end = first + 1;
  while (end < rows.length && rows[end].depth > base) end++;
  const part = rows.slice(first, end);
  const at = part.findIndex(row => row.kind === "file" && row.path === current);
  if (at < 0) return null;
  // What the open file stands in: the rows before it that hold it.
  const holding = new Set<number>();
  for (let i = at - 1, depth = part[at].depth; i >= 0 && depth > base; i--) {
    if (part[i].depth < depth) { holding.add(i); depth = part[i].depth; }
  }
  holding.add(0);
  const sections: Section[] = [];
  let hiddenUnder = Infinity;
  part.forEach((row, i) => {
    if (row.depth > hiddenUnder) return;
    hiddenUnder = Infinity;
    const role = i < at ? "before" : i === at ? "current" : "after";
    const below = i > at && part.slice(at + 1, i + 1).every(r => r.depth > part[at].depth);
    const forced = role === "current" || holding.has(i);
    const open = forced ? true : folds.get(row.path) ?? below;
    const text = row.kind === "file" && open && role !== "current" ? textOf(row.path) : undefined;
    sections.push({
      path: row.path, depth: row.depth - base, kind: row.kind, role, open, folds: !forced,
      lines: text === undefined ? [] : withoutImports(text),
    });
    if (!open) hiddenUnder = row.depth;
  });
  return sections;
}
