// A function as a workflow (web/src/workflow.ts): where its nodes stand, what
// a change on the canvas writes into the text, and a walk through it. The
// graph comes from the core (crates/axiom-core/src/flow.rs).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { loadCore, workflowsOf, checkAll } = await import(`${root}out/web/core.js`);
const {
  apply, layout, nodeOf, nodeAt, flowAt, rewrite, wire, unwire, actionStep, stepOf, newAction, newWorkflow, walk, setOf, portY, wirePath, inputY, heightOf, WIDTH, HEAD, OUT, HUES, hueOf, manyOf, pushes, pushed,
} = await import(`${root}out/web/workflow.js`);

// core.ts loads the core with fetch; here it gets the file.
const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await loadCore("axiom_core.wasm");

const URI = "file:///workflow.axiom";
const example = readFileSync(`${root}examples/workflow.axiom`, "utf8");
const read = text => workflowsOf(URI, text);
const errors = text => checkAll(URI, text).findings.filter(f => f.severity === "error");
/** The graph without the places of its parts: what stays the same when text moves. */
const shape = flow => flow.nodes.map(n => [n.id, n.kind, n.label, n.ports.map(p => [p.name, p.to, p.open])]);

test("a function with a body is a workflow: trigger, actions with their contracts, ends", () => {
  const found = read(example);
  assert.deepEqual(found.flows.map(f => f.path), ["Shop.handle"]);
  assert.deepEqual(found.actions.map(a => a.name), ["charge", "reserve", "ship", "handle"]);
  const [flow] = found.flows;
  assert.deepEqual(flow.nodes.map(n => [n.kind, n.label]).sort(), [
    ["action", "charge"], ["action", "reserve"], ["action", "ship"],
    ["end", "refused"], ["end", "waiting"], ["end", "{shipped, waiting}"], ["trigger", "handle"],
  ]);
  const charge = nodeOf(flow, "Shop.handle/order in Order");
  assert.deepEqual([charge.input, charge.output, charge.effects, charge.notes], ["Order", "Payment", ["Bank"], []]);
  assert.equal(example.slice(charge.edit.start, charge.edit.end), "charge(order)");
  assert.deepEqual(charge.ports.map(p => [p.name, p.open]), [["declined", false], ["paid", false]]);
});

test("a node pushes a set on, and a set has one colour wherever it is written", () => {
  const [flow] = read(example).flows;
  const trigger = nodeOf(flow, "Shop.handle"), charge = nodeOf(flow, "Shop.handle/order in Order");
  const end = flow.nodes.find(n => n.kind === "end");
  assert.deepEqual([pushes(trigger), pushes(charge), pushes(end)], [true, true, false]);
  assert.deepEqual([pushed(flow, trigger), pushed(flow, charge), pushed(flow, end)], ["Order", "Payment", ""]);
  // A node that pushes has a row for its set under the head: an end is lower by that row.
  assert.equal(heightOf(charge) - heightOf({ ...charge, kind: "end" }), OUT);
  // What simply follows leaves from that row; a case leaves from its own row under it.
  assert.equal(portY(trigger, { name: "" }), HEAD + OUT / 2);
  assert.ok(portY(charge, charge.ports[0]) > HEAD + OUT);
  // The colour goes by the text of the type alone: spaces do not change it, and no type has none.
  assert.equal(hueOf("{shipped, waiting}"), hueOf("{shipped,waiting}"));
  assert.equal(hueOf("Order"), hueOf(" Order "));
  assert.equal(hueOf(""), -1);
  for (const type of ["Order", "Payment", "Result", "List(Order)", "{a, b}"]) assert.ok(hueOf(type) >= 0 && hueOf(type) < HUES, type);
  assert.notEqual(hueOf("Order"), hueOf("Payment"));
  // Many at once is read from how the type is written, nothing else.
  assert.deepEqual(["List(Order)", "Set (Order)", " List(List(Order))", "Order", "Listing", "{List}"].map(manyOf), [true, true, true, false, false, false]);
});

test("the nodes stand from left to right, each behind what leads to it, and a wire ends where the next node begins", () => {
  const [flow] = read(example).flows;
  const { places, width, height } = layout(flow);
  const at = id => places.get(id);
  const trigger = at("Shop.handle"), charge = at("Shop.handle/order in Order"), reserve = at("Shop.handle/order in Order/paid");
  assert.ok(trigger.x < charge.x && charge.x < reserve.x);
  assert.equal(charge.x - trigger.x, reserve.x - charge.x);
  // No two nodes of a column overlap.
  const boxes = [...places.values()];
  for (const a of boxes) for (const b of boxes) {
    if (a !== b && a.x === b.x) assert.ok(a.y + a.height <= b.y || b.y + b.height <= a.y, "two nodes on one place");
  }
  assert.ok(width >= reserve.x + WIDTH && height > 0);
  const node = nodeOf(flow, "Shop.handle/order in Order");
  assert.ok(portY(node, node.ports[0]) < portY(node, node.ports[1]) && portY(node, node.ports[1]) < heightOf(node));
  for (const source of flow.nodes) {
    const from = at(source.id);
    for (const port of source.ports) {
      if (!port.to) continue;
      const to = at(port.to);
      const y = portY(source, port);
      const path = wirePath(from, y, to);
      assert.ok(path.startsWith(`M${from.x + WIDTH} ${from.y + y}C`));
      assert.ok(path.endsWith(` ${to.x} ${to.y + inputY()}`));
    }
  }
  // A node a person dragged stands where it was dragged; nothing else moves.
  const moved = layout(flow, { "Shop.handle/order in Order": [400, 300] });
  assert.deepEqual([moved.places.get("Shop.handle/order in Order").x, moved.places.get("Shop.handle/order in Order").y], [400, 300]);
  assert.deepEqual(moved.places.get("Shop.handle"), trigger);
});

test("a click on a node finds its text, and the caret in the text finds its node", () => {
  const found = read(example);
  const flow = flowAt(found, example.indexOf("reserve(order)"));
  assert.equal(flow.path, "Shop.handle");
  assert.equal(nodeAt(flow, example.indexOf("reserve(order)") + 3).id, "Shop.handle/order in Order/paid");
  assert.equal(nodeAt(flow, example.indexOf("missing => waiting") + 14).label, "waiting");
  assert.equal(nodeAt(flow, example.indexOf("handle: Order")).kind, "trigger");
  assert.equal(flowAt(found, example.indexOf("charge: Order")), undefined);
});

test("a parameter changed on the canvas replaces only its place in the text", () => {
  const [flow] = read(example).flows;
  const reserve = nodeOf(flow, "Shop.handle/order in Order/paid");
  const patch = rewrite(reserve, "charge(order)");
  const next = apply(example, patch);
  assert.equal(next.length, example.length - "reserve".length + "charge".length);
  assert.equal(next.slice(0, patch.start), example.slice(0, patch.start));
  assert.equal(next.slice(patch.start + patch.text.length), example.slice(patch.end));
  assert.ok(next.includes("// One order: paid for, looked up, sent."), "a comment stays");
  const again = nodeOf(read(next).flows[0], reserve.id);
  assert.equal(again.label, "charge");
  // charge gives a Payment and the match still says Stock: the node says so.
  assert.deepEqual(again.notes, ["charge gives Payment; the match says Stock."]);
  const end = nodeOf(flow, "Shop.handle/order in Order/declined");
  assert.ok(apply(example, rewrite(end, "waiting")).includes("declined => waiting\n"));
});

test("a branch is wired to another target, taken out and wired again; the rest of the text is untouched", () => {
  const [flow] = read(example).flows;
  const reserve = nodeOf(flow, "Shop.handle/order in Order/paid");
  const missing = reserve.ports.find(p => p.name === "missing");
  // To a result.
  const toResult = apply(example, wire(example, reserve, missing, () => "refused"));
  assert.ok(toResult.includes("                missing => refused\n"));
  // Taken out: the member is open, the node says so, and nothing else changed.
  const taken = apply(example, unwire(example, missing));
  assert.equal(taken, example.replace("                missing => waiting\n", ""));
  const open = nodeOf(read(taken).flows[0], reserve.id);
  assert.deepEqual(open.ports.map(p => [p.name, p.open]), [["ready", false], ["missing", true]]);
  assert.deepEqual(open.notes, ["No case takes missing."]);
  // Wired again: the case is written at the end of the block, and the text is the one before.
  const back = apply(taken, wire(taken, open, open.ports[1], () => "waiting"));
  assert.equal(back, example.replace("                ready => return ship(order)\n                missing => waiting\n", "                ready => return ship(order)\n                missing => waiting\n"));
  assert.equal(back, example);
});

test("a branch wired to an action gets a match with every outcome open; wired to a step that exists, that step is written again", () => {
  const found = read(example), [flow] = found.flows;
  const charge = nodeOf(flow, "Shop.handle/order in Order");
  const declined = charge.ports.find(p => p.name === "declined");
  const reserveAction = found.actions.find(a => a.name === "reserve");
  const withAction = apply(example, wire(example, charge, declined, indent => actionStep(reserveAction, "order", indent)));
  assert.ok(withAction.includes("            declined => match reserve(order): Stock {\n            }\n            paid => match"));
  const added = nodeOf(read(withAction).flows[0], `${charge.id}/declined`);
  assert.deepEqual([added.kind, added.label, added.ports.map(p => [p.name, p.open])], ["action", "reserve", [["ready", true], ["missing", true]]]);
  assert.deepEqual(errors(withAction), []);
  // An action that gives one thing is passed on.
  assert.equal(actionStep({ name: "log", output: "{done}", gives: ["done"] }, "order", ""), "return log(order)");
  // The same step under another case: the same text, at the indentation of that case.
  const reserve = nodeOf(flow, "Shop.handle/order in Order/paid");
  const copied = apply(example, wire(example, charge, declined, indent => stepOf(example, reserve, indent)));
  assert.ok(copied.includes([
    "            declined => match reserve(order): Stock {",
    "                ready => return ship(order)",
    "                missing => waiting",
    "            }",
    "            paid => match reserve(order): Stock {",
  ].join("\n")));
  assert.deepEqual(errors(copied), []);
});

test("a workflow built on the canvas from nothing reads as the same graph from its text", () => {
  let text = "";
  const step = patch => { text = apply(text, patch); return read(text); };
  let found = step(newWorkflow(text, read(text), "handle", "{received}", "done, failed"));
  assert.equal(text, "handle: {received} -> {done, failed} ! {} = {\n    event in {received} => done\n}\n");
  found = step(newAction(text, found, "check", "{received}", "ok, broken"));
  assert.ok(text.endsWith("}\ncheck: {received} -> {ok, broken} ! {}\n") || text.endsWith("}\ncheck: {received} -> {ok, broken} ! {}"), text);
  // The trigger's case is wired to the action; both outcomes are open.
  let flow = found.flows[0], trigger = flow.nodes[0];
  assert.deepEqual(trigger.ports.map(p => p.name), ["event in {received}"]);
  found = step(wire(text, trigger, trigger.ports[0], indent => actionStep(found.actions.find(a => a.name === "check"), "event", indent)));
  flow = found.flows[0];
  let check = nodeOf(flow, "handle/event in {received}");
  assert.deepEqual(check.ports.map(p => [p.name, p.open]), [["ok", true], ["broken", true]]);
  // Each open outcome is wired to a result.
  found = step(wire(text, check, check.ports[0], () => "done"));
  check = nodeOf(found.flows[0], check.id);
  found = step(wire(text, check, check.ports.find(p => p.open), () => "failed"));
  assert.equal(text.split("\n").slice(0, 6).join("\n"), [
    "handle: {received} -> {done, failed} ! {} = {",
    "    event in {received} => match check(event): {ok, broken} {",
    "        ok => done",
    "        broken => failed",
    "    }",
    "}",
  ].join("\n"));
  assert.deepEqual(errors(text), []);
  flow = found.flows[0];
  assert.deepEqual(shape(flow), [
    ["handle", "trigger", "handle", [["event in {received}", "handle/event in {received}", false]]],
    ["handle/event in {received}/ok", "end", "done", []],
    ["handle/event in {received}/broken", "end", "failed", []],
    ["handle/event in {received}", "action", "check", [["ok", "handle/event in {received}/ok", false], ["broken", "handle/event in {received}/broken", false]]],
  ]);
  assert.deepEqual(nodeOf(flow, "handle/event in {received}").notes, []);
  // Read again from its own text, it is the same graph.
  assert.deepEqual(shape(read(text).flows[0]), shape(flow));
  // A second function goes behind the last one, and a name that is taken gets a number.
  const second = apply(text, newAction(text, found, "check", "{received}", "ok"));
  assert.ok(second.includes("\ncheck2: {received} -> ok ! {}"));
});

test("a new function inside a project takes the indentation of the ones that are there", () => {
  const found = read(example);
  const next = apply(example, newAction(example, found, "notify", "Order", "sent, failed"));
  assert.ok(next.includes("        }\n    }\n    notify: Order -> {sent, failed} ! {}\n}\n"), next.slice(-200));
  assert.deepEqual(errors(next), []);
  assert.deepEqual(read(next).actions.map(a => a.path).slice(-1), ["Shop.notify"]);
  assert.equal(setOf("paid declined"), "{paid, declined}");
  assert.equal(setOf("Order"), "Order");
  assert.equal(setOf("{a,b}"), "{a, b}");
});

test("text written above a node moves it and leaves its name, so what was chosen stays chosen", () => {
  const before = read(example).flows[0];
  const moved = example.replace("    // One order", "    audit: Order -> {kept} ! {}\n\n    // One order");
  const after = read(moved).flows[0];
  assert.deepEqual(shape(after), shape(before));
  const id = "Shop.handle/order in Order/paid";
  assert.ok(nodeOf(after, id).start > nodeOf(before, id).start);
  // A branch target changed in the text is the new target on the canvas.
  const retargeted = read(example.replace("missing => waiting", "missing => refused")).flows[0];
  assert.equal(nodeOf(retargeted, `${id}/missing`).label, "refused");
});

test("what is not read as a step stays on the canvas as it is written, and cannot be changed there", () => {
  const text = example.replace("missing => waiting", "missing => while stock(order) { wait }");
  const flow = read(text).flows[0];
  const kept = nodeOf(flow, "Shop.handle/order in Order/paid/missing");
  assert.deepEqual([kept.kind, kept.label, kept.edit], ["source", "while stock(order) { wait }", null]);
  assert.equal(rewrite(kept, "x"), null);
  // A change next to it leaves it as it is.
  const end = nodeOf(flow, "Shop.handle/order in Order/declined");
  assert.ok(apply(text, rewrite(end, "waiting")).includes("missing => while stock(order) { wait }\n"));
});

test("a walk follows the outcomes that are chosen, waits where none is, and stops where no case takes one", () => {
  const flow = read(example).flows[0];
  const charge = "Shop.handle/order in Order", reserve = `${charge}/paid`;
  // The trigger has one case: it is taken. Then the walk waits for what charge gives.
  assert.deepEqual(walk(flow, {}), { nodes: ["Shop.handle", charge], ports: { "Shop.handle": "order in Order" }, result: null, waits: charge, open: false });
  assert.equal(walk(flow, { [charge]: "declined" }).result, "refused");
  const sent = walk(flow, { [charge]: "paid", [reserve]: "ready" });
  assert.equal(sent.result, "{shipped, waiting}");
  assert.deepEqual(sent.nodes, ["Shop.handle", charge, reserve, `${reserve}/ready`, `${reserve}/ready/end`]);
  const open = read(example.replace("                missing => waiting\n", "")).flows[0];
  const stuck = walk(open, { [charge]: "paid", [reserve]: "missing" });
  assert.deepEqual([stuck.open, stuck.result, stuck.ports[reserve]], [true, null, "missing"]);
});

test("a zoom stays within its ends, a fit shows the whole sheet, and the place under the pointer stays", async () => {
  const { ZOOM, zoomTo, fitZoom, scrollFor } = await import(`${root}out/web/workflow.js`);
  assert.deepEqual([0.01, 0.337, 1, 1.26, 9, NaN].map(zoomTo), [ZOOM.least, 0.34, 1, 1.26, ZOOM.most, 1]);
  // A sheet twice as wide as the view is seen at half its size; one that fits is not made larger.
  assert.equal(fitZoom({ width: 1600, height: 400 }, { width: 800, height: 600 }), 0.5);
  assert.equal(fitZoom({ width: 400, height: 300 }, { width: 800, height: 600 }), 1);
  assert.equal(fitZoom({ width: 0, height: 0 }, { width: 800, height: 600 }), 1);
  // The point 300 of the sheet is under place 100 of the view (scrolled 200); at twice the size it still is.
  assert.equal(scrollFor(200, 100, 1, 2), 500);
  assert.equal(scrollFor(500, 100, 2, 1), 200);
  assert.equal(scrollFor(0, 100, 1, 0.5), 0);
});

test("a contract is changed where it is written, as one patch", async () => {
  const { recontract, typeOf, apply } = await import(`${root}out/web/workflow.js`);
  const text = "Order\nResult = {done, failed}\neffect Bank\nproject Shop {\n    charge: Order -> {paid, declined} ! {Bank}\n    look: Order -> Result\n    handle: Order -> Result ! {} = {\n        order in Order => done\n    }\n}\n";
  const found = workflowsOf("file:///contract.axiom", text);
  const action = name => found.actions.find(a => a.name === name);
  assert.equal(text.slice(action("charge").contract.start, action("charge").contract.end), "Order -> {paid, declined} ! {Bank}");
  // A list of members becomes a set; a name, a set and a union stay as written.
  assert.deepEqual(["paid, declined, late", "Order", "{a, b}", "Draft | {null}", "2 of Colour", ""].map(typeOf), ["{paid, declined, late}", "Order", "{a, b}", "Draft | {null}", "2 of Colour", "{}"]);
  const more = apply(text, recontract(action("charge"), "Order", "paid, declined, late", "Bank, Post"));
  assert.match(more, /    charge: Order -> \{paid, declined, late\} ! \{Bank, Post\}\n/);
  assert.equal(more.replace("{paid, declined, late} ! {Bank, Post}", "{paid, declined} ! {Bank}"), text, "every other byte stays");
  // Effects taken away stay said as none where the contract said them, and unsaid where it did not.
  assert.match(apply(text, recontract(action("charge"), "Order", "{paid, declined}", "")), /charge: Order -> \{paid, declined\} ! \{\}\n/);
  assert.match(apply(text, recontract(action("look"), "Order", "Result", "")), /look: Order -> Result\n/);
  assert.match(apply(text, recontract(action("look"), "Order", "Result", "Bank")), /look: Order -> Result ! \{Bank\}\n/);
  // The contract of a workflow is changed the same way, and the graph reads from the new text.
  const wider = apply(text, recontract(action("handle"), "Order", "done, failed, held", "Bank"));
  assert.match(wider, /handle: Order -> \{done, failed, held\} ! \{Bank\} = \{\n/);
  assert.deepEqual(workflowsOf("file:///contract.axiom", wider).flows[0].results, ["done", "failed", "held"]);
});

test("a step with what follows it becomes a function that is called where it stood", async () => {
  const { ownFunction, stepOf: moved } = await import(`${root}out/web/workflow.js`);
  const found = read(example), [flow] = found.flows;
  const paid = nodeOf(flow, "Shop.handle/order in Order/paid");
  const made = ownFunction(example, found, flow, paid, "stock");
  assert.equal(made.name, "stock");
  const text = apply(example, made.patch);
  // The step is a call, and the function stands behind the workflow with the step as its body.
  assert.match(text, /\n            paid => return stock\(order\)\n        \}\n    \}\n\n    stock: Order -> Result ! \{Post\} = \{\n        order in Order => match reserve\(order\): Stock \{\n            ready => return ship\(order\)\n            missing => waiting\n        \}\n    \}\n\}\n$/);
  assert.equal(text.slice(0, made.patch.start), example.slice(0, made.patch.start), "what stands before the step stays");
  assert.deepEqual(errors(text), []);
  const again = read(text);
  assert.deepEqual(again.flows.map(f => f.path), ["Shop.handle", "Shop.stock"]);
  // The workflow calls it: one node where the two steps were, and nothing that does not fit.
  const call = nodeOf(again.flows[0], "Shop.handle/order in Order/paid");
  assert.deepEqual([call.kind, call.label, call.detail.split(" → ")[0], call.effects], ["action", "stock", "order", ["Post"]]);
  assert.deepEqual(again.flows.flatMap(f => f.nodes.flatMap(n => n.notes)), []);
  assert.deepEqual(shape(again.flows[1]).map(([id]) => id), ["Shop.stock", "Shop.stock/order in Order/ready/end", "Shop.stock/order in Order/ready", "Shop.stock/order in Order/missing", "Shop.stock/order in Order"]);
  // Another case is wired to the same function: a call, not a copy of the step.
  const charge = nodeOf(again.flows[0], "Shop.handle/order in Order");
  const declined = charge.ports.find(port => port.name === "declined");
  const shared = apply(text, wire(text, charge, declined, indent => moved(text, call, indent)));
  assert.match(shared, /declined => return stock\(order\)\n            paid => return stock\(order\)\n/);
  assert.deepEqual(errors(shared), []);
  // A name that is taken gets a number; a name that is no name becomes one.
  assert.equal(ownFunction(example, found, flow, paid, "ship").name, "ship2");
  assert.equal(ownFunction(example, found, flow, paid, " 9 to-ship! ").name, "toship");
  // What cannot be a function says why.
  assert.match(ownFunction(text, again, again.flows[0], call, "x").why, /the one call of stock already/);
  const end = nodeOf(flow, "Shop.handle/order in Order/declined");
  assert.match(ownFunction(example, found, flow, end, "x").why, /Only an action or a decision/);
  const plain = example.replace("ready => return ship(order)", "ready => match ask(): Stock {\n                    ready => shipped\n                    missing => waiting\n                }").replace("    ship: Order", "    ask: {} -> Stock ! {}\n    ship: Order");
  const other = read(plain), ask = other.flows[0].nodes.find(n => n.label === "ask");
  assert.match(ownFunction(plain, other, other.flows[0], ask, "x").why, /uses no name of the workflow/);
});

const { simulate } = await import(`${root}out/web/flow-test.js`);

test("a test uses concrete order data and per-call mock replies, including the result of a returned call", () => {
  const [flow] = read(example).flows;
  flow.members = ["small", "large"];
  const charge = "Shop.handle/order in Order", reserve = `${charge}/paid`, ship = `${reserve}/ready`;
  nodeOf(flow, charge).members = ["paid", "declined"];
  nodeOf(flow, reserve).members = ["ready", "missing"];
  nodeOf(flow, ship).members = ["shipped", "waiting"];
  const before = structuredClone(flow);
  assert.equal(simulate(flow, "", "waiting", {}).status, "input");
  assert.equal(simulate(flow, "medium", "", {}).status, "invalid");
  const first = simulate(flow, "small", "waiting", {});
  assert.deepEqual([first.status, first.waits, first.result], ["waiting", charge, null]);
  assert.equal(simulate(flow, "small", "", { [charge]: "ready" }).status, "invalid");
  const replies = { [charge]: "paid", [reserve]: "ready" };
  assert.equal(simulate(flow, "small", "shipped", replies).waits, ship);
  const good = simulate(flow, "small", "shipped", { ...replies, [ship]: "shipped" });
  assert.deepEqual([good.status, good.result, good.waits], ["pass", "shipped", null]);
  assert.deepEqual(good.nodes, [flow.path, charge, reserve, ship, `${ship}/end`]);
  assert.deepEqual(good.ports, { [flow.path]: "order in Order", ...replies, [ship]: "" });
  const bad = simulate(flow, "large", "shipped", { ...replies, [ship]: "waiting" });
  assert.deepEqual([bad.status, bad.result], ["fail", "waiting"]);
  assert.equal(simulate(flow, "small", "", { ...replies, [ship]: "lost" }).status, "invalid");
  const other = simulate(flow, "large", "", { ...replies, [charge]: "declined" });
  assert.deepEqual([other.status, other.result, other.nodes], ["done", "refused", [flow.path, charge, `${charge}/declined`]]);
  assert.deepEqual(flow, before);
});

test("a sample follows direct cases and the value bound by a nested decision", () => {
  const [flow] = read(`Size = {small, large}
classify: Size -> Size ! {} = {
    value in Size => match value: Size {
        small => large
        large => return value
    }
}`).flows;
  assert.equal(simulate(flow, "small", "large", {}).status, "pass");
  assert.equal(simulate(flow, "large", "large", {}).status, "pass");
  const [direct] = read(`flip: {red, blue} -> {red, blue} ! {} = {
    red => blue
    blue => red
}`).flows;
  assert.equal(simulate(direct, "blue", "red", {}).status, "pass");
  assert.equal(simulate(direct, "red", "red", {}).status, "fail");
  // Damaged graphs must terminate without inventing an answer.
  direct.nodes[0].ports[0].to = direct.path;
  assert.equal(simulate(direct, "red", "", {}).status, "unknown");
});

test("a simulated call binds a value for the next step but unread source pauses the test", () => {
  const source = `Payment = {paid, declined}
charge: {order} -> Payment ! {}
orderStatus: {order} -> Payment ! {} = {
    order => {
        let reply = charge(order)
        return reply
    }
}`;
  const [flow] = read(source).flows;
  const mock = { [flow.nodes.find(node => node.kind === "action").id]: "paid" };
  assert.equal(simulate(flow, "order", "paid", mock).status, "pass");
  const [unread] = read(source.replace("return reply", "log reply\n        return reply")).flows;
  assert.equal(simulate(unread, "order", "paid", mock).status, "unknown");
  const [open] = read(example.replace("                missing => waiting\n", "")).flows;
  const charge = "Shop.handle/order in Order";
  const stopped = simulate(open, "small", "waiting", { [charge]: "paid", [`${charge}/paid`]: "missing" });
  assert.deepEqual([stopped.status, stopped.result, stopped.ports[`${charge}/paid`]], ["open", null, "missing"]);
});

test("scalar samples keep their kind, and expressions are never mistaken for literal results", () => {
  const echo = (type, give = "x") => read(`echo: ${type} -> ${type} ! {} = {
    x in ${type} => return ${give}
}`).flows[0];
  assert.equal(simulate(echo("Text"), "hello world", '"hello world"', {}).status, "pass");
  assert.equal(simulate(echo("Text", '"hello"'), "world", "hello", {}).status, "pass");
  assert.equal(simulate(echo("Number"), "1.250", "1.25", {}).status, "pass");
  assert.equal(simulate(echo("Natural"), "-1", "-1", {}).status, "invalid");
  assert.equal(simulate(echo("Integer"), "1.5", "1.5", {}).status, "invalid");
  assert.equal(simulate(echo("Integer"), "9007199254740993", "9007199254740992", {}).status, "fail");
  assert.equal(simulate(echo("Bool"), '"false"', "false", {}).status, "invalid");
  assert.equal(simulate(echo("Number", "x + 1"), "2", "3", {}).status, "unknown");
});

test("ambiguous cases and calls with no known contract cannot pass a simulation", () => {
  const [overlap] = read(`Size = {small, large}
testSize: Size -> {yes, no} ! {} = {
    size in Size => yes
    small => no
}`).flows;
  assert.equal(simulate(overlap, "small", "yes", {}).status, "unknown");
  const [missing] = read(`access: {user} -> {ok} ! {} = {
    user => return missing(user)
}`).flows;
  assert.equal(simulate(missing, "user", "ok", { "access/user": "ok" }).status, "unknown");
});

test("unknown domains and substituted strings cannot give a false pass on the taken path", () => {
  const trial = (text, input, expected, replies = {}) => simulate(read(text).flows[0], input, expected, replies);
  assert.equal(trial("f: 1..3 -> {ok} ! {} = {\n    x in 1..3 => ok\n}", "99", "ok").status, "unknown");
  assert.equal(trial("Size = 1..3\nf: Size -> {ok} ! {} = {\n    x in Size => ok\n}", "99", "ok").status, "unknown");
  assert.equal(trial("f: Number -> 1..3 ! {} = {\n    x in Number => 99\n}", "2", "99").status, "unknown");
  const source = `lookup: {b} -> 1..3 ! {}
f: {a, b} -> Number ! {} = {
    a => 2
    b => return lookup(b)
}`;
  assert.equal(trial(source, "a", "2").status, "pass");
  assert.equal(trial(source, "b", "99", { "f/b": "99" }).status, "unknown");
  assert.equal(trial('f: Text -> Text ! {} = {\n    x in Text => "hello $x"\n}', "Sam", "hello $x").status, "unknown");
  assert.equal(trial('f: Text -> Text ! {} = {\n    x in Text => return x\n}', "hello $x", "hello $x").status, "pass");
});
