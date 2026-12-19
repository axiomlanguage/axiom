import { beside } from "./embeds.js";

export interface ImportedSource { uri: string; text: string }
export interface Loaded {
  sources: ImportedSource[];
  /** Every file it imports or tried to, also those that are not there. */
  paths: Set<string>;
  /** The folders beside the files read that go on with them (`home/` beside `home.axiom`), each ending in `/`. */
  folders?: Set<string>;
  /** A read failed (no answer, not "no such file"): what was read is not all there is. */
  failed?: boolean;
}

export const sourceUri = (path: string): string =>
  isLibrary(path) ? `axiom:///${path.slice(LIBRARY.length)}`
    : new URL(path.split("/").map(encodeURIComponent).join("/"), "file:///").href;

/**
 * Where the server lists the files of the standard library: `axiom:/ui.axiom`
 * is the file a text imports as `axiom:ui`, and the core reads it as
 * `axiom:///ui.axiom` (crates/axiom-cli/src/serve.rs, `LIBRARY`).
 */
export const LIBRARY = "axiom:/";
export const isLibrary = (path: string): boolean => path.startsWith(LIBRARY);

/** How many files one open file may pull in through its imports, all levels together, and how much text. */
const MOST_FILES = 512;
const MOST_TEXT = 4 * 1024 * 1024;

/** The folder that goes on with a file: `home/` beside `home.axiom` (crates/axiom-core/src/imports.rs `folder_owners`). */
export function folderOf(path: string): string | null {
  const stem = /^(.+)\.(?:axiom|ax)$/i.exec(path);
  return stem ? `${stem[1]}/` : null;
}

/**
 * Read the declared Axiom imports, through the editor's folder-scoped read API,
 * and, as `axiom check` does (crates/axiom-cli/src/main.rs), every file of
 * `listed` in the folder of the same name beside each file read: what stands
 * under `home/` goes on with what `home.axiom` declares, so
 * `lab/pc/node-a.axiom` is `lab.pc.node_a`.
 * The files of one level are read together; a file that several files import
 * is read once.
 */
export async function dependencies(
  entry: string,
  source: string,
  imports: (uri: string, text: string) => string[],
  read: (path: string) => Promise<string | undefined>,
  listed: string[] = [],
): Promise<Loaded> {
  const seen = new Set([entry]), paths = new Set<string>(), folders = new Set<string>(), sources: ImportedSource[] = [];
  const want = (file: string, wanted: string[]) => {
    if (seen.has(file) || paths.size >= MOST_FILES) return;
    seen.add(file);
    paths.add(file);
    wanted.push(file);
  };
  let remaining = MOST_TEXT, failed = false;
  let level = [{ path: entry, text: source }];
  while (level.length) {
    const wanted: string[] = [];
    for (const { path, text } of level) {
      for (const specifier of imports(sourceUri(path), text)) {
        // What a file may import (crates/axiom-core/src/imports.rs): a file of the language, `.pseudo`, or the Markdown it reads as text.
        if (!/^\.\.?\//.test(specifier) || !/\.(?:axiom|ax|pseudo|md|mdx)$/i.test(specifier)
            || /[\\:\x00-\x1f]/.test(specifier)) continue;
        const file = beside(path, specifier);
        if (file) want(file, wanted);
      }
      const folder = folderOf(path);
      if (folder) {
        folders.add(folder);
        for (const file of listed) if (file.startsWith(folder)) want(file, wanted);
      }
    }
    const values = await Promise.all(wanted.map(file => read(file).catch(() => { failed = true; return undefined; })));
    level = [];
    wanted.forEach((file, i) => {
      const value = values[i];
      if (value === undefined || value.length > remaining) return;
      remaining -= value.length;
      level.push({ path: file, text: value });
      sources.push({ uri: sourceUri(file), text: value });
    });
  }
  return failed ? { sources, paths, folders, failed } : { sources, paths, folders };
}

const signatureOf = (specifiers: string[]): string => JSON.stringify([...new Set(specifiers)].sort());
const sameSources = (a: ImportedSource[], b: ImportedSource[]): boolean =>
  a.length === b.length && a.every((s, i) => s.uri === b[i].uri && s.text === b[i].text);

/**
 * The files the open file imports, as the page holds them.
 *
 * A file that is opened has its imports read before it is checked the first
 * time (`open`), so the first check already sees them: checked first and
 * read after, every imported name showed as missing until the read came back,
 * and a page in a background tab, whose timers wait, kept showing that.
 * While the file is written, its imports are read again only when the list
 * of imports changes (`follow`), a moment after the last keystroke.
 *
 * Record completed reads only. Retry failed or superseded reads on the next check.
 */
export class OpenImports {
  private held: { path: string } & Loaded = { path: "", sources: [], paths: new Set() };
  /** The open file and its list of imports, as last read or being read. */
  private asked = { path: "", signature: "" };
  private revision = 0;
  private timer: ReturnType<typeof setTimeout> | undefined;

  constructor(
    private readonly imports: (uri: string, text: string) => string[],
    private readonly read: (path: string) => Promise<string | undefined>,
    /** Whether `path` is still the open file. */
    private readonly isOpen: (path: string) => boolean,
    /** The imports of the open file changed after it was checked: it is checked again. */
    private readonly changed: () => void,
    private readonly delay = 120,
    /** The files of the served folder, for the folders that go on with a file. */
    private readonly listed: () => string[] = () => [],
  ) {}

  /** The imported files of `path`, if they are the ones held. */
  sources(path: string): ImportedSource[] {
    return this.held.path === path ? [...this.held.sources] : [];
  }

  /** Whether `file` is one that the open file `path` imports (or tried to), or stands in a folder that goes on with one it read. */
  covers(path: string, file: string): boolean {
    if (this.held.path !== path) return false;
    return this.held.paths.has(file) || [...this.held.folders ?? []].some(folder => file.startsWith(folder));
  }

  /** Reads the imports of a file that is about to be shown; resolves once they are held. */
  async open(path: string, text: string): Promise<void> {
    const revision = this.cancel();
    const specifiers = this.imports(sourceUri(path), text);
    const signature = signatureOf(specifiers);
    this.asked = { path, signature };
    try {
      const loaded = await this.load(path, text, specifiers, () => revision === this.revision);
      if (revision !== this.revision) return;
      this.held = { path, ...loaded };
      if (loaded.failed) this.asked = { path: "", signature: "" };
    } catch {
      if (revision === this.revision) this.asked = { path: "", signature: "" };
    }
  }

  /** The open file is checked with `text`: its imports are read again when their list changed, or when `again` says so. */
  follow(path: string, text: string, again = false): void {
    const specifiers = this.imports(sourceUri(path), text);
    const signature = signatureOf(specifiers);
    if (!again && this.asked.path === path && this.asked.signature === signature) return;
    const revision = this.cancel();
    this.asked = { path, signature };
    const current = () => revision === this.revision && this.isOpen(path);
    this.timer = setTimeout(() => void (async () => {
      if (!current()) return;
      const loaded = await this.load(path, text, specifiers, current);
      if (!current()) return;
      const previous = this.held;
      this.held = { path, ...loaded };
      if (loaded.failed) this.asked = { path: "", signature: "" };
      if (previous.path === path && sameSources(previous.sources, loaded.sources)) return;
      if (previous.path !== path && !loaded.sources.length) return;
      this.changed();
    })().catch(() => {
      // Nothing is held for it: the next check asks again.
      if (revision === this.revision) this.asked = { path: "", signature: "" };
    }), this.delay);
  }

  /** Stops a read that is waiting or running; it is then dropped when it comes back. */
  private cancel(): number {
    if (this.timer !== undefined) clearTimeout(this.timer);
    this.timer = undefined;
    // Retry the superseded request.
    this.asked = { path: "", signature: "" };
    return ++this.revision;
  }

  private load(path: string, text: string, specifiers: string[], current: () => boolean): Promise<Loaded> {
    return dependencies(path, text, (uri, body) => (uri === sourceUri(path) ? specifiers : this.imports(uri, body)),
      file => (current() ? this.read(file) : Promise.resolve(undefined)), this.listed());
  }
}
