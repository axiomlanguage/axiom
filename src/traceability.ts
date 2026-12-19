import { analyzeDocuments, type Analysis, type Declaration, type DocumentModel, type Reference } from "./core";
import { anchorDecision, anchorFileAllowed } from "./implementation-policy";
import type { Span } from "./syntax";

export interface ImplementationSource {
  uri: string;
  text: string;
  group: string;
}

export interface ImplementationAnchor extends Span {
  targetSpan?: Span;
  target?: string;
  specifier?: string;
  path?: string[];
}

export interface ImplementationLink {
  source: ImplementationSource;
  anchor: ImplementationAnchor;
  target: Declaration;
}

export interface ImplementationFinding extends Span {
  code: string;
  message: string;
  severity: "warning";
}

export interface TraceabilityAnalysis {
  links: ImplementationLink[];
  findings: Map<string, ImplementationFinding[]>;
}

import { callCore } from "./rustBridge";
import { analysisHandle } from "./analysisOwner";
const reader = require("./readers.js") as {
  read(action: "anchors", text: string): { anchors: ImplementationAnchor[] } | null;
  addressKey(uri: string): string;
  lookup(documents: DocumentModel[], queries: Reference[]): { declarations: Declaration[] }[] | null;
};

// An edit replaces the source object. Also check its text for callers
// that reuse an object. Never keep resolutions across spec edits.
const parsed = new WeakMap<ImplementationSource, { text: string; anchors: ImplementationAnchor[] | null }>();
function readAnchors(source: ImplementationSource): ImplementationAnchor[] | null {
  const { text } = source;
  const prior = parsed.get(source);
  if (prior?.text === text) return prior.anchors;
  const anchors = !text.includes("@axiom") && !text.includes("@nao") ? []
    : reader.read("anchors", text)?.anchors ?? null;
  parsed.set(source, { text, anchors });
  return anchors;
}

export function parseImplementationAnchors(source: ImplementationSource): ImplementationAnchor[] {
  const anchors = readAnchors(source);
  return anchors ?? callCore("parseImplementationAnchors", { source });
}

export function implementationTargetUri(source: ImplementationSource, anchor: ImplementationAnchor): string | undefined {
  const path = anchor.specifier;
  if (!path || /[\uD800-\uDFFF]/u.test(source.uri)) return undefined;
  const slash = path.indexOf("/"), dot = path.lastIndexOf(".");
  if (!anchorFileAllowed({
    directory: slash < 0 ? "" : path.slice(0, slash),
    suffix: dot < 0 ? "" : path.slice(dot + 1).toLowerCase(),
    clean: !/[\\\u0000-\u001F\uD800-\uDFFF]/u.test(path)
  })) return undefined;
  try {
    const address = new URL(source.uri);
    if (!address.pathname.startsWith("/")) return undefined;
    const parts = address.pathname.split("/");
    parts.pop();
    for (const part of path.split("/")) {
      if (part === "..") { if (parts.length > 1) parts.pop(); }
      else if (part !== ".") parts.push(part.replaceAll("%", "%25"));
    }
    address.pathname = parts.join("/");
    return address.href;
  } catch { return undefined; }
}

function resolveAnchors(sources: ImplementationSource[], documents: DocumentModel[]): TraceabilityAnalysis | null {
  const findings = new Map<string, ImplementationFinding[]>();
  const pending: { source: ImplementationSource; anchor: ImplementationAnchor; uri?: string }[] = [];
  for (const source of sources) {
    const anchors = readAnchors(source);
    if (!anchors) return null;
    findings.set(source.uri, []);
    for (const anchor of anchors) pending.push({ source, anchor, uri: implementationTargetUri(source, anchor) });
  }
  const links: ImplementationLink[] = [];
  if (!pending.length) return { links, findings };

  const byKey = new Map(documents.map(d => [reader.addressKey(d.source.uri), d]));
  if (byKey.size !== documents.length) return null;
  const queries: Reference[] = [];
  const requests = pending.map(({ source, anchor, uri }) => {
    const file = uri && byKey.get(reader.addressKey(uri));
    const available = !!file && !file.document && file.source.group === source.group;
    const draft = !!file && !!file.draft;
    let index = -1;
    if (available && !draft && anchor.path) {
      index = queries.push({ uri: file.source.uri, group: source.group, path: anchor.path, scope: [], start: 0, end: 0 }) - 1;
    }
    return { source, anchor, uri, available, draft, index };
  });
  const answers = reader.lookup(documents, queries);
  if (!answers) return null;
  for (const { source, anchor, uri, available, draft, index } of requests) {
    const definitions = index < 0 ? [] : answers[index].declarations;
    const { code, message, detail } = anchorDecision({
      valid: !!anchor.path?.length && !!anchor.specifier && anchor.target !== undefined,
      supported: !!uri, available, draft, matches: definitions.length,
      specifier: anchor.specifier ?? "", path: anchor.path?.join(".") ?? ""
    });
    if (code) {
      const { start, end } = anchor.targetSpan ?? anchor;
      findings.get(source.uri)!.push({ start, end, code, message: message + detail, severity: "warning" });
    } else if (definitions.length === 1) {
      links.push({ source, anchor, target: definitions[0] });
    }
  }
  return { links, findings };
}

export function analyzeImplementationAnchors(sources: ImplementationSource[], input: Analysis | DocumentModel[]): TraceabilityAnalysis {
  if (Array.isArray(input)) {
    const trace = resolveAnchors(sources, input);
    if (trace) return trace;
  }
  const analysis = Array.isArray(input) ? analyzeDocuments(input) : input;
  const result = callCore<{ links: ImplementationLink[]; findings: [string, ImplementationFinding[]][] }>("analyzeImplementationAnchors", { sources, handle: analysisHandle(analysis) });
  return { ...result, findings: new Map(result.findings) };
}
export const implementationKey = (declaration: Declaration): string => JSON.stringify([declaration.uri, declaration.path]);
