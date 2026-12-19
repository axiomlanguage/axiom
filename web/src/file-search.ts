/** A query in the file sidebar. All offsets are in the original text, as in a textarea. */
export interface Hit {
  start: number;
  end: number;
  cost: number;
}

export interface FileHit {
  rank: number;
  preview?: { line: number; before: string; match: string; after: string };
}

/** After the common prefix, one insertion, deletion, substitution or adjacent swap. */
function oneEdit(word: string, query: string): boolean {
  if (Math.abs(word.length - query.length) > 1) return false;
  let i = 0;
  while (i < word.length && word[i] === query[i]) i++;
  if (word.length < query.length) return word.slice(i) === query.slice(i + 1);
  if (word.length > query.length) return word.slice(i + 1) === query.slice(i);
  return word.slice(i + 1) === query.slice(i + 1) ||
    (word[i] === query[i + 1] && word[i + 1] === query[i] && word.slice(i + 2) === query.slice(i + 2));
}

export class FileQuery {
  private readonly literal: RegExp;
  private readonly needle: string;

  constructor(readonly text: string) {
    this.literal = new RegExp(text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "iu");
    this.needle = text.toLowerCase();
  }

  match(text: string): Hit | undefined {
    if (!this.text) return;
    const exact = this.literal.exec(text);
    if (exact) return { start: exact.index, end: exact.index + exact[0].length, cost: 0 };

    // Keep short queries literal. Never let scattered letters across a file make a hit.
    const q = this.needle;
    if (q.length < 3 || q.length > 64) return;
    let best: Hit | undefined;
    if (q.length >= 4 && /^[\p{L}\p{N}]+$/u.test(q)) {
      for (const token of text.matchAll(/[\p{L}\p{M}\p{N}]+/gu)) {
        if (Math.abs(token[0].length - q.length) > 1) continue;
        if (oneEdit(token[0].toLowerCase(), q)) {
          return { start: token.index!, end: token.index! + token[0].length, cost: 1 };
        }
      }
    }
    // Abbreviations can cross punctuation and spaces, within a short span on one line.
    const lower = text.toLowerCase();
    if (lower.length !== text.length) return; // A case expansion would shift the offsets.
    const width = q.length * 2 + 2;
    for (let start = lower.indexOf(q[0]); start >= 0; start = lower.indexOf(q[0], start + 1)) {
      let next = 1, end = start + 1;
      while (next < q.length && end < lower.length && end < start + width) {
        if (lower[end] === "\n" || lower[end] === "\r") break;
        if (lower[end++] === q[next]) next++;
      }
      if (next !== q.length) continue;
      const cost = end - start - q.length;
      if (!best || cost < best.cost) best = { start, end, cost };
      if (cost === 1) break;
    }
    return best;
  }
}

function preview(text: string, { start, end }: Hit): FileHit["preview"] {
  let line = 1;
  for (let i = text.indexOf("\n"); i >= 0 && i < start; i = text.indexOf("\n", i + 1)) line++;
  const from = Math.max(start - 9, text.lastIndexOf("\n", start - 1) + 1);
  let before = text.slice(from, start);
  if (from && !/\s/.test(text[from - 1])) before = before.replace(/^\S+/, "");
  const after = text.slice(end, end + 72).split(/[\r\n]/, 1)[0].trimEnd();
  return { line, before: before.trimStart(), match: text.slice(start, end), after };
}

/** Read the same text for imports, the file tree and search. */
export async function readFile(file: string, cancel?: AbortSignal): Promise<string | undefined> {
  const timeout = AbortSignal.timeout(3000);
  const signal = cancel ? AbortSignal.any([cancel, timeout]) : timeout;
  const response = await fetch("api/file?path=" + encodeURIComponent(file), { signal });
  if (!response.ok) return undefined;
  const data = await response.json() as { text?: string };
  return typeof data.text === "string" ? data.text : undefined;
}

type Read = (path: string, signal: AbortSignal) => Promise<string | undefined>;
type Known = (path: string) => string | undefined;
const CACHE_SIZE = 8 * 1024 * 1024;
const BATCH = 8;

/**
 * Paths appear immediately. Reuse the editor's texts first, then read only
 * listed files through the normal file reader. No index survives the page.
 */
export class FileSearch {
  readonly hits = new Map<string, FileHit>();
  private readonly cache = new Map<string, string>();
  private size = 0;
  private controller = new AbortController();

  constructor(private readonly read: Read, private readonly known: Known) {}

  invalidate(paths: Iterable<string>): void {
    for (const path of paths) {
      this.size -= this.cache.get(path)?.length ?? 0;
      this.cache.delete(path);
    }
  }

  async search(paths: string[], query: FileQuery, changed: () => void): Promise<void> {
    this.controller.abort();
    this.controller = new AbortController();
    const { signal } = this.controller;
    this.hits.clear();
    if (!query.text) {
      // Code files outside the Axiom change feed are read anew on the next search.
      this.cache.clear();
      this.size = 0;
      return;
    }
    for (const path of paths) {
      const hit = query.match(path);
      if (hit) this.hits.set(path, { rank: hit.cost * 2 });
    }
    // Wait for a pause in typing before doing any work on the contents.
    await new Promise(resolve => setTimeout(resolve, 120));
    if (signal.aborted) return;
    let lastDraw = performance.now(), slice = lastDraw;
    let dirty = false;
    const consider = (path: string, text: string) => {
      const hit = query.match(text);
      if (!hit) return;
      const name = this.hits.get(path);
      if (name && name.rank < hit.cost * 2) return;
      const rank = Math.min(name?.rank ?? Infinity, hit.cost * 2 + 1);
      this.hits.set(path, { rank, preview: preview(text, hit) });
      dirty = true;
    };
    // Yield between batches even when every file is cached.
    const missing: string[] = [];
    for (let i = 0; i < paths.length; i += BATCH) {
      for (const path of paths.slice(i, i + BATCH)) {
        const text = this.known(path) ?? this.cache.get(path);
        if (text === undefined) missing.push(path);
        else consider(path, text);
      }
      if (performance.now() - slice > 8) {
        await new Promise(resolve => setTimeout(resolve, 0));
        if (signal.aborted) return;
        slice = performance.now();
      }
    }
    if (dirty && missing.length) { changed(); dirty = false; }
    for (let i = 0; i < missing.length; i += BATCH) {
      const batch = missing.slice(i, i + BATCH);
      const texts = await Promise.all(batch.map(path => this.read(path, signal).catch(() => undefined)));
      if (signal.aborted) return;
      texts.forEach((text, j) => {
        if (text === undefined) return;
        const path = batch[j];
        if (this.size + text.length <= CACHE_SIZE) {
          this.cache.set(path, text);
          this.size += text.length;
        }
        consider(path, text);
      });
      if (dirty && performance.now() - lastDraw > 100) {
        changed();
        dirty = false;
        lastDraw = performance.now();
      }
    }
  }
}
