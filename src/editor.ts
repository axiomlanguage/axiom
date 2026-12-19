import { relativeFilePath, type Candidate, type ImportDeclaration } from "./imports";
import { analyzeDocuments, builtinNames, type Reference, type Analysis, type Declaration, type DocumentModel } from "./core";
import { editorWords, fixedRole, literalWord, offer, plainMember, stateName, valueRole } from "./editor-policy";
import { docReferences, type Span, type Token } from "./syntax";

/** Editor features use the same scopes and resolver as validation, without executing source. */
export interface Suggestion extends Span { label: string; kind: string; detail: string }
export interface Highlight extends Span { type: string; modifiers: string[] }
const keywords = new Set(editorWords(false));
const samePath = (a: string[], b: string[]) => a.length === b.length && a.every((p, i) => p === b[i]);

export function scopeAt(model: DocumentModel, offset: number): string[] {
  return model.regions.filter(r => r.start <= offset && offset <= r.end)
    .sort((a, b) => b.scope.length - a.scope.length)[0]?.scope ?? [];
}
type EditorInput = Analysis | DocumentModel[];
type Domain = { owner: Declaration; field: "annotation" | "value" };
const reader = require("./readers.js") as {
  lookup(documents: DocumentModel[], queries: (Reference & { candidates: true })[]): { candidates: Candidate[] }[] | null;
  lookup(documents: DocumentModel[], queries: Reference[]): { declarations: Declaration[] }[] | null;
  lookup(documents: DocumentModel[], queries: { uri: string; item: ImportDeclaration; exports: true }[]): { declarations: Declaration[] }[] | null;
  lookup(documents: DocumentModel[], queries: (Domain & { uri: string })[]): { values?: string[]; unsupported?: true }[] | null;
};

// A request holds one immutable snapshot. Read names in a batch, then
// read exactly the finite domains whose spelling or category is needed.
// The existing Analysis API remains usable by callers with a retained core.
function editorView(input: EditorInput) {
  const documents = Array.isArray(input) ? input : input.documents;
  let analysis = Array.isArray(input) ? undefined : input;
  const full = () => analysis ??= analyzeDocuments(documents);
  const cache = new Map<Token[], string[] | undefined>();
  function prepare(owners: Declaration[], annotations: Declaration[] = []) {
    const requests = new Map<Token[], Domain & { uri: string }>();
    function add(owner: Declaration, field: Domain["field"]) {
      const tokens = owner[field];
      if (tokens && !cache.has(tokens)) requests.set(tokens, { uri: owner.uri, owner, field });
    }
    for (const d of owners) if (d.value && !fixedRole(d.kind)) add(d, "value");
    for (const d of annotations) add(d, "annotation");
    if (!requests.size) return;
    const queries = [...requests.values()];
    const results = analysis ? null : reader.lookup(documents, queries);
    for (const [i, { owner, field }] of queries.entries()) {
      const answer = results?.[i], tokens = owner[field]!;
      if (answer && !answer.unsupported) cache.set(tokens, answer.values);
    }
  }
  function finiteValues(tokens: Token[], owner: Declaration) {
    if (!cache.has(tokens)) cache.set(tokens, full().finiteValues(tokens, owner));
    return cache.get(tokens);
  }
  return {
    documents, prepare, finiteValues,
    resolve(queries: Reference[]) {
      const answers = analysis ? null : reader.lookup(documents, queries);
      return answers ? answers.map(r => r.declarations) : queries.map(r => full().resolve(r));
    },
    candidates(ref: Reference) {
      const answers = analysis ? null : reader.lookup(documents, [{ ...ref, candidates: true }]);
      return answers ? answers[0].candidates : full().candidates(ref, ref.path);
    },
    exports(model: DocumentModel, item: ImportDeclaration) {
      const answers = analysis ? null : reader.lookup(documents, [{ uri: model.source.uri, item, exports: true }]);
      if (answers) return answers[0].declarations;
      const target = full().importTarget(model, { ...item, complete: true });
      return target ? full().exportsOf(target) : [];
    },
  };
}

function kindOf(declaration: Declaration, analysis: ReturnType<typeof editorView>): string {
  return fixedRole(declaration.kind) || valueRole({
    finite: !!declaration.value && analysis.finiteValues(declaration.value, declaration) !== undefined,
    local: declaration.scope.some(p => p.startsWith("@")),
  });
}

export function complete(input: EditorInput, model: DocumentModel, offset: number): Suggestion[] {
  if (model.draft || offset < 0 || offset > model.source.text.length) return [];
  const analysis = editorView(input);
  const text = model.source.text, before = text.slice(0, offset);
  if (model.comments.some(c => c.start <= offset && (offset < c.end || offset === c.end && text.startsWith("//", c.start)))) return [];
  const importing = model.imports.find(i => i.start <= offset && offset <= i.end);
  if (importing) {
    const path = importing.specifierSpan;
    if (path && path.start <= offset && offset <= path.end) {
      return analysis.documents.filter(d => d.source.group === model.source.group && d.source.uri !== model.source.uri)
        .flatMap(d => {
          const relative = relativeFilePath(model.source.uri, d.source.uri);
          const label = importing.pathPrefix
            ? (relative?.startsWith(importing.pathPrefix) ? relative.slice(importing.pathPrefix.length) : undefined)
            : relative;
          return label ? [{ ...path, label, kind: "file", detail: "Import file" }] : [];
        });
    }
    const list = importing.listSpan;
    if (list && list.start <= offset && offset <= list.end) {
      const fragment = /[\p{L}_][\p{L}\p{N}_]*$/u.exec(before)?.[0] ?? "";
      const start = offset - fragment.length;
      if (/\bas\s+$/.test(text.slice(list.start, start))) return [];
      if (importing.scope.length) return [];
      // A complete file path can supply names before the binding list is finished.
      const exported = analysis.exports(model, importing);
      analysis.prepare(exported);
      const span = { start, end: offset + (/^[\p{L}\p{N}_]*/u.exec(text.slice(offset))?.[0].length ?? 0) };
      const used = new Set(importing.bindings.filter(b => b.localSpan.end < start || b.importedSpan.start > span.end).map(b => b.imported));
      return exported.filter(d => !used.has(d.name))
        .map(d => ({ ...span, label: d.name, kind: kindOf(d, analysis), detail: "Import from " + importing.specifier }));
    }
    return [];
  }
  const raw = /[\p{L}_][\p{L}\p{N}_.]*$/u.exec(before)?.[0] ?? "";
  if (raw.includes("..")) return [];
  const path = raw.split("."), fragment = path.pop()!, parent = path;
  const fullStart = offset - raw.length;
  const span = { start: offset - fragment.length, end: offset + (/^[\p{L}\p{N}_]*/u.exec(text.slice(offset))?.[0].length ?? 0) };
  const scope = scopeAt(model, offset);
  const stringIndex = model.tokens.findIndex(t => t.kind === "string" && t.contentStart! <= offset && offset <= t.contentEnd!);
  let context: "reference" | "doc" | "uses" | "effect" | "type" | "value" | "general" = "general";
  if (stringIndex >= 0) {
    const token = model.tokens[stringIndex];
    if (model.tokens[stringIndex - 1]?.text !== "doc" || text[fullStart - 1] !== "$") return [];
    // A synthetic name lets the existing doc scanner classify even bare '$' and '$Api.'.
    // Escapes, code examples, HTML attributes and Markdown destinations remain literal.
    const probe = text.slice(token.contentStart, fullStart) + "CompletionTarget" + text.slice(span.end, token.contentEnd);
    if (!docReferences(probe, token.contentStart!).some(r => r.start === fullStart)) return [];
    context = "reference";
  } else {
    const lineStart = before.lastIndexOf("\n") + 1;
    const statement = text.slice(lineStart, fullStart);
    if (/\bdoc\s+[^;{}]*$/.test(statement)) context = "doc";
    else if (/\buses\s+[^;{}]*$/.test(statement)) context = "uses";
    else if (/!\s*(?:\{[^}]*|)$/.test(statement)) context = "effect";
    else if (/:\s*[^=!]*$/.test(statement)) context = "type";
    else if (/=\s*$/.test(statement)) context = "value";
    if (context === "general" && /\b(?:project|component|module|namespace|service|type|effect|const|value)\s+$/.test(statement)) return [];
    if (context === "value" && !parent.length) {
      const owner = model.declarations.filter(d => d.start >= lineStart && d.start < fullStart && samePath(d.scope, scope)).at(-1);
      if (owner?.annotation) analysis.prepare([], [owner]);
      const values = owner?.annotation ? analysis.finiteValues(owner.annotation, owner) : undefined;
      if (values) return values.map(label => ({ ...span, label, kind: "enumMember", detail: `Allowed value for ${owner!.name}` }));
    }
  }
  const items: Suggestion[] = [];
  const candidates = analysis.candidates({
    path: parent, uri: model.source.uri, group: model.source.group ?? "", scope, start: 0, end: 0,
    role: ["doc", "reference"].includes(context) ? "doc" : undefined
  });
  analysis.prepare(candidates.map(c => c.definitions[0]));
  for (const { name, definitions } of candidates) {
    const declaration = definitions[0], kind = kindOf(declaration, analysis);
    const self = declaration.uri === model.source.uri && samePath(declaration.path, scope);
    if (!offer({ context, kind: declaration.kind, role: kind, self })) continue;
    const detail = definitions.length > 1 ? `Ambiguous: ${definitions.length} definitions`
      : `${declaration.kind} ${declaration.path.filter(p => !p.startsWith("@")).join(".")} — ${declaration.uri.split("/").at(-1)}`;
    items.push({ ...span, label: name, kind, detail });
  }
  if (!parent.length && ["general", "type"].includes(context)) {
    for (const label of builtinNames) if (/^[\x00-\x7f]+$/.test(label) && !items.some(i => i.label === label)) items.push({ ...span, label, kind: "type", detail: "Built-in domain" });
  }
  if (!parent.length && context === "general") {
    for (const label of keywords) if (!items.some(i => i.label === label)) items.push({ ...span, label, kind: "keyword", detail: "Axiom keyword" });
  }
  return items.sort((a, b) => a.label.localeCompare(b.label));
}

// Token offsets increase. Maintain just the regions open at the cursor.
// For nested or overlapping regions, the earliest deepest region wins,
// exactly as in scopeAt. Documentation and imports can arrive out of order.
function tokenScopes(model: DocumentModel) {
  const regions = model.regions.map((region, index) => ({ region, index }))
    .sort((a, b) => a.region.start - b.region.start);
  let next = 0, previous = -1;
  const active: typeof regions = [];
  const byOffset = new Map<number, string[]>();
  return (offset: number) => {
    const held = byOffset.get(offset);
    if (held) return held;
    if (offset < previous) return scopeAt(model, offset);
    previous = offset;
    while (next < regions.length && regions[next].region.start <= offset) active.push(regions[next++]);
    let best: typeof regions[number] | undefined;
    for (let i = active.length - 1; i >= 0; i--) {
      const item = active[i];
      if (item.region.end < offset) { active.splice(i, 1); continue; }
      if (!best || item.region.scope.length > best.region.scope.length ||
          item.region.scope.length === best.region.scope.length && item.index < best.index) best = item;
    }
    const scope = best?.region.scope ?? [];
    byOffset.set(offset, scope);
    return scope;
  };
}

/** Token categories, not colors: the active VS Code theme remains authoritative. */
export function highlights(input: EditorInput, model: DocumentModel): Highlight[] {
  if (model.draft) return [];
  const result = new Map<number, Highlight>();
  const put = (span: Span, type: string, modifiers: string[] = []) => {
    if (span.end > span.start) result.set(span.start, { start: span.start, end: span.end, type, modifiers });
  };
  const analysis = editorView(input);
  const scope = tokenScopes(model);
  const refAt = (span: Span, path: string[], role?: "doc"): Reference => ({
    ...span, path: [...path], scope: scope(span.start), group: model.source.group ?? "", uri: model.source.uri, role
  });
  const queries: Reference[] = [], positions = new Map<string, number>();
  const annotations: Declaration[] = [];
  const actions: (() => void)[] = [];
  let answers: Declaration[][];
  function resolve(ref: Reference, apply: (targets: Declaration[]) => void) {
    const key = JSON.stringify([ref.role, ref.scope, ref.path]);
    if (!positions.has(key)) positions.set(key, queries.push(ref) - 1);
    const i = positions.get(key)!;
    actions.push(() => apply(answers[i]));
  }
  const classify = (span: Span, path: string[], modifiers: string[] = [], role?: "doc") => {
    const ref = refAt(span, path, role);
    resolve(ref, targets => {
      if (targets.length === 1) put(span, kindOf(targets[0], analysis), modifiers);
      else if (ref.path.length === 1 && builtinNames.has(ref.path[0])) put(span, "type", ["defaultLibrary", ...modifiers]);
    });
  };
  const tokens = model.tokens;
  const indices = new Map(tokens.map((token, i) => [token.start, i]));
  // `target` and `now` are words only in front of the type of a target or of the state that is.
  const roles = new Set<number>();
  for (const d of model.declarations) {
    if (d.kind !== "target" && d.kind !== "now" || !d.annotation?.length) continue;
    const at = indices.get(d.annotation[0].start) ?? -1;
    if (at > 0 && tokens[at - 1].text === d.kind) roles.add(tokens[at - 1].start);
  }
  for (let i = 0; i < tokens.length; i++) {
    const token = tokens[i];
    if (token.kind !== "id") continue;
    if (keywords.has(token.text) || roles.has(token.start)) { put(token, "keyword"); continue; }
    if (literalWord(token.text)) continue;
    const path = [token.text]; classify(token, path);
    while (tokens[i + 1]?.text === "." && tokens[i + 2]?.kind === "id") {
      i += 2; path.push(tokens[i].text); classify(tokens[i], path);
    }
  }
  // Plain finite-set members are states, not variables or effects.
  const states = (tokens: Token[]) => {
    for (let i = 0; i < tokens.length; i++) {
      if (tokens[i].text !== "{") continue;
      let end = i + 1;
      while (end < tokens.length && tokens[end].text !== "}") end++;
      if (end === tokens.length) break;
      const inside = tokens.slice(i + 1, end);
      if (inside.every(plainMember)) {
        for (const t of inside) if (stateName(t)) put(t, "enumMember");
      }
      i = end;
    }
  };
  for (const declaration of model.declarations) {
    if (declaration.value) actions.push(() => states(declaration.value!));
    if (declaration.annotation) {
      const bang = declaration.annotation.findIndex(t => t.text === "!");
      actions.push(() => states(bang < 0 ? declaration.annotation! : declaration.annotation!.slice(0, bang)));
      if (declaration.value?.length === 1 && declaration.value[0].kind === "id") {
        const member = declaration.value[0], annotation = declaration.annotation;
        annotations.push(declaration);
        resolve({ ...declaration, path: [member.text] }, targets => {
          if (!targets.length && analysis.finiteValues(annotation, declaration)?.includes(member.text)) put(member, "enumMember");
        });
      }
    }
    // An anonymous config block uses the keyword as its name.
    if (!(declaration.kind === "config" && declaration.name === "config")) {
      actions.push(() => put(declaration, kindOf(declaration, analysis), ["declaration", ...(declaration.kind === "const" ? ["readonly"] : [])]));
    }
  }
  for (const reference of model.references) {
    if (reference.role !== "doc") continue;
    let start = reference.start;
    for (let i = 0; i < reference.path.length; i++) {
      const end = start + reference.path[i].length;
      classify({ start, end }, reference.path.slice(0, i + 1), ["documentation"], "doc");
      start = end + 1;
    }
  }
  for (const item of model.imports) for (const binding of item.bindings) {
    resolve(refAt(binding.localSpan, [binding.local]), targets => {
      if (targets.length !== 1) return;
      const type = kindOf(targets[0], analysis);
      put(binding.localSpan, type, ["declaration"]);
      if (binding.imported) put(binding.importedSpan, type);
    });
  }
  // Preserve the original overwrite order: states, declarations,
  // documentation and bindings can supersede a token's initial role.
  answers = analysis.resolve(queries);
  analysis.prepare([...model.declarations, ...answers.flat()], annotations);
  for (const action of actions) action();
  return [...result.values()].sort((a, b) => a.start - b.start);
}
