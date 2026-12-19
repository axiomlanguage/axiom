/** Axiom reads plain editor buffers. The full core owns retained analyses. */
import { callCore } from "./rustBridge";
import { AnalysisOwner, retainAnalysis } from "./analysisOwner";
import type { ImportDeclaration, Candidate } from "./imports";
import type { Finding, Span, Token } from "./syntax";

export interface Source { uri: string; text: string; group?: string }
export interface Declaration extends Span {
  name: string; path: string[]; scope: string[]; kind: string; uri: string; group: string;
  annotation?: Token[]; value?: Token[];
}
export interface Reference extends Span { path: string[]; scope: string[]; uri: string; group: string; role?: "doc" }
export interface ScopeRegion extends Span { scope: string[] }
export interface DocumentModel {
  source: Source; declarations: Declaration[]; references: Reference[]; findings: Finding[];
  tokens: Token[]; comments: Span[]; regions: ScopeRegion[]; imports: ImportDeclaration[];
  document?: { format: "markdown" | "mdx" | "jsx" };
  draft?: true;
}
export interface Analysis {
  documents: DocumentModel[];
  findings: Map<string, Finding[]>;
  resolve(reference: Reference): Declaration[];
  finiteValues(tokens: Token[], owner: Declaration): string[] | undefined;
  candidates(reference: Omit<Reference, "path">, parent: string[]): Candidate[];
  importTarget(model: DocumentModel, item: ImportDeclaration): DocumentModel | undefined;
  exportsOf(model: DocumentModel): Declaration[];
}
const { parseDocument, builtins } = require("./readers.js") as {
  parseDocument(source: Source, settings?: Source, mode?: "plain" | "markdown" | "mdx"): DocumentModel | null;
  builtins(): string[];
};
export const builtinNames = new Set(builtins());
export function documentModule(source: Source, format: "markdown" | "mdx"): DocumentModel {
  return parseDocument(source, undefined, format) ?? callCore("documentModule", { source, format });
}
/** `settings`: the settings file of the folder, whose notation the file is read in (docs/sketch/60-notation.axiom). */
export function parseSource(source: Source, settings?: Source): DocumentModel {
  return parseDocument(source, settings) ?? callCore("parseSource", { source, settings });
}
export function parseSourceStrict(source: Source): DocumentModel { return callCore("parseSourceStrict", { source }); }
export function parse(source: Source): DocumentModel { return parseDocument(source, undefined, "plain") ?? callCore("parse", { source }); }
export function analyzeDocuments(documents: DocumentModel[]): Analysis {
  const snapshot = callCore<{ handle: number; documents: DocumentModel[]; findings: [string, Finding[]][] }>("analyzeDocuments", { documents });
  const lease = new AnalysisOwner(snapshot.handle, snapshot.documents);
  // Reuse model objects: navigation and projections may retain their identity.
  const modelByUri = new Map(documents.map(d => [d.source.uri, d]));
  const analysis: Analysis = {
    documents, findings: new Map(snapshot.findings),
    resolve: reference => lease.call("resolve", { reference }),
    candidates: (reference, parent) => lease.call("candidates", { reference: { ...reference, path: [] }, parent }),
    finiteValues: (tokens, owner) => lease.call<string[] | null>("finiteValues", { tokens, owner }) ?? undefined,
    importTarget: (model, item) => {
      const target = lease.call<DocumentModel | null>("importTarget", { model, item });
      return target ? modelByUri.get(target.source.uri) ?? target : undefined;
    },
    exportsOf: model => lease.call("exportsOf", { model })
  };
  retainAnalysis(analysis, lease);
  return analysis;
}
/** The settings files a folder may have, as src/settings.ts looks for them. */
const SETTINGS_NAMES = ["axiom.axiom", "axiom.ax"];
export function analyze(sources: Source[]): Analysis {
  // Each folder's settings file, so its files are read in its notation.
  const byUri = new Map(sources.map(s => [s.uri, s]));
  const held = (group?: string): Source | undefined => {
    if (!group) return undefined;
    const root = group.replace(/\/+$/, "");
    for (const name of SETTINGS_NAMES) {
      const found = byUri.get(`${root}/${name}`);
      if (found && found.group === group) return found;
    }
    return undefined;
  };
  return analyzeDocuments(sources.map(source => parseSource(source, held(source.group))));
}
