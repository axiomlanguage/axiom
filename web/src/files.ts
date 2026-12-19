/**
 * The file list of the page: the files of the served folder as a tree (or a
 * flat list), with a filter. How it is shown comes from the page description.
 */
import { icon, labelled } from "./page.js";
import { FileQuery, FileSearch, type FileHit } from "./file-search.js";
import { noNesting, type Nesting } from "./standing.js";

// The editor's drawings are named in web/editor.axiom. Match only the
// basename, so a folder called e.g. "code.ts" never colours its children.
const byFileName = new Map(Object.entries({
  readme: "readme", "readme.md": "readme", "readme.mdx": "readme", "readme.markdown": "readme",
  "readme.ax": "readme", "readme.axiom": "readme", "work.ax": "work", "work.axiom": "work",
  "roadmap.ax": "roadmap", "roadmap.axiom": "roadmap", license: "licenseFile", "license.md": "licenseFile",
  "package.json": "packageFile", "package-lock.json": "packageFile", "cargo.toml": "packageFile",
  "tsconfig.json": "configFile", "jsconfig.json": "configFile",
  makefile: "buildFile", "cmakelists.txt": "buildFile", justfile: "buildFile", dockerfile: "buildFile",
}));
const byEnding = new Map(Object.entries({
  ts: "typeScript", mts: "typeScript", cts: "typeScript", js: "javaScript", mjs: "javaScript", cjs: "javaScript",
  tsx: "reactFile", jsx: "reactFile", vue: "vueFile", svelte: "svelteFile",
  html: "htmlFile", htm: "htmlFile", css: "cssFile", scss: "cssFile", svg: "svgFile",
  json: "jsonFile", jsonc: "jsonFile", yaml: "yamlFile", yml: "yamlFile", toml: "tomlFile",
  ini: "configFile", cfg: "configFile", conf: "configFile", nix: "nixFile", cmake: "buildFile", mk: "buildFile",
  md: "markdownFile", markdown: "markdownFile", mdx: "markdownFile", txt: "textFile", rst: "textFile",
  sh: "shellFile", bash: "shellFile", zsh: "shellFile", fish: "shellFile", ps1: "shellFile",
  rs: "rustFile", go: "goFile", swift: "swiftFile", py: "pythonFile", pyi: "pythonFile",
  c: "cFile", h: "cFile", m: "cFile", cc: "cppFile", cpp: "cppFile", cxx: "cppFile",
  hh: "cppFile", hpp: "cppFile", hxx: "cppFile", inl: "cppFile", cu: "cppFile", mm: "cppFile",
  java: "javaFile", kt: "kotlinFile", kts: "kotlinFile", lean: "leanFile", tex: "texFile", bib: "texFile",
  csv: "dataFile", tsv: "dataFile", sql: "sqlFile", glsl: "shaderFile", metal: "shaderFile", wgsl: "shaderFile", hlsl: "shaderFile",
  cs: "cSharpFile", rb: "rubyFile", lua: "luaFile", jl: "juliaFile", r: "rFile", f90: "fortranFile",
  zig: "zigFile", xml: "sourceFile", graphql: "graphFile", proto: "sourceFile", case: "sourceFile",
}));

/** One choice for the tree, search hits and tabs. A named role takes precedence over the language. */
export function fileIcon(path: string): string {
  const name = baseName(path).toLowerCase();
  const role = byFileName.get(name);
  if (role) return role;
  const dot = name.lastIndexOf(".");
  if (dot <= 0) return "file";
  const ending = name.slice(dot + 1);
  if (/^(axiom|ax|pseudo)$/.test(ending)) return /(^|\/)sketch\//i.test(path) ? "sketch" : "axiomFile";
  return byEnding.get(ending) ?? "file";
}

/** The order of names in the list: by letters, with a number read as a number (`2-levels` before `10-tree`). */
export function byName(a: string, b: string): number {
  return a.localeCompare(b, "en", { numeric: true, sensitivity: "base" }) || (a < b ? -1 : a > b ? 1 : 0);
}

export interface ListOptions {
  /** `tree` nests folders; `list` shows one path per row. */
  shows: string;
  /** Which folders start open: `current` (the way to the open file), `open` (all) or `closed`. */
  folders: string;
  /** `short` shows a file by its name, `full` by its path. */
  names: string;
  /** `last` puts folders whose name starts with a dot after the others. */
  hidden: string;
  /** What is shown when the filter leaves no file. */
  noMatch: string;
}

interface Folder { name: string; path: string; folders: Folder[]; files: string[] }

const baseName = (path: string) => path.slice(path.lastIndexOf("/") + 1);

function build(paths: string[]): Folder {
  const root: Folder = { name: "", path: "", folders: [], files: [] };
  for (const path of paths) {
    const parts = path.split("/");
    let at = root;
    for (const part of parts.slice(0, -1)) {
      let next = at.folders.find(f => f.name === part);
      if (!next) {
        next = { name: part, path: at.path ? `${at.path}/${part}` : part, folders: [], files: [] };
        at.folders.push(next);
      }
      at = next;
    }
    at.files.push(path);
  }
  return root;
}

const filesIn = (folder: Folder): string[] => [...folder.files, ...folder.folders.flatMap(filesIn)];

/** What decides which rows the list shows: the filter (in small letters), the open file, the rows opened or closed by hand. */
export interface View {
  filter: string;
  hits?: ReadonlyMap<string, FileHit>;
  current: string;
  /** Rows a person opened or closed by hand, by key; they win over the description. */
  chosen: ReadonlyMap<string, boolean>;
  options: ListOptions;
}

/**
 * One row of the list. A folder, or a file; a file with rows under it (the
 * files that stand in it, or the folder that goes on with it) has a `key`
 * by which it is opened and closed, and `open`. `files` are the files the
 * row stands for, itself and what is under it. A file shown only because
 * something under it matches the filter is `context`.
 */
export type Row =
  | { kind: "folder"; path: string; label: string; depth: number; key: string; open: boolean; files: string[] }
  | { kind: "file"; path: string; label: string; depth: number; key?: string; open?: boolean; files: string[]; context?: boolean };

/** The key of a file whose rows are the files that stand in it (a folder's key is its path). */
const nestKey = (path: string) => `${path}>`;

function matchesFile(view: View, path: string): boolean {
  return !view.filter || (view.hits?.has(path) ?? path.toLowerCase().includes(view.filter));
}

/** Bring the best matches up among their siblings without separating a child from its parent. */
function ranked(rows: Row[], hits?: ReadonlyMap<string, FileHit>): Row[] {
  if (!hits?.size) return rows;
  let next = 0;
  function siblings(depth: number): Row[] {
    const groups = [];
    while (next < rows.length && rows[next].depth === depth) {
      const row = rows[next++];
      const children = siblings(depth + 1);
      const rank = row.files.reduce((best, file) => Math.min(best, hits!.get(file)?.rank ?? Infinity), Infinity);
      groups.push({ row, children, rank });
    }
    return groups.sort((a, b) => a.rank - b.rank).flatMap(group => [group.row, ...group.children]);
  }
  return siblings(0);
}

/** The rows of the list, in the order they are shown. */
export function rowsOf(paths: string[], nesting: Nesting, view: View): Row[] {
  const { filter, current, chosen, options } = view;
  const matches = (path: string) => matchesFile(view, path);
  const label = (path: string) => (options.names === "full" ? path : baseName(path));
  if (options.shows === "list") {
    return ranked(paths.filter(matches).map(path => ({ kind: "file", path, label: path, depth: 0, files: [path] })), view.hits);
  }
  const holdsCurrent = (files: string[]) => files.includes(current);
  // A folder, and a file with a folder beside it, opens as the description says; a file with files standing in it starts open.
  const folderOpen = (key: string, files: string[]) =>
    filter ? true : chosen.get(key) ?? (options.folders === "open" || (options.folders === "current" && holdsCurrent(files)));
  const nestOpen = (key: string, files: string[]) =>
    filter ? true : chosen.get(key) ?? (options.folders !== "closed" || holdsCurrent(files));
  const dotted = (f: Folder) => (options.hidden === "last" && f.name.startsWith(".") ? 1 : 0);
  const order = (folders: Folder[]) => [...folders].sort((a, b) => dotted(a) - dotted(b) || byName(a.name, b.name));
  const byBase = (a: string, b: string) => byName(baseName(a), baseName(b));
  const rows: Row[] = [];

  const folderRows = (folder: Folder, depth: number): void => {
    const here = new Set(folder.files);
    const owned = new Map<string, Folder>();
    for (const path of folder.files) {
      const sub = folder.folders.find(f => f.path === nesting.joined.get(path));
      if (sub) owned.set(path, sub);
    }
    const taken = new Set([...owned.values()]);
    for (let child of order(folder.folders)) {
      if (taken.has(child)) continue;
      const files = filesIn(child);
      if (!files.some(matches)) continue;
      // A folder that holds nothing but one folder is shown on one row with it.
      let text = child.name;
      while (child.files.length === 0 && child.folders.length === 1 && !taken.has(child.folders[0])) {
        child = child.folders[0];
        text += `/${child.name}`;
      }
      const open = folderOpen(child.path, files);
      rows.push({ kind: "folder", path: child.path, label: text, depth, key: child.path, open, files });
      if (open) folderRows(child, depth + 1);
    }
    const kids = new Map<string, string[]>();
    for (const path of folder.files) {
      const parent = nesting.under.get(path);
      if (parent !== undefined && here.has(parent)) kids.set(parent, [...(kids.get(parent) ?? []), path]);
    }
    const below = (path: string): string[] => [
      path,
      ...(owned.has(path) ? filesIn(owned.get(path)!) : []),
      ...(kids.get(path) ?? []).flatMap(below),
    ];
    const entry = (path: string, depth: number): void => {
      const files = below(path);
      if (!files.some(matches)) return;
      const sub = owned.get(path), children = [...(kids.get(path) ?? [])].sort(byBase);
      const row: Row = { kind: "file", path, label: label(path), depth, files };
      if (!matches(path)) row.context = true;
      rows.push(row);
      if (!sub && !children.length) return;
      row.key = sub ? sub.path : nestKey(path);
      row.open = sub ? folderOpen(row.key, files.slice(1)) : nestOpen(row.key, files.slice(1));
      if (!row.open) return;
      if (sub) folderRows(sub, depth + 1);
      for (const child of children) entry(child, depth + 1);
    };
    const roots = folder.files.filter(path => {
      const parent = nesting.under.get(path);
      return parent === undefined || !here.has(parent);
    });
    for (const path of roots.sort(byBase)) entry(path, depth);
  };
  folderRows(build(paths), 0);
  return ranked(rows, view.hits);
}

/** The key of the row System: no path has it. */
export const SYSTEM = "\u0000system";

/**
 * Whether a path is of the system of the folder: the standard library
 * (`axiom:`) and what its axiom.axiom names in `system`, a folder with what
 * is in it or a file (2026-12-10).
 */
export function isSystem(path: string, system: readonly string[]): boolean {
  return path.startsWith("axiom:") || system.some(part => path === part || path.startsWith(`${part}/`));
}

/**
 * The rows of the list with the system of the folder apart: its own files
 * first, then one row System that starts closed and holds the rest. It opens
 * while the filter finds something in it, or when a person opens it or asks
 * to see a file of it in the list; a file of it that is open is known by its
 * tab (2026-12-11).
 */
export function groupedRows(paths: string[], system: readonly string[], nesting: Nesting, view: View): Row[] {
  const own = paths.filter(path => !isSystem(path, system)), apart = paths.filter(path => isSystem(path, system));
  const rows = rowsOf(own, nesting, view);
  const { filter, chosen } = view;
  if (!apart.length || (filter && !apart.some(path => matchesFile(view, path)))) return rows;
  const open = filter ? true : chosen.get(SYSTEM) ?? false;
  rows.push({ kind: "folder", path: "", label: "System", depth: 0, key: SYSTEM, open, files: apart });
  if (open) rows.push(...rowsOf(apart, nesting, view).map(row => ({ ...row, depth: row.depth + 1 })));
  return rows;
}

/** The sign on a row that something under it changed a moment ago, by someone else. */
function dot(said: string): HTMLElement {
  const sign = document.createElement("span");
  sign.className = "dot";
  sign.title = said;
  return sign;
}

export class FileList {
  private files: string[] = [];
  private system: string[] = [];
  private current = "";
  private query = new FileQuery("");
  private pending = false;
  private enter = false;
  private nesting: Nesting = noNesting();
  /** Rows a person opened or closed by hand; they win over the description. */
  private readonly chosen = new Map<string, boolean>();
  private options: ListOptions = { shows: "tree", folders: "current", names: "short", hidden: "last", noMatch: "" };
  /** The files someone else changed a moment ago, each with what the change was (activity.ts). */
  private marks = new Map<string, string>();

  constructor(
    private readonly root: HTMLElement,
    private readonly open: (path: string, query?: FileQuery) => void,
    private readonly search: FileSearch,
  ) {}

  setFiles(files: string[]): void {
    this.files = files;
    this.setFilter(this.query.text);
  }

  changed(paths: string[]): void {
    this.search.invalidate(paths);
    if (this.query.text) this.setFilter(this.query.text);
  }
  /** What the folder calls its system (`system` in its axiom.axiom): kept under the row System. */
  setSystem(system: string[]): void { this.system = system; this.draw(); }
  setOptions(options: ListOptions): void { this.options = options; this.draw(); }
  private setFilter(filter: string): void {
    const query = this.query = new FileQuery(filter.trim());
    this.enter = false;
    this.pending = !!query.text;
    const done = this.search.search(this.files, query, () => this.draw());
    this.draw();
    if (this.pending) void done.then(() => {
      if (query !== this.query) return;
      this.pending = false;
      this.draw();
      if (this.enter) this.chooseFirst();
    });
  }

  private choose(path: string): void {
    this.enter = false;
    this.open(path, this.search.hits.get(path)?.preview ? this.query : undefined);
  }

  private chooseFirst(): void {
    const [first] = this.shown();
    if (first) this.choose(first);
    else this.enter = this.pending;
  }

  wire(filter: HTMLInputElement, back: () => void): void {
    filter.addEventListener("input", () => this.setFilter(filter.value));
    filter.addEventListener("blur", () => { this.enter = false; });
    filter.addEventListener("keydown", event => {
      if (event.isComposing) return;
      if (event.key === "Enter") {
        // WebKit can otherwise insert a newline into the newly focused selection.
        event.preventDefault();
        this.chooseFirst();
      } else if (event.key === "Escape") {
        event.preventDefault();
        filter.value = "";
        this.setFilter("");
        back();
      }
    });
  }
  /** How the files nest by what they declare (standing.ts). */
  setNesting(nesting: Nesting): void { this.nesting = nesting; this.draw(); }

  setMarks(marks: Map<string, string>): void {
    const same = marks.size === this.marks.size && [...marks].every(([path, kind]) => this.marks.get(path) === kind);
    if (same) return;
    this.marks = marks;
    this.draw();
  }

  setCurrent(path: string): void {
    this.current = path;
    this.draw();
    this.root.querySelector<HTMLElement>('[aria-current="true"]')?.scrollIntoView({ block: "nearest" });
  }

  /**
   * Shows a file or a folder in the list: the row System opens when it is of
   * it, every folder it stands in opens, and its row is scrolled to.
   */
  reveal(path: string, folder = false): void {
    if (isSystem(path, this.system)) this.chosen.set(SYSTEM, true);
    const parts = path.split("/");
    for (let i = 1; i < parts.length + (folder ? 1 : 0); i++) this.chosen.set(parts.slice(0, i).join("/"), true);
    this.draw();
    const row = this.root.querySelector<HTMLElement>(folder ? `button[data-key="${CSS.escape(path)}"]` : `button[data-path="${CSS.escape(path)}"]`);
    row?.scrollIntoView({ block: "nearest" });
    row?.focus();
  }

  /** The files the filter leaves, in the order they are shown; a file shown only for what stands under it is not one. */
  shown(): string[] {
    return [...this.root.querySelectorAll<HTMLElement>("button[data-path]:not([data-context])")].map(b => b.dataset.path!);
  }

  private toggle(key: string, open: boolean): void {
    this.chosen.set(key, !open);
    this.draw();
    this.root.querySelector<HTMLElement>(`[data-key="${CSS.escape(key)}"]`)?.focus();
  }

  private rowElement(row: Row): HTMLElement {
    const button = document.createElement("button");
    button.type = "button";
    button.style.setProperty("--depth", String(row.depth));
    button.title = row.path;
    const changed = (files: string[]) => files.some(path => this.marks.has(path));
    if (row.kind === "folder") {
      button.className = row.key === SYSTEM ? "folder system" : "folder";
      labelled(button, "chevron", row.label);
      // The folder itself after the chevron: open or closed, like the row.
      button.querySelector(".icon")?.after(icon(row.open ? "folderOpen" : "folder"));
      // The row System says how many files it holds.
      if (row.key === SYSTEM) {
        const count = document.createElement("span");
        count.className = "count";
        count.textContent = `· ${row.files.length}`;
        button.querySelector(".label")?.after(count);
      }
      // A closed folder says that a file in it changed.
      if (!row.open && changed(row.files)) button.append(dot(`a file in it changed a moment ago`));
      button.dataset.key = row.key;
      button.setAttribute("aria-expanded", String(row.open));
      button.addEventListener("click", () => this.toggle(row.key, row.open));
      return button;
    }
    button.className = "file";
    button.dataset.path = row.path;
    if (row.context) button.dataset.context = "";
    labelled(button, fileIcon(row.path), row.label);
    const preview = this.search.hits.get(row.path)?.preview;
    if (preview) {
      const detail = document.createElement("span");
      detail.className = "excerpt";
      const found = document.createElement("strong");
      found.textContent = preview.match;
      detail.append(`${preview.line} · ${preview.before}`, found, preview.after);
      button.querySelector(".label")!.append(detail);
      button.title += "\n" + detail.textContent;
    }
    const mark = this.marks.get(row.path);
    if (mark) button.append(dot(`${mark} a moment ago`));
    button.setAttribute("aria-current", String(row.path === this.current));
    button.addEventListener("click", () => this.choose(row.path));
    if (row.key !== undefined) {
      // A file with rows under it: the chevron before it opens and closes them, the rest of the row opens the file.
      const key = row.key, open = row.open === true;
      const twist = document.createElement("span");
      twist.className = "twist";
      twist.append(icon("chevron"));
      twist.addEventListener("click", event => { event.stopPropagation(); this.toggle(key, open); });
      button.prepend(twist);
      button.classList.add("parent");
      button.dataset.key = key;
      button.setAttribute("aria-expanded", String(open));
      button.addEventListener("keydown", event => {
        if ((event.key === "ArrowRight" && !open) || (event.key === "ArrowLeft" && open)) {
          event.preventDefault();
          this.toggle(key, open);
        }
      });
      if (!open && !mark && changed(row.files.slice(1))) button.append(dot(`a file under it changed a moment ago`));
    }
    return button;
  }

  private draw(): void {
    const view: View = { filter: this.query.text, hits: this.search.hits, current: this.current, chosen: this.chosen, options: this.options };
    this.root.setAttribute("aria-busy", String(this.pending));
    const rows: HTMLElement[] = groupedRows(this.files, this.system, this.nesting, view).map(row => this.rowElement(row));
    if (!rows.length && this.files.length) {
      const none = document.createElement("p");
      none.className = "none";
      none.textContent = this.pending ? "Searching…" : this.options.noMatch;
      rows.push(none);
    }
    // In a tree a file stands under the folders beside it, past their chevron.
    this.root.classList.toggle("tree", this.options.shows !== "list");
    this.root.replaceChildren(...rows);
  }
}
