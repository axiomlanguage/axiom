import type { Declaration, DocumentModel, Reference } from "./core.js";
import type { Finding, Span, Token } from "./syntax.js";

export interface ImportBinding {
  kind: "named" | "namespace" | "document";
  imported?: string;
  local: string;
  importedSpan: Span;
  localSpan: Span;
}
export interface ImportDeclaration extends Span {
  bindings: ImportBinding[];
  scope: string[];
  specifier?: string;
  specifierSpan?: Span;
  pathPrefix?: string;
  listSpan?: Span;
  complete: boolean;
}
export interface Candidate { name: string; definitions: Declaration[] }

import { callCore } from "./rustBridge";
import { AnalysisOwner } from "./analysisOwner";
export function parseImport(tokens: Token[], start: number, end: number, scope: string[]): ImportDeclaration {
  return callCore("parseImport", { tokens, start, end, scope });
}
type Query = Reference | { uri: string; item: ImportDeclaration };
interface Result { declarations: Declaration[]; target?: DocumentModel; draft: boolean }
const names = require("./readers.js") as {
  scoped(model: DocumentModel): boolean | null;
  address(model: DocumentModel, item: ImportDeclaration): string | undefined | null;
  lookup(documents: DocumentModel[], queries: Query[]): Result[] | null;
};

export function isFileScoped(model: DocumentModel): boolean {
  return names.scoped(model) ?? callCore("isFileScoped", { model });
}
export function importUri(model: DocumentModel, item: ImportDeclaration): string | undefined {
  const address = names.address(model, item);
  if (address !== null) return address;
  return callCore<string | null>("importUri", { model, item }) ?? undefined;
}

// Preserve VS Code's cursor boundaries for a path, either half of an
// alias, and the dollar sign before a documentation reference.
function definitionQuery(model: DocumentModel, offset: number): Query | undefined {
  const uri = model.source.uri;
  const contains = (s: Span) => s.start <= offset && offset <= s.end;
  const item = model.imports.find(contains);
  if (item?.specifierSpan && contains(item.specifierSpan)) return { uri, item };
  const binding = item?.bindings.find(b => contains(b.importedSpan) || contains(b.localSpan));
  if (binding) return { ...binding.localSpan, uri, group: model.source.group ?? "", scope: [], path: [binding.local] };
  return model.references.find(r => r.start - 1 <= offset && offset <= r.end);
}

export function definitionTargets(documents: DocumentModel[], model: DocumentModel, offset: number): (Span & { uri: string })[] {
  const query = definitionQuery(model, offset);
  if (!query) return [];
  const answer = names.lookup(documents, [query])?.[0];
  if ("item" in query) {
    const target = answer ? answer.target : createNameResolver(documents).importTarget(model, query.item);
    return target ? [{ uri: target.source.uri, start: 0, end: 0 }] : [];
  }
  return answer ? answer.declarations : createNameResolver(documents).resolve(query);
}
export function relativeFilePath(from: string, to: string): string | undefined {
  // URL parsing and percent decoding belong to the editor host. Compare
  // encoded components before decoding so an escaped slash stays local.
  if (/[\uD800-\uDFFF]/u.test(from) || /[\uD800-\uDFFF]/u.test(to)) return undefined;
  try {
    const a = new URL(from), b = new URL(to);
    if (a.protocol === "untitled:" || a.protocol !== b.protocol || a.host !== b.host) return undefined;
    const left = a.pathname.split("/"), right = b.pathname.split("/");
    left.pop();
    let same = 0;
    while (same < left.length && left[same] === right[same]) same++;
    const relative = [...left.slice(same).map(() => ".."), ...right.slice(same).map(decodeURIComponent)].join("/");
    return relative.startsWith("../") ? relative : "./" + relative;
  } catch { return undefined; }
}
export function createNameResolver(documents: DocumentModel[]) {
  const snapshot = callCore<{ handle: number; documents: DocumentModel[] }>("createNameResolver", { documents });
  const owner = new AnalysisOwner(snapshot.handle, snapshot.documents, "createNameResolver");
  const modelByUri = new Map(documents.map(model => [model.source.uri, model]));
  return {
    resolve: (reference: Reference): Declaration[] => owner.call("resolve", { reference }),
    candidates: (reference: Omit<Reference, "path">, parent: string[]): Candidate[] => owner.call("candidates", { reference: { ...reference, path: [] }, parent }),
    importTarget: (model: DocumentModel, item: ImportDeclaration): DocumentModel | undefined => {
      const target = owner.call<DocumentModel | null>("importTarget", { model, item });
      return target ? modelByUri.get(target.source.uri) ?? target : undefined;
    },
    exportsOf: (model: DocumentModel): Declaration[] => owner.call("exportsOf", { model }),
    importFindings: (model: DocumentModel): Finding[] => owner.call("importFindings", { model }),
    unvalidatedReference: (reference: Reference): boolean => owner.call("unvalidatedReference", { reference }),
    declarationGroups: owner.call<Declaration[][]>("declarationGroups")
  };
}
