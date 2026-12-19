import { strict as assert } from "node:assert";
import { test } from "node:test";
import { createAxiomGraph } from "../src/graph";
import type { Source } from "../src/core";
const source = (name: string, text: string, group = "file:///w"): Source => ({ uri: `${group}/${name}`, text, group });
const main = (text: string) => source("main.axiom", text);

test("graph maps containment and imported host identity without copying definitions", () => {
  const graph = createAxiomGraph([main('import { Host } from "./host.axiom"\nproject App {\n config deployments { config prod { host = Host } }\n component Client { uses Api }\n component Api {}\n}'), source("host.axiom", 'config Host { name: Text = "node-a" }')]);
  const byLabel = (name: string) => graph.nodes.find(n => n.label === name)!;
  assert.equal(graph.nodes.filter(n => n.label === "Host").length, 1);
  assert.ok(graph.edges.some(e => e.from === byLabel("host").id && e.to === byLabel("Host").id && e.kind === "reference"));
  assert.ok(graph.edges.some(e => e.from === byLabel("Client").id && e.to === byLabel("Api").id));
  assert.ok(graph.edges.some(e => e.from === byLabel("App").id && e.to === byLabel("Client").id && e.kind === "contains"));
  assert.equal(graph.truncated, false);
  assert.deepEqual(graph.findings, []);
});
test("missing references remain explicit, navigable nodes", () => {
  const s = main("project App { uses Absent }"); const graph = createAxiomGraph([s]);
  const missing = graph.nodes.find(n => n.label === "Absent")!;
  assert.equal(missing.status, "missing");
  assert.equal(s.text.slice(missing.source.start, missing.source.end), "Absent");
  assert.ok(graph.findings.some(f => f.code === "missing-reference"));
});
test("draft imports are unvalidated rather than missing definitions", () => {
  const graph = createAxiomGraph([main('import { Host } from "./host.axiom"\nproject App { host = Host }'), source("host.axiom", "@draft\nwhatever future syntax")]);
  assert.equal(graph.nodes.find(n => n.label === "host.axiom")?.status, "unvalidated");
  assert.equal(graph.nodes.find(n => n.label === "Host")?.status, "unvalidated");
});
test("selected draft still produces a visible source node", () => {
  const graph = createAxiomGraph([main("@draft\nproject Hidden {}")]);
  assert.equal(graph.nodes.length, 1); assert.equal(graph.nodes[0].status, "unvalidated");
});
test("ambiguous declarations preserve candidates instead of selecting one", () => {
  const graph = createAxiomGraph([main("project A {}\nproject A {}\nproject B { uses A }")]);
  assert.equal(graph.nodes.filter(n => n.label === "A" && n.kind === "project").length, 2);
  assert.ok(graph.nodes.some(n => n.label === "A" && n.kind === "reference" && n.status === "ambiguous"));
});
test("Markdown is an opaque document, never parsed or executed", () => {
  const graph = createAxiomGraph([main('import Guide from "./guide.md"\nproject App { doc Guide }'), source("guide.md", "# Guide\nproject NotADeclaration {}\n<script>throw Error()</script>")]);
  assert.ok(graph.nodes.some(n => n.label === "guide.md" && n.kind === "document"));
  assert.ok(graph.edges.some(e => e.kind === "documentation"));
  assert.ok(!graph.nodes.some(n => n.label === "NotADeclaration"));
});
test("literal states are not invented missing entities", () => {
  const graph = createAxiomGraph([main('config A { mode: {native, container} = native }')]);
  assert.ok(!graph.nodes.some(n => n.status === "missing"));
});
test("actual module declarations retain their identity, unlike synthetic file namespaces", () => {
  const graph = createAxiomGraph([main('module Shared {}\nproject App { uses Shared }')]);
  const target = graph.nodes.find(n => n.label === "Shared")!;
  assert.ok(graph.edges.some(e => e.kind === "reference" && e.to === target.id));
});
test("cycles produce finite data without layout recursion", () => {
  const graph = createAxiomGraph([main('project A { uses B }\nproject B { uses A }')]);
  assert.equal(graph.edges.filter(e => e.kind === "reference").length, 2);
  assert.doesNotThrow(() => JSON.stringify(graph));
});
test("graph caps are explicit and every drawn edge has two existing endpoints", () => {
  const graph = createAxiomGraph([main(Array.from({length: 30}, (_, n) => `project A${n} { uses Missing${n} }`).join("\n"))], {maxNodes: 8, maxEdges: 5});
  assert.equal(graph.nodes.length, 8); assert.ok(graph.edges.length <= 5);
  assert.ok(graph.truncated && graph.omittedNodes > 0 && graph.omittedEdges > 0);
  const ids = new Set(graph.nodes.map(n => n.id));
  assert.ok(graph.edges.every(e => ids.has(e.from) && ids.has(e.to)));
});
test("source locations are refreshed without identity churn from preceding edits", () => {
  const a = createAxiomGraph([main('project App { component Child {} }')]);
  const b = createAxiomGraph([main('// added\nproject App { component Child {} }')]);
  assert.deepEqual(a.nodes.map(n => n.id), b.nodes.map(n => n.id));
  assert.notEqual(a.nodes.find(n => n.label === "Child")!.source.start, b.nodes.find(n => n.label === "Child")!.source.start);
});
test("separate workspace roots never resolve an imported target", () => {
  const graph = createAxiomGraph([main('import { Host } from "./host.axiom"\nproject App { host = Host }'), source("host.axiom", "config Host {}", "file:///else")]);
  assert.ok(graph.nodes.some(n => n.label === "Host" && n.status === "missing"));
});
test("deterministic, read-only projection preserves source text", () => {
  const sources = [main('project A { }')]; const before = JSON.stringify(sources);
  assert.deepEqual(createAxiomGraph(sources), createAxiomGraph(sources));
  assert.equal(JSON.stringify(sources), before);
});


test("a local declaration shadows a draft import even when its member is missing", () => {
  const graph = createAxiomGraph([main('import { Host } from "./draft.axiom"\nproject App { config Host {}\n uses Host.Absent }'), source("draft.axiom", "@draft\nunknown")]);
  {
    const missing = graph.nodes.find(n => n.label === "Host.Absent");
    assert.equal(missing?.status, "missing");
  }
});


test("configuration nodes retain both the declared type and the authored value", () => {
  const graph = createAxiomGraph([main('config Host { name: Text = "unsaved-host" }')]);
  assert.equal(graph.nodes.find(n => n.label === "name")?.detail, 'Text = "unsaved-host"');
});
