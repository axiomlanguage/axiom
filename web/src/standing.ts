/**
 * The order of the file list by what the files declare
 * (docs/sketch/44-stands-in.axiom, point 5). A file whose top set says with
 * `in` what its instances stand in is shown under the file of the first of
 * those sets that is in the same folder: `cluster.axiom` (`Cluster { in Host }`)
 * under `host.axiom`. A file that declares the instance a folder beside it
 * continues (`home.axiom` with `Site home`, beside `home/`) is one entry with
 * that folder. Nothing moves on disk; only the list is ordered.
 */
import type { Standing } from "./core.js";
import { place, type Entry } from "./tree.js";
import { sourceUri } from "./source-dependencies.js";

export interface Nesting {
  /** A file and the file of the same folder it is shown under. */
  under: Map<string, string>;
  /** A file and the folder beside it that goes on with it (`private.axiom` and `private`). */
  joined: Map<string, string>;
}

export const noNesting = (): Nesting => ({ under: new Map(), joined: new Map() });

/** What the core says of the files read: which set stands in which, and the names each file declares at its top. */
export interface Declared {
  standing: Standing[];
  tops: Map<string, { sets: string[]; instances: string[] }>;
}

const AXIOM = /\.(axiom|ax)$/;

/** The entries the placement reads (tree.axiom, generated to tree.ts), from the files of the folder and what the core says of those read. */
export function entriesOf(files: string[], declared: Declared): Entry[] {
  const rules = new Map(declared.standing.map(rule => [`${rule.set.uri}#${rule.set.path.join(".")}`, rule]));
  return files.map(path => {
    const cut = path.lastIndexOf("/");
    const folder = cut < 0 ? "" : path.slice(0, cut);
    const up = folder.lastIndexOf("/");
    const name = path.slice(cut + 1);
    const stem = name.includes(".") ? name.slice(0, name.lastIndexOf(".")) : name;
    const entry: Entry = {
      path, folder, stem,
      above: up < 0 ? "" : folder.slice(0, up),
      folderName: folder.slice(up + 1),
      declares: "", kind: "other", within: [],
    };
    const uri = sourceUri(path);
    const top = declared.tops.get(uri);
    if (!top) return entry;
    // The instance a folder of the file's name would continue comes first; then the set that says `in`, then any set.
    const rule = top.sets.map(set => rules.get(`${uri}#${set}`)).find(found => found !== undefined);
    if (top.instances.includes(stem)) Object.assign(entry, { declares: stem, kind: "instance" });
    else if (rule) Object.assign(entry, { declares: rule.set.path.join("."), kind: "set", within: rule.in.map(set => set.path.join(".")) });
    else if (top.sets.length) Object.assign(entry, { declares: top.sets[0], kind: "set" });
    else if (top.instances.length) Object.assign(entry, { declares: top.instances[0], kind: "instance" });
    return entry;
  });
}

/**
 * How the list nests `files` (paths in the served folder), from where the
 * placement puts each one. A parent in the same folder nests the file under
 * it, unless that would close a ring; a parent in the folder above is the
 * owner of the file's folder, and the two are one entry.
 */
export function nestingOf(files: string[], declared: Declared, placeOf: typeof place = place): Nesting {
  const entries = entriesOf(files, declared);
  const folderOf = new Map(entries.map(entry => [entry.path, entry.folder]));
  const under = new Map<string, string>();
  const joined = new Map<string, string>();
  const reaches = (from: string, to: string): boolean => {
    for (let at: string | undefined = from; at !== undefined; at = under.get(at)) if (at === to) return true;
    return false;
  };
  const placed = placeOf(entries).filter(({ parent }) => parent !== "" && folderOf.has(parent));
  placed.sort((x, y) => (x.path < y.path ? -1 : x.path > y.path ? 1 : 0));
  for (const { path, parent } of placed) {
    const folder = folderOf.get(path)!;
    if (folderOf.get(parent) !== folder) joined.set(parent, folder);
    else if (!reaches(parent, path)) under.set(path, parent);
  }
  // The owner of a folder that holds only folders has no file placed under it, and is still one entry with it.
  const folders = new Set(files.flatMap(path => path.split("/").slice(0, -1).map((_, i, parts) => parts.slice(0, i + 1).join("/"))));
  for (const entry of entries) {
    const folder = entry.folder ? `${entry.folder}/${entry.stem}` : entry.stem;
    if (entry.kind === "instance" && entry.declares === entry.stem && folders.has(folder) && ![...joined.values()].includes(folder)) joined.set(entry.path, folder);
  }
  return { under, joined };
}

const same = (a: Nesting, b: Nesting) => [a.under, a.joined].every((map, i) => {
  const other = [b.under, b.joined][i];
  return map.size === other.size && [...map].every(([key, value]) => other.get(key) === value);
});

/** How many Axiom files the list reads for its order; a folder with more is listed by name only. */
const MOST_FILES = 512;
const MOST_TEXT = 8 * 1024 * 1024;
const AT_ONCE = 16;

/**
 * Reads the Axiom files of the served folder and keeps the order of the list
 * up to date: each file is read once and again only when it changed, and
 * `changed` hears of a new order only when it differs.
 */
export class FileOrder {
  private readonly texts = new Map<string, string>();
  private revision = 0;
  private last = noNesting();

  constructor(
    private readonly read: (path: string) => Promise<string | undefined>,
    private readonly declare: (sources: { uri: string; text: string }[]) => Declared,
    private readonly changed: (nesting: Nesting) => void,
    /** Hears that a text it holds changed, or one more was read (for the files shown around the open one). */
    private readonly read_: () => void = () => {},
  ) {}

  /** The text of a file of the folder as last read, if it was. */
  text(path: string): string | undefined { return this.texts.get(path); }

  /** How the files nest now. */
  get nesting(): Nesting { return this.last; }

  /** The files of the folder now, and those that changed since the last call. */
  async update(files: string[], touched: Iterable<string> = []): Promise<void> {
    const revision = ++this.revision;
    let fresh = false;
    for (const path of touched) fresh = this.texts.delete(path) || fresh;
    const wanted = files.filter(path => AXIOM.test(path));
    const kept = new Set(wanted);
    for (const path of [...this.texts.keys()]) if (!kept.has(path)) this.texts.delete(path);
    if (wanted.length > MOST_FILES) {
      this.texts.clear();
      this.publish(noNesting());
      return;
    }
    const missing = wanted.filter(path => !this.texts.has(path));
    let size = [...this.texts.values()].reduce((sum, text) => sum + text.length, 0);
    for (let i = 0; i < missing.length && size <= MOST_TEXT; i += AT_ONCE) {
      const batch = missing.slice(i, i + AT_ONCE);
      const texts = await Promise.all(batch.map(path => this.read(path).catch(() => undefined)));
      // A later call asked again: what this one read may be older than what that one reads.
      if (revision !== this.revision) return;
      batch.forEach((path, j) => {
        const text = texts[j];
        if (text === undefined) return;
        this.texts.set(path, text);
        size += text.length;
        fresh = true;
      });
    }
    const sources = [...this.texts].map(([path, text]) => ({ uri: sourceUri(path), text }));
    let nesting = noNesting();
    try {
      nesting = nestingOf(files, this.declare(sources));
    } catch {
      // The core could not read the files together: the list stays ordered by name.
    }
    this.publish(nesting);
    if (fresh) this.read_();
  }

  private publish(nesting: Nesting): void {
    if (same(nesting, this.last)) return;
    this.last = nesting;
    this.changed(nesting);
  }
}
