import { strict as assert } from "node:assert";
import { test } from "node:test";
import { analyze, type Source } from "../src/core";
import {
  analyzeImplementationAnchors,
  implementationTargetUri,
  parseImplementationAnchors,
  type ImplementationSource
} from "../src/traceability";

const group = "file:///workspace";
const axiom = (file: string, text: string): Source => ({ uri: `${group}/${file}`, text, group });
const code = (file: string, text: string, root = group): ImplementationSource => ({ uri: `${root}/${file}`, text, group: root });

test("comment anchors are explicit and ordinary strings are ignored", () => {
  const source = code("api.ts", [
    'const text = "@axiom implements \\\"./spec.axiom#Api.fake\\\"";',
    '// @axiom implements "./spec.axiom#Api.save"',
    '# @axiom implements "./spec.axiom#Api.hash"',
    '/* @axiom implements "./spec.axiom#Api.block" */',
    ' * @axiom implements "./spec.axiom#Api.doc"',
  ].join("\n"));
  const anchors = parseImplementationAnchors(source);
  assert.deepEqual(anchors.map(a => a.path?.join(".")), ["Api.save", "Api.hash", "Api.block", "Api.doc"]);
});

test("valid anchors resolve exact Axiom targets without inventing implementation requirements", () => {
  const spec = axiom("spec.axiom", 'project Api {\n save: Text → Text ! ∅\n}\n');
  const analysis = analyze([spec]);
  const source = code("src/api.ts", '// @axiom implements "../spec.axiom#Api.save"\nexport function save(x: string) { return x; }');
  const trace = analyzeImplementationAnchors([source], analysis);
  assert.equal(trace.links.length, 1);
  assert.equal(trace.links[0].target.name, "save");
  assert.deepEqual(trace.findings.get(source.uri), []);
  assert.ok(![...analysis.findings.values()].flat().some(f => f.message.includes("implementation")));
});

test("broken anchors are warnings, never Axiom errors", () => {
  const spec = axiom("spec.axiom", "project Api {}\n");
  const analysis = analyze([spec]);
  const cases = [
    ['// @axiom implements "../spec.axiom#Api.save"', "missing-implementation-target"],
    ['// @axiom implements "../missing.axiom#Api.save"', "missing-implementation-spec"],
    ['// @axiom implements "../spec.md#Api.save"', "unsupported-implementation-target"],
    ['// @axiom implements Api.save', "invalid-implementation-anchor"],
  ] as const;
  for (const [text, codeName] of cases) {
    const source = code("src/api.ts", text);
    const trace = analyzeImplementationAnchors([source], analysis);
    const finding = trace.findings.get(source.uri)!.find(f => f.code === codeName);
    assert.equal(finding?.severity, "warning");
    assert.equal(trace.links.length, 0);
  }
});

test("anchors into draft files are unverified, not missing or linked", () => {
  const spec = axiom("spec.axiom", "@draft\nproject Api { save: Text -> Text }\n");
  const source = code("src/api.ts", '// @axiom implements "../spec.axiom#Api.save"');
  const trace = analyzeImplementationAnchors([source], analyze([spec]));
  assert.deepEqual(trace.links, []);
  assert.deepEqual(trace.findings.get(source.uri)?.map(f => f.code), ["unvalidated-implementation-target"]);
});

test("anchors cannot cross workspace roots", () => {
  const spec = axiom("spec.axiom", "project Api {}\n");
  const analysis = analyze([spec]);
  const other = code("impl.ts", '// @axiom implements "./spec.axiom#Api"', "file:///other");
  const trace = analyzeImplementationAnchors([other], analysis);
  assert.ok(trace.findings.get(other.uri)?.some(f => f.code === "missing-implementation-spec"));
});

test("target URI is relative to the implementation source", () => {
  const source = code("src/services/api.ts", '// @axiom implements "../../spec/api.plan.axiom#Api.save"');
  const [anchor] = parseImplementationAnchors(source);
  assert.equal(implementationTargetUri(source, anchor), "file:///workspace/spec/api.plan.axiom");
});

test("multiple implementation anchors may target the same open contract", () => {
  const spec = axiom("spec.axiom", "project Api {}\n");
  const analysis = analyze([spec]);
  const one = code("one.ts", '// @axiom implements "./spec.axiom#Api"');
  const two = code("two.ts", '// @axiom implements "./spec.axiom#Api"');
  const trace = analyzeImplementationAnchors([one, two], analysis);
  assert.equal(trace.links.length, 2);
  assert.deepEqual([...trace.findings.values()].flat(), []);
});
