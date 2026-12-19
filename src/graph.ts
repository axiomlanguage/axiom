import type { Analysis, Declaration, DocumentModel, Reference, Source } from "./core.js";
import { analyze } from "./core.js";

export interface GraphLocation { uri: string; start: number; end: number }
export type GraphStatus = "described" | "missing" | "ambiguous" | "unvalidated";
export interface GraphNode {
  id: string;
  label: string;
  kind: string;
  status: GraphStatus;
  path: string[];
  source: GraphLocation;
  detail?: string;
}
export interface GraphEdge {
  id: string;
  from: string;
  to: string;
  kind: "contains" | "import" | "reference" | "documentation";
  label: string;
  source: GraphLocation;
}
export interface GraphFinding extends GraphLocation { severity: "error" | "information"; message: string; code: string }
export interface AxiomGraph {
  nodes: GraphNode[];
  edges: GraphEdge[];
  findings: GraphFinding[];
  truncated: boolean;
  omittedNodes: number;
  omittedEdges: number;
  notice: string;
}
const key = (...parts: unknown[]) => JSON.stringify(parts);
const fileId = (uri: string) => key("file", uri);
const fileName = (uri: string) => { try { return decodeURIComponent(new URL(uri).pathname.split("/").at(-1) || uri); } catch { return uri; } };
const location = (d: GraphLocation): GraphLocation => ({ uri: d.uri, start: d.start, end: d.end });

/** A bounded source-backed structural view, not an execution/control-flow graph or deployment proof. */
export function graphFromAnalysis(analysis: Analysis, options: { maxNodes?: number; maxEdges?: number } = {}): AxiomGraph {
  const maxNodes = Math.max(1, Math.min(2000, Math.floor(options.maxNodes ?? 300)) || 300);
  const maxEdges = Math.max(1, Math.min(8000, Math.floor(options.maxEdges ?? 900)) || 900);
  const nodes = new Map<string, GraphNode>(), edges = new Map<string, GraphEdge>();
  const skippedNodes = new Set<string>(), skippedEdges = new Set<string>();
  const findings: GraphFinding[] = [];
  const visibleDeclarations = new Map<string, Declaration[]>();
  const declarationGroups = new Map<string, Declaration[]>();
  const ids = new Map<Declaration, string>();
  for (const model of analysis.documents) for (const d of model.declarations) {
    const groupKey = key(d.uri, d.path), group = declarationGroups.get(groupKey) ?? [];
    ids.set(d, key("declaration", d.uri, d.path, group.length));
    group.push(d); declarationGroups.set(groupKey, group);
  }
  const declarationId = (d: Declaration) => ids.get(d) ?? key("declaration", d.uri, d.path, 0);
  const putNode = (node: GraphNode) => {
    if (nodes.has(node.id)) return;
    if (nodes.size >= maxNodes) { skippedNodes.add(node.id); return; }
    nodes.set(node.id, node);
  };
  const putEdge = (edge: Omit<GraphEdge, "id">) => {
    const id = key(edge.kind, edge.from, edge.to, edge.source.uri, edge.source.start);
    if (edges.has(id)) return;
    if (!nodes.has(edge.from) || !nodes.has(edge.to) || edges.size >= maxEdges) { skippedEdges.add(id); return; }
    edges.set(id, { ...edge, id });
  };
  const owner = (model: DocumentModel, scope: string[], reference?: Reference): string => {
    const declarations = visibleDeclarations.get(model.source.uri) ?? [];
    // A value/reference annotation belongs to the field, not just its enclosing config.
    const field = reference && declarations.find(d => [d.annotation, d.value].some(ts => ts?.length &&
      reference.start >= ts[0].start && reference.end <= ts.at(-1)!.end));
    if (field) return declarationId(field);
    for (let length = scope.length; length > 0; length--) {
      const candidates = declarationGroups.get(key(model.source.uri, scope.slice(0, length))) ?? [];
      if (candidates.length === 1) return declarationId(candidates[0]);
    }
    return fileId(model.source.uri);
  };
  for (const model of analysis.documents) {
    const uri = model.source.uri;
    const uncertain = model.draft || model.findings.some(f => ["read-failed", "file-limit", "workspace-limit"].includes(f.code));
    putNode({ id: fileId(uri), label: fileName(uri), kind: model.document ? "document" : "file",
      status: uncertain ? "unvalidated" : "described", path: [], source: { uri, start: 0, end: 0 },
      detail: model.draft ? "@draft: contents are not analyzed" : model.document ? "Documentation is opaque; it is not executed" : undefined });
    const declarations = model.declarations.filter(d => !d.scope.some(p => p.startsWith("@")) && d.kind !== "parameter");
    visibleDeclarations.set(uri, declarations);
    for (const d of declarations) {
      const duplicates = (declarationGroups.get(key(d.uri, d.path))?.length ?? 0) > 1;
      const raw = (tokens: Declaration["value"]) => tokens?.length ? model.source.text.slice(tokens[0].start, tokens.at(-1)!.end) : "";
      const annotation = raw(d.annotation), value = raw(d.value);
      const detail = [annotation, value ? `${annotation ? "= " : ""}${value}` : ""].filter(Boolean).join(" ").slice(0, 240);
      putNode({ id: declarationId(d), label: d.name, kind: d.kind, path: d.path,
        status: duplicates ? "ambiguous" : "described", source: location(d),
        detail: detail || undefined });
    }
    for (const f of analysis.findings.get(uri) ?? []) findings.push({ uri, start: f.start, end: f.end,
      severity: f.severity, code: f.code, message: f.message });
  }
  for (const model of analysis.documents) {
    const uri = model.source.uri;
    for (const d of visibleDeclarations.get(uri) ?? []) {
      putEdge({ from: owner(model, d.scope), to: declarationId(d), kind: "contains", label: "contains", source: location(d) });
    }
    for (const item of model.imports) {
      const target = analysis.importTarget(model, item);
      let to: string;
      if (target) to = fileId(target.source.uri);
      else {
        to = key("missing-import", uri, item.specifier ?? item.start);
        putNode({ id: to, label: item.specifier || "Incomplete import", kind: "file", status: "missing", path: [],
          source: { uri, start: (item.specifierSpan ?? item).start, end: (item.specifierSpan ?? item).end }, detail: "Imported file is not available in this model" });
      }
      putEdge({ from: fileId(uri), to, kind: "import", label: "imports", source: { uri, start: item.start, end: item.end } });
    }
    for (const ref of model.references) {
      // Parameters/local bindings are not projected as top-level architecture entities.
      if (ref.scope.some(p => p.startsWith("@"))) continue;
      const from = owner(model, ref.scope, ref), targets = analysis.resolve(ref);
      let to: string;
      if (targets.length === 1) {
        const target = targets[0];
        if (target.kind === "document" || target.kind === "module" && target.path.length === 0) to = fileId(target.uri);
        else to = declarationId(target);
        if (!nodes.has(to) && !skippedNodes.has(to)) continue;
      } else {
        const sameFinding = (analysis.findings.get(uri) ?? []).find(f => f.start === ref.start && f.code.startsWith("unvalidated"));
        const status: GraphStatus = targets.length > 1 ? "ambiguous" : sameFinding ? "unvalidated" : "missing";
        // Finite state literals are checked by the core and intentionally have no name target.
        if (!targets.length && !sameFinding && !(analysis.findings.get(uri) ?? []).some(f =>
          f.start === ref.start && ["missing-reference", "ambiguous-reference"].includes(f.code))) continue;
        to = key("unresolved", uri, ref.scope, ref.path, status);
        putNode({ id: to, label: ref.path.join("."), kind: "reference", status, path: ref.path,
          source: location(ref), detail: status === "ambiguous" ? `${targets.length} possible definitions; none selected`
            : status === "unvalidated" ? "Target contents are not checked" : "Referenced element has not been defined" });
      }
      putEdge({ from, to, kind: ref.role === "doc" ? "documentation" : "reference",
        label: ref.role === "doc" ? "documents" : "references", source: location(ref) });
    }
  }
  return { nodes: [...nodes.values()], edges: [...edges.values()], findings,
    truncated: skippedNodes.size > 0 || skippedEdges.size > 0,
    omittedNodes: skippedNodes.size, omittedEdges: skippedEdges.size,
    notice: "Declared structure and references only. This is not execution order, deployment state or a proof of algorithm behavior." };
}

export function createAxiomGraph(sources: Source[], options?: { maxNodes?: number; maxEdges?: number }): AxiomGraph {
  return graphFromAnalysis(analyze(sources), options);
}
