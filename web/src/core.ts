/** The Rust core as WebAssembly in the page: translation and checking run here. */

/**
 * `note` and `after` are for the outline of a target (see `outlineOf`): what a step changes or what the
 * split of a target lacks, and the targets that come first.
 */
export interface Finding { start: number; end: number; code: string; message: string; severity: string; key?: string; note?: string; after?: string }
/**
 * Where one stored line is shown in a surface text. `moves` are the signs of
 * the line written in another notation:
 * columns of the line in signs and where they stand as shown.
 */
export interface Shown { line: number; storedIndent: number; shownIndent: number; moves?: Move[] }
import { mapPosition, type Move } from "./notation-map.js";
export type { Move } from "./notation-map.js";
export type Surface = "braces" | "indent" | "lines";
export interface Translation { stored: string; map: (Shown | null)[]; target: string; targetMap: (Shown | null)[] }

import type { Embed } from "./embeds.js";
import { diagnose, fileLinks, parseDocument, read } from "./readers.js";
import { marksOf, type Marked } from "./highlight.js";
import type { Solids } from "./solid.js";
import type { Workflows } from "./workflow.js";

interface CoreExports extends WebAssembly.Exports {
  memory: WebAssembly.Memory;
  axiom_alloc(length: number): number;
  axiom_free(pointer: number, length: number): void;
  axiom_call(pointer: number, length: number): number;
  axiom_result_len(): number;
}

let core: CoreExports | undefined;
const encoder = new TextEncoder(), decoder = new TextDecoder("utf-8", { fatal: true });

export async function loadCore(url: string): Promise<void> {
  const response = await fetch(url);
  if (!response.ok) throw new Error(`Could not load the core: ${response.status}`);
  const { instance } = await WebAssembly.instantiateStreaming(response, {});
  kept = undefined;
  core = instance.exports as CoreExports;
}

// A textarea can hold lone UTF-16 units, Rust strings cannot. The same
// transport as src/rustBridge.ts: lone units travel as private-use scalars.
const surrogateStart = 0xF0000, surrogateEscape = 0xF0800;
function encodeString(text: string): string {
  let out = "";
  for (const char of text) {
    const code = char.codePointAt(0)!;
    if (code >= 0xD800 && code <= 0xDFFF) out += String.fromCodePoint(surrogateStart + code - 0xD800);
    else if (code >= surrogateStart && code <= surrogateEscape) out += String.fromCodePoint(surrogateEscape) + char;
    else out += char;
  }
  return out;
}
function decodeString(text: string): string {
  let out = "";
  const chars = text[Symbol.iterator]();
  for (let item = chars.next(); !item.done; item = chars.next()) {
    const code = item.value.codePointAt(0)!;
    if (code === surrogateEscape) out += chars.next().value ?? "";
    else if (code >= surrogateStart && code < surrogateEscape) out += String.fromCharCode(0xD800 + code - surrogateStart);
    else out += item.value;
  }
  return out;
}
function mapStrings(value: unknown, map: (text: string) => string): unknown {
  if (typeof value === "string") return map(value);
  if (Array.isArray(value)) return value.map(item => mapStrings(item, map));
  if (value && typeof value === "object") return Object.fromEntries(Object.entries(value).map(([key, item]) => [map(key), mapStrings(item, map)]));
  return value;
}

function call<T>(op: string, args: object = {}): T {
  if (!core) throw new Error("The core is not loaded yet.");
  const input = encoder.encode(JSON.stringify(mapStrings({ op, ...args }, encodeString)));
  const pointer = core.axiom_alloc(input.length);
  let output = 0, length = 0;
  try {
    new Uint8Array(core.memory.buffer, pointer, input.length).set(input);
    output = core.axiom_call(pointer, input.length);
    length = core.axiom_result_len();
    const response = mapStrings(JSON.parse(decoder.decode(new Uint8Array(core.memory.buffer, output, length))), decodeString) as { ok: T; error?: string };
    if (response.error) throw new Error(`Axiom core: ${response.error}`);
    return response.ok;
  } finally {
    if (output) core.axiom_free(output, length);
    core.axiom_free(pointer, input.length);
  }
}

/** Reads `text` in one surface; gives the stored form and the text in the other. */
function surfaceTranslate(from: Surface, text: string, to: Surface): Translation | { error: Finding } {
  return call("surfaceTranslate", { from, to, text });
}

/** A folder may supply the default view. Editor storage always uses signs. */
let notations: () => { shown: string | { uri: string; text: string }; folder?: { uri: string; text: string } } = () => ({ shown: "folder" });
export function notationsFrom(read: typeof notations): void { notations = read; }

/** A text from one notation into another, with the signs it wrote anew. */
function inNotation(text: string, from: unknown, to: unknown): { text: string; moves: Move[] } {
  return call("notationTranslate", { text, from: from ?? null, to: to ?? null, exact: true });
}

/** A place of a text where it stands after `moves`; `back` goes the other way. */
export function through(moves: Move[] | undefined, at: number, back = false): number {
  return mapPosition(moves ?? [], at, back);
}

const starts = (text: string): number[] => {
  const out = [0];
  for (let i = 0; i < text.length; i++) if (text[i] === "\n") out.push(i + 1);
  return out;
};

/** The map of a surface text, with each line's signs where the shown text has them. */
function withMoves(map: (Shown | null)[], from: string, to: string, moves: Move[]): (Shown | null)[] {
  if (!moves.length) return map;
  const fromStarts = starts(from), toStarts = starts(to);
  // Moves are ordered and preserve newlines. Visit each line at most once.
  let line = 0;
  const byLine = new Map<number, Move[]>();
  for (const m of moves) {
    while (line + 1 < fromStarts.length && fromStarts[line + 1] <= m.fromStart) line++;
    const a = fromStarts[line], b = toStarts[line] ?? 0;
    const list = byLine.get(line) ?? [];
    list.push({ fromStart: m.fromStart - a, fromEnd: m.fromEnd - a, toStart: m.toStart - b, toEnd: m.toEnd - b });
    byLine.set(line, list);
  }
  return map.map(shown => (shown && byLine.has(shown.line) ? { ...shown, moves: byLine.get(shown.line) } : shown));
}

/** Convert operator spelling separately from the nested/indented surface. */
export function translate(from: Surface, text: string, to: Surface, stored = false): Translation | { error: Finding } {
  const { shown, folder } = notations();
  const profile = shown === "folder" ? folder : shown;
  if (!profile || profile === "signs") return surfaceTranslate(from, text, to);
  try {
    return personalView(from, text, to, stored, profile);
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    return { error: { code: "notation-inverse", severity: "error", message, start: 0, end: 0 } };
  }
}

function personalView(from: Surface, text: string, to: Surface, stored: boolean, profile: unknown): Translation | { error: Finding } {
  const read = stored ? { text, moves: [] } : inNotation(text, profile, "signs");
  const result = surfaceTranslate(from, read.text, to);
  if ("error" in result) {
    const back = (at: number) => through(read.moves, at, true);
    return { error: { ...result.error, start: back(result.error.start), end: back(result.error.end) } };
  }
  const written = inNotation(result.target, "signs", profile);
  const returned = read.moves.map(m => ({ fromStart: m.toStart, fromEnd: m.toEnd, toStart: m.fromStart, toEnd: m.fromEnd }));
  return {
    stored: result.stored,
    map: withMoves(result.map, read.text, text, returned),
    target: written.text,
    targetMap: withMoves(result.targetMap, result.target, written.text, written.moves),
  };
}

type BufferSource = { uri: string; text: string };

function directFindings(uri: string, text: string, beside: BufferSource[], directories?: readonly string[]): Finding[] | undefined {
  // The driver shipped before these expressions cannot check them.
  if ([{uri,text}, ...beside].some(file => /\b(?:Artifact|build|render)\b/.test(file.text))) return undefined;
  return diagnose([{ uri, text }, ...beside], undefined, uri, directories)?.get(uri);
}

/** Check a file and the unsaved dependencies supplied with it. */
export function check(uri: string, text: string, beside: BufferSource[] = [], directories?: readonly string[]): Finding[] {
  return directFindings(uri, text, beside, directories) ?? fullFindings(uri, shared(uri, text, beside).analysis.handle);
}

function fullFindings(uri: string, handle: number): Finding[] {
  const snapshot = JSON.parse(call<string>("inspectProjectConfiguration", { handle })) as { findings: (Finding & { uri: string })[] };
  return snapshot.findings.filter(finding => finding.uri === uri);
}

interface Span { start: number; end: number }
export interface Route {
  kind: string; owner: string; start: number; end: number; open: string[]; twice: string[]; unclear: boolean;
  members: { name: string; at: Span | null; case: Span | null }[];
  rows: { at: Span; end: number; result: Span | null }[];
  image?: number[][];
  subject: Span | null;
}
interface ScopeState { path: string; start: number; end: number; state: string; message: string }

/**
 * Where the states of a file go (crates/axiom-core/src/routes.rs), as marks
 * for the editor: `severity` is the kind of mark (`wired`, `open`,
 * `unclear`, or `state-` and the state of a project, namespace or
 * component), `key` names one member of one route, so that every place of
 * it can be lit together. A member that more than one case takes is named
 * `twice`, marked like an open one: it is as much to settle.
 */
/** At most this many names in a note and as ghost lines; a set of combinations can leave many open. */
const NAMED = 6;
const named = (word: string, names: string[]): string =>
  names.length ? `${word}: ${names.slice(0, NAMED).join(", ")}${names.length > NAMED ? ` and ${names.length - NAMED} more` : ""}` : "";

function routeMarks(routes: Route[], scopes: ScopeState[]): Finding[] {
  const marks: Finding[] = [];
  routes.forEach((route, index) => {
    const listed = route.members.some(m => m.at);
    const note = named("open", route.open), twice = named("twice", route.twice ?? []);
    for (const m of route.members) {
      const key = `${index}:${m.name}`;
      const severity = m.case ? "wired" : route.unclear ? "unclear" : "open";
      if (m.at) {
        const first = !m.case && route.open[0] === m.name, again = route.twice?.[0] === m.name;
        marks.push({ ...m.at, code: "route", severity: again ? "open" : severity, key, message: first ? note : again ? twice : "" });
      }
      if (m.case && route.kind !== "choice") marks.push({ ...m.case, code: "route", severity: "wired", key, message: "" });
    }
    if (!listed && (note || twice || route.unclear)) {
      marks.push({ start: route.start, end: route.end, code: "route", severity: note || twice ? "open" : "unclear", message: [note, twice].filter(Boolean).join("; ") || "route unclear" });
    }
  });
  for (const s of scopes) marks.push({ start: s.start, end: s.end, code: "state", severity: `state-${s.state}`, message: s.message });
  return [...marks, ...ghostMarks(routes)];
}

/**
 * What a route leaves open, for the ghost lines of the editor (wires.ts): a
 * body with cases and members no case takes (`case`: from its first case
 * label to its last, `message` the open members), and a value of a set
 * (`choice-open` while no member is chosen, `choice` once one is;
 * `message` all members, to pick from).
 */
function ghostMarks(routes: Route[]): Finding[] {
  const marks: Finding[] = [];
  for (const route of routes) {
    if (route.unclear) continue;
    if (route.kind === "choice") {
      marks.push({ start: route.start, end: route.end, code: "ghost", severity: route.open.length ? "choice-open" : "choice", message: route.members.map(m => m.name).join(",") });
      continue;
    }
    const cases = route.members.flatMap(m => (m.case ? [m.case.start] : []));
    if (!route.open.length || !cases.length) continue;
    marks.push({ start: Math.min(...cases), end: Math.max(...cases), code: "ghost", severity: "case", message: route.open.slice(0, NAMED).join(",") });
  }
  return marks;
}

/** A field a target states, and a target or one of its parts, as the core gives them (crates/axiom-core/src/deltas.rs). */
interface Step { field: string; from: string | null; to: string; reached: boolean }
export interface Target {
  name: string; path: string; of: string; start: number; end: number; state: string;
  steps: Step[]; parts: Target[]; after: string[]; gaps: Step[];
  surplus: { part: string; field: string; to: string }[]; twice: string[];
}

/** The targets of a text: what lies between each and `now`, how each is split, and which come first. */
export function targetsOf(uri: string, text: string): Target[] {
  const model = editorDocument({ uri, text });
  const analysis = call<{ handle: number }>("analyzeDocuments", { documents: [model] });
  try {
    return call<{ targets: Target[] }>("deltas", { handle: analysis.handle, uri }).targets;
  } finally {
    call("release", { handle: analysis.handle });
  }
}

/** A text of the documentation of a file, written out as HTML (crates/axiom-core/src/docs.rs). */
export interface Doc { path: string; start: number; end: number; html: string }

/** The documentation of a text: every `doc` text and every text in Markdown, or the whole of a Markdown file. */
export function docsOf(uri: string, text: string): Doc[] {
  const model = editorDocument({ uri, text });
  const analysis = call<{ handle: number }>("analyzeDocuments", { documents: [model] });
  try {
    return call<Doc[]>("docs", { handle: analysis.handle, uri });
  } finally {
    call("release", { handle: analysis.handle });
  }
}

/** What a render gives: the text, and what could not be written out. */
export interface Rendered { text: string; notes: { uri: string; start: number; end: number; code: string; message: string }[] }

/**
 * A structure written out through a destination (crates/axiom-core/src/render.rs):
 * the instance `view` of the file `uri` through the instance `to` of the file
 * `toUri`. `files` are the texts that are needed, each with its address, so
 * that an import between them is followed. A name that is left out is the only
 * instance at the top of its file.
 */
/**
 * One file written out by what draws the type of its structure, as
 * `axiom render <file>` writes it without `--to`: a style sheet in Axiom
 * becomes CSS.
 */
export function renderShownOf(uri: string, text: string): Rendered | { error: string } {
  const model = editorDocument({ uri, text });
  const analysis = call<{ handle: number }>("analyzeDocuments", { documents: [model] });
  try { return call<Rendered | { error: string }>("renderShown", { handle: analysis.handle, uri, view: null }); }
  finally { call("release", { handle: analysis.handle }); }
}

export function renderOf(files: { uri: string; text: string }[], uri: string, toUri: string, view?: string, to?: string): Rendered | { error: string } {
  const documents = files.map(file => editorDocument(file));
  const analysis = call<{ handle: number }>("analyzeDocuments", { documents });
  try {
    return call<Rendered | { error: string }>("render", { handle: analysis.handle, uri, toUri, view: view ?? null, to: to ?? null });
  } finally {
    call("release", { handle: analysis.handle });
  }
}

/** What generating gives: the source code, and every place that was left open or not generated. */
export interface Generated { language: string; text: string; notes: { start: number; end: number; message: string }[] }

/**
 * A text as source code of another programming language
 * (crates/axiom-core/src/generate.rs): `language` is one of
 * `generateLanguages()`. `beside` are the texts it imports from, each with
 * its address. An error when nothing is generated: a `@draft`, or a text the
 * checker reports an error in.
 */
export function generate(uri: string, text: string, language: string, beside: { uri: string; text: string }[] = []): Generated | { error: string } {
  const documents = [{ uri, text }, ...beside].map(file => editorDocument(file));
  const analysis = call<{ handle: number }>("analyzeDocuments", { documents });
  try {
    return call<Generated | { error: string }>("generate", { handle: analysis.handle, uri, language });
  } finally {
    call("release", { handle: analysis.handle });
  }
}

/** SVG source exported by the same renderer as the CLI. */
export function iconSvg(uri: string, text: string, name?: string): string {
  const document = editorDocument({ uri, text });
  const analysis = call<{handle: number}>("analyzeDocuments", {documents: [document]});
  try {
    return call<string>("iconSvg", {handle: analysis.handle, uri, name});
  } finally {
    call("release", {handle: analysis.handle});
  }
}

/** The languages `generate` knows. */
export function generateLanguages(): string[] {
  return call<string[]>("generateLanguages");
}

/** The kinds of declaration the picture draws as boxes. */
const OUTLINED = new Set(["project", "namespace", "component", "config", "function", "value", "set", "instance", "target", "now", "effect"]);

/**
 * The declarations of a text for the picture (picture.ts): `message` is the
 * path, `severity` the kind, `key` the state: the state of a part, or
 * `open` / `unclear` for a declaration with a route that is.
 *
 * A target and each of its parts has the state the core derives (`done`,
 * `next`, `later`), `after` the targets it waits for and `note` what its
 * split lacks. A field a target states is `reached` or a `step`, and its
 * `note` says the step: `model → core`.
 */
export interface Model {
  tokens: import("./readers.js").WireToken[];
  source: BufferSource;
  imports: { complete: boolean; specifier?: string }[];
  declarations: { path: string[]; kind: string; start: number; end: number; value?: Span[] | null }[];
  regions: { scope: string[]; start: number; end: number }[];
}

export function editorDocument(file: BufferSource, settings?: BufferSource): Model {
  const source = { ...file, group: "editor" };
  return parseDocument(source, settings) ?? call<Model>("parseSource", { source, settings });
}

export function sourceImports(uri: string, text: string): string[] {
  let path = uri;
  try { path = new URL(uri).pathname; } catch { /* Use the given file name. */ }
  if (/\.(mdx?|jsx)$/i.test(path)) return [];
  const result = read("imports", text);
  if (result) return result.imports;
  // Preserve the previous result for oversized or non-scalar input.
  return editorDocument({ uri, text }).imports
    .flatMap(entry => entry.complete && entry.specifier ? [entry.specifier] : []);
}

function outlineOf(model: Model, routes: Route[], scopes: ScopeState[], targets: Target[] = []): Finding[] {
  const states = new Map<string, string>(), notes = new Map<string, string>(), waits = new Map<string, string>();
  for (const r of routes) {
    if (r.open.length) states.set(r.owner, "open");
    else if (r.unclear && !states.has(r.owner)) states.set(r.owner, "unclear");
  }
  for (const s of scopes) states.set(s.path, s.state);
  const read = (t: Target): void => {
    states.set(t.path, t.state);
    if (t.after.length) waits.set(t.path, t.after.join(", "));
    const lacks = [
      ...t.gaps.map(g => `gap: ${g.field} = ${g.to}`),
      ...t.surplus.map(s => `surplus: ${s.part}.${s.field}`),
      ...t.twice.map(said => `twice: ${said}`),
    ];
    if (lacks.length) notes.set(t.path, lacks.join("; "));
    for (const s of t.steps) {
      states.set(`${t.path}.${s.field}`, s.reached ? "reached" : "step");
      notes.set(`${t.path}.${s.field}`, s.reached ? `= ${s.to}` : `${s.from ?? "?"} → ${s.to}`);
    }
    t.parts.forEach(read);
  };
  targets.forEach(read);
  // A block reaches to the end of its region, a function to the end of its body.
  const blocks = new Map(model.regions.map(r => [r.scope.join("."), r.end]));
  return model.declarations.filter(d => OUTLINED.has(d.kind)).map(d => {
    const path = d.path.join(".");
    const body = d.value?.length ? d.value[d.value.length - 1].end : 0;
    const end = Math.max(d.end, body, blocks.get(path) ?? 0);
    const found: Finding = { start: d.start, end, code: "outline", message: path, severity: d.kind, key: states.get(path) ?? "" };
    const note = notes.get(path), after = waits.get(path);
    if (note) found.note = note;
    if (after) found.after = after;
    return found;
  });
}

/**
 * What the first line of a file says about the text under it
 * (crates/axiom-core/src/stamp.rs). `unverified`: the text is the one the
 * stamp names, and its signature is not checked, there is no signer yet.
 */
export interface Stamp {
  state: "none" | "draft" | "changed" | "unverified" | "unreadable";
  by: string | null; at: string | null; commit: string | null; hash: string | null; sig: string | null;
  /** The SHA-256 of the text under the first line. */
  body: string;
  /** The length of the stamp line; 0 without one. */
  end: number;
}
export const stampOf = (text: string): Stamp => call<Stamp>("stamp", { text });

/**
 * The findings of one file on its own, the marks of its routes, its outline
 * and what it asks to be shown (crates/axiom-core/src/embed.rs), from one analysis.
 * `beside` are files it imports that the page holds: they are read with it,
 * so an import of one of them is not reported as missing. `held` is the
 * settings file of the folder (its `axiom.axiom`): what the file does not
 * keep of it is found too (crates/axiom-core/src/settings.rs), except
 * spelling, which needs lists of words the page does not have.
 */
export function checkAll(uri: string, text: string, beside: { uri: string; text: string }[] = [], held?: { uri: string; text: string }, directories?: readonly string[]): { findings: Finding[]; routes: Finding[]; outline: Finding[]; marked: Marked } {
  const { model, analysis } = shared(uri, text, beside, held);
  const standalone = held ? undefined : directFindings(uri, text, beside, directories);
  const files = fileLinks(model);
  const marked = call<Parameters<typeof marksOf>[0]>("marks", { handle: analysis.handle, uri, includeFiles: files === null });
  if (files) marked.files = files;
  const routed = call<{ routes: Route[]; scopes: ScopeState[] }>("routes", { handle: analysis.handle, uri });
  const own = standalone ?? fullFindings(uri, analysis.handle);
  if (held) {
    own.push(...call<Finding[]>("settingsFindings", { handle: analysis.handle, uri, settings: { ...held, group: "editor" } }));
    own.sort((a, b) => a.start - b.start || a.end - b.end);
  }
  return {
    findings: own,
    routes: routeMarks(routed.routes, routed.scopes),
    outline: outlineOf(model, routed.routes, routed.scopes, call<{ targets: Target[] }>("deltas", { handle: analysis.handle, uri }).targets),
    // What every word is, and which declaration a name points at (crates/axiom-core/src/marks.rs).
    marked: marksOf(marked),
  };
}

// Keep exactly the current analysis. A file remains a valid input
// after a tab switch, whereas the order of the analysis may change.
interface Snapshot {
  settings?: BufferSource;
  documents: Model[];
  byUri: Map<string, Model>;
  model: Model;
  analysis: { handle: number };
}
let kept: Snapshot | undefined;
function shared(uri: string, text: string, beside: BufferSource[], held?: BufferSource): Snapshot {
  const settings = held ? { ...held, group: "editor" } : undefined;
  const previous = kept?.settings?.uri === settings?.uri && kept?.settings?.text === settings?.text ? kept : undefined;
  const documents = [{ uri, text }, ...beside].map(file => {
    const old = previous?.byUri.get(file.uri);
    return old && old.source.text === file.text ? old : editorDocument(file, settings);
  });
  if (previous && previous.documents.length === documents.length && documents.every((d, i) => d === previous.documents[i])) {
    return previous;
  }
  const analysis = call<{ handle: number }>("analyzeDocuments", { documents });
  if (kept) call("release", { handle: kept.analysis.handle });
  const byUri = new Map(documents.map(d => [d.source.uri, d]));
  kept = { settings, documents, byUri, model: documents[0], analysis };
  return kept;
}

/**
 * Every value of a text drawn as its type says (crates/axiom-core/src/embed.rs,
 * `values`): what a page without a pointer to rest on a name shows, and what
 * the tests read.
 */
export function valuesOf(uri: string, text: string, beside: { uri: string; text: string }[] = []): Embed[] {
  const model = editorDocument({ uri, text });
  const others = beside.map(source => editorDocument(source));
  const analysis = call<{ handle: number }>("analyzeDocuments", { documents: [model, ...others] });
  try { return call<Embed[]>("values", { handle: analysis.handle, uri }); }
  finally { call("release", { handle: analysis.handle }); }
}

/**
 * What the name at `at` of the text stands for, drawn as its type says
 * (crates/axiom-core/src/embed.rs, `value_at`): what the editor shows while
 * the pointer rests on a name. `null` for a
 * place that is no name of a value.
 */
/** A value that a function on its type or a destination draws: the editor puts a sign at its line. */
export interface Sign { name: string; path: string; at: { start: number; end: number }; by: string }

/** The values of the text that something draws, from the analysis the check made; nothing is worked out. */
export function signsOf(uri: string, text: string, beside: { uri: string; text: string }[] = [], held?: { uri: string; text: string }): Sign[] {
  const { analysis } = shared(uri, text, beside, held);
  return call<Sign[]>("signs", { handle: analysis.handle, uri });
}

/** `valueAt` from the analysis the check made: the drawing a sign opens, worked out as the hover works it out. */
export function drawnAt(uri: string, text: string, at: number, beside: { uri: string; text: string }[] = [], held?: { uri: string; text: string }): Embed | null {
  const { analysis } = shared(uri, text, beside, held);
  return call<Embed | null>("valueAt", { handle: analysis.handle, uri, at });
}

export function valueAt(uri: string, text: string, at: number, beside: { uri: string; text: string }[] = []): Embed | null {
  // A draft is read as if it had no `@draft` line, as draftView reads it.
  text = text.replace(/^(\s*)@draft\b/, (whole, space: string) => space + " ".repeat(whole.length - space.length));
  const model = editorDocument({ uri, text });
  const others = beside.map(source => editorDocument(source));
  const analysis = call<{ handle: number }>("analyzeDocuments", { documents: [model, ...others] });
  try { return call<Embed | null>("valueAt", { handle: analysis.handle, uri, at }); }
  finally { call("release", { handle: analysis.handle }); }
}

/**
 * The routes of a text as the core gives them (crates/axiom-core/src/routes.rs),
 * for the picture: which members each function, match and value routes, and
 * the case that takes each. A draft is read as if it had no `@draft` line.
 */
type SourceText = { uri: string; text: string };
export function routesOf(uri: string, text: string, beside: SourceText[] = [], held?: SourceText): Route[] {
  const { analysis } = shared(uri, text.replace(/^(\s*)@draft\b/, whole => whole.replace("@draft", "      ")), beside, held);
  return call<{ routes: Route[] }>("routes", { handle: analysis.handle, uri }).routes;
}

/**
 * The functions of a text as workflows (crates/axiom-core/src/flow.rs), for the
 * canvas: nodes with their ports and the place of every part in the text. A
 * draft is read as if it had no `@draft` line.
 */
export function workflowsOf(uri: string, text: string, beside: SourceText[] = [], held?: SourceText): Workflows {
  const { analysis } = shared(uri, text.replace(/^(\s*)@draft\b/, whole => whole.replace("@draft", "      ")), beside, held);
  return call<Workflows>("flows", { handle: analysis.handle, uri });
}

/** The solids of a text (web/src/solid.ts): what its shapes build, as trees the page can draw. */
export function solidsOf(uri: string, text: string): Solids {
  const blank = text.replace(/^(\s*)@draft\b/, (whole, space: string) => space + " ".repeat(whole.length - space.length));
  const model = editorDocument({ uri, text: blank });
  const analysis = call<{ handle: number }>("analyzeDocuments", { documents: [model] });
  try {
    return call<Solids>("solids", { handle: analysis.handle, uri });
  } finally {
    call("release", { handle: analysis.handle });
  }
}

/**
 * The routes and the outline of a draft: the text is read as if it had no
 * `@draft` line (blanked to keep every offset), only to show its routes.
 */
export function draftView(uri: string, text: string, beside: { uri: string; text: string }[] = []): { routes: Finding[]; outline: Finding[]; marked: Marked } {
  const blank = text.replace(/^(\s*)@draft\b/, (whole, space: string) => space + " ".repeat(whole.length - space.length));
  const { routes, outline, marked } = checkAll(uri, blank, beside);
  // The line that was read as if it were not there is a decorator all the same.
  const draft = /^(\s*)@draft\b/.exec(text);
  if (draft) marked.marks.unshift({ from: draft[1].length, to: draft[0].length, kind: "decorator" });
  return { routes, outline, marked };
}

/** A described value: text, a number, the name of a state, or a block of named values. */
export type Described = string | number | { [name: string]: Described };

interface DescribedEntry { name: string; value: DescribedValue }
interface DescribedValue {
  kind: string; text?: string; name?: string; value?: unknown; entries?: DescribedEntry[];
  /** A pointer (`-> shape.gap`): the declarations it names, each by its full path. */
  status?: string; targets?: Place[];
}

/** Where a declaration stands: its file, its path in it and where it starts. */
interface Place { uri: string; path: string[]; start: number }

/**
 * A value as plain data. A pointer gives the value it names, found by `follow`;
 * one that names nothing, several things or itself gives nothing.
 */
function plain(value: DescribedValue, follow: (target: Place) => DescribedValue | undefined, depth = 0): Described | undefined {
  if (value.kind === "object") {
    const result: { [name: string]: Described } = {};
    for (const entry of value.entries ?? []) {
      const inner = plain(entry.value, follow, depth);
      if (inner !== undefined) result[entry.name] = inner;
    }
    return result;
  }
  if (value.kind === "number") return Number(value.text);
  if (value.kind === "state") return value.name;
  if (value.kind === "literal" && typeof value.value === "string") return value.value;
  if (value.kind === "reference" && value.status === "resolved" && value.targets?.length === 1 && depth < 16) {
    const target = follow(value.targets[0]);
    return target && plain(target, follow, depth + 1);
  }
  return undefined;
}

/**
 * The `config` blocks of one project in a text, as plain values. Null when the
 * text has an error or holds no such project, so a caller never acts on half a description.
 */
export function describe(uri: string, text: string, project: string): { [name: string]: Described } | null {
  const model = editorDocument({ uri, text });
  const analysis = call<{ handle: number }>("analyzeDocuments", { documents: [model] });
  try {
    const snapshot = JSON.parse(call<string>("inspectProjectConfiguration", { handle: analysis.handle })) as {
      findings: Finding[];
      projects: { name: string; configuration: DescribedEntry[] }[];
      /** The values a pointer names outside the project, such as an icon of axiom:icons. */
      definitions?: { source: Place; value: DescribedValue }[];
    };
    if (snapshot.findings.some(finding => finding.severity === "error")) return null;
    const found = snapshot.projects.find(p => p.name === project);
    if (!found) return null;
    // A pointer names a value by its path from the project (Page.look.shape.gap),
    // or a value elsewhere, which the core hands out beside the projects
    // (`-> Icons.folder` of axiom:icons).
    const follow = (target: Place): DescribedValue | undefined => {
      const { path } = target;
      if (path[0] !== project || target.uri !== uri) {
        return snapshot.definitions?.find(d => d.source.uri === target.uri && d.source.start === target.start
          && d.source.path.join(".") === path.join("."))?.value;
      }
      let value: DescribedValue | undefined = { kind: "object", entries: found.configuration };
      for (const name of path.slice(1)) value = value?.entries?.find(entry => entry.name === name)?.value;
      return value;
    };
    return plain({ kind: "object", entries: found.configuration }, follow) as { [name: string]: Described };
  } finally {
    call("release", { handle: analysis.handle });
  }
}

/** One instance of an architecture diagram (crates/axiom-core/src/hierarchy.rs). */
export interface ArchPart {
  id: string; name: string; type: string; uri: string; start: number; end: number;
  description: string | null;
  fields: { name: string; text: string; start: number; end: number }[];
  /** Where its type's `in` does not allow it: the message of `invalid-nesting`. */
  misplaced: string | null;
  /** The SVG of its icon: a field of type `Icon`. */
  icon: string | null;
  /** What draws its type gives for it; null keeps the face of the page. */
  face: Embed | null;
  parts: ArchPart[];
}
export interface ArchLink { from: string; to: string; field: string; uri: string; at: Span; outside: boolean }
/**
 * One statement of a file as an operation:
 * what it does, to which box, in the order of the text.
 */
export interface Operation {
  /** The box id for an instance; otherwise the kind and the whole name, or the kind and the place. */
  id: string;
  kind: string;
  name: string;
  detail: string;
  start: number;
  end: number;
  /** The operation whose block holds it. */
  inside: string | null;
  /** The boxes its value names. */
  reads: string[];
  /** A function with a body: the path of its workflow. */
  flow: string | null;
}
export interface Hierarchy { around: string[]; parts: ArchPart[]; links: ArchLink[]; cut: boolean; operations: Operation[] }

/**
 * The architecture diagram of a text: its
 * instances as boxes inside boxes, with the files `beside` it that the page
 * reads (its imports, and the folder that goes on with it), and the fields
 * that name other instances.
 */
export function hierarchyOf(uri: string, text: string, beside: { uri: string; text: string }[] = []): Hierarchy {
  // The open file is drawn as written, a draft too: its `@draft` line is read as if it were not there.
  const blank = text.replace(/^(\s*)@draft\b/, (whole, space: string) => space + " ".repeat(whole.length - space.length));
  const model = editorDocument({ uri, text: blank });
  const others = beside.map(source => editorDocument(source));
  const analysis = call<{ handle: number }>("analyzeDocuments", { documents: [model, ...others] });
  try {
    return call<Hierarchy>("hierarchy", { handle: analysis.handle, uri });
  } finally {
    call("release", { handle: analysis.handle });
  }
}

/** A set and the sets its instances stand in, each with the file that declares it. */
export interface Standing {
  set: { path: string[]; uri: string };
  in: { path: string[]; uri: string }[];
  /** False when a name after `in` does not resolve to one set among the files given. */
  complete: boolean;
}

/**
 * What the files given say about which set stands in which, and what each
 * declares at its top: the sets and the instances, by name. For the file list.
 */
export function standsIn(sources: { uri: string; text: string }[]): { standing: Standing[]; tops: Map<string, { sets: string[]; instances: string[] }> } {
  const models = sources.map(source => editorDocument(source));
  const tops = new Map(sources.map((source, i) => {
    const top = models[i].declarations.filter(d => d.path.length === 1);
    return [source.uri, { sets: top.filter(d => d.kind === "set").map(d => d.path[0]), instances: top.filter(d => d.kind === "instance").map(d => d.path[0]) }];
  }));
  // Names only: the findings of the files are not needed here.
  const analysis = call<{ handle: number }>("createNameResolver", { documents: models });
  try {
    return { standing: call<Standing[]>("standsIn", { handle: analysis.handle }), tops };
  } finally {
    call("release", { handle: analysis.handle });
  }
}

/** One instance at the top of a file that something draws (crates/axiom-core/src/preview.rs). */
export interface PreviewRoot { name: string; type: string; start: number; end: number }

/** The UI preview of a file: what can be drawn, which one is, and how. */
export interface Preview { roots: PreviewRoot[]; chosen: number | null; embed: Embed | null }

/**
 * The instance at the top of the file that holds `at` (else the first one
 * that can be drawn), drawn by what draws its type, as the hover draws
 * it. The files beside it are read with it, and the standard library
 * (`axiom:ui`) comes from the core.
 */
export function previewOf(uri: string, text: string, beside: { uri: string; text: string }[], at: number, state: Held[] = [], way?: string, held?: { uri: string; text: string }): Preview {
  const { analysis } = shared(uri, text, beside, held);
  return call<Preview>("preview", { handle: analysis.handle, uri, at, state, way });
}

/** One way to draw a part: what draws its type (`destination`, `function`), or a view of the editor (lib/views.axiom). */
export interface Way { name: string; by: "destination" | "function" | "editor" }

/** A part at the top of a file and every way that draws it: the tabs of the picture. */
export interface PartWays { part: PreviewRoot | null; ways: Way[] }

/** Every part at the top of the file, in the order of the text, with the ways that draw it. */
export function waysOf(uri: string, text: string, beside: { uri: string; text: string }[], held?: { uri: string; text: string }): PartWays[] {
  const { analysis } = shared(uri, text, beside, held);
  return call<PartWays[]>("ways", { handle: analysis.handle, uri });
}

/** One value of the state of a structure, as the file would write it: `count` is `3` (crates/axiom-core/src/events.rs). */
export interface Held { name: string; value: string }

/**
 * The part at `at` (`Counter.Keys.Add`) of the file pressed: every value the
 * file declares at its top as it is after `event`, worked out from `state`,
 * or what kept it from being worked out.
 */
export function pressOf(uri: string, text: string, beside: { uri: string; text: string }[], at: string, event: string, state: Held[], given?: string): { state: Held[] } | { error: string } {
  const model = editorDocument({ uri, text });
  const others = beside.map(source => editorDocument(source));
  const analysis = call<{ handle: number }>("analyzeDocuments", { documents: [model, ...others] });
  try {
    return call<{ state: Held[] } | { error: string }>("press", { handle: analysis.handle, uri, at, event, state, given });
  } finally {
    call("release", { handle: analysis.handle });
  }
}

/** Which Axiom this core is: its version, the commit it was built from, and the label every surface shows
 * (`0.6.0 · 1a2b3c4`). A core from before the `version` call answers null. */
export interface CoreVersion { version: string; commit: string; label: string }
export function coreVersion(): CoreVersion | null {
  try { return call<CoreVersion>("version"); } catch { return null; }
}


export interface ObjectRoot { name: string; at: number }
export interface Product {
  kind: "ui" | "model" | "image" | "text" | "workflow" | "architecture" | "structure" | "document";
  content: string;
  generated: boolean;
  preview?: Preview;
  geometry?: import("./solid.js").Solids;
  event_source?: string;
}

/** Object selection is independent of the caret and of the editor's theme. */
export function products(uri: string, text: string, beside: BufferSource[], held?: BufferSource) {
  const { analysis } = shared(uri, text, beside, held);
  const handle = analysis.handle;
  return {
    roots: call<ObjectRoot[]>("artifactTargets", { handle, uri }),
    build: (at: number, state: Held[]) => call<Product>("buildArtifact", { handle, uri, at, state }),
  };
}
