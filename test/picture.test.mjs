// The picture of a text (web/src/picture.ts): the decisions of a function,
// nested, from the reader's source positions.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { loadCore, routesOf, checkAll } = await import(`${root}out/web/core.js`);
const { flowsOf, leaves, tree, innermost, nest, holding, fieldEnd } = await import(`${root}out/web/picture.js`);

// core.ts loads the core with fetch; here it gets the file.
const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await loadCore("axiom_core.wasm");

test("a result links back to all of its inputs in written order", () => {
  const text = 'T = {pending, received, failed}\nf: T -> Text ! {} = { failed => "none"; received => "name"; pending => "none" }';
  const read = source => flowsOf(routesOf("file:///picture.axiom", source), source).flows.get("f")[0].cases;
  const rows = read(text);
  assert.deepEqual(rows.map(c => c.inputs), [["failed", "pending"], ["received"], ["failed", "pending"]]);
  assert.ok(read(text.replace("pending =>", "failed =>")).every(c => c.inputs === undefined));
});

test("written rows keep duplicate labels, inline blocks and UTF-16 result positions", () => {
  const text = 'T = {a, b}\nf: T -> Text ! {} = { b => "🙂; =>"; a => { return "second" }; b => "last" }';
  const routes = routesOf("file:///picture.axiom", text);
  const [flow] = flowsOf(routes, text).flows.get("f");
  assert.deepEqual(flow.cases.map(c => [c.label, c.gives]), [
    ["b", '"🙂; =>"'], ["a", '"second"'], ["b", '"last"'],
  ]);
  assert.deepEqual(routes[0].twice, ["b"]);
  assert.deepEqual(flow.cases.map(c => text.slice(c.at, c.end)), [
    'b => "🙂; =>"', 'a => { return "second" }', 'b => "last"',
  ]);
});

test("a nested return stays inside its match even without indentation", () => {
  const text = "T = {a,b}\nf: T -> T ! {} = { a => { match f(a): T { b => return a; a => b } }; b => a }";
  const [flow] = flowsOf(routesOf("file:///picture.axiom", text), text).flows.get("f");
  assert.deepEqual(flow.cases.map(c => c.gives), ["…", "a"]);
  const [nested] = flow.cases[0].inner;
  assert.equal(nested.subject, "f(a)");
  assert.deepEqual(nested.cases.map(c => c.gives), ["a", "b"]);
});

const read = file => {
  const text = readFileSync(`${root}${file}`, "utf8");
  return { text, ...flowsOf(routesOf("file:///picture.axiom", text), text) };
};

test("a function shows its cases, and a decision inside a case hangs under it", () => {
  // A draft: its routes are read as if it had no @draft line.
  const { text, flows } = read("skills/axiom/assets/algorithms/activity.axiom");
  const [input] = flows.get("chooseActivity");
  assert.equal(input.kind, "input");
  // `day in Day =>` takes the whole set: one case, not one per member.
  assert.deepEqual(input.cases.map(c => c.label), ["day in Day"]);
  const [weather] = input.cases[0].inner;
  assert.equal(weather.subject, "weather(day)");
  assert.deepEqual(weather.cases.map(c => [c.label, c.gives, c.inner.length]), [["wet", "indoor", 0], ["dry", "…", 1]]);
  const [energy] = weather.cases[1].inner;
  assert.equal(energy.subject, "energy(day)");
  assert.deepEqual(energy.cases.map(c => [c.label, c.gives]), [["high", "walk"], ["low", "rest"]]);
  // Three results: three columns.
  assert.equal(leaves(input), 3);
  // A case is where its label is, and reaches to the end of its block.
  const dry = weather.cases[1];
  assert.equal(text.slice(dry.at, dry.at + 3), "dry");
  assert.ok(text.slice(dry.at, dry.end).includes("low => return rest"));
  assert.ok(!text.slice(dry.at, dry.end).includes("wet"));
  // Functions without cases have no decision to show.
  assert.equal(flows.get("weather"), undefined);
});

test("a member no case takes is an open case; a value of a set is chosen or open", () => {
  const { flows, choices } = read("examples/routes.axiom");
  const [route] = flows.get("Desk.Hub.route");
  assert.deepEqual(route.cases.map(c => [c.label, c.open]), [["hdmi", false], ["usbC", false], ["aux", false], ["usbA", true]]);
  assert.equal(route.cases[0].gives, "shown");
  const [match] = route.cases[1].inner;
  assert.equal(match.subject, "kind(usbC)");
  assert.deepEqual(match.cases.map(c => [c.label, c.open, c.gives]), [["picture", false, "shown"], ["data", false, "ignored"], ["sound", true, ""]]);
  assert.deepEqual(flows.get("Desk.Signal.kind")[0].cases.map(c => c.gives), ["picture", "picture", "sound", "data"]);
  assert.deepEqual(choices.get("Desk.setup.plugged"), { chosen: "hdmi", open: [] });
  assert.deepEqual(choices.get("Desk.setup.spare"), { chosen: "", open: ["hdmi", "usbC", "aux", "usbA"] });
});

test("the tree of a text nests its declarations, and the innermost one holds the caret", () => {
  const text = readFileSync(`${root}examples/routes.axiom`, "utf8");
  const top = tree(checkAll("file:///picture.axiom", text).outline, text.length);
  const desk = top.parts.find(p => p.name === "Desk");
  assert.deepEqual(desk.parts.map(p => p.name), ["setup", "Signal", "Hub", "Keep"]);
  assert.equal(innermost(top, text.indexOf("usbC => {")).path, "Desk.Hub.route");
});

test("the tree by paths is the same where no part stands inside its parent, as in the stream form", () => {
  const text = readFileSync(`${root}examples/routes.axiom`, "utf8");
  const outline = checkAll("file:///picture.axiom", text).outline;
  const names = top => top.parts.find(p => p.name === "Desk").parts.map(p => [p.name, p.parts.map(q => q.name)]);
  const nested = nest(outline, text.length);
  assert.deepEqual(names(nested), [["setup", ["plugged", "spare"]], ["Signal", ["kind"]], ["Hub", ["route"]], ["Keep", ["save"]]]);
  // In the stream form a declaration is its own line; what belongs to it follows under an `at` line.
  const lines = outline.map(o => ({ ...o, end: text.indexOf("\n", o.start) }));
  const flat = nest(lines, text.length);
  assert.deepEqual(names(flat), names(nested));
  assert.equal(tree(lines, text.length).parts.length, lines.length);
  assert.equal(holding(flat, text.indexOf("route: Port") + 2).path, "Desk.Hub.route");
  assert.equal(holding(nested, text.indexOf("spare: Port") + 1).path, "Desk.setup.spare");
  assert.equal(holding(nested, 0), null);
});

test("a function over combinations shows its properties as cases, and an open combination as an open case", () => {
  const { flows, choices } = read("examples/combinations.axiom");
  const [look] = flows.get("Cats.Look.look");
  assert.deepEqual(look.cases.map(c => [c.label, c.gives, c.open]), [["red", "loud", false], ["same, not red", "plain", false], ["white, black", "mixed", false]]);
  const [odd] = flows.get("Cats.Look.odd");
  assert.deepEqual(odd.cases.map(c => [c.label, c.open]), [["same", false], ["red", false], ["white + black", true]]);
  const [sides] = flows.get("Cats.Look.sides");
  assert.deepEqual(sides.cases.map(c => [c.label, c.inner.length]), [["same", 0], ["white + black", 1], ["red, not same", 0]]);
  assert.deepEqual(choices.get("Cats.cat.front"), { chosen: "white + black", open: [] });
  assert.equal(choices.get("Cats.cat.back").open.length, 6);
});

test("a target, its parts and the fields it states carry the state the core derives", async () => {
  const { targetsOf } = await import(`${root}out/web/core.js`);
  const text = readFileSync(`${root}examples/targets.axiom`, "utf8");
  const top = nest(checkAll("file:///picture.axiom", text).outline, text.length);
  const now = top.parts.find(p => p.kind === "now");
  assert.deepEqual([now.name, now.state, now.parts.length], ["now", "", 5]);
  const shipped = top.parts.find(p => p.kind === "target");
  const line = n => [n.name, n.kind, n.state, n.note ?? "", n.after ?? ""];
  assert.deepEqual(line(shipped), ["Shipped", "target", "next", "", ""]);
  assert.deepEqual(shipped.parts.map(line), [
    ["serve", "value", "reached", "= built", ""],
    ["colours", "value", "step", "model → core", ""],
    ["find", "value", "step", "missing → built", ""],
    ["answers", "value", "step", "missing → built", ""],
    ["Served", "instance", "done", "", ""],
    ["Colours", "instance", "next", "", ""],
    ["Answers", "instance", "later", "", "Colours"],
  ]);
  const answers = shipped.parts.at(-1);
  assert.deepEqual(answers.parts.filter(p => p.kind === "instance").map(line), [["Find", "instance", "later", "", ""], ["Ask", "instance", "later", "", "Find"]]);
  // What a split lacks is the note of the target; a step with no `now` starts at `?`.
  const split = "Built = {missing, built}\nEditor {\n    find: Built, serve: Built\n}\ntarget Editor Shipped {\n    find = built\n    Editor Part {\n        serve = built\n    }\n}\n";
  const lacking = nest(checkAll("file:///picture.axiom", split).outline, split.length).parts.find(p => p.kind === "target");
  assert.equal(lacking.note, "gap: find = built; surplus: Part.serve");
  assert.equal(lacking.parts[0].note, "? → built");
  assert.deepEqual(targetsOf("file:///picture.axiom", split).map(t => [t.name, t.of, t.state, t.gaps.length]), [["Shipped", "Editor", "next", 1]]);
  assert.deepEqual(targetsOf("file:///picture.axiom", "project App {}\n"), []);
});

test("a comma ends a field, outside brackets and quoted text", () => {
  const cut = line => line.slice(0, fieldEnd(line));
  assert.equal(cut(" = built, views = both"), " = built");
  assert.equal(cut(": {none, braces, both}, find: Built"), ": {none, braces, both}");
  assert.equal(cut(' = "a, b", next = 1'), ' = "a, b"');
  assert.equal(cut(' = "a \\" , b"'), ' = "a \\" , b"');
  assert.equal(cut(" = f(a, b)"), " = f(a, b)");
});

test("one structure is written out through two destinations", async () => {
  const { renderOf } = await import(`${root}out/web/core.js`);
  const files = ["elements", "board", "html", "swiftui"].map(name => ({ uri: `file:///ui/${name}.axiom`, text: readFileSync(`${root}examples/ui/${name}.axiom`, "utf8") }));
  const html = renderOf(files, "file:///ui/board.axiom", "file:///ui/html.axiom");
  assert.deepEqual(html.notes, []);
  assert.match(html.text, /^<!doctype html>\n/);
  assert.ok(html.text.includes('    <div class="row" style="gap: 16px">\n      <h1>Fallback</h1>\n      <button>Check all</button>\n    </div>\n'));
  assert.ok(html.text.includes('<span class="muted">3 machines, 1 &lt;unreachable&gt;</span>\n      <button disabled>Repair</button>'));
  const swift = renderOf(files, "file:///ui/board.axiom", "file:///ui/swiftui.axiom", "Fallback", "SwiftUI");
  assert.deepEqual(swift.notes, []);
  assert.match(swift.text, /^import SwiftUI\n\nstruct Fallback: View \{\n/);
  assert.ok(swift.text.includes('            HStack(spacing: 16) {\n                Text("Fallback").font(.title).bold()\n                Button("Check all") {}.disabled(false)\n            }\n'));
  assert.ok(swift.text.includes('Text("3 machines, 1 <unreachable>").foregroundStyle(Color.secondary)\n                Button("Repair") {}.disabled(true)'));
  // A name that names nothing is said, not thrown.
  assert.match(renderOf(files, "file:///ui/board.axiom", "file:///ui/html.axiom", "Nobody").error, /Nobody/);
});

const { readFlows, flowWays, runSample } = await import(`${root}out/web/flow-data.js`);
const { visibleFlow, revise, scale } = await import(`${root}out/web/flow-view.js`);

test("Flow is available beside the project's own views and opens the nested function", () => {
  const text = readFileSync(root + "examples/workflow.axiom", "utf8");
  const uri = "file:///orders.axiom";
  const original = [{ name: "boxes", by: "editor" }, { name: "docs", by: "editor" }];
  const ways = flowWays(original, false);
  assert.deepEqual(ways.map(w => w.name), ["boxes", "workflow", "docs"]);
  assert.equal(flowWays(ways, false), ways);
  assert.equal(flowWays(original, true), original);
  const { flows } = readFlows(uri, text);
  assert.equal(visibleFlow({ functions: flows, selected: "", caret: text.indexOf("ready =>") }), "Shop.handle");
  const [flow] = flows;
  assert.deepEqual(flow.members, ["small", "large"]);
  const charge = flow.nodes.find(n => n.label === "charge");
  const reserve = flow.nodes.find(n => n.label === "reserve");
  assert.deepEqual(charge.members, ["paid", "declined"]);
  assert.deepEqual(reserve.members, ["ready", "missing"]);
  const run = (history, input = "large") => runSample({ uri, text }, [], flow, { input, expected: "waiting", history });
  assert.equal(run([], "medium").status, "invalid");
  const paid = revise({ history: [], node: charge.id, value: "paid" });
  const missing = revise({ history: paid, node: reserve.id, value: "missing" });
  assert.deepEqual([run(paid).waits, run(missing).status], [reserve.id, "pass"]);
  const declined = revise({ history: missing, node: charge.id, value: "declined" });
  assert.equal(declined.length, 1);
  assert.deepEqual([run(declined).status, run(declined).result], ["fail", "refused"]);
  assert.deepEqual(revise({ history: missing, node: reserve.id, value: "" }), paid);
  assert.equal(scale({ width: 468, height: 462, wide: 500, high: 400, zoom: 0 }), 400 / 462);
});

test("a numeric sample uses the existing pure preview when the returned expression is arithmetic", () => {
  const uri = "file:///sample.axiom";
  const text = "double: Number -> Number ! {} = {\n    x in Number => x * 2\n}\n";
  const flow = readFlows(uri, text).flows[0];
  const trial = expected => runSample({ uri, text }, [], flow, { input: "4", expected, history: [] });
  assert.deepEqual([trial("8").status, trial("8").result, trial("9").status], ["pass", "8", "fail"]);
});
