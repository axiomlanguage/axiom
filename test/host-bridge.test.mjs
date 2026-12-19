import assert from "node:assert/strict";
import { setTimeout as wait } from "node:timers/promises";
import { test } from "node:test";
import { createHostBridge, hostOrigins } from "../out/web/host-bridge.js";

test("allows only exact configured origins, never a wildcard or data URL", () => {
  assert.deepEqual([...hostOrigins("https://chat.example https://*.example data:text/html,foo https://a.example/a http://localhost:8000")],
    ["https://chat.example", "http://localhost:8000"]);
});

test("reports only after a matching parent handshake, coalesces and deduplicates", async () => {
  let message;
  const posts = [];
  const parent = { postMessage: (...args) => posts.push(args) };
  const win = { parent, addEventListener: (name, listen) => { assert.equal(name, "message"); message = listen; } };
  const request = { type: "chat:plugin-state-request", version: 1 };
  let line = 1;
  const bridge = createHostBridge(() => ({ cursor: { line, column: 1 } }), "https://chat.example", win);
  bridge.notify();
  message({ source: parent, origin: "https://other.example", data: request });
  message({ source: {}, origin: "https://chat.example", data: request });
  message({ source: parent, origin: "https://chat.example", data: { ...request, version: 2 } });
  await wait(210);
  assert.deepEqual(posts, []);
  message({ source: parent, origin: "https://chat.example", data: request });
  line = 4;
  bridge.notify();
  await wait(210);
  assert.deepEqual(posts, [[{ type: "chat:plugin-state", version: 1, state: { cursor: { line: 4, column: 1 } } }, "https://chat.example"]]);
  bridge.notify();
  await wait(210);
  assert.equal(posts.length, 1);
});

test("default embedding and top-level windows never register a bridge", () => {
  const unarmed = { parent: {}, addEventListener: () => assert.fail("no listener") };
  createHostBridge(() => assert.fail("no snapshot"), "", unarmed).notify();
  const standalone = { ...unarmed };
  standalone.parent = standalone;
  createHostBridge(() => assert.fail("no snapshot"), "https://chat.example", standalone).notify();
});

test("an exact configured referrer works for a host that only listens", async () => {
  const posts = [];
  const parent = { postMessage: (...args) => posts.push(args) };
  const win = { parent, addEventListener() {} };
  createHostBridge(() => ({ kind: "editor" }), "https://chat.example", win, "https://chat.example/room");
  createHostBridge(() => assert.fail("referrer must match allowlist"), "https://chat.example", win,
    "https://chat.example.not-trusted.invalid/room");
  await wait(210);
  assert.deepEqual(posts, [[{ type: "chat:plugin-state", version: 1, state: { kind: "editor" } }, "https://chat.example"]]);
});
