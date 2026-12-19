import { strict as assert } from "node:assert";
import { test } from "node:test";
import { analyze, type Source } from "../src/core";
import { inspectProjectConfiguration, type ConfigurationEntry, type ProjectConfigurationSnapshot } from "../src/projectConfiguration";

const group = "file:///workspace";
const source = (name: string, text: string, root = group): Source => ({ uri: `${root}/${name}`, group: root, text });
const host = source("host.axiom", 'config Host { name: Text = "node-a" }');
const inspect = (text: string, others: Source[] = []) => inspectProjectConfiguration(analyze([source("app.axiom", text), ...others]), `${group}/app.axiom`);
function member(entry: ConfigurationEntry, name: string): ConfigurationEntry {
  assert.equal(entry.value.kind, "object");
  if (entry.value.kind !== "object") throw Error("not an object");
  const found = entry.value.entries.find(e => e.name === name); assert.ok(found, name); return found;
}
function config(result: ProjectConfigurationSnapshot, name: string): ConfigurationEntry {
  const found = result.projects[0].configuration.find(e => e.name === name); assert.ok(found, name); return found;
}
const app = `import { Host as QaPc } from "./host.axiom"
project App {
  config repo { url: Text = "https://github.com/example/app.git" }
  config deployments {
    config production { host = QaPc; runtime: {native, container} = native }
  }
  component Api {}
}`;

test("project configuration reads nested repo/deployments and preserves exact host reference", () => {
  const result = inspect(app, [host]);
  assert.equal(result.purpose, "inspection-only");
  assert.deepEqual(result.findings, []);
  assert.deepEqual(result.projects.map(p => p.name), ["App"]);
  assert.equal(result.projects[0].configuration.length, 2);
  assert.deepEqual(member(config(result, "repo"), "url").value, { kind: "literal", value: "https://github.com/example/app.git" });
  const production = member(config(result, "deployments"), "production");
  const reference = member(production, "host").value;
  assert.equal(reference.kind, "reference");
  if (reference.kind !== "reference") return;
  assert.equal(reference.status, "resolved");
  assert.deepEqual(reference.path, ["QaPc"]);
  assert.deepEqual(reference.targets[0].path, ["Host"]);
  assert.equal(reference.targets[0].uri, host.uri);
  assert.deepEqual(member(production, "runtime").value, { kind: "state", name: "native" });
  assert.equal(result.definitions.length, 1);
  assert.deepEqual(member(result.definitions[0], "name").value, { kind: "literal", value: "node-a" });
});

test("a combination of a set is one state, named in the order of the set", () => {
  const result = inspect("Color = {white, black}\nproject App { config cat { paws: 2 of Color = black + white\n tail: 2 of Color = black + green\n} }");
  assert.deepEqual(member(config(result, "cat"), "paws").value, { kind: "state", name: "white + black" });
  // What is no combination of the set stays open here; the check reports it as an invalid value.
  assert.equal(member(config(result, "cat"), "tail").value.kind, "open");
});

test("absent repo and deployments do not create required work", () => {
  const result = inspect("project App { component Api {} }");
  assert.deepEqual(result.projects[0].configuration, []);
  assert.deepEqual(result.findings, []);
});

test("open values, including unfinished URL, remain visible", () => {
  for (const value of ["", ' = "unfinished']) {
    const result = inspect(`project App { config repo { url: Text${value}\n} }`);
    assert.equal(member(config(result, "repo"), "url").value.kind, "open");
    assert.ok(result.findings.some(f => f.code === "open-configuration"));
  }
});

test("missing host import preserves the project instead of inventing a host", () => {
  const result = inspect(app);
  assert.equal(result.projects.length, 1);
  assert.equal(result.definitions.length, 0);
  const ref = member(member(config(result, "deployments"), "production"), "host").value;
  assert.ok(ref.kind === "reference" && ref.status === "missing" && ref.targets.length === 0);
  assert.ok(result.findings.some(f => f.code === "missing-import" && f.severity === "information"));
});

test("draft import is unvalidated, not a missing or resolved declaration", () => {
  const result = inspect(app, [source("host.axiom", '@draft\nconfig Host { ] }')]);
  const ref = member(member(config(result, "deployments"), "production"), "host").value;
  assert.ok(ref.kind === "reference" && ref.status === "unvalidated" && ref.targets.length === 0);
  assert.ok(result.findings.some(f => f.code === "unvalidated-import"));
});

test("the selected draft is reported, not a successfully empty inspection", () => {
  const result = inspect("@draft\nproject App {} ");
  assert.deepEqual(result.projects, []);
  assert.ok(result.findings.some(f => f.code === "unvalidated-configuration"));
});

test("imports cannot resolve against a different workspace root", () => {
  const result = inspect(app, [source("host.axiom", "config Host {}", "file:///other")]);
  assert.equal(result.definitions.length, 0);
  assert.ok(result.findings.some(f => f.code === "missing-import"));
});

test("shared objects are represented once, not inlined or copied per deployment", () => {
  const result = inspect(app.replace("config production", "config staging { host = QaPc }\nconfig production"), [host]);
  assert.equal(result.definitions.filter(d => d.name === "Host").length, 1);
  assert.equal(result.findings.length, 0);
});

test("namespace imports, alias values and qualified refs stay source-backed", () => {
  const result = inspect(`import * as Config from "./config.axiom"
project App { repo = Config.Repo; config deployments { config local { host = Config.Host } } }`, [
    source("config.axiom", 'const Url = "ssh://example/app.git"\nconfig Repo { url = Url }\nconfig Host {}')
  ]);
  assert.equal(result.findings.length, 0);
  assert.ok(result.definitions.some(d => d.name === "Url" && d.value.kind === "literal"));
  assert.ok(config(result, "repo").value.kind === "reference");
});

test("ambiguous target never chooses the first declaration", () => {
  const result = inspect(app, [source("host.axiom", 'config Host { name = "a" }\nconfig Host { name = "b" }')]);
  const ref = member(member(config(result, "deployments"), "production"), "host").value;
  assert.ok(ref.kind === "reference" && ref.status === "ambiguous" && ref.targets.length === 2);
  assert.equal(result.definitions.length, 2);
  assert.ok(result.definitions.every(d => d.value.kind === "open"));
});

test("duplicate fields and blocks cannot silently merge or use last value wins", () => {
  for (const body of ['config repo { url = "a"; url = "b" }', 'config repo { url = "a" }\nconfig repo { url = "b" }']) {
    const result = inspect(`project App { ${body} }`);
    assert.ok(result.findings.some(f => ["conflicting-value", "ambiguous-definition"].includes(f.code)));
    assert.ok(JSON.stringify(result).includes('"kind":"open"'));
  }
});

test("aliases with cycles remain serializable and explicitly unknown", () => {
  const result = inspect("value A = B\nvalue B = A\nproject App { repo = A }");
  assert.doesNotThrow(() => JSON.stringify(result));
  assert.ok(result.findings.some(f => f.code === "configuration-cycle"));
});

test("only statically known shape/type contradictions get profile warnings", () => {
  const cases = [
    'repo = "repository"',
    'config repo { url = 123 }',
    'config repo { url = true }',
    'deployments = "production"',
    'config deployments { production = 123 }',
    'config deployments { config production { host = "node-a" } }',
    'config deployments { config production { runtime = false } }'
  ];
  for (const body of cases) {
    const result = inspect(`project App { ${body} }`);
    assert.ok(result.findings.some(f => f.severity === "warning"), body);
  }
});

test("custom deployment fields and providers are data, not grammar keywords", () => {
  const result = inspect('project App { config deployments { config staging { provider: {custom} = custom; runtime: Text = "microvm"; replicas = 3; enabled = true; optional = null } } }');
  assert.equal(result.findings.length, 0);
  const staging = member(config(result, "deployments"), "staging");
  assert.deepEqual(member(staging, "replicas").value, { kind: "number", text: "3" });
  assert.deepEqual(member(staging, "enabled").value, { kind: "literal", value: true });
  assert.deepEqual(member(staging, "optional").value, { kind: "literal", value: null });
});

test("exact numbers and escaped strings are preserved without precision loss", () => {
  const result = inspect('project App { config data { count = 9007199254740993; tiny = -1e-99; path = "C:\\\\data"; label = \'line\\nnext\' } }');
  const data = config(result, "data");
  assert.deepEqual(member(data, "count").value, { kind: "number", text: "9007199254740993" });
  assert.deepEqual(member(data, "tiny").value, { kind: "number", text: "-1e-99" });
  assert.deepEqual(member(data, "path").value, { kind: "literal", value: "C:\\data" });
  assert.deepEqual(member(data, "label").value, { kind: "literal", value: "line\nnext" });
});

test("expressions are preserved but never executed or labelled resolved", () => {
  for (const expression of ['shell("touch /tmp/not-run")', 'environment("TOKEN")', '1 + 2', '[1,2]', '"""markup"""']) {
    const result = inspect(`project App { config repo { url = ${expression} } }`);
    assert.equal(member(config(result, "repo"), "url").value.kind, "open");
    assert.ok(result.findings.some(f => f.code === "open-configuration"));
  }
});

test("finite constraints remain checked by the core", () => {
  const result = inspect('project App { config deployments { config prod { runtime: {native, container} = 7 } } }');
  assert.ok(result.findings.some(f => f.code === "invalid-value" && f.severity === "error"));
});

test("inspection is non-mutating and scopes projects to the selected source", () => {
  const analysis = analyze([source("app.axiom", app), host, source("other.axiom", "project Other {}")]);
  const before = JSON.stringify(analysis.documents);
  const result = inspectProjectConfiguration(analysis, `${group}/app.axiom`);
  assert.equal(JSON.stringify(analysis.documents), before);
  assert.deepEqual(result.projects.map(p => p.name), ["App"]);
  assert.deepEqual(inspectProjectConfiguration(analysis).projects.map(p => p.name), ["App", "Other"]);
});


test("repeated project declarations never merge their different configurations", () => {
  const result = inspect('project App { config repo { url = "a" } }\nproject App { config deployments {} }');
  assert.equal(result.projects.length, 2);
  assert.ok(result.projects.every(p => p.configuration.length === 0));
  assert.ok(result.findings.some(f => f.code === "ambiguous-project-configuration"));
});

test("Rust configuration transport preserves escaped UTF-16 code units", () => {
  const snapshot = inspect('project App { config repo { url: Text = "\\ud800"; label: Text = "\\ud83d\\ude00" } }');
  const repo = config(snapshot, "repo");
  assert.deepEqual(member(repo, "url").value, { kind: "literal", value: "\ud800" });
  assert.deepEqual(member(repo, "label").value, { kind: "literal", value: "😀" });
  assert.deepEqual(snapshot.findings, []);
  const invalid = analyze([source("bad.axiom", 'x: Number = "\\ud800"')]);
  assert.equal(invalid.findings.get(`${group}/bad.axiom`)?.filter(f => f.code === "invalid-value").length, 1);
});
