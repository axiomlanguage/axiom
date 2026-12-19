/**
 * A program as the debugger reads it: the file, what it imports, and the
 * recording the core makes of one value (crates/axiom-core/src/trace.rs).
 * Plain Node, without VS Code: files come from the disk.
 */
import { readFileSync, realpathSync, statSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { analysisHandle } from "./analysisOwner";
import { analyzeDocuments, documentModule, parseSource, type Analysis, type DocumentModel, type Source } from "./core";
import { importUri } from "./imports";
import { callCore } from "./rustBridge";
import { says, SETTINGS_FILES } from "./settings";
import type { Span } from "./syntax";

/** A value as it is shown: shortened when `cut`, with `more` parts left out. */
export interface Shown { text: string; kind: string; parts?: Part[]; more: number; cut?: true }
export interface Part { name: string; value: Shown }
export interface Moment extends Span {
  what: "value" | "case" | "line" | "return" | "stop";
  uri: string; name: string; frame: number; depth: number; caller: number | null;
  locals: Part[]; result: Shown | null; reason: string | null;
}
export interface Recording {
  name: string; moments: Moment[]; result: Shown | null; reason: string | null;
  gap: number | null; shortened: boolean;
}
export interface Stretch extends Span { name: string; stops: Span[] }
/** What to work out; with neither, the first value that calls a function. `line` counts from 1. */
export interface Ask { expression?: string; line?: number }

const MAX_BYTES = 1024 * 1024, MAX_FILES = 500;

function readText(path: string): string {
  let size: number;
  try { size = statSync(path).size; } catch { throw new Error(`There is no file ${path}.`); }
  if (size > MAX_BYTES) throw new Error(`${path} is too large (limit: 1 MiB).`);
  try { return new TextDecoder("utf-8", { fatal: true }).decode(readFileSync(path)); }
  catch { throw new Error(`${path} cannot be read as text.`); }
}

/** One spelling for one file, so a breakpoint set through a link is found. */
export function fileKey(path: string): string {
  try { return realpathSync(path); } catch { return path; }
}
export function pathOf(uri: string): string | undefined {
  try { return uri.startsWith("file:") ? fileURLToPath(uri) : undefined; } catch { return undefined; }
}

/** The nearest folder above a file with settings: its files are read in their notation. */
function settingsAbove(path: string): Source | undefined {
  for (let folder = dirname(path); ; folder = dirname(folder)) {
    for (const name of SETTINGS_FILES) {
      const file = join(folder, name);
      if (!statSync(file, { throwIfNoEntry: false })?.isFile()) continue;
      const source = { uri: pathToFileURL(file).href, text: readText(file) };
      if (says(parseSource(source))) return source;
    }
    if (folder === dirname(folder)) return undefined;
  }
}

/** The file and every file it reaches through imports. One that is missing is left out, as in the editor. */
function readFiles(path: string): DocumentModel[] {
  const settings = settingsAbove(path);
  const group = new URL(".", settings?.uri ?? pathToFileURL(path)).href;
  const models = new Map<string, DocumentModel>(), open = [pathToFileURL(path).href];
  for (let uri = open.pop(); uri !== undefined; uri = open.pop()) {
    const file = pathOf(uri);
    if (models.has(uri) || !file || models.size >= MAX_FILES) continue;
    let text: string;
    try { text = readText(file); } catch (error) { if (models.size) continue; throw error; }
    const source = { uri, text, group };
    const format = /\.mdx?$/i.exec(file)?.[0].toLowerCase();
    const model = format ? documentModule(source, format === ".mdx" ? "mdx" : "markdown") : parseSource(source, settings);
    models.set(uri, model);
    for (const item of model.imports) {
      const target = importUri(model, item);
      if (target) open.push(target);
    }
  }
  return [...models.values()];
}

export class Program {
  readonly uri: string;
  private readonly analysis: Analysis;
  private readonly files = new Map<string, { text: string; starts: number[] }>();

  constructor(readonly path: string) {
    this.uri = pathToFileURL(path).href;
    this.analysis = analyzeDocuments(readFiles(path));
    for (const { source } of this.analysis.documents) {
      const starts = [0];
      for (let at = source.text.indexOf("\n"); at >= 0; at = source.text.indexOf("\n", at + 1)) starts.push(at + 1);
      this.files.set(source.uri, { text: source.text, starts });
    }
  }
  private call<T>(op: string, args: object): T {
    try { return callCore<T>(op, { ...args, handle: analysisHandle(this.analysis) }); }
    catch (error) { throw new Error((error as Error).message.replace(/^Axiom Rust core: /, "")); }
  }
  private asked(ask: Ask): object {
    return { uri: this.uri, expression: ask.expression ?? null, line: ask.line === undefined ? null : this.lineAt(ask.line) };
  }
  private lineAt(line: number): [number, number] {
    const { text, starts } = this.files.get(this.uri)!;
    if (!Number.isInteger(line) || line < 1 || line > starts.length) throw new Error(`There is no line ${line} in ${this.path}.`);
    return [starts[line - 1], line < starts.length ? starts[line] - 1 : text.length];
  }
  /** The file a path names in this program, when the program reads it. */
  find(path: string): string | undefined {
    const key = fileKey(path);
    return [...this.files.keys()].find(uri => { const file = pathOf(uri); return file !== undefined && fileKey(file) === key; });
  }
  textOf(uri: string): string | undefined { return this.files.get(uri)?.text; }
  /** Line and column of a place, both counted from 0. */
  place(uri: string, offset: number): { line: number; column: number } {
    const starts = this.files.get(uri)?.starts ?? [0];
    let low = 0, high = starts.length;
    while (high - low > 1) { const middle = low + high >> 1; if (starts[middle] <= offset) low = middle; else high = middle; }
    return { line: low, column: offset - starts[low] };
  }
  record(ask: Ask): Recording { return this.call("trace", this.asked(ask)); }
  valueAt(ask: Ask, moment: number, say: string): Shown { return this.call("traceValue", { ...this.asked(ask), moment, say }); }
  stretches(uri: string): Stretch[] { return this.call("traceLines", { uri }); }
}
