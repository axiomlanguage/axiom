/**
 * What every word of a text is, as the core says it (crates/axiom-core/src/marks.rs),
 * and what the editor makes of it without touching the page: the colours, the
 * chain of names a value comes from, and what is said about a name one points at.
 *
 * Until 2026-12-08 the colours were a guess (a small learned model on WebGPU
 * that knew nothing about Axiom). Now a word is a type because the declaration
 * it resolves to is one, and a name that points at a declaration says which.
 * The core also colours the texts written in HTML, SVG, CSS, regex, JSON and
 * LaTeX (crates/axiom-core/src/colours.rs). A text in another language, and a
 * file that is no Axiom (a Markdown document it imports), is coloured by that
 * guess as a fallback (`guessed`): gpu-lexer (MIT, Vercel Labs), where the
 * browser has WebGPU; elsewhere such a text keeps the colour of a text.
 */

export type MarkKind =
  | "comment" | "string" | "number" | "keyword" | "operator" | "decorator"
  | "namespace" | "set" | "function" | "constant" | "variable" | "field";

/** A coloured range of UTF-16 offsets, `from` inclusive, `to` exclusive. */
export interface Mark {
  from: number;
  to: number;
  kind: MarkKind;
  /** The declaration this name is, or points at: a place in the names. */
  name?: number;
  /** The name stands where it is declared; otherwise it points there. */
  declared?: boolean;
}

/** A declaration a name of the text is or points at. */
export interface Name {
  path: string;
  /** What the declaration is, as the parser says it. */
  kind: string;
  /** Where its name stands, and where its text ends. */
  start: number;
  end: number;
  to: number;
  /** The file it is in, when that is another one. */
  uri?: string;
  /** Where the words of its `doc` stand. */
  doc?: [number, number];
}

/** A part of the text in a language the core does not colour: `from`, `to` are the words between its quotes. */
export interface Foreign { from: number; to: number; language?: string }

/**
 * The path an import names: `start`, `end` are its words between the quotes,
 * `from`, `to` the whole import (the names it brings in stand inside), `uri`
 * the file it reads.
 */
export interface FileLink { start: number; end: number; from: number; to: number; uri: string }

export interface Marked { marks: Mark[]; names: Name[]; languages: Foreign[]; files: FileLink[] }

/** The marks as the core gives them (`start`, `end`), in the form the page draws. */
export function marksOf(found: { marks: { start: number; end: number; kind: string; name?: number; declared?: boolean }[]; names: Name[]; languages?: { start: number; end: number; language?: string }[]; files?: FileLink[] }): Marked {
  return {
    marks: found.marks.map(m => ({ from: m.start, to: m.end, kind: m.kind as MarkKind, name: m.name, declared: m.declared })),
    names: found.names,
    languages: (found.languages ?? []).map(f => ({ from: f.start, to: f.end, language: f.language })),
    files: found.files ?? [],
  };
}

/**
 * Where Cmd (Ctrl) and a click take a person: one step back along the way a
 * value comes to where it is written. `uri` is the file, when it is another
 * one than the text; `start`, `end` the place, none for the top of the file.
 * `to` says what the step reaches, for the card: the declaration, the import
 * that brings the name in, or the file an import reads.
 */
export interface Step { uri?: string; start?: number; end?: number; to: "declaration" | "import" | "file" }

const inside = (files: FileLink[], at: number) => files.find(file => file.from <= at && at < file.to);

/**
 * The step from the name whose mark starts at `from`: a name of this text goes
 * to its declaration; a name an import brings in goes first to that import, in
 * this text, and from the name in the import on to its declaration in the
 * other file. A file of the import is followed only when it was read.
 */
export function stepFrom(found: Pick<Marked, "marks" | "names" | "files">, from: number): Step | null {
  const mark = found.marks.find(m => m.from === from);
  const name = mark?.name === undefined ? undefined : found.names[mark.name];
  if (!mark || !name) return null;
  if (name.uri === undefined) return { start: name.start, end: name.end, to: "declaration" };
  if (!inside(found.files, from)) {
    const bound = found.marks.find(m => m.name === mark.name && m !== mark && inside(found.files, m.from));
    if (bound) return { start: bound.from, end: bound.to, to: "import" };
  }
  return { uri: name.uri, start: name.start, end: name.end, to: "declaration" };
}

/** The import whose path is written at `at`, between or on its quotes. */
export function fileAt(files: FileLink[], at: number): FileLink | undefined {
  return files.find(file => file.start - 1 <= at && at <= file.end);
}

interface Span { type: string; start: number; end: number; confidence?: number }

/** Below this confidence a span is left uncoloured (the model ranks, it does not know). */
const MIN_CONFIDENCE = 6 / 16;
/** The guess is asked for a text this long at most; a longer one keeps the colour of a text. */
const MAX_GUESS = 200_000;

let lexer: Promise<((code: string) => Promise<Span[]>) | null> | undefined;

/** gpu-lexer, loaded once and only where it can run: WebGPU in a secure context. */
function load(): Promise<((code: string) => Promise<Span[]>) | null> {
  lexer ??= (async () => {
    if (!globalThis.isSecureContext || !("gpu" in navigator)) return null;
    try {
      // A variable keeps TypeScript from resolving the vendored file at build time.
      const file = "./gpu-lexer.js";
      const module = (await import(file)) as { parse: (code: string) => Promise<Span[]> };
      return module.parse;
    } catch (error) {
      console.warn("guessed colours unavailable:", error);
      return null;
    }
  })();
  return lexer;
}

/** The guesses already made, by text; the oldest go first. */
const guesses = new Map<string, Mark[] | null>();
const asking = new Map<string, Promise<Mark[] | null>>();

/**
 * The guessed colours of `text` (offsets into it), when they are known; null
 * when they cannot be had, undefined while they are asked for. `ready` is called
 * once they arrive.
 */
export function guessed(text: string, ready: () => void): Mark[] | null | undefined {
  if (guesses.has(text)) return guesses.get(text);
  if (text.length > MAX_GUESS) return null;
  if (!asking.has(text)) {
    asking.set(text, (async () => {
      const parse = await load();
      let marks: Mark[] | null = null;
      if (parse) {
        try {
          marks = [];
          for (const span of await parse(text)) {
            if (span.type === "plain" || span.end <= span.start) continue;
            if (span.confidence !== undefined && span.confidence < MIN_CONFIDENCE) continue;
            marks.push({ from: span.start, to: span.end, kind: (span.type === "type" ? "set" : span.type) as MarkKind });
          }
        } catch (error) {
          console.warn("guessing colours failed:", error);
          lexer = Promise.resolve(null);
          marks = null;
        }
      }
      guesses.set(text, marks);
      if (guesses.size > 256) guesses.delete(guesses.keys().next().value!);
      asking.delete(text);
      return marks;
    })());
  }
  void asking.get(text)!.then(marks => { if (marks) ready(); });
  return undefined;
}

/**
 * The marks with the guessed colours laid over the parts in another language:
 * there a mark of a text gives way to the guess, a mark the core says more
 * about (`$value`, a name) stays, and the guess fills only what is left.
 */
export function overlaid(marks: Mark[], text: string, languages: Foreign[], ready: () => void): Mark[] {
  if (!languages.length) return marks;
  let out = marks;
  for (const part of languages) {
    if (part.to > text.length) continue;
    const guess = guessed(text.slice(part.from, part.to), ready);
    if (!guess) continue;
    // Inside the part a text gives way; what of it stands outside (its quotes) stays.
    const kept: Mark[] = [];
    for (const m of out) {
      if (m.kind !== "string" || m.to <= part.from || m.from >= part.to) { kept.push(m); continue; }
      if (m.from < part.from) kept.push({ ...m, to: part.from });
      if (m.to > part.to) kept.push({ ...m, from: part.to });
    }
    const held = kept.filter(m => m.to > part.from && m.from < part.to).sort((a, b) => a.from - b.from);
    const added: Mark[] = [];
    for (const g of guess) {
      let from = g.from + part.from;
      const to = g.to + part.from;
      for (const h of held) {
        if (h.to <= from || h.from >= to) continue;
        if (h.from > from) added.push({ from, to: h.from, kind: g.kind });
        from = Math.max(from, h.to);
      }
      if (from < to) added.push({ from, to, kind: g.kind });
    }
    out = [...kept, ...added].sort((a, b) => a.from - b.from);
  }
  return out;
}

/**
 * Carries marks made for `before` over to `after` until new ones arrive: marks
 * before the changed range stay, marks after it move by the length difference,
 * marks inside it are dropped.
 */
export function shift(marks: Mark[], before: string, after: string): Mark[] {
  if (before === after) return marks;
  let start = 0;
  const limit = Math.min(before.length, after.length);
  while (start < limit && before.charCodeAt(start) === after.charCodeAt(start)) start++;
  let endBefore = before.length, endAfter = after.length;
  while (endBefore > start && endAfter > start && before.charCodeAt(endBefore - 1) === after.charCodeAt(endAfter - 1)) {
    endBefore--;
    endAfter--;
  }
  const delta = endAfter - endBefore;
  const kept: Mark[] = [];
  for (const mark of marks) {
    if (mark.to <= start) kept.push(mark);
    else if (mark.from >= endBefore) kept.push({ ...mark, from: mark.from + delta, to: mark.to + delta });
  }
  return kept;
}

/**
 * Findings made for `before` carried over to `after`, as `shift` carries
 * marks, while a check waits for typing to rest (web/src/app.ts, `typed`):
 * before the change they stay, after it they move by its length, inside it
 * they stand at its start.
 */
export function shiftSpans<T extends { start: number; end: number }>(spans: T[], before: string, after: string): T[] {
  if (before === after) return spans;
  let start = 0;
  const limit = Math.min(before.length, after.length);
  while (start < limit && before.charCodeAt(start) === after.charCodeAt(start)) start++;
  let endBefore = before.length, endAfter = after.length;
  while (endBefore > start && endAfter > start && before.charCodeAt(endBefore - 1) === after.charCodeAt(endAfter - 1)) { endBefore--; endAfter--; }
  const delta = endAfter - endBefore;
  const at = (offset: number) => (offset <= start ? offset : offset >= endBefore ? offset + delta : start);
  return spans.map(span => ({ ...span, start: at(span.start), end: Math.max(at(span.start), at(span.end)) }));
}

/** The classes a mark is drawn with: its colour, and whether it is a name that points somewhere or the place a name is declared. */
export function classOf(mark: Mark): string {
  return `c-${mark.kind}${mark.name === undefined ? "" : mark.declared ? " def" : " ref"}`;
}

/** One cable: the name written at `from` points at the declaration `name`; `depth` counts the steps from the name a person points at. */
export interface Link { from: number; name: number; depth: number }

/** A part that only holds others is not made of them: its chain would be the whole file. */
const HOLDS = new Set(["project", "component", "module", "namespace", "service", "config", "document"]);

/** How many cables one chain has at most, and how many steps it follows. */
export const LINKS = 24, STEPS = 6;

/**
 * Where a name comes from: every name written inside the text of its
 * declaration, and inside theirs in turn. `start` is the declaration a person
 * points at; a name that points at it from somewhere else is the first cable,
 * drawn by the page. Names of other files are not followed, and neither is the
 * set a value has to be in.
 */
export function chain(found: Pick<Marked, "marks" | "names">, start: number): Link[] {
  const links: Link[] = [], seen = new Set([start]);
  let now = [start];
  for (let depth = 1; depth <= STEPS && now.length && links.length < LINKS; depth++) {
    const next: number[] = [];
    for (const at of now) {
      const whole = found.names[at];
      if (!whole || whole.uri !== undefined || HOLDS.has(whole.kind)) continue;
      // A value comes from values: the set it has to be in is not where it comes from. A set is made of sets.
      const set = found.marks.some(mark => mark.name === at && mark.declared && mark.kind === "set");
      for (const mark of found.marks) {
        if (mark.from < whole.end) continue;
        if (mark.to > whole.to) break;
        if (mark.name === undefined || mark.declared || mark.name === at || found.names[mark.name]?.uri !== undefined) continue;
        if (mark.kind === "set" && !set) continue;
        if (links.length >= LINKS) break;
        links.push({ from: mark.from, name: mark.name, depth });
        if (!seen.has(mark.name)) { seen.add(mark.name); next.push(mark.name); }
      }
    }
    now = next;
  }
  return links;
}

/** The word a person reads for a kind of declaration. */
const SAID: Record<string, string> = {
  function: "function", set: "set", effect: "effect", instance: "instance", parameter: "name of a body", value: "value",
  target: "target", now: "state that is", document: "document", const: "constant",
};

/** What is said about a name: what it is, where it stands, the line it is declared on and its `doc`. */
export interface Card { kind: string; path: string; where: string; line: string; doc: string }

const cut = (text: string, most: number) => (text.length > most ? `${text.slice(0, most - 1).trimEnd()}…` : text);

export function cardOf(name: Name, text: string): Card {
  const kind = SAID[name.kind] ?? name.kind;
  if (name.uri !== undefined) {
    return { kind, path: name.path, where: decodeURIComponent(name.uri.slice(name.uri.lastIndexOf("/") + 1)), line: "", doc: "" };
  }
  const from = text.lastIndexOf("\n", name.start - 1) + 1, end = text.indexOf("\n", name.start);
  const line = text.slice(from, end < 0 ? text.length : end).trim().replace(/\s*\{$/, "");
  const number = text.slice(0, name.start).split("\n").length;
  const doc = name.doc ? text.slice(name.doc[0], name.doc[1]).replace(/\s+/g, " ").trim() : "";
  return { kind, path: name.path, where: `line ${number}`, line: cut(line, 160), doc: cut(doc, 240) };
}
